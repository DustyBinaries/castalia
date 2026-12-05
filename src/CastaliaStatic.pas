unit CastaliaStatic;

{$I Castalia.inc}
{$WARN SYMBOL_PLATFORM OFF}   { TSearchRec.FindData: this unit is Windows-only for now }

{ Static file serving (ROADMAP phase 2).

  Usage:
      Static := TCastaliaStaticFiles.Create('public');
      Static.MaxAge := 3600;
      Static.Mount(App.Router, '/assets');   // GET /assets/css/app.css -> public\css\app.css
      Static.Mount(App.Router, '');          // site root; register AFTER your API routes
                                             // (first matching route wins)

  What it does: serves GET and HEAD (HEAD is answered by the GET route), picks the
  Content-Type from the extension, and sets Last-Modified, ETag and Cache-Control.
  It answers If-None-Match / If-Modified-Since with 304. A directory serves its
  IndexFile (default index.html).

  Security: only files inside the root are ever served. Any request that does not
  resolve to one answers a plain 404 (so probing reveals nothing). A request is
  refused if any path segment
    - is "." or "..", or starts with "." (hidden files such as .env, .git)
    - contains \ : * ? " < > | or a control character (drive letters, NTFS
      alternate streams like file.txt::$DATA, Windows path tricks)
    - ends with "." or a space (Windows ignores them, so "a.txt." would alias "a.txt")
    - is a DOS device name (CON, NUL, AUX, PRN, COM1-9, LPT1-9, with any extension)
  and the final canonical path is checked to still lie under the root.
  Symbolic links and junctions inside the root are followed: do not put links to
  sensitive places in a served directory.

  Not built yet: Range requests, gzip, directory listings, redirect of
  "/dir" to "/dir/" (so use root-relative URLs in pages).

  Thread safety: configure before the server starts; Serve only reads. }

interface

uses
  Classes, SysUtils, Windows, CastaliaStrings, CastaliaHttp, CastaliaRouter;

type
  EStaticError = class(Exception);

  TCastaliaStaticFiles = class
  private
    FRoot: string;             { expanded, ends with a path delimiter }
    FIndexFile: TCString;
    FMaxAge: Integer;
    function Resolve(const ARelPath: TCString; out AFileName: string): Boolean;
  public
    { Raises EStaticError if ARootDir does not exist. Relative paths are
      resolved against the current directory once, here. }
    constructor Create(const ARootDir: string);
    { Route handler for a route whose last segment is "*path". }
    procedure Serve(Req: TCastaliaRequest; Res: TCastaliaResponse);
    { Registers Serve as GET APrefix + '/*path'. APrefix '' serves from the root. }
    procedure Mount(ARouter: TCastaliaRouter; const APrefix: TCString);
    property IndexFile: TCString read FIndexFile write FIndexFile;
    { Seconds clients may cache a file without asking again. 0 (default) means
      "no-cache": clients revalidate with If-None-Match, which is cheap (304). }
    property MaxAge: Integer read FMaxAge write FMaxAge;
  end;

{ Content-Type for a file name by its extension ('application/octet-stream'
  when unknown). Text-like types carry charset=utf-8. }
function MimeTypeFor(const AFileName: TCString): TCString;

{ RFC 7231 date, e.g. 'Thu, 03 Dec 2026 14:18:18 GMT'. ADateTimeUtc is UTC. }
function HttpDate(ADateTimeUtc: TDateTime): TCString;

implementation

const
  ParamName = 'path';

  DayNames: array[1..7] of string =
    ('Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat');
  MonthNames: array[1..12] of string =
    ('Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec');

function HttpDate(ADateTimeUtc: TDateTime): TCString;
var
  Y, M, D, H, N, S, MS: Word;
begin
  DecodeDate(ADateTimeUtc, Y, M, D);
  DecodeTime(ADateTimeUtc, H, N, S, MS);
  Result := Format('%s, %.2d %s %.4d %.2d:%.2d:%.2d GMT',
    [DayNames[DayOfWeek(ADateTimeUtc)], D, MonthNames[M], Y, H, N, S]);
end;

function MimeTypeFor(const AFileName: TCString): TCString;
var
  Ext: string;
begin
  Ext := LowerCase(ExtractFileExt(AFileName));
  if (Ext = '.html') or (Ext = '.htm') then Result := 'text/html; charset=utf-8'
  else if Ext = '.css' then Result := 'text/css; charset=utf-8'
  else if (Ext = '.js') or (Ext = '.mjs') then Result := 'application/javascript; charset=utf-8'
  else if (Ext = '.json') or (Ext = '.map') then Result := 'application/json; charset=utf-8'
  else if Ext = '.txt' then Result := 'text/plain; charset=utf-8'
  else if Ext = '.md' then Result := 'text/markdown; charset=utf-8'
  else if Ext = '.csv' then Result := 'text/csv; charset=utf-8'
  else if Ext = '.xml' then Result := 'application/xml; charset=utf-8'
  else if Ext = '.svg' then Result := 'image/svg+xml; charset=utf-8'
  else if Ext = '.png' then Result := 'image/png'
  else if (Ext = '.jpg') or (Ext = '.jpeg') then Result := 'image/jpeg'
  else if Ext = '.gif' then Result := 'image/gif'
  else if Ext = '.webp' then Result := 'image/webp'
  else if Ext = '.ico' then Result := 'image/x-icon'
  else if Ext = '.woff' then Result := 'font/woff'
  else if Ext = '.woff2' then Result := 'font/woff2'
  else if Ext = '.ttf' then Result := 'font/ttf'
  else if Ext = '.pdf' then Result := 'application/pdf'
  else if Ext = '.wasm' then Result := 'application/wasm'
  else if Ext = '.zip' then Result := 'application/zip'
  else Result := 'application/octet-stream';
end;

{ A Windows reserved device name, with or without an extension. }
function IsDeviceName(const ASegment: string): Boolean;
var
  Base: string;
  P: Integer;
begin
  Base := UpperCase(ASegment);
  P := Pos('.', Base);
  if P > 0 then Base := Copy(Base, 1, P - 1);
  Result := (Base = 'CON') or (Base = 'PRN') or (Base = 'AUX') or (Base = 'NUL') or
    (Base = 'CLOCK$');
  if (not Result) and (Length(Base) = 4) and (Base[4] in ['1'..'9']) then
    Result := (Copy(Base, 1, 3) = 'COM') or (Copy(Base, 1, 3) = 'LPT');
end;

function SafeSegment(const ASegment: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (ASegment = '') or (ASegment[1] = '.') then Exit;          { ., .., hidden }
  if ASegment[Length(ASegment)] in ['.', ' '] then Exit;
  for I := 1 to Length(ASegment) do
    if (ASegment[I] < ' ') or (ASegment[I] = #127) or
       (ASegment[I] in ['\', ':', '*', '?', '"', '<', '>', '|']) then
      Exit;
  if IsDeviceName(ASegment) then Exit;
  Result := True;
end;

{ TCastaliaStaticFiles }

constructor TCastaliaStaticFiles.Create(const ARootDir: string);
begin
  inherited Create;
  if not DirectoryExists(ARootDir) then
    raise EStaticError.Create('Static root not found: ' + ARootDir);
  FRoot := IncludeTrailingPathDelimiter(ExpandFileName(ARootDir));
  FIndexFile := 'index.html';
end;

function TCastaliaStaticFiles.Resolve(const ARelPath: TCString;
  out AFileName: string): Boolean;
var
  Parts: TStringList;
  I, Start: Integer;
  Path, Full: string;
begin
  Result := False;
  AFileName := '';
  Parts := TStringList.Create;
  try
    Start := 1;
    for I := 1 to Length(ARelPath) + 1 do
      if (I > Length(ARelPath)) or (ARelPath[I] = '/') then
      begin
        if I > Start then Parts.Add(CStrToFileName(Copy(ARelPath, Start, I - Start)));
        Start := I + 1;
      end;
    Path := FRoot;
    for I := 0 to Parts.Count - 1 do
    begin
      if not SafeSegment(Parts[I]) then Exit;
      if I > 0 then Path := Path + '\';
      Path := Path + Parts[I];
    end;
    if DirectoryExists(Path) then
      Path := IncludeTrailingPathDelimiter(Path) + CStrToFileName(FIndexFile);
    if not FileExists(Path) then Exit;
    { defence in depth: whatever the segments were, the canonical path must
      still be under the root }
    Full := ExpandFileName(Path);
    if CompareText(Copy(Full, 1, Length(FRoot)), FRoot) <> 0 then Exit;
    AFileName := Full;
    Result := True;
  finally
    Parts.Free;
  end;
end;

procedure TCastaliaStaticFiles.Serve(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  FileName, ETag, Modified, IfNoneMatch, IfModifiedSince: string;
  SR: TSearchRec;
  SysTime: TSystemTime;
  FileSize: Int64;
  Found, NotModified: Boolean;
begin
  if not Resolve(Req.Route(ParamName), FileName) then
  begin
    Res.Error(404, 'Not found');
    Exit;
  end;

  Found := FindFirst(FileName, faAnyFile, SR) = 0;
  if not Found then
  begin
    Res.Error(404, 'Not found');
    Exit;
  end;
  try
    FileSize := (Int64(SR.FindData.nFileSizeHigh) shl 32) or SR.FindData.nFileSizeLow;
    FileTimeToSystemTime(SR.FindData.ftLastWriteTime, SysTime);
    ETag := '"' + IntToHex(FileSize, 1) + '-' +
      IntToHex(SR.FindData.ftLastWriteTime.dwHighDateTime, 1) +
      IntToHex(SR.FindData.ftLastWriteTime.dwLowDateTime, 8) + '"';
    Modified := HttpDate(SystemTimeToDateTime(SysTime));
  finally
    SysUtils.FindClose(SR);
  end;

  Res.SetHeader('ETag', ETag);
  Res.SetHeader('Last-Modified', Modified);
  Res.SetHeader('X-Content-Type-Options', 'nosniff');
  if FMaxAge > 0 then
    Res.SetHeader('Cache-Control', 'public, max-age=' + IntToStr(FMaxAge))
  else
    Res.SetHeader('Cache-Control', 'no-cache');

  { If-None-Match wins over If-Modified-Since (RFC 7232) }
  IfNoneMatch := Req.Header('If-None-Match');
  IfModifiedSince := Req.Header('If-Modified-Since');
  if IfNoneMatch <> '' then
    NotModified := (IfNoneMatch = '*') or (Pos(ETag, IfNoneMatch) > 0)
  else
    NotModified := (IfModifiedSince <> '') and (IfModifiedSince = Modified);

  if NotModified then
  begin
    Res.Status := 304;
    Res.Body := '';
  end
  else
    Res.SendFile(FileName, MimeTypeFor(FileName));
end;

procedure TCastaliaStaticFiles.Mount(ARouter: TCastaliaRouter; const APrefix: TCString);
begin
  ARouter.Get(APrefix + '/*' + ParamName, Serve);
end;

end.
