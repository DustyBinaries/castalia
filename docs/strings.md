# Strings (`CastaliaStrings`)

## The convention

`TCString` is the single string type for Castalia's public API: an `AnsiString`
(`TCChar` is `AnsiChar`) that holds **UTF-8 bytes**.

The wire and storage format is always UTF-8. Convert at the edges only: Indy,
database drivers, files, templates.

`Length(S)` is a byte count, not a character count. Code that inspects
characters must not assume otherwise.

## Converters

```pascal
uses CastaliaStrings;

function CStrToUtf8(const S: TCString): TUtf8Bytes;   // for sockets, files, hashing
function Utf8ToCStr(const B: TUtf8Bytes): TCString;   // for bytes read from outside
function AnsiToCStr(const S: AnsiString): TCString;   // system-codepage input
function CStrToAnsi(const S: TCString): AnsiString;   // lossy for unmappable chars
```

```pascal
function CStrToFileName(const S: TCString): string;   // for FileExists, TFileStream, ...
function FileNameToCStr(const S: string): TCString;   // a name coming from the OS
```

Use these for **file names**. On D7 the Windows file APIs expect the ANSI code page,
not UTF-8, so a `TCString` file name must be converted first.

`TUtf8Bytes` is an `AnsiString` carrying raw UTF-8, the same type as `TCString`. The
UTF-8 converters are no-ops, so they cost nothing.

## Where Castalia already converts

- `TCastaliaRequest.Body`: reads raw bytes from the Indy post stream, then
  `Utf8ToCStr`.
- `TCastaliaResponse.WriteTo`: `CStrToUtf8`, then raw bytes to the content
  stream, so Indy never re-encodes.
- `JsonStr`: converts to UTF-8 bytes first, then emits `\uXXXX` escapes.
- `JsonParseFlat`: `\uXXXX` escapes are rewritten to raw UTF-8 before
  json4delphi parses (its decoder is lossy above `$FF`).

## Caveats

- Request headers, query values and the path come from Indy as it provides them.
  They are not re-decoded by Castalia.
