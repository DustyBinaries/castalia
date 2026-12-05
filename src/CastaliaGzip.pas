unit CastaliaGzip;

{$I Castalia.inc}

{ gzip (RFC 1952) for response bodies, on top of the zlib that ships with Delphi.

  Delphi's TCompressionStream writes the zlib format (2-byte header, deflate data,
  Adler-32); gzip wraps the same deflate data in a 10-byte header and a CRC-32 +
  length trailer, so GzipBytes swaps the wrapper. Pure RTL, no Indy. }

interface

uses
  SysUtils, CastaliaStrings;

type
  EGzipError = class(Exception);

{ CRC-32 (the gzip/zip polynomial). }
function Crc32(const AData: TUtf8Bytes): Cardinal;

{ The gzip file format of AData. }
function GzipBytes(const AData: TUtf8Bytes): TUtf8Bytes;

{ True when an Accept-Encoding header value allows gzip ("gzip", "x-gzip", or "*"
  without a gzip;q=0 of its own). q=0 means "not acceptable". }
function AcceptsGzip(const AAcceptEncoding: TCString): Boolean;

{ True for content types worth compressing: text/*, JSON, JavaScript, XML and SVG.
  Images, archives and fonts are already compressed (or gain too little). AContentType
  may carry parameters ("text/html; charset=utf-8"). }
function IsCompressibleType(const AContentType: TCString): Boolean;

implementation

uses
  Classes, ZLib;

var
  CrcTable: array[0..255] of Cardinal;

procedure BuildCrcTable;
var
  I, J: Integer;
  C: Cardinal;
begin
  for I := 0 to 255 do
  begin
    C := Cardinal(I);
    for J := 1 to 8 do
      if (C and 1) <> 0 then
        C := (C shr 1) xor $EDB88320
      else
        C := C shr 1;
    CrcTable[I] := C;
  end;
end;

function Crc32(const AData: TUtf8Bytes): Cardinal;
var
  I: Integer;
begin
  Result := $FFFFFFFF;
  for I := 1 to Length(AData) do
    Result := CrcTable[(Result xor Byte(AData[I])) and $FF] xor (Result shr 8);
  Result := Result xor $FFFFFFFF;
end;

function LE32(V: Cardinal): AnsiString;
begin
  SetLength(Result, 4);
  Result[1] := AnsiChar(V and $FF);
  Result[2] := AnsiChar((V shr 8) and $FF);
  Result[3] := AnsiChar((V shr 16) and $FF);
  Result[4] := AnsiChar((V shr 24) and $FF);
end;

function GzipBytes(const AData: TUtf8Bytes): TUtf8Bytes;
var
  Mem: TMemoryStream;
  Z: TCompressionStream;
  Raw: AnsiString;
begin
  Mem := TMemoryStream.Create;
  try
    Z := TCompressionStream.Create(clDefault, Mem);
    try
      if Length(AData) > 0 then
        Z.WriteBuffer(AData[1], Length(AData));
    finally
      Z.Free;                      { finishes the deflate stream }
    end;
    SetLength(Raw, Mem.Size);
    if Mem.Size > 0 then
    begin
      Mem.Position := 0;
      Mem.ReadBuffer(Raw[1], Mem.Size);
    end;
  finally
    Mem.Free;
  end;
  if Length(Raw) < 6 then
    raise EGzipError.Create('zlib produced no data');
  { drop the 2-byte zlib header and the 4-byte Adler-32 }
  Result := #$1F#$8B#$08#$00#$00#$00#$00#$00#$00#$FF +
    Copy(Raw, 3, Length(Raw) - 6) + LE32(Crc32(AData)) + LE32(Cardinal(Length(AData)));
end;

function AcceptsGzip(const AAcceptEncoding: TCString): Boolean;
var
  I, Start, P: Integer;
  Item, Coding, Params: TCString;
  Q: Double;
  GzipSeen, StarOk: Boolean;

  function QOf(const AParams: TCString): Double;
  var
    K: Integer;
    T: TCString;
  begin
    Result := 1;
    K := Pos('q=', LowerCase(AParams));
    if K = 0 then Exit;
    T := Trim(Copy(AParams, K + 2, MaxInt));
    K := Pos(';', T);
    if K > 0 then T := Copy(T, 1, K - 1);
    { "0", "0.0", "0.000" are zero; any other digit makes it positive }
    if T = '' then Exit;
    Result := 0;
    for K := 1 to Length(T) do
      if not (T[K] in ['0', '.']) then
      begin
        Result := 1;
        Break;
      end;
  end;

begin
  Result := False;
  GzipSeen := False;
  StarOk := False;
  Start := 1;
  for I := 1 to Length(AAcceptEncoding) + 1 do
    if (I > Length(AAcceptEncoding)) or (AAcceptEncoding[I] = ',') then
    begin
      Item := Trim(Copy(AAcceptEncoding, Start, I - Start));
      Start := I + 1;
      if Item = '' then Continue;
      P := Pos(';', Item);
      if P > 0 then
      begin
        Coding := Trim(Copy(Item, 1, P - 1));
        Params := Copy(Item, P + 1, MaxInt);
      end
      else
      begin
        Coding := Item;
        Params := '';
      end;
      Coding := LowerCase(Coding);
      Q := QOf(Params);
      if (Coding = 'gzip') or (Coding = 'x-gzip') then
      begin
        GzipSeen := True;
        Result := Q > 0;
      end
      else if Coding = '*' then
        StarOk := Q > 0;
    end;
  if not GzipSeen then
    Result := StarOk;
end;

function IsCompressibleType(const AContentType: TCString): Boolean;
var
  T: TCString;
  P: Integer;
begin
  T := LowerCase(Trim(AContentType));
  P := Pos(';', T);
  if P > 0 then T := Trim(Copy(T, 1, P - 1));
  Result := (Copy(T, 1, 5) = 'text/') or
    (T = 'application/json') or (T = 'application/javascript') or
    (T = 'application/xml') or (T = 'application/xhtml+xml') or
    (T = 'image/svg+xml') or
    ((Length(T) > 5) and (Copy(T, Length(T) - 4, 5) = '+json')) or
    ((Length(T) > 4) and (Copy(T, Length(T) - 3, 4) = '+xml'));
end;

initialization
  BuildCrcTable;

end.
