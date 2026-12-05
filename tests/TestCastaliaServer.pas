unit TestCastaliaServer;

{ Error pages, debug mode and response compression of TCastaliaApp, driven through
  App.Handle (no socket). }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, TestFramework, CastaliaStrings, CastaliaHttp, CastaliaApp,
  CastaliaGlassBead, CastaliaGzip, CastaliaService, CastaliaViews, TestCastaliaUploads;

type
  TServerTestCase = class(TTestCase)
  protected
    FApp: TCastaliaApp;
    function BigBody: string;
    procedure Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure BadInput(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Ok(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Big(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Small(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Image(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure Varied(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure FileReply(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure OnlyGet(Req: TCastaliaRequest; Res: TCastaliaResponse);
    function Call(const APath: string; const AHeaders: string = '';
      const AMethod: string = 'GET'): TCastaliaResponse;
    procedure SetUp; override;
    procedure TearDown; override;
  end;

  TTestErrorPages = class(TServerTestCase)
  private
    FHookCalls: Integer;
    FDir: string;
    procedure Hook(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure BrokenHook(Req: TCastaliaRequest; Res: TCastaliaResponse);
    procedure WriteView(const AName, AText: string);
  protected
    procedure TearDown; override;
  published
    procedure JsonClientKeepsTheJsonError;
    procedure BrowserGetsAnHtmlPage;
    procedure PageEscapesTheMessage;
    procedure SuccessfulResponsesAreNotRewritten;
    procedure BrowserPageKeepsOtherHeaders;
    procedure ServerErrorHidesDetailsByDefault;
    procedure DebugShowsTheException;
    procedure BrowserGets500Page;
    procedure HookRunsForEveryErrorAndMayRewrite;
    procedure BrokenHookFallsBackToTheJsonError;
    procedure ErrorViewsRenderPerStatusThenGeneric;
    procedure BrokenErrorViewFallsBackToJson;
  end;

  TTestCompression = class(TServerTestCase)
  published
    procedure OffByDefault;
    procedure CompressesWhenTheClientAcceptsGzip;
    procedure VaryIsSetEvenWhenNotCompressing;
    procedure SmallBodiesAreLeftAlone;
    procedure MinimumSizeIsConfigurable;
    procedure ImagesAreLeftAlone;
    procedure ExplicitZeroQualityIsRespected;
    procedure ExistingVaryIsExtended;
    procedure FileResponsesAreLeftAlone;
    procedure ErrorPagesCompressLikeAnythingElse;
  end;

  TTestRespondView = class(TTestCase)
  private
    FDir: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RendersTheViewAsHtml;
    procedure StatusCanBeChosen;
    procedure MissingViewRaisesAndLeavesTheResponse;
  end;

  TTestServiceCommand = class(TTestCase)
  published
    procedure RecognisesTheCommands;
    procedure AcceptsDashSlashAndDoubleDash;
    procedure IgnoresCaseAndSpaces;
    procedure OtherArgumentsAreLeftToTheProgram;
  end;

implementation

{ TServerTestCase }

procedure TServerTestCase.SetUp;
begin
  FApp := TCastaliaApp.Create(0);          { never started }
  FApp.Router.Get('/boom', Boom);
  FApp.Router.Get('/bad', BadInput);
  FApp.Router.Get('/ok', Ok);
  FApp.Router.Get('/big', Big);
  FApp.Router.Get('/small', Small);
  FApp.Router.Get('/image', Image);
  FApp.Router.Get('/varied', Varied);
  FApp.Router.Get('/file', FileReply);
  FApp.Router.Get('/only-get', OnlyGet);
end;

procedure TServerTestCase.TearDown;
begin
  FApp.Free;
end;

function TServerTestCase.BigBody: string;
begin
  Result := '';
  while Length(Result) < 3000 do
    Result := Result + '{"name":"Ada","email":"ada@example.com"},';
  Result := '[' + Copy(Result, 1, Length(Result) - 1) + ']';
end;

procedure TServerTestCase.Boom(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  raise Exception.Create('secret detail: C:\inner\path');
end;

procedure TServerTestCase.BadInput(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  raise EHttpError.Create(400, '<b>bad</b> & "worse"');
end;

procedure TServerTestCase.Ok(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"ok":true}');
end;

procedure TServerTestCase.Big(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, BigBody);
end;

procedure TServerTestCase.Small(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{"a":1}');
end;

procedure TServerTestCase.Image(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.SetBodyBytes(StringOfChar('x', 5000), 'image/png');
end;

procedure TServerTestCase.Varied(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.SetHeader('Vary', 'Cookie');
  Res.Json(200, BigBody);
end;

procedure TServerTestCase.FileReply(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.SendFile(ParamStr(0), 'text/plain');
end;

procedure TServerTestCase.OnlyGet(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Res.Json(200, '{}');
end;

function TServerTestCase.Call(const APath, AHeaders, AMethod: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create(AMethod, APath, '', AHeaders);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

{ TTestErrorPages }

const
  Browser = 'Accept=text/html,application/xhtml+xml,*/*;q=0.8';

procedure TTestErrorPages.TearDown;
var
  SR: TSearchRec;
begin
  if FDir <> '' then
  begin
    if FindFirst(FDir + '\errors\*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Attr and faDirectory) = 0 then
          SysUtils.DeleteFile(FDir + '\errors\' + SR.Name);
      until FindNext(SR) <> 0;
      SysUtils.FindClose(SR);
    end;
    RemoveDir(FDir + '\errors');
    RemoveDir(FDir);
  end;
  inherited TearDown;
end;

procedure TTestErrorPages.WriteView(const AName, AText: string);
var
  F: TStringList;
begin
  if FDir = '' then
  begin
    FDir := ExtractFilePath(ParamStr(0)) + 'errviews_tmp';
    ForceDirectories(FDir + '\errors');
  end;
  F := TStringList.Create;
  try
    F.Text := AText;
    F.SaveToFile(FDir + '\errors\' + AName + '.html');
  finally
    F.Free;
  end;
end;

procedure TTestErrorPages.Hook(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  Inc(FHookCalls);
  Res.Text(Res.Status, 'custom: ' + Res.ErrorMessage);
end;

procedure TTestErrorPages.BrokenHook(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
  raise Exception.Create('hook failed');
end;

procedure TTestErrorPages.JsonClientKeepsTheJsonError;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/nowhere');
  try
    CheckEquals(404, Res.Status);
    CheckEquals('application/json; charset=utf-8', Res.ContentType);
    CheckEquals('{"error":"Route not found"}', Res.Body);
  finally
    Res.Free;
  end;
  Res := Call('/nowhere', 'Accept=*/*');
  try
    Check(Pos('"error"', Res.Body) > 0, 'curl and fetch get JSON');
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.BrowserGetsAnHtmlPage;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/nowhere', Browser);
  try
    CheckEquals(404, Res.Status);
    CheckEquals('text/html; charset=utf-8', Res.ContentType);
    Check(Pos('<h1>404</h1>', Res.Body) > 0, Res.Body);
    Check(Pos('Not Found', Res.Body) > 0);
    Check(Pos('Route not found', Res.Body) > 0);
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.PageEscapesTheMessage;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/bad', Browser);
  try
    CheckEquals(400, Res.Status);
    Check(Pos('&lt;b&gt;bad&lt;/b&gt; &amp; &quot;worse&quot;', Res.Body) > 0, Res.Body);
    Check(Pos('<b>bad', Res.Body) = 0, 'no raw markup from the message');
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.SuccessfulResponsesAreNotRewritten;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/ok', Browser);
  try
    CheckEquals(200, Res.Status);
    CheckEquals('{"ok":true}', Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.BrowserPageKeepsOtherHeaders;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/only-get', Browser, 'DELETE');
  try
    CheckEquals(405, Res.Status);
    CheckEquals('GET', Res.Header('Allow'));
    Check(Pos('Method Not Allowed', Res.Body) > 0);
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.ServerErrorHidesDetailsByDefault;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/boom');
  try
    CheckEquals(500, Res.Status);
    CheckEquals('{"error":"Internal server error"}', Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.DebugShowsTheException;
var
  Res: TCastaliaResponse;
begin
  FApp.Debug := True;
  Res := Call('/boom');
  try
    CheckEquals(500, Res.Status);
    Check(Pos('Exception: secret detail', Res.Body) > 0, Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.BrowserGets500Page;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/boom', Browser);
  try
    CheckEquals(500, Res.Status);
    Check(Pos('<h1>500</h1>', Res.Body) > 0);
    Check(Pos('Internal Server Error', Res.Body) > 0);
    Check(Pos('secret', Res.Body) = 0, 'details stay out of the page');
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.HookRunsForEveryErrorAndMayRewrite;
var
  Res: TCastaliaResponse;
begin
  FApp.OnRenderError := Hook;
  Res := Call('/nowhere');                   { a JSON client: the hook still runs }
  try
    CheckEquals('custom: Route not found', Res.Body);
    CheckEquals('text/plain; charset=utf-8', Res.ContentType);
  finally
    Res.Free;
  end;
  Res := Call('/ok');
  try
    CheckEquals('{"ok":true}', Res.Body);
  finally
    Res.Free;
  end;
  CheckEquals(1, FHookCalls, 'not called for a success');
end;

procedure TTestErrorPages.BrokenHookFallsBackToTheJsonError;
var
  Res: TCastaliaResponse;
begin
  FApp.OnRenderError := BrokenHook;
  Res := Call('/nowhere', Browser);
  try
    CheckEquals(404, Res.Status);
    CheckEquals('{"error":"Route not found"}', Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestErrorPages.ErrorViewsRenderPerStatusThenGeneric;
var
  Engine: TGlassEngine;
  Res: TCastaliaResponse;
begin
  WriteView('404', 'custom404 {{ status }} {{ reason }} / {{ message }}');
  WriteView('error', 'generic {{ status }} {{ message }}');
  Engine := TGlassEngine.Create(FDir);
  try
    FApp.ErrorViews := Engine;
    Res := Call('/nowhere', Browser);
    try
      CheckEquals(404, Res.Status);
      CheckEquals('text/html; charset=utf-8', Res.ContentType);
      Check(Pos('custom404 404 Not Found / Route not found', Res.Body) = 1, Res.Body);
    finally
      Res.Free;
    end;
    Res := Call('/bad', Browser);
    try
      CheckEquals(400, Res.Status);
      Check(Pos('generic 400 ', Res.Body) = 1, Res.Body);
      Check(Pos('&lt;b&gt;', Res.Body) > 0, 'the view escapes {{ }} output');
    finally
      Res.Free;
    end;
    Res := Call('/nowhere');                  { JSON clients still get JSON }
    try
      CheckEquals('{"error":"Route not found"}', Res.Body);
    finally
      Res.Free;
    end;
  finally
    FApp.ErrorViews := nil;
    Engine.Free;
  end;
end;

procedure TTestErrorPages.BrokenErrorViewFallsBackToJson;
var
  Engine: TGlassEngine;
  Res: TCastaliaResponse;
begin
  WriteView('404', '{{ unterminated');
  Engine := TGlassEngine.Create(FDir);
  try
    FApp.ErrorViews := Engine;
    Res := Call('/nowhere', Browser);
    try
      CheckEquals(404, Res.Status);
      CheckEquals('{"error":"Route not found"}', Res.Body);
    finally
      Res.Free;
    end;
  finally
    FApp.ErrorViews := nil;
    Engine.Free;
  end;
end;

{ TTestCompression }

procedure TTestCompression.OffByDefault;
var
  Res: TCastaliaResponse;
begin
  Res := Call('/big', 'Accept-Encoding=gzip');
  try
    CheckEquals('', Res.Header('Content-Encoding'));
    CheckEquals(BigBody, Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.CompressesWhenTheClientAcceptsGzip;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/big', 'Accept-Encoding=gzip, deflate');
  try
    CheckEquals(200, Res.Status);
    CheckEquals('gzip', Res.Header('Content-Encoding'));
    CheckEquals('Accept-Encoding', Res.Header('Vary'));
    CheckEquals('application/json; charset=utf-8', Res.ContentType);
    Check(Length(Res.BodyBytes) < Length(BigBody) div 4, 'it shrank');
    Check(TestGunzip(Res.BodyBytes) = BigBody, 'and decodes back to the original');
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.VaryIsSetEvenWhenNotCompressing;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/big');                        { no Accept-Encoding }
  try
    CheckEquals('', Res.Header('Content-Encoding'));
    CheckEquals('Accept-Encoding', Res.Header('Vary'),
      'a cache must not serve this plain copy to a gzip client or the reverse');
    CheckEquals(BigBody, Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.SmallBodiesAreLeftAlone;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/small', 'Accept-Encoding=gzip');
  try
    CheckEquals('', Res.Header('Content-Encoding'));
    CheckEquals('', Res.Header('Vary'));
    CheckEquals('{"a":1}', Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.MinimumSizeIsConfigurable;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  FApp.CompressMinBytes := 1;
  Res := Call('/small', 'Accept-Encoding=gzip');
  try
    CheckEquals('gzip', Res.Header('Content-Encoding'));
    CheckEquals('{"a":1}', TestGunzip(Res.BodyBytes));
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.ImagesAreLeftAlone;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/image', 'Accept-Encoding=gzip');
  try
    CheckEquals('', Res.Header('Content-Encoding'));
    CheckEquals(5000, Length(Res.BodyBytes));
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.ExplicitZeroQualityIsRespected;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/big', 'Accept-Encoding=gzip;q=0, *');
  try
    CheckEquals('', Res.Header('Content-Encoding'));
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.ExistingVaryIsExtended;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/varied', 'Accept-Encoding=gzip');
  try
    CheckEquals('Cookie, Accept-Encoding', Res.Header('Vary'));
    CheckEquals('gzip', Res.Header('Content-Encoding'));
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.FileResponsesAreLeftAlone;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  Res := Call('/file', 'Accept-Encoding=gzip');
  try
    CheckEquals('', Res.Header('Content-Encoding'));
    Check(Res.FilePath <> '');
  finally
    Res.Free;
  end;
end;

procedure TTestCompression.ErrorPagesCompressLikeAnythingElse;
var
  Res: TCastaliaResponse;
begin
  FApp.Compression := True;
  FApp.CompressMinBytes := 1;
  Res := Call('/nowhere', 'Accept-Encoding=gzip');
  try
    CheckEquals(404, Res.Status);
    CheckEquals('gzip', Res.Header('Content-Encoding'));
    CheckEquals('{"error":"Route not found"}', TestGunzip(Res.BodyBytes));
  finally
    Res.Free;
  end;
end;

{ TTestRespondView }

procedure TTestRespondView.SetUp;
var
  F: TStringList;
begin
  FDir := ExtractFilePath(ParamStr(0)) + 'respondview_tmp';
  ForceDirectories(FDir);
  F := TStringList.Create;
  try
    F.Text := '<p>Hello {{ name }}</p>';
    F.SaveToFile(FDir + '\hello.html');
  finally
    F.Free;
  end;
end;

procedure TTestRespondView.TearDown;
begin
  SysUtils.DeleteFile(FDir + '\hello.html');
  RemoveDir(FDir);
end;

procedure TTestRespondView.RendersTheViewAsHtml;
var
  Engine: TGlassEngine;
  Data: TGlassValue;
  Res: TCastaliaResponse;
begin
  Engine := TGlassEngine.Create(FDir);
  Data := TGlassValue.Create(gkMap);
  Res := TCastaliaResponse.Create;
  try
    Data.SetStr('name', '<Ada>');
    RespondView(Res, Engine, 'hello', Data);
    CheckEquals(200, Res.Status);
    CheckEquals('text/html; charset=utf-8', Res.ContentType);
    Check(Pos('<p>Hello &lt;Ada&gt;</p>', Res.Body) = 1, Res.Body);
  finally
    Res.Free;
    Data.Free;
    Engine.Free;
  end;
end;

procedure TTestRespondView.StatusCanBeChosen;
var
  Engine: TGlassEngine;
  Res: TCastaliaResponse;
begin
  Engine := TGlassEngine.Create(FDir);
  Res := TCastaliaResponse.Create;
  try
    RespondView(Res, Engine, 'hello', nil, 422);
    CheckEquals(422, Res.Status);
  finally
    Res.Free;
    Engine.Free;
  end;
end;

procedure TTestRespondView.MissingViewRaisesAndLeavesTheResponse;
var
  Engine: TGlassEngine;
  Res: TCastaliaResponse;
  Raised: Boolean;
begin
  Engine := TGlassEngine.Create(FDir);
  Res := TCastaliaResponse.Create;
  try
    Res.Json(202, '{"keep":true}');
    Raised := False;
    try
      RespondView(Res, Engine, 'nope', nil);
    except
      on EGlassError do Raised := True;
    end;
    Check(Raised);
    CheckEquals(202, Res.Status);
    CheckEquals('{"keep":true}', Res.Body);
  finally
    Res.Free;
    Engine.Free;
  end;
end;

{ TTestServiceCommand }

procedure TTestServiceCommand.RecognisesTheCommands;
begin
  Check(ParseServiceCommand('-install') = scInstall);
  Check(ParseServiceCommand('-uninstall') = scUninstall);
  Check(ParseServiceCommand('-console') = scConsole);
  Check(ParseServiceCommand('-help') = scHelp);
  Check(ParseServiceCommand('-h') = scHelp);
  Check(ParseServiceCommand('-?') = scHelp);
end;

procedure TTestServiceCommand.AcceptsDashSlashAndDoubleDash;
begin
  Check(ParseServiceCommand('--install') = scInstall);
  Check(ParseServiceCommand('/install') = scInstall);
  Check(ParseServiceCommand('/console') = scConsole);
  Check(ParseServiceCommand('--uninstall') = scUninstall);
end;

procedure TTestServiceCommand.IgnoresCaseAndSpaces;
begin
  Check(ParseServiceCommand('-INSTALL') = scInstall);
  Check(ParseServiceCommand('  -Console ') = scConsole);
end;

procedure TTestServiceCommand.OtherArgumentsAreLeftToTheProgram;
begin
  Check(ParseServiceCommand('') = scRun);
  Check(ParseServiceCommand('8080') = scRun, 'a port number');
  Check(ParseServiceCommand('install') = scRun, 'needs its dash');
  Check(ParseServiceCommand('-config=app.ini') = scRun);
  Check(ParseServiceCommand('-') = scRun);
end;

initialization
  RegisterTest(TTestRespondView.Suite);
  RegisterTest(TTestServiceCommand.Suite);
  RegisterTest(TTestErrorPages.Suite);
  RegisterTest(TTestCompression.Suite);

end.
