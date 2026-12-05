unit TestCastaliaUploads;

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, Contnrs, TestFramework, ZLib, CastaliaStrings, CastaliaHttp,
  CastaliaMultipart, CastaliaGzip;

type
  TTestMultipart = class(TTestCase)
  private
    FParts: TObjectList;
    function Part(AIndex: Integer): TMultipartPart;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ParsesFieldsAndAFile;
    procedure BinaryDataSurvivesIntact;
    procedure PreambleAndEpilogueAreIgnored;
    procedure EmptyFileInputIsAFilePartWithNoBytes;
    procedure EmptyFieldIsEmpty;
    procedure QuotedFileNameKeepsSemicolonAndEscapedQuote;
    procedure BoundaryLookalikeInDataIsData;
    procedure MissingClosingBoundaryRaises;
    procedure BodyWithoutBoundaryRaises;
    procedure PartWithoutNameRaises;
    procedure PartWithoutDispositionRaises;
    procedure BadBoundaryRaises;
    procedure TooManyPartsRaises;
    procedure FailedParseLeavesNoParts;
    procedure BoundaryIsReadFromContentType;
    procedure SafeFileNameStripsPathsAndJunk;
    procedure ExtensionIsLowerCaseAndChecked;
    procedure SaveToWritesTheBytes;
  end;

  TTestUploadRequests = class(TTestCase)
  private
    function MakeBody(const ABoundary: string): string;
    function MultipartRequest(const ABody: string): TCastaliaRequest;
    function StatusOf(AReq: TCastaliaRequest; const AFile: string): Integer;
  published
    procedure FormReadsMultipartFields;
    procedure UploadedFileIsFoundByFieldName;
    procedure UploadCountAndAtSkipTextFields;
    procedure InputFindsMultipartFieldsToo;
    procedure NonMultipartRequestHasNoUploads;
    procedure MalformedMultipartIs400;
    procedure MissingBoundaryIs400;
    procedure TooManyPartsIs413;
    procedure RawBodyIsTheBodyBytes;
  end;

  TTestRequestInput = class(TTestCase)
  published
    procedure ContentTypeDropsParametersAndCase;
    procedure IsJsonRecognisesJsonTypes;
    procedure InputReadsJsonFields;
    procedure InputFallsBackToQueryAndDefault;
    procedure InputReadsUrlencodedForm;
    procedure FormBeatsQueryForTheSameName;
    procedure InvalidJsonIs400;
    procedure EmptyJsonBodyHasNoFields;
    procedure WantsHtmlForBrowsers;
    procedure DoesNotWantHtmlForApiClients;
  end;

  TTestResponseHelpers = class(TTestCase)
  private
    FRes: TCastaliaResponse;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure HtmlAndTextSetContentTypes;
    procedure DownloadSetsDisposition;
    procedure DownloadCleansThePath;
    procedure DownloadKeepsUtf8NameInStarForm;
    procedure DownloadDefaultsToOctetStream;
    procedure SetBodyBytesKeepsBinaryIntact;
    procedure SettingBodyDropsBytesAndError;
    procedure ErrorRemembersItsMessage;
    procedure LaterResponseForgetsTheError;
    procedure StatusTexts;
    procedure TextSettersAcceptTheResponsesOwnFields;
  end;

  TTestGzip = class(TTestCase)
  published
    procedure Crc32OfTheCheckString;
    procedure RoundTripsEmptyData;
    procedure RoundTripsText;
    procedure RoundTripsBinary;
    procedure CompressesRepetitiveData;
    procedure HeaderAndTrailerAreGzip;
    procedure AcceptsGzipFollowsTheHeader;
    procedure CompressibleTypes;
  end;

{ Test helper: gzip stream -> data, checking CRC and length (see the comments). }
function TestGunzip(const AData: TUtf8Bytes): TUtf8Bytes;

implementation

const
  CRLF = #13#10;

procedure Need(ACondition: Boolean; const AMessage: string);
begin
  if not ACondition then
    raise ETestFailure.Create(AMessage);
end;

function TestGunzip(const AData: TUtf8Bytes): TUtf8Bytes;
var
  Wrapped: AnsiString;
  Src: TMemoryStream;
  D: TDecompressionStream;
  B: AnsiChar;
  Crc, Isize: Cardinal;
  N: Integer;
begin
  Result := '';
  Need(Length(AData) >= 18, 'too short for gzip');
  Crc := Cardinal(Byte(AData[Length(AData) - 7])) or
    (Cardinal(Byte(AData[Length(AData) - 6])) shl 8) or
    (Cardinal(Byte(AData[Length(AData) - 5])) shl 16) or
    (Cardinal(Byte(AData[Length(AData) - 4])) shl 24);
  Isize := Cardinal(Byte(AData[Length(AData) - 3])) or
    (Cardinal(Byte(AData[Length(AData) - 2])) shl 8) or
    (Cardinal(Byte(AData[Length(AData) - 1])) shl 16) or
    (Cardinal(Byte(AData[Length(AData)])) shl 24);
  { the deflate data re-wrapped as zlib (header 78 9C, a dummy Adler-32 that is never
    right): Delphi's stream wants the zlib wrapper. The call that reads the last data
    byte also trips over the dummy checksum and raises, but inflate has already
    stored that byte in B, so it is recovered when the length says one is missing. }
  Wrapped := #$78#$9C + Copy(AData, 11, Length(AData) - 18) + #0#0#0#0;
  Src := TMemoryStream.Create;
  try
    Src.WriteBuffer(Wrapped[1], Length(Wrapped));
    Src.Position := 0;
    D := TDecompressionStream.Create(Src);
    try
      try
        while D.Read(B, 1) = 1 do
        begin
          N := Length(Result) + 1;
          SetLength(Result, N);
          Result[N] := B;
        end;
      except
        on EZlibError do
          if Cardinal(Length(Result)) + 1 = Isize then
            Result := Result + B;
      end;
    finally
      D.Free;
    end;
  finally
    Src.Free;
  end;
  Need(Crc32(Result) = Crc, 'gzip CRC does not match the data');
  Need(Cardinal(Length(Result)) = Isize, 'gzip length does not match the data');
end;

{ Body builder: --B CRLF headers CRLF CRLF data CRLF ... --B-- CRLF }
function FieldPart(const B, AName, AValue: string): string;
begin
  Result := '--' + B + CRLF + 'Content-Disposition: form-data; name="' + AName + '"' +
    CRLF + CRLF + AValue + CRLF;
end;

function FilePart(const B, AName, AFileName, AType, AData: string): string;
begin
  Result := '--' + B + CRLF + 'Content-Disposition: form-data; name="' + AName +
    '"; filename="' + AFileName + '"' + CRLF + 'Content-Type: ' + AType + CRLF + CRLF +
    AData + CRLF;
end;

function Closing(const B: string): string;
begin
  Result := '--' + B + '--' + CRLF;
end;

{ TTestMultipart }

procedure TTestMultipart.SetUp;
begin
  FParts := TObjectList.Create(True);
end;

procedure TTestMultipart.TearDown;
begin
  FParts.Free;
end;

function TTestMultipart.Part(AIndex: Integer): TMultipartPart;
begin
  Result := TMultipartPart(FParts[AIndex]);
end;

procedure TTestMultipart.ParsesFieldsAndAFile;
begin
  ParseMultipart(FieldPart('XyZ', 'title', 'Hello') +
    FilePart('XyZ', 'doc', 'notes.txt', 'text/plain', 'line1' + CRLF + 'line2') +
    FieldPart('XyZ', 'tags', 'a,b') + Closing('XyZ'), 'XyZ', FParts);
  CheckEquals(3, FParts.Count);
  CheckEquals('title', Part(0).FieldName);
  CheckEquals('Hello', Part(0).Text);
  CheckFalse(Part(0).IsFile);
  CheckEquals('doc', Part(1).FieldName);
  Check(Part(1).IsFile);
  CheckEquals('notes.txt', Part(1).FileName);
  CheckEquals('text/plain', Part(1).ContentType);
  CheckEquals('line1' + CRLF + 'line2', Part(1).Data);
  CheckEquals(12, Part(1).Size);
  CheckEquals('a,b', Part(2).Text);
end;

procedure TTestMultipart.BinaryDataSurvivesIntact;
var
  Data: string;
  I: Integer;
begin
  Data := '';
  for I := 0 to 255 do Data := Data + Chr(I);
  Data := Data + CRLF + '--XyZ-x' + CRLF + '--XyZQ' + Data;     { delimiter lookalikes }
  ParseMultipart(FilePart('XyZ', 'bin', 'a.bin', 'application/octet-stream', Data) +
    Closing('XyZ'), 'XyZ', FParts);
  CheckEquals(1, FParts.Count);
  Check(Part(0).Data = Data, 'bytes identical');
end;

procedure TTestMultipart.PreambleAndEpilogueAreIgnored;
begin
  ParseMultipart('this is a preamble' + CRLF + FieldPart('B1', 'a', '1') +
    Closing('B1') + 'epilogue text' + CRLF, 'B1', FParts);
  CheckEquals(1, FParts.Count);
  CheckEquals('1', Part(0).Text);
end;

procedure TTestMultipart.EmptyFileInputIsAFilePartWithNoBytes;
begin
  { a browser sends this for a file input left empty }
  ParseMultipart(FilePart('B', 'doc', '', 'application/octet-stream', '') + Closing('B'),
    'B', FParts);
  CheckEquals(1, FParts.Count);
  Check(Part(0).IsFile);
  CheckEquals('', Part(0).FileName);
  CheckEquals(0, Part(0).Size);
end;

procedure TTestMultipart.EmptyFieldIsEmpty;
begin
  ParseMultipart(FieldPart('B', 'a', '') + FieldPart('B', 'b', 'x') + Closing('B'),
    'B', FParts);
  CheckEquals(2, FParts.Count);
  CheckEquals('', Part(0).Text);
  CheckEquals('x', Part(1).Text);
end;

procedure TTestMultipart.QuotedFileNameKeepsSemicolonAndEscapedQuote;
begin
  ParseMultipart(FilePart('B', 'doc', 'a;b \"c\".txt', 'text/plain', 'x') + Closing('B'),
    'B', FParts);
  CheckEquals('a;b "c".txt', Part(0).FileName);
end;

procedure TTestMultipart.BoundaryLookalikeInDataIsData;
begin
  ParseMultipart(FieldPart('BND', 'a', 'x' + CRLF + '--BNDX more') + Closing('BND'),
    'BND', FParts);
  CheckEquals(1, FParts.Count);
  CheckEquals('x' + CRLF + '--BNDX more', Part(0).Text);
end;

procedure TTestMultipart.MissingClosingBoundaryRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    ParseMultipart(FieldPart('B', 'a', '1'), 'B', FParts);   { no closing }
  except
    on EMultipartError do Raised := True;
  end;
  Check(Raised);
end;

procedure TTestMultipart.BodyWithoutBoundaryRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    ParseMultipart('just some text', 'B', FParts);
  except
    on EMultipartError do Raised := True;
  end;
  Check(Raised);
end;

procedure TTestMultipart.PartWithoutNameRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    ParseMultipart('--B' + CRLF + 'Content-Disposition: form-data' + CRLF + CRLF + 'x' +
      CRLF + Closing('B'), 'B', FParts);
  except
    on EMultipartError do Raised := True;
  end;
  Check(Raised);
end;

procedure TTestMultipart.PartWithoutDispositionRaises;
var
  Raised: Boolean;
begin
  Raised := False;
  try
    ParseMultipart('--B' + CRLF + 'X-Other: 1' + CRLF + CRLF + 'x' + CRLF + Closing('B'),
      'B', FParts);
  except
    on EMultipartError do Raised := True;
  end;
  Check(Raised);
end;

procedure TTestMultipart.BadBoundaryRaises;
var
  Raised: Integer;
begin
  Raised := 0;
  try ParseMultipart('x', '', FParts); except on EMultipartError do Inc(Raised); end;
  try ParseMultipart('x', StringOfChar('a', 71), FParts); except on EMultipartError do Inc(Raised); end;
  try ParseMultipart('x', 'a"b', FParts); except on EMultipartError do Inc(Raised); end;
  try ParseMultipart('x', 'a ', FParts); except on EMultipartError do Inc(Raised); end;
  CheckEquals(4, Raised);
end;

procedure TTestMultipart.TooManyPartsRaises;
var
  Body: string;
  I: Integer;
  Raised: Boolean;
begin
  Body := '';
  for I := 1 to 5 do Body := Body + FieldPart('B', 'f' + IntToStr(I), 'v');
  Body := Body + Closing('B');
  ParseMultipart(Body, 'B', FParts, 5);        { exactly the limit is fine }
  CheckEquals(5, FParts.Count);
  Raised := False;
  try
    ParseMultipart(Body, 'B', FParts, 4);
  except
    on EMultipartTooMany do Raised := True;
  end;
  Check(Raised);
end;

procedure TTestMultipart.FailedParseLeavesNoParts;
begin
  try
    ParseMultipart(FieldPart('B', 'a', '1') + 'garbage', 'B', FParts);
  except
    on EMultipartError do ;
  end;
  CheckEquals(0, FParts.Count);
end;

procedure TTestMultipart.BoundaryIsReadFromContentType;
begin
  CheckEquals('XyZ', MultipartBoundary('multipart/form-data; boundary=XyZ'));
  CheckEquals('a b', MultipartBoundary('Multipart/Form-Data; charset=utf-8; boundary="a b"'));
  CheckEquals('', MultipartBoundary('multipart/form-data'));
  CheckEquals('', MultipartBoundary('application/json; boundary=x'));
  CheckEquals('', MultipartBoundary(''));
end;

procedure TTestMultipart.SafeFileNameStripsPathsAndJunk;
  function Safe(const AName: string): string;
  var
    P: TMultipartPart;
  begin
    P := TMultipartPart.Create('f', AName, 'x/y', True, '');
    try
      Result := P.SafeFileName;
    finally
      P.Free;
    end;
  end;
begin
  CheckEquals('evil.exe', Safe('..\..\evil.exe'));
  CheckEquals('passwd', Safe('/etc/passwd'));
  CheckEquals('a.txt', Safe('C:\dir\a.txt'));
  CheckEquals('ab.txt', Safe('a<b>:.txt'));
  CheckEquals('a.php', Safe('a.php. . '));
  CheckEquals('ab', Safe('a' + #1#9 + 'b'));
  CheckEquals('', Safe('..'));
  CheckEquals('', Safe(''));
  CheckEquals(100, Length(Safe(StringOfChar('x', 300))));
end;

procedure TTestMultipart.ExtensionIsLowerCaseAndChecked;
  function Ext(const AName: string): string;
  var
    P: TMultipartPart;
  begin
    P := TMultipartPart.Create('f', AName, 'x/y', True, '');
    try
      Result := P.Extension;
    finally
      P.Free;
    end;
  end;
begin
  CheckEquals('.png', Ext('Photo.PNG'));
  CheckEquals('.gz', Ext('a.tar.gz'));
  CheckEquals('', Ext('noext'));
  CheckEquals('', Ext('a.p-h'));
  CheckEquals('', Ext('a.waytoolongext'));
  CheckEquals('', Ext('a.'));
  CheckEquals('.txt', Ext('..\..\x.txt'));
end;

procedure TTestMultipart.SaveToWritesTheBytes;
var
  P: TMultipartPart;
  F: TFileStream;
  Name, Back: string;
begin
  Name := ExtractFilePath(ParamStr(0)) + 'upload_test.bin';
  P := TMultipartPart.Create('f', 'a.bin', 'application/octet-stream', True,
    'abc' + #0 + 'def' + CRLF);
  try
    P.SaveTo(Name);
    F := TFileStream.Create(Name, fmOpenRead);
    try
      SetLength(Back, F.Size);
      F.ReadBuffer(Back[1], F.Size);
    finally
      F.Free;
    end;
    Check(Back = 'abc' + #0 + 'def' + CRLF);
  finally
    P.Free;
    SysUtils.DeleteFile(Name);
  end;
end;

{ TTestUploadRequests }

function TTestUploadRequests.MakeBody(const ABoundary: string): string;
begin
  Result := FieldPart(ABoundary, 'title', 'My doc') +
    FilePart(ABoundary, 'doc', 'a.txt', 'text/plain', 'hello') +
    FieldPart(ABoundary, 'note', 'n') +
    FilePart(ABoundary, 'pic', 'p.png', 'image/png', #137'PNG' + #0#1) +
    Closing(ABoundary);
end;

function TTestUploadRequests.MultipartRequest(const ABody: string): TCastaliaRequest;
begin
  Result := TCastaliaRequest.Create('POST', '/upload', ABody,
    'Content-Type=multipart/form-data; boundary=XyZ');
end;

function TTestUploadRequests.StatusOf(AReq: TCastaliaRequest;
  const AFile: string): Integer;
begin
  Result := 0;
  try
    AReq.UploadedFile(AFile);
  except
    on E: EHttpError do Result := E.Status;
  end;
end;

procedure TTestUploadRequests.FormReadsMultipartFields;
var
  Req: TCastaliaRequest;
begin
  Req := MultipartRequest(MakeBody('XyZ'));
  try
    CheckEquals('My doc', Req.Form('title'));
    CheckEquals('n', Req.Form('note'));
    CheckEquals('dflt', Req.Form('doc', 'dflt'), 'a file is not a form field');
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.UploadedFileIsFoundByFieldName;
var
  Req: TCastaliaRequest;
  F: TUploadedFile;
begin
  Req := MultipartRequest(MakeBody('XyZ'));
  try
    F := Req.UploadedFile('doc');
    Check(F <> nil);
    CheckEquals('a.txt', F.FileName);
    CheckEquals('hello', F.Data);
    F := Req.UploadedFile('pic');
    Check(F <> nil);
    CheckEquals(6, F.Size);
    Check(Req.UploadedFile('title') = nil, 'a text field is not a file');
    Check(Req.UploadedFile('nope') = nil);
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.UploadCountAndAtSkipTextFields;
var
  Req: TCastaliaRequest;
begin
  Req := MultipartRequest(MakeBody('XyZ'));
  try
    CheckEquals(2, Req.UploadCount);
    CheckEquals('doc', Req.UploadAt(0).FieldName);
    CheckEquals('pic', Req.UploadAt(1).FieldName);
    Check(Req.UploadAt(2) = nil);
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.InputFindsMultipartFieldsToo;
var
  Req: TCastaliaRequest;
begin
  Req := MultipartRequest(MakeBody('XyZ'));
  try
    CheckEquals('My doc', Req.Input('title'));
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.NonMultipartRequestHasNoUploads;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', 'a=1', 'Content-Type=application/x-www-form-urlencoded');
  try
    CheckEquals(0, Req.UploadCount);
    Check(Req.UploadedFile('a') = nil);
    Check(Req.UploadAt(0) = nil);
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.MalformedMultipartIs400;
var
  Req: TCastaliaRequest;
begin
  Req := MultipartRequest('--XyZ' + CRLF + 'garbage');
  try
    CheckEquals(400, StatusOf(Req, 'doc'));
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.MissingBoundaryIs400;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', MakeBody('XyZ'),
    'Content-Type=multipart/form-data');
  try
    CheckEquals(400, StatusOf(Req, 'doc'));
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.TooManyPartsIs413;
var
  Req: TCastaliaRequest;
  Body: string;
  I: Integer;
begin
  Body := '';
  for I := 1 to MultipartMaxParts + 1 do
    Body := Body + FieldPart('XyZ', 'f' + IntToStr(I), 'v');
  Req := MultipartRequest(Body + Closing('XyZ'));
  try
    CheckEquals(413, StatusOf(Req, 'doc'));
  finally
    Req.Free;
  end;
end;

procedure TTestUploadRequests.RawBodyIsTheBodyBytes;
var
  Req: TCastaliaRequest;
begin
  Req := MultipartRequest('abc' + #0#255 + 'def');
  try
    CheckEquals(8, Length(Req.RawBody));
    Check(Req.RawBody = 'abc' + #0#255 + 'def');
  finally
    Req.Free;
  end;
end;

{ TTestRequestInput }

procedure TTestRequestInput.ContentTypeDropsParametersAndCase;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', '', 'Content-Type=Application/JSON; charset=UTF-8');
  try
    CheckEquals('application/json', Req.ContentType);
  finally
    Req.Free;
  end;
  Req := TCastaliaRequest.Create('GET', '/x');
  try
    CheckEquals('', Req.ContentType);
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.IsJsonRecognisesJsonTypes;
  function Json(const AType: string): Boolean;
  var
    Req: TCastaliaRequest;
  begin
    Req := TCastaliaRequest.Create('POST', '/x', '', 'Content-Type=' + AType);
    try
      Result := Req.IsJson;
    finally
      Req.Free;
    end;
  end;
begin
  Check(Json('application/json'));
  Check(Json('application/json; charset=utf-8'));
  Check(Json('application/vnd.api+json'));
  CheckFalse(Json('text/plain'));
  CheckFalse(Json('application/x-www-form-urlencoded'));
end;

procedure TTestRequestInput.InputReadsJsonFields;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', '{"name":"Ada","n":3,"ok":true}',
    'Content-Type=application/json');
  try
    CheckEquals('Ada', Req.Input('name'));
    CheckEquals('3', Req.Input('n'));
    CheckEquals('true', Req.Input('ok'));
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.InputFallsBackToQueryAndDefault;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', '{"a":"1"}',
    'Content-Type=application/json', 'q=search');
  try
    CheckEquals('search', Req.Input('q'));
    CheckEquals('d', Req.Input('missing', 'd'));
    CheckEquals('', Req.Input('missing'));
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.InputReadsUrlencodedForm;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', 'a=1&b=hello+world',
    'Content-Type=application/x-www-form-urlencoded');
  try
    CheckEquals('1', Req.Input('a'));
    CheckEquals('hello world', Req.Input('b'));
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.FormBeatsQueryForTheSameName;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', 'a=form',
    'Content-Type=application/x-www-form-urlencoded', 'a=query');
  try
    CheckEquals('form', Req.Input('a'));
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.InvalidJsonIs400;
var
  Req: TCastaliaRequest;
  Status: Integer;
begin
  Req := TCastaliaRequest.Create('POST', '/x', '{"a":', 'Content-Type=application/json');
  try
    Status := 0;
    try
      Req.Input('a');
    except
      on E: EHttpError do Status := E.Status;
    end;
    CheckEquals(400, Status);
  finally
    Req.Free;
  end;
  { nested values are not flat either }
  Req := TCastaliaRequest.Create('POST', '/x', '{"a":{"b":1}}', 'Content-Type=application/json');
  try
    Status := 0;
    try
      Req.Input('a');
    except
      on E: EHttpError do Status := E.Status;
    end;
    CheckEquals(400, Status);
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.EmptyJsonBodyHasNoFields;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('POST', '/x', '', 'Content-Type=application/json', 'a=q');
  try
    CheckEquals('q', Req.Input('a'));
  finally
    Req.Free;
  end;
end;

procedure TTestRequestInput.WantsHtmlForBrowsers;
  function Wants(const AAccept: string): Boolean;
  var
    Req: TCastaliaRequest;
  begin
    Req := TCastaliaRequest.Create('GET', '/x', '', 'Accept=' + AAccept);
    try
      Result := Req.WantsHtml;
    finally
      Req.Free;
    end;
  end;
begin
  Check(Wants('text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'));
  Check(Wants('text/html'));
  Check(Wants('text/html, application/json'));
end;

procedure TTestRequestInput.DoesNotWantHtmlForApiClients;
  function Wants(const AAccept: string): Boolean;
  var
    Req: TCastaliaRequest;
  begin
    Req := TCastaliaRequest.Create('GET', '/x', '', 'Accept=' + AAccept);
    try
      Result := Req.WantsHtml;
    finally
      Req.Free;
    end;
  end;
begin
  CheckFalse(Wants('*/*'), 'curl');
  CheckFalse(Wants('application/json'));
  CheckFalse(Wants('application/json, text/html'));
  CheckFalse(Wants(''));
end;

{ TTestResponseHelpers }

procedure TTestResponseHelpers.SetUp;
begin
  FRes := TCastaliaResponse.Create;
end;

procedure TTestResponseHelpers.TearDown;
begin
  FRes.Free;
end;

procedure TTestResponseHelpers.HtmlAndTextSetContentTypes;
begin
  FRes.Html(201, '<p>x</p>');
  CheckEquals(201, FRes.Status);
  CheckEquals('text/html; charset=utf-8', FRes.ContentType);
  CheckEquals('<p>x</p>', FRes.Body);
  FRes.Text(200, 'plain');
  CheckEquals('text/plain; charset=utf-8', FRes.ContentType);
  CheckEquals('plain', FRes.Body);
end;

procedure TTestResponseHelpers.DownloadSetsDisposition;
begin
  FRes.Download('C:\data\r.pdf', 'report.pdf', 'application/pdf');
  CheckEquals(200, FRes.Status);
  CheckEquals('application/pdf', FRes.ContentType);
  CheckEquals('C:\data\r.pdf', FRes.FilePath);
  CheckEquals('attachment; filename="report.pdf"; filename*=UTF-8''''report.pdf',
    FRes.Header('Content-Disposition'));
  CheckEquals('nosniff', FRes.Header('X-Content-Type-Options'));
end;

procedure TTestResponseHelpers.DownloadCleansThePath;
begin
  FRes.Download('x', '..\..\dir/we"ird;%name.txt');
  CheckEquals('attachment; filename="weirdname.txt"; filename*=UTF-8''''weirdname.txt',
    FRes.Header('Content-Disposition'));
  FRes.Download('x', '');
  Check(Pos('filename="download"', FRes.Header('Content-Disposition')) > 0);
end;

procedure TTestResponseHelpers.DownloadKeepsUtf8NameInStarForm;
begin
  { "relatorio" with an e-acute, as UTF-8 bytes }
  FRes.Download('x', 'relat' + #$C3#$B3 + 'rio.pdf');
  CheckEquals('attachment; filename="relat_rio.pdf"; filename*=UTF-8''''relat%C3%B3rio.pdf',
    FRes.Header('Content-Disposition'));
end;

procedure TTestResponseHelpers.DownloadDefaultsToOctetStream;
begin
  FRes.Download('x', 'a.bin');
  CheckEquals('application/octet-stream', FRes.ContentType);
end;

procedure TTestResponseHelpers.SetBodyBytesKeepsBinaryIntact;
var
  Data: string;
  I: Integer;
begin
  Data := '';
  for I := 0 to 255 do Data := Data + Chr(I);
  FRes.SetBodyBytes(Data, 'application/octet-stream');
  Check(FRes.BodyBytes = Data);
  CheckEquals('application/octet-stream', FRes.ContentType);
end;

procedure TTestResponseHelpers.SettingBodyDropsBytesAndError;
begin
  FRes.SetBodyBytes('raw');
  FRes.Body := 'text';
  CheckEquals('text', FRes.BodyBytes);
  FRes.Error(404, 'gone');
  FRes.Body := 'replaced';
  CheckEquals('', FRes.ErrorMessage);
end;

procedure TTestResponseHelpers.ErrorRemembersItsMessage;
begin
  FRes.Error(404, 'Route not found');
  CheckEquals('Route not found', FRes.ErrorMessage);
  CheckEquals(404, FRes.Status);
end;

procedure TTestResponseHelpers.LaterResponseForgetsTheError;
begin
  FRes.Error(404, 'x');
  FRes.Json(200, '{}');
  CheckEquals('', FRes.ErrorMessage);
  FRes.Error(404, 'x');
  FRes.NoContent;
  CheckEquals('', FRes.ErrorMessage);
  FRes.Error(404, 'x');
  FRes.Redirect('/y');
  CheckEquals('', FRes.ErrorMessage);
end;

procedure TTestResponseHelpers.TextSettersAcceptTheResponsesOwnFields;
begin
  { passing Res.Body / Res.ErrorMessage back in must not read freed memory }
  FRes.Json(200, '{"a":1}');
  FRes.Body := FRes.Body;
  CheckEquals('{"a":1}', FRes.Body);
  FRes.Json(200, FRes.Body);
  CheckEquals('{"a":1}', FRes.Body);
  FRes.Html(200, FRes.Body);
  CheckEquals('{"a":1}', FRes.Body);
  FRes.Error(404, 'gone');
  FRes.Error(410, FRes.ErrorMessage);
  CheckEquals('gone', FRes.ErrorMessage);
  CheckEquals(410, FRes.Status);
  CheckEquals('{"error":"gone"}', FRes.Body);
end;

procedure TTestResponseHelpers.StatusTexts;
begin
  CheckEquals('Not Found', HttpStatusText(404));
  CheckEquals('Internal Server Error', HttpStatusText(500));
  CheckEquals('Payload Too Large', HttpStatusText(413));
  CheckEquals('Error', HttpStatusText(599));
end;

{ TTestGzip }

procedure TTestGzip.Crc32OfTheCheckString;
begin
  Check(Crc32('123456789') = $CBF43926);
  Check(Crc32('') = 0);
end;

procedure TTestGzip.RoundTripsEmptyData;
begin
  CheckEquals('', TestGunzip(GzipBytes('')));
end;

procedure TTestGzip.RoundTripsText;
const
  S = 'Hello, Castalia. Ol' + #$C3#$A1 + ' mundo!';
begin
  CheckEquals(S, TestGunzip(GzipBytes(S)));
end;

procedure TTestGzip.RoundTripsBinary;
var
  Data: string;
  I: Integer;
begin
  Data := '';
  for I := 0 to 999 do Data := Data + Chr((I * 7 + I div 3) and 255);
  Check(TestGunzip(GzipBytes(Data)) = Data);
end;

procedure TTestGzip.CompressesRepetitiveData;
var
  Data: string;
  Z: TUtf8Bytes;
begin
  Data := '';
  while Length(Data) < 100000 do Data := Data + '{"name":"Ada","email":"ada@example.com"},';
  Z := GzipBytes(Data);
  Check(Length(Z) < Length(Data) div 10, 'repetitive JSON shrinks a lot: ' + IntToStr(Length(Z)));
  Check(TestGunzip(Z) = Data);
end;

procedure TTestGzip.HeaderAndTrailerAreGzip;
var
  Z: TUtf8Bytes;
begin
  Z := GzipBytes('abc');
  Check(Copy(Z, 1, 4) = #$1F#$8B#$08#$00, 'magic, deflate, no flags');
  Check(Byte(Z[Length(Z) - 3]) = 3, 'ISIZE is 3');
  Check(Copy(Z, Length(Z) - 7, 4) = #$C2#$41#$24#$35, 'CRC-32 of abc (35 24 41 C2)');
end;

procedure TTestGzip.AcceptsGzipFollowsTheHeader;
begin
  Check(AcceptsGzip('gzip'));
  Check(AcceptsGzip('gzip, deflate, br'));
  Check(AcceptsGzip('deflate, gzip;q=0.5'));
  Check(AcceptsGzip('GZIP'));
  Check(AcceptsGzip('x-gzip'));
  Check(AcceptsGzip('*'));
  Check(AcceptsGzip('br, *;q=0.1'));
  CheckFalse(AcceptsGzip(''));
  CheckFalse(AcceptsGzip('identity'));
  CheckFalse(AcceptsGzip('br, deflate'));
  CheckFalse(AcceptsGzip('gzip;q=0'));
  CheckFalse(AcceptsGzip('gzip;q=0.0, *'), 'an explicit gzip;q=0 beats *');
  CheckFalse(AcceptsGzip('*;q=0'));
end;

procedure TTestGzip.CompressibleTypes;
begin
  Check(IsCompressibleType('text/html; charset=utf-8'));
  Check(IsCompressibleType('text/css'));
  Check(IsCompressibleType('application/json'));
  Check(IsCompressibleType('Application/JSON; charset=utf-8'));
  Check(IsCompressibleType('application/javascript'));
  Check(IsCompressibleType('image/svg+xml'));
  Check(IsCompressibleType('application/problem+json'));
  Check(IsCompressibleType('application/atom+xml'));
  CheckFalse(IsCompressibleType('image/png'));
  CheckFalse(IsCompressibleType('application/zip'));
  CheckFalse(IsCompressibleType('application/octet-stream'));
  CheckFalse(IsCompressibleType(''));
end;

initialization
  RegisterTest(TTestMultipart.Suite);
  RegisterTest(TTestUploadRequests.Suite);
  RegisterTest(TTestRequestInput.Suite);
  RegisterTest(TTestResponseHelpers.Suite);
  RegisterTest(TTestGzip.Suite);

end.
