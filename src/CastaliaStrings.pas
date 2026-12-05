unit CastaliaStrings;

{$I Castalia.inc}

{ String convention for Castalia (ROADMAP phase 0, item 2).

  TCString is the one string type used across the framework's public API:

    Delphi 7 .. 2007   AnsiString holding UTF-8 bytes (one TCChar = one byte)
    Delphi 2009+       UnicodeString (UTF-16, one TCChar = one code unit)

  Wire/storage format is always UTF-8. Convert at the edges only (Indy, DB,
  files, templates) with CStrToUtf8 / Utf8ToCStr. Code that must see bytes
  (hashing, HTTP bodies, signing) takes the AnsiString result of CStrToUtf8.
  Code that inspects characters must not assume Length(S) = byte count.

  On D7 both converters are no-ops, so the D7 build pays nothing for them. }

interface

uses
  SysUtils;

type
{$IFDEF CASTALIA_MODERN}
  TCString = UnicodeString;
  TCChar   = WideChar;
{$ELSE}
  TCString = AnsiString;   { UTF-8 bytes }
  TCChar   = AnsiChar;
{$ENDIF}

  { Raw UTF-8 bytes, regardless of compiler. }
  TUtf8Bytes = AnsiString;

// TCString -> UTF-8 bytes (for sockets, files, hashing).
function CStrToUtf8(const S: TCString): TUtf8Bytes;

// UTF-8 bytes -> TCString.
function Utf8ToCStr(const B: TUtf8Bytes): TCString;

// System-codepage AnsiString (legacy components, DB drivers) -> TCString.
function AnsiToCStr(const S: AnsiString): TCString;

// TCString -> System-codepage AnsiString (lossy for unmappable characters).
function CStrToAnsi(const S: TCString): AnsiString;

// TCString -> the string the Windows file APIs expect (FileExists, TFileStream...).
// D7: the ANSI code page (TCString is UTF-8 there). Modern: unchanged.
function CStrToFileName(const S: TCString): string;

// The reverse: a file name from the OS -> TCString.
function FileNameToCStr(const S: string): TCString;

// Percent-encodes S as a URL component: every UTF-8 byte except the unreserved
// characters A-Z a-z 0-9 - . _ ~ becomes %XX (uppercase hex). Spaces become %20.
function UrlEncode(const S: TCString): TCString;

// Reverses UrlEncode: %XX becomes that byte, the bytes are read as UTF-8. Lenient:
// a '%' not followed by two hex digits stays as it is, and '+' is NOT turned into a
// space (that is a form-encoding rule, not a URL-component one).
function UrlDecode(const S: TCString): TCString;

// Text for an "array of const" element (strings, integers, Int64, Boolean, chars).
// Returns False for types that have no sensible text (objects, floats, ...).
// String elements are taken to be TCStrings.
function VarRecToCStr(const V: TVarRec; out AText: TCString): Boolean;

implementation

function CStrToUtf8(const S: TCString): TUtf8Bytes;
begin
{$IFDEF CASTALIA_MODERN}
  Result := UTF8Encode(S);
{$ELSE}
  Result := S;
{$ENDIF}
end;

function Utf8ToCStr(const B: TUtf8Bytes): TCString;
begin
{$IFDEF CASTALIA_MODERN}
  Result := UTF8ToString(B);
{$ELSE}
  Result := B;
{$ENDIF}
end;

function AnsiToCStr(const S: AnsiString): TCString;
begin
{$IFDEF CASTALIA_MODERN}
  Result := UnicodeString(S);
{$ELSE}
  Result := UTF8Encode(WideString(S));
{$ENDIF}
end;

function UrlEncode(const S: TCString): TCString;
var
  Bytes: TUtf8Bytes;
  I: Integer;
  B: Byte;
begin
  Bytes := CStrToUtf8(S);
  Result := '';
  for I := 1 to Length(Bytes) do
  begin
    B := Byte(Bytes[I]);
    if (B in [Ord('A')..Ord('Z'), Ord('a')..Ord('z'), Ord('0')..Ord('9')]) or
       (B in [Ord('-'), Ord('.'), Ord('_'), Ord('~')]) then
      Result := Result + Char(B)
    else
      Result := Result + '%' + IntToHex(B, 2);
  end;
end;

function HexDigitValue(C: Char): Integer;
begin
  case C of
    '0'..'9': Result := Ord(C) - Ord('0');
    'a'..'f': Result := Ord(C) - Ord('a') + 10;
    'A'..'F': Result := Ord(C) - Ord('A') + 10;
  else
    Result := -1;
  end;
end;

function UrlDecode(const S: TCString): TCString;
var
  Bytes, Decoded: TUtf8Bytes;
  I, Hi, Lo: Integer;
begin
  Bytes := CStrToUtf8(S);
  Decoded := '';
  I := 1;
  while I <= Length(Bytes) do
  begin
    if (Bytes[I] = '%') and (I + 2 <= Length(Bytes)) then
    begin
      Hi := HexDigitValue(Char(Bytes[I + 1]));
      Lo := HexDigitValue(Char(Bytes[I + 2]));
      if (Hi >= 0) and (Lo >= 0) then
      begin
        Decoded := Decoded + AnsiChar(Chr(Hi * 16 + Lo));
        Inc(I, 3);
        Continue;
      end;
    end;
    Decoded := Decoded + AnsiChar(Bytes[I]);
    Inc(I);
  end;
  Result := Utf8ToCStr(Decoded);
end;

function VarRecToCStr(const V: TVarRec; out AText: TCString): Boolean;
begin
  Result := True;
  case V.VType of
    vtInteger:    AText := IntToStr(V.VInteger);
    vtInt64:      AText := IntToStr(V.VInt64^);
    vtBoolean:    if V.VBoolean then AText := 'true' else AText := 'false';
    vtChar:       AText := Char(V.VChar);
    vtString:     AText := V.VString^;
    vtAnsiString: AText := AnsiString(V.VAnsiString);
    vtPChar:      AText := V.VPChar;
{$IFDEF CASTALIA_MODERN}
    vtUnicodeString: AText := UnicodeString(V.VUnicodeString);
{$ENDIF}
    vtWideString: AText := Utf8ToCStr(UTF8Encode(WideString(V.VWideString)));
  else
    Result := False;
  end;
end;

function CStrToFileName(const S: TCString): string;
begin
{$IFDEF CASTALIA_MODERN}
  Result := S;
{$ELSE}
  Result := CStrToAnsi(S);
{$ENDIF}
end;

function FileNameToCStr(const S: string): TCString;
begin
{$IFDEF CASTALIA_MODERN}
  Result := S;
{$ELSE}
  Result := AnsiToCStr(S);
{$ENDIF}
end;

function CStrToAnsi(const S: TCString): AnsiString;
begin
{$IFDEF CASTALIA_MODERN}
  Result := AnsiString(S);
{$ELSE}
  Result := AnsiString(UTF8Decode(S));
{$ENDIF}
end;

end.
