unit TestCastaliaStatic;

{$I ..\src\Castalia.inc}

interface

uses
  Windows, Classes, SysUtils, TestFramework,
  CastaliaStrings, CastaliaHttp, CastaliaRouter, CastaliaStatic, CastaliaDates;

type
  TTestStaticFiles = class(TTestCase)
  private
    FBase, FRoot: string;
    FRouter: TCastaliaRouter;
    FStatic: TCastaliaStaticFiles;
    procedure WriteFile(const ARelPath, AContent: string);
    procedure DeleteTree(const ADir: string);
    function Get(const APath: string; const AHeaders: string = '';
      const AMethod: string = 'GET'): TCastaliaResponse;
    procedure CheckBlocked(const APath: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ServesFileWithTypeAndValidators;
    procedure ServesNestedFile;
    procedure DirectoryAndRootServeIndexFile;
    procedure MissingFileIs404;
    procedure DirectoryWithoutIndexIs404;
    procedure DotDotTraversalBlocked;
    procedure BackslashAndDriveTricksBlocked;
    procedure AlternateDataStreamBlocked;
    procedure HiddenFilesBlocked;
    procedure DeviceNamesBlocked;
    procedure TrailingDotAndSpaceBlocked;
    procedure FileOutsideRootNeverServed;
    procedure IfNoneMatchGives304;
    procedure StaleEtagGives200;
    procedure IfModifiedSinceGives304;
    procedure IfModifiedSinceComparesDates;
    procedure MaxAffectsCacheControl;
    procedure HeadIsAnsweredByGetRoute;
    procedure NonAsciiFileName;
    procedure MountAtRootDoesNotShadowEarlierRoutes;
    procedure MissingRootRaises;
    procedure ServesBinaryContentTypes;
  end;

  TTestStaticHelpers = class(TTestCase)
  published
    procedure MimeTypes;
    procedure HttpDateFormat;
  end;

implementation

const
  Secret = 'top secret';

{ TTestStaticFiles }

procedure TTestStaticFiles.SetUp;
var
  Buf: array[0..MAX_PATH] of Char;
begin
  GetTempPath(MAX_PATH, Buf);
  FBase := IncludeTrailingPathDelimiter(string(Buf)) + 'castalia_static_test';
  DeleteTree(FBase);
  FRoot := FBase + '\public';
  WriteFile('public\index.html', '<h1>home</h1>');
  WriteFile('public\app.css', 'body{}');
  WriteFile('public\sub\a.txt', 'nested');
  WriteFile('public\sub\index.html', 'sub index');
  WriteFile('public\.env', 'KEY=1');
  WriteFile('public\empty\keep.txt', 'x');
  DeleteFile(FRoot + '\empty\keep.txt');          { directory with no index }
  WriteFile('secret.txt', Secret);                { outside the served root }
  WriteFile('public2\data.txt', 'sibling');       { shares the root as a name prefix }
  FRouter := TCastaliaRouter.Create;
  FStatic := TCastaliaStaticFiles.Create(FRoot);
  FStatic.Mount(FRouter, '/assets');
end;

procedure TTestStaticFiles.TearDown;
begin
  FStatic.Free;
  FRouter.Free;
  DeleteTree(FBase);
end;

procedure TTestStaticFiles.WriteFile(const ARelPath, AContent: string);
var
  Full: string;
  FS: TFileStream;
begin
  Full := FBase + '\' + ARelPath;
  ForceDirectories(ExtractFilePath(Full));
  FS := TFileStream.Create(Full, fmCreate);
  try
    if AContent <> '' then FS.WriteBuffer(AContent[1], Length(AContent));
  finally
    FS.Free;
  end;
end;

procedure TTestStaticFiles.DeleteTree(const ADir: string);
var
  SR: TSearchRec;
begin
  if not DirectoryExists(ADir) then Exit;
  if FindFirst(ADir + '\*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then
        DeleteTree(ADir + '\' + SR.Name)
      else
      begin
        SetFileAttributes(PChar(ADir + '\' + SR.Name), FILE_ATTRIBUTE_NORMAL);
        DeleteFile(ADir + '\' + SR.Name);
      end;
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
  RemoveDirectory(PChar(ADir));
end;

function TTestStaticFiles.Get(const APath, AHeaders, AMethod: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create(AMethod, APath, '', AHeaders);
  try
    Result := TCastaliaResponse.Create;
    FRouter.Dispatch(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestStaticFiles.CheckBlocked(const APath: string);
var
  R: TCastaliaResponse;
begin
  R := Get(APath);
  try
    CheckEquals(404, R.Status, 'status for ' + APath);
    CheckEquals('', R.FilePath, 'no file served for ' + APath);
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.ServesFileWithTypeAndValidators;
var
  R: TCastaliaResponse;
begin
  R := Get('/assets/app.css');
  try
    CheckEquals(200, R.Status);
    CheckEquals(LowerCase(FRoot + '\app.css'), LowerCase(R.FilePath));
    CheckEquals('text/css; charset=utf-8', R.ContentType);
    Check(R.Header('ETag') <> '', 'ETag');
    Check(Pos(' GMT', R.Header('Last-Modified')) > 0, 'Last-Modified: ' + R.Header('Last-Modified'));
    CheckEquals('no-cache', R.Header('Cache-Control'));
    CheckEquals('nosniff', R.Header('X-Content-Type-Options'));
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.ServesNestedFile;
var
  R: TCastaliaResponse;
begin
  R := Get('/assets/sub/a.txt');
  try
    CheckEquals(200, R.Status);
    CheckEquals('text/plain; charset=utf-8', R.ContentType);
    CheckEquals(LowerCase(FRoot + '\sub\a.txt'), LowerCase(R.FilePath));
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.DirectoryAndRootServeIndexFile;
var
  R: TCastaliaResponse;
begin
  R := Get('/assets');
  try
    CheckEquals(200, R.Status, 'mount root');
    CheckEquals(LowerCase(FRoot + '\index.html'), LowerCase(R.FilePath));
    CheckEquals('text/html; charset=utf-8', R.ContentType);
  finally
    R.Free;
  end;
  R := Get('/assets/sub/');
  try
    CheckEquals(200, R.Status, 'subdirectory');
    CheckEquals(LowerCase(FRoot + '\sub\index.html'), LowerCase(R.FilePath));
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.MissingFileIs404;
var
  R: TCastaliaResponse;
begin
  R := Get('/assets/nope.css');
  try
    CheckEquals(404, R.Status);
    CheckEquals('{"error":"Not found"}', R.Body);
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.DirectoryWithoutIndexIs404;
begin
  CheckBlocked('/assets/empty');
end;

procedure TTestStaticFiles.DotDotTraversalBlocked;
begin
  CheckBlocked('/assets/../secret.txt');
  CheckBlocked('/assets/sub/../../secret.txt');
  CheckBlocked('/assets/sub/../app.css');       { even inside the root: refuse ".." outright }
  CheckBlocked('/assets/./app.css');
  CheckBlocked('/assets/..');
end;

procedure TTestStaticFiles.BackslashAndDriveTricksBlocked;
begin
  CheckBlocked('/assets/..\secret.txt');
  CheckBlocked('/assets/sub\..\..\secret.txt');
  CheckBlocked('/assets/C:\Windows\win.ini');
  CheckBlocked('/assets/C:/Windows/win.ini');
  CheckBlocked('/assets/\\localhost\c$\Windows\win.ini');
end;

procedure TTestStaticFiles.AlternateDataStreamBlocked;
begin
  CheckBlocked('/assets/app.css::$DATA');
  CheckBlocked('/assets/app.css:hidden');
end;

procedure TTestStaticFiles.HiddenFilesBlocked;
begin
  CheckBlocked('/assets/.env');
  CheckBlocked('/assets/.git/config');
end;

procedure TTestStaticFiles.DeviceNamesBlocked;
begin
  CheckBlocked('/assets/con');
  CheckBlocked('/assets/NUL.txt');
  CheckBlocked('/assets/aux');
  CheckBlocked('/assets/com1');
  CheckBlocked('/assets/LPT9.css');
  CheckBlocked('/assets/sub/prn');
end;

procedure TTestStaticFiles.TrailingDotAndSpaceBlocked;
begin
  CheckBlocked('/assets/app.css.');
  CheckBlocked('/assets/app.css ');
  CheckBlocked('/assets/sub./a.txt');
end;

procedure TTestStaticFiles.FileOutsideRootNeverServed;
var
  R: TCastaliaResponse;
  Hit: Boolean;
begin
  { a sibling directory whose name starts with the root's name }
  CheckBlocked('/assets/../public2/data.txt');
  R := Get('/assets/public2/data.txt');
  try
    CheckEquals(404, R.Status);
  finally
    R.Free;
  end;
  { and nothing under any traversal spelling ever resolves to the secret }
  Hit := True;
  R := Get('/assets/../secret.txt');
  try
    Hit := Pos('secret', LowerCase(R.FilePath)) > 0;
  finally
    R.Free;
  end;
  CheckFalse(Hit);
end;

procedure TTestStaticFiles.IfNoneMatchGives304;
var
  R, R2: TCastaliaResponse;
  ETag: string;
begin
  R := Get('/assets/app.css');
  try
    ETag := R.Header('ETag');
  finally
    R.Free;
  end;
  R2 := Get('/assets/app.css', 'If-None-Match=' + ETag);
  try
    CheckEquals(304, R2.Status);
    CheckEquals('', R2.FilePath, 'no body for 304');
    CheckEquals('', R2.Body);
    CheckEquals(ETag, R2.Header('ETag'), 'validators repeated on 304');
  finally
    R2.Free;
  end;
  R2 := Get('/assets/app.css', 'If-None-Match=W/' + ETag);
  try
    CheckEquals(304, R2.Status, 'weak comparison');
  finally
    R2.Free;
  end;
  R2 := Get('/assets/app.css', 'If-None-Match=*');
  try
    CheckEquals(304, R2.Status, 'wildcard');
  finally
    R2.Free;
  end;
end;

procedure TTestStaticFiles.StaleEtagGives200;
var
  R: TCastaliaResponse;
begin
  R := Get('/assets/app.css', 'If-None-Match="stale"');
  try
    CheckEquals(200, R.Status);
    Check(R.FilePath <> '');
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.IfModifiedSinceGives304;
var
  R, R2: TCastaliaResponse;
  Stamp: string;
begin
  R := Get('/assets/app.css');
  try
    Stamp := R.Header('Last-Modified');
  finally
    R.Free;
  end;
  R2 := Get('/assets/app.css', 'If-Modified-Since=' + Stamp);
  try
    CheckEquals(304, R2.Status);
  finally
    R2.Free;
  end;
  { If-None-Match takes precedence: a stale etag defeats a matching date }
  R2 := Get('/assets/app.css', 'If-Modified-Since=' + Stamp + '|If-None-Match="stale"');
  try
    CheckEquals(200, R2.Status);
  finally
    R2.Free;
  end;
end;

procedure TTestStaticFiles.IfModifiedSinceComparesDates;
var
  R, R2: TCastaliaResponse;
  Modified: TDateTime;
begin
  R := Get('/assets/app.css');
  try
    Check(TryParseHttpDate(R.Header('Last-Modified'), Modified), 'Last-Modified parses');
  finally
    R.Free;
  end;
  { a client date after the file's: not modified }
  R2 := Get('/assets/app.css', 'If-Modified-Since=' + HttpDate(Modified + 1));
  try
    CheckEquals(304, R2.Status, 'later date');
  finally
    R2.Free;
  end;
  { before it: the file is newer, send it }
  R2 := Get('/assets/app.css', 'If-Modified-Since=' + HttpDate(Modified - 1));
  try
    CheckEquals(200, R2.Status, 'earlier date');
  finally
    R2.Free;
  end;
  { not a date: ignored }
  R2 := Get('/assets/app.css', 'If-Modified-Since=yesterday');
  try
    CheckEquals(200, R2.Status, 'garbage');
  finally
    R2.Free;
  end;
end;

procedure TTestStaticFiles.MaxAffectsCacheControl;
var
  R: TCastaliaResponse;
begin
  FStatic.MaxAge := 3600;
  R := Get('/assets/app.css');
  try
    CheckEquals('public, max-age=3600', R.Header('Cache-Control'));
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.HeadIsAnsweredByGetRoute;
var
  R: TCastaliaResponse;
begin
  R := Get('/assets/app.css', '', 'HEAD');
  try
    CheckEquals(200, R.Status);
    Check(R.FilePath <> '');
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.NonAsciiFileName;
var
  R: TCastaliaResponse;
begin
  { "caf" + e-acute as UTF-8, converted to however the OS stores it }
  WriteFile('public\' + CStrToFileName('caf'#$C3#$A9'.txt'), 'x');
  R := Get('/assets/caf'#$C3#$A9'.txt');
  try
    CheckEquals(200, R.Status);
  finally
    R.Free;
  end;
end;

procedure TTestStaticFiles.MountAtRootDoesNotShadowEarlierRoutes;
var
  Router: TCastaliaRouter;
  Static: TCastaliaStaticFiles;
  Req: TCastaliaRequest;
  Res: TCastaliaResponse;
begin
  Router := TCastaliaRouter.Create;
  Static := TCastaliaStaticFiles.Create(FRoot);
  try
    Static.Mount(Router, '');
    Req := TCastaliaRequest.Create('GET', '/');
    Res := TCastaliaResponse.Create;
    try
      Router.Dispatch(Req, Res);
      CheckEquals(200, Res.Status, 'index at site root');
      CheckEquals('text/html; charset=utf-8', Res.ContentType);
    finally
      Res.Free;
      Req.Free;
    end;
    Req := TCastaliaRequest.Create('GET', '/sub/a.txt');
    Res := TCastaliaResponse.Create;
    try
      Router.Dispatch(Req, Res);
      CheckEquals(200, Res.Status);
    finally
      Res.Free;
      Req.Free;
    end;
  finally
    Static.Free;
    Router.Free;
  end;
end;

procedure TTestStaticFiles.MissingRootRaises;
begin
  try
    TCastaliaStaticFiles.Create(FBase + '\does-not-exist').Free;
    Fail('expected EStaticError');
  except
    on EStaticError do ;
  end;
end;

procedure TTestStaticFiles.ServesBinaryContentTypes;
var
  R: TCastaliaResponse;
begin
  WriteFile('public\logo.png', #$89'PNG');
  R := Get('/assets/logo.png');
  try
    CheckEquals('image/png', R.ContentType);
    CheckEquals('', R.Body, 'streamed from disk, not held in the body');
  finally
    R.Free;
  end;
end;

{ TTestStaticHelpers }

procedure TTestStaticHelpers.MimeTypes;
begin
  CheckEquals('text/html; charset=utf-8', MimeTypeFor('a.HTML'));
  CheckEquals('application/javascript; charset=utf-8', MimeTypeFor('x/app.js'));
  CheckEquals('image/svg+xml; charset=utf-8', MimeTypeFor('i.svg'));
  CheckEquals('image/jpeg', MimeTypeFor('p.jpeg'));
  CheckEquals('font/woff2', MimeTypeFor('f.woff2'));
  CheckEquals('application/octet-stream', MimeTypeFor('data.xyz'));
  CheckEquals('application/octet-stream', MimeTypeFor('noext'));
end;

procedure TTestStaticHelpers.HttpDateFormat;
begin
  { 3 Dec 2026 14:18:18 UTC is a Thursday }
  CheckEquals('Thu, 03 Dec 2026 14:18:18 GMT',
    HttpDate(EncodeDate(2026, 12, 3) + EncodeTime(14, 18, 18, 0)));
  CheckEquals('Sun, 01 Jan 2023 00:00:00 GMT',
    HttpDate(EncodeDate(2023, 1, 1)));
end;

initialization
  RegisterTest(TTestStaticFiles.Suite);
  RegisterTest(TTestStaticHelpers.Suite);

end.
