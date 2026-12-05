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
