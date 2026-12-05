unit CastaliaMultipart;

{$I Castalia.inc}

{ multipart/form-data bodies (HTML forms with file inputs, RFC 7578).

  ParseMultipart works on the raw bytes of the body, so binary uploads are not
  altered: the body is never decoded as text. Everything is held in memory (as it
  already is when Indy reads the request), so the size of an upload is limited by
  TCastaliaApp.MaxBodyBytes, not by this unit. Pure RTL, no Indy. }

interface

uses
  Classes, SysUtils, Contnrs, CastaliaStrings;

const
  { Parts (fields and files) accepted in one body. }
  MultipartMaxParts = 200;
  { Header bytes accepted in one part. }
  MultipartMaxHeaderBytes = 8192;

type
  { The body is not valid multipart/form-data. }
  EMultipartError = class(Exception);
  { It has more parts than allowed. }
  EMultipartTooMany = class(EMultipartError);

  { One part of the body: a text field, or an uploaded file when IsFile. }
  TMultipartPart = class
  private
    FFieldName: TCString;
    FFileName: TCString;
    FContentType: TCString;
    FIsFile: Boolean;
    FData: TUtf8Bytes;
    function GetSize: Integer;
  public
    constructor Create(const AFieldName, AFileName, AContentType: TCString;
      AIsFile: Boolean; const AData: TUtf8Bytes);
    { The form field's name (the "name" of the input). }
    property FieldName: TCString read FFieldName;
    { The file name the CLIENT sent. Untrusted: it may hold a path ('..\..\x'), control
      characters or anything else. Never build a path from it; use SafeFileName for
      display and your own generated name on disk. }
    property FileName: TCString read FFileName;
    { Content type the client claimed (text/plain if it sent none). Untrusted, like
      the contents. }
    property ContentType: TCString read FContentType;
    { True for a file input (the part had a filename, even an empty one). }
    property IsFile: Boolean read FIsFile;
    { The raw bytes. }
    property Data: TUtf8Bytes read FData;
    property Size: Integer read GetSize;
    { A field's value as text (the bytes read as UTF-8). }
    function Text: TCString;
    { FileName reduced to a harmless last path component: no directories, control
      characters or characters Windows forbids, no trailing dots or spaces, at most
      100 characters. '' if nothing is left. Still untrusted text: do not use it as
      the name on disk without checking it against your own rules. }
    function SafeFileName: TCString;
    { Lower-case extension of SafeFileName with its dot ('.png'), '' if it has none
      or it is not 1 to 10 letters/digits. }
    function Extension: TCString;
    { Writes the bytes to AFileName (an OS file name, see CStrToFileName), replacing
      it if it exists. Raises EFCreateError when it cannot be written. }
    procedure SaveTo(const AFileName: string);
  end;

  TUploadedFile = TMultipartPart;

{ The boundary of a "multipart/form-data; boundary=..." Content-Type value; '' when
  it is another type or has no boundary. }
function MultipartBoundary(const AContentType: TCString): TCString;

{ Splits ABody into AParts (a TObjectList that owns its items; it is cleared first).
  Anything before the first and after the last boundary is ignored. Raises
  EMultipartError for a bad boundary or a body that is not well formed or is cut
  short, EMultipartTooMany above AMaxParts parts. On an error AParts is left empty. }
procedure ParseMultipart(const ABody: TUtf8Bytes; const ABoundary: TCString;
  AParts: TObjectList; AMaxParts: Integer = MultipartMaxParts);

implementation

uses
  StrUtils;

const
  CRLF = #13#10;

{ TMultipartPart }

constructor TMultipartPart.Create(const AFieldName, AFileName, AContentType: TCString;
  AIsFile: Boolean; const AData: TUtf8Bytes);
begin
  inherited Create;
  FFieldName := AFieldName;
  FFileName := AFileName;
  FContentType := AContentType;
  FIsFile := AIsFile;
  FData := AData;
end;

function TMultipartPart.GetSize: Integer;
begin
  Result := Length(FData);
end;

function TMultipartPart.Text: TCString;
begin
  Result := Utf8ToCStr(FData);
end;

function TMultipartPart.SafeFileName: TCString;
var
  I: Integer;
  S: TCString;
  C: Char;
begin
  S := FFileName;
  for I := Length(S) downto 1 do
    if S[I] in ['/', '\'] then
    begin
      S := Copy(S, I + 1, MaxInt);
      Break;
    end;
  Result := '';
  for I := 1 to Length(S) do
  begin
    C := Char(S[I]);
    if (Ord(C) < 32) or (Ord(C) = 127) or (C in ['<', '>', ':', '"', '|', '?', '*']) then
      Continue;
    Result := Result + S[I];
  end;
  { Windows drops trailing dots and spaces: "a.php. " would become "a.php" }
  while (Result <> '') and (Result[Length(Result)] in ['.', ' ']) do
    Delete(Result, Length(Result), 1);
  Result := Trim(Result);
  if Length(Result) > 100 then
    Result := Copy(Result, 1, 100);
end;

function TMultipartPart.Extension: TCString;
var
  S: TCString;
  I, Dot: Integer;
begin
  Result := '';
  S := SafeFileName;
  Dot := 0;
  for I := Length(S) downto 1 do
    if S[I] = '.' then
    begin
      Dot := I;
      Break;
    end;
  if Dot = 0 then Exit;
  S := LowerCase(Copy(S, Dot + 1, MaxInt));
  if (Length(S) < 1) or (Length(S) > 10) then Exit;
  for I := 1 to Length(S) do
    if not (S[I] in ['a'..'z', '0'..'9']) then Exit;
  Result := '.' + S;
end;

procedure TMultipartPart.SaveTo(const AFileName: string);
var
  F: TFileStream;
begin
  F := TFileStream.Create(AFileName, fmCreate);
  try
    if Length(FData) > 0 then
      F.WriteBuffer(FData[1], Length(FData));
  finally
    F.Free;
  end;
end;

{ Header parameters }

{ Splits 'form-data; name="a"; filename="b;c.txt"' into AMain ('form-data') and
  lower-cased-name=value lines in AParams (quotes removed, \x unescaped inside them). }
procedure SplitHeaderValue(const AValue: TCString; out AMain: TCString;
  AParams: TStrings);
var
  Items: TStringList;
  I, Start, P: Integer;
  InQuote: Boolean;
  Item, PName, PVal: TCString;

  procedure Unquote;
  var
    J: Integer;
    R: TCString;
  begin
    PVal := Trim(PVal);
    if (Length(PVal) >= 2) and (PVal[1] = '"') and (PVal[Length(PVal)] = '"') then
    begin
      PVal := Copy(PVal, 2, Length(PVal) - 2);
      R := '';
      J := 1;
      while J <= Length(PVal) do
      begin
        if (PVal[J] = '\') and (J < Length(PVal)) then Inc(J);
        R := R + PVal[J];
        Inc(J);
      end;
      PVal := R;
    end;
  end;

begin
  AParams.Clear;
  Items := TStringList.Create;
  try
    InQuote := False;
    Start := 1;
    I := 1;
    while I <= Length(AValue) + 1 do
    begin
      if I > Length(AValue) then
        Items.Add(Copy(AValue, Start, I - Start))
      else if AValue[I] = '"' then
        InQuote := not InQuote
      else if (AValue[I] = '\') and InQuote then
        Inc(I)
      else if (AValue[I] = ';') and not InQuote then
      begin
        Items.Add(Copy(AValue, Start, I - Start));
        Start := I + 1;
      end;
      Inc(I);
    end;
    if Items.Count > 0 then
      AMain := Trim(Items[0])
    else
      AMain := '';
    for I := 1 to Items.Count - 1 do
    begin
      Item := Items[I];
      P := Pos('=', Item);
      if P = 0 then Continue;
      PName := LowerCase(Trim(Copy(Item, 1, P - 1)));
      PVal := Copy(Item, P + 1, MaxInt);
      Unquote;
      if (PName <> '') and (AParams.IndexOfName(PName) < 0) then
        AParams.Add(PName + '=' + PVal);
    end;
  finally
    Items.Free;
  end;
end;

function MultipartBoundary(const AContentType: TCString): TCString;
var
  Main: TCString;
  Params: TStringList;
begin
  Result := '';
  Params := TStringList.Create;
  try
    SplitHeaderValue(AContentType, Main, Params);
    if SameText(Main, 'multipart/form-data') then
      Result := Params.Values['boundary'];
  finally
    Params.Free;
  end;
end;

{ Parsing }

procedure CheckBoundary(const B: TCString);
var
  I: Integer;
begin
  if (Length(B) < 1) or (Length(B) > 70) then
    raise EMultipartError.Create('multipart boundary must be 1 to 70 characters');
  for I := 1 to Length(B) do
    if not (B[I] in ['0'..'9', 'A'..'Z', 'a'..'z', '''', '(', ')', '+', '_', ',', '-',
        '.', '/', ':', '=', '?', ' ']) then
      raise EMultipartError.Create('multipart boundary has an invalid character');
  if B[Length(B)] = ' ' then
    raise EMultipartError.Create('multipart boundary must not end with a space');
end;

{ Finds ADelim preceded by CRLF at or after AFrom; returns the position of the CRLF
  (0 if none). A delimiter only counts when followed by "--", whitespace or CRLF, so
  a longer string that merely starts like the boundary is data. }
function FindDelimiter(const ABody: TUtf8Bytes; const ADelim: AnsiString;
  AFrom: Integer): Integer;
var
  Q, After: Integer;
  Next: AnsiString;
begin
  Result := 0;
  Q := AFrom;
  while True do
  begin
    Q := PosEx(CRLF + ADelim, ABody, Q);
    if Q = 0 then Exit;
    After := Q + 2 + Length(ADelim);
    Next := Copy(ABody, After, 2);
    if (Next = '--') or (Next = CRLF) or ((Length(Next) > 0) and (Next[1] in [' ', #9])) then
    begin
      Result := Q;
      Exit;
    end;
    Inc(Q);
  end;
end;

procedure ParseMultipart(const ABody: TUtf8Bytes; const ABoundary: TCString;
  AParts: TObjectList; AMaxParts: Integer);
var
  Delim: AnsiString;
  P, HdrEnd, DataStart, Q: Integer;
  Lines: TStringList;
  Param: TStringList;
  HeaderText: TCString;
  Disp, Main, PartType, FieldName, FileName: TCString;
  I, Colon: Integer;
  HasDisp, IsFile: Boolean;
  Name, Value: TCString;
begin
  AParts.Clear;
  CheckBoundary(ABoundary);
  Delim := '--' + ABoundary;
  try
    if Copy(ABody, 1, Length(Delim)) = Delim then
      P := 1
    else
    begin
      Q := FindDelimiter(ABody, Delim, 1);
      if Q = 0 then
        raise EMultipartError.Create('multipart body has no boundary');
      P := Q + 2;
    end;
    P := P + Length(Delim);          { just after the delimiter }
    Lines := TStringList.Create;
    Param := TStringList.Create;
    try
      while True do
      begin
        if Copy(ABody, P, 2) = '--' then Exit;        { closing delimiter }
        while (P <= Length(ABody)) and (ABody[P] in [' ', #9]) do
          Inc(P);
        if Copy(ABody, P, 2) <> CRLF then
          raise EMultipartError.Create('malformed multipart boundary line');
        Inc(P, 2);
        if AParts.Count >= AMaxParts then
          raise EMultipartTooMany.Create('too many multipart parts');

        if Copy(ABody, P, 2) = CRLF then
        begin
          HeaderText := '';
          DataStart := P + 2;
        end
        else
        begin
          HdrEnd := PosEx(CRLF + CRLF, ABody, P);
          if HdrEnd = 0 then
            raise EMultipartError.Create('multipart part headers are not terminated');
          if HdrEnd - P > MultipartMaxHeaderBytes then
            raise EMultipartError.Create('multipart part headers are too large');
          HeaderText := Utf8ToCStr(Copy(ABody, P, HdrEnd - P));
          DataStart := HdrEnd + 4;
        end;

        Q := FindDelimiter(ABody, Delim, DataStart);   { the data may be empty }
        if Q = 0 then
          raise EMultipartError.Create('multipart part is not terminated');

        { headers }
        Lines.Text := StringReplace(HeaderText, CRLF, #10, [rfReplaceAll]);
        HasDisp := False;
        Disp := '';
        PartType := 'text/plain';
        for I := 0 to Lines.Count - 1 do
        begin
          Colon := Pos(':', Lines[I]);
          if Colon = 0 then Continue;
          Name := LowerCase(Trim(Copy(Lines[I], 1, Colon - 1)));
          Value := Trim(Copy(Lines[I], Colon + 1, MaxInt));
          if (Name = 'content-disposition') and not HasDisp then
          begin
            HasDisp := True;
            Disp := Value;
          end
          else if Name = 'content-type' then
            PartType := Value;
        end;
        if not HasDisp then
          raise EMultipartError.Create('multipart part has no Content-Disposition');
        SplitHeaderValue(Disp, Main, Param);
        if not SameText(Main, 'form-data') then
          raise EMultipartError.Create('multipart part is not form-data');
        if Param.IndexOfName('name') < 0 then
          raise EMultipartError.Create('multipart part has no name');
        FieldName := Param.Values['name'];
        IsFile := Param.IndexOfName('filename') >= 0;
        FileName := Param.Values['filename'];

        AParts.Add(TMultipartPart.Create(FieldName, FileName, PartType,
          IsFile, Copy(ABody, DataStart, Q - DataStart)));

        P := Q + 2 + Length(Delim);
      end;
    finally
      Param.Free;
      Lines.Free;
    end;
  except
    AParts.Clear;
    raise;
  end;
end;

end.
