unit TestCastaliaMuse;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, TestFramework, CastaliaStrings, CastaliaConfig, CastaliaContainer,
  CastaliaHttp, CastaliaApp, CastaliaMuse, CastaliaQueue, CastaliaMail, MailerMuse;

type
  IGreeter = interface
    ['{5A1E7C30-9B24-4D6F-8E03-71C4A2B9D065}']
    function Greeting: string;
  end;

  TTestMailerMuse = class(TTestCase)
  published
    procedure ProvidesTheMailerAndTheMailJob;
    procedure WithoutAWorkerOnlyTheMailerIsRegistered;
    procedure BuildsAnSmtpMailerFromConfigByDefault;
  end;

  TTestMuses = class(TTestCase)
  private
    FLog: TStringList;
    FReg: TMuseRegistry;
    FApp: TCastaliaApp;
    FConfig: TCastaliaConfig;
    FContext: TMuseContext;
    function Spy(const AName: string; const ARequires: string = ''): IMuse;
    function Call(const APath: string): TCastaliaResponse;
    procedure Load;
    procedure ExpectError(const AContains: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure NamesAreValidatedAndUnique;
    procedure RegisterThenBootInTheOrderAdded;
    procedure RequirementsLoadFirst;
    procedure MissingRequirementFailsBeforeAnythingRuns;
    procedure CircleIsDetected;
    procedure FailureNamesTheMuse;
    procedure LoadsOnlyOnce;
    procedure MuseAddsRoutesServicesAndReadsConfig;
    procedure BootSeesServicesOfLaterMuses;
  end;

implementation

type
  { Logs "register:name" and "boot:name". }
  TSpyMuse = class(TCastaliaMuse)
  private
    FName, FRequires: string;
    FLog: TStrings;
  public
    FailRegister, FailBoot: Boolean;
    constructor Create(const AName, ARequires: string; ALog: TStrings);
    function Name: TCString; override;
    function Requires: TCString; override;
    procedure Register(AContext: TMuseContext); override;
    procedure Boot(AContext: TMuseContext); override;
  end;

  TGreeter = class(TInterfacedObject, IGreeter)
  private
    FText: string;
  public
    constructor Create(const AText: string);
    function Greeting: string;
  end;

  { Registers a service, a route and uses config. }
  TGreeterMuse = class(TCastaliaMuse)
  private
    FSeenAtBoot: string;
    FApp: TCastaliaApp;
    FText: string;
    function MakeGreeter(AResolver: TCastaliaResolver): IInterface;
    procedure Hello(Req: TCastaliaRequest; Res: TCastaliaResponse);
  public
    function Name: TCString; override;
    procedure Register(AContext: TMuseContext); override;
  end;

  { Boots by reading what TGreeterMuse registered. }
  TReaderMuse = class(TCastaliaMuse)
  public
    Seen: string;
    function Name: TCString; override;
    procedure Boot(AContext: TMuseContext); override;
  end;

constructor TSpyMuse.Create(const AName, ARequires: string; ALog: TStrings);
begin
  inherited Create;
  FName := AName;
  FRequires := ARequires;
  FLog := ALog;
end;

function TSpyMuse.Name: TCString;
begin
  Result := FName;
end;

function TSpyMuse.Requires: TCString;
begin
  Result := FRequires;
end;

procedure TSpyMuse.Register(AContext: TMuseContext);
begin
  FLog.Add('register:' + FName);
  if FailRegister then raise Exception.Create('no register');
end;

procedure TSpyMuse.Boot(AContext: TMuseContext);
begin
  FLog.Add('boot:' + FName);
  if FailBoot then raise Exception.Create('no boot');
end;

constructor TGreeter.Create(const AText: string);
begin
  inherited Create;
  FText := AText;
end;

function TGreeter.Greeting: string;
begin
  Result := FText;
end;

function TGreeterMuse.Name: TCString;
begin
  Result := 'greeter';
end;

function TGreeterMuse.MakeGreeter(AResolver: TCastaliaResolver): IInterface;
begin
  Result := TGreeter.Create(FText);
end;

procedure TGreeterMuse.Hello(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  G: IGreeter;
begin
  FApp.Container.Resolve(IGreeter, G);
  Res.Text(200, G.Greeting);
end;

procedure TGreeterMuse.Register(AContext: TMuseContext);
begin
  FApp := AContext.App;
  FText := AContext.Config.Get('greeter.text', 'hello');
  AContext.App.Container.AddSingleton(IGreeter, MakeGreeter);
  AContext.App.Router.Get('/greet', Hello);
end;

function TReaderMuse.Name: TCString;
begin
  Result := 'reader';
end;

procedure TReaderMuse.Boot(AContext: TMuseContext);
var
  G: IGreeter;
begin
  if AContext.App.Container.Resolve(IGreeter, G) then Seen := G.Greeting else Seen := '(none)';
end;

{ TTestMuses }

procedure TTestMuses.SetUp;
begin
  FLog := TStringList.Create;
  FReg := TMuseRegistry.Create;
  FApp := TCastaliaApp.Create(0);
  FConfig := TCastaliaConfig.Create;
  FContext := TMuseContext.Create(FApp, FConfig);
end;

procedure TTestMuses.TearDown;
begin
  FContext.Free;
  FConfig.Free;
  FApp.Free;
  FReg.Free;
  FLog.Free;
end;

function TTestMuses.Spy(const AName, ARequires: string): IMuse;
begin
  Result := TSpyMuse.Create(AName, ARequires, FLog);
end;

procedure TTestMuses.Load;
begin
  FReg.LoadAll(FContext);
end;

procedure TTestMuses.ExpectError(const AContains: string);
begin
  try
    Load;
    Fail('LoadAll accepted it');
  except
    on E: EMuseError do
      Check(Pos(AContains, E.Message) > 0, 'message was: ' + E.Message);
  end;
end;

function TTestMuses.Call(const APath: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
begin
  Req := TCastaliaRequest.Create('GET', APath);
  try
    Result := TCastaliaResponse.Create;
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
end;

procedure TTestMuses.NamesAreValidatedAndUnique;
  procedure Bad(const AName: string);
  begin
    try
      FReg.Add(Spy(AName));
      Fail('accepted "' + AName + '"');
    except
      on EMuseError do ;
    end;
  end;
begin
  Bad('');
  Bad('has space');
  Bad('dot.name');
  Bad(StringOfChar('a', 51));
  FReg.Add(Spy('Mailer'));
  FReg.Add(Spy('a_b-9'));
  Bad('mailer');                       { same ignoring case }
  CheckEquals(2, FReg.Count);
  Check(FReg.Has('MAILER'));
  Check(not FReg.Has('nope'));
  CheckEquals('Mailer', FReg.NameAt(0));
  try
    FReg.Add(nil);
    Fail('nil muse');
  except
    on EMuseError do ;
  end;
end;

procedure TTestMuses.RegisterThenBootInTheOrderAdded;
begin
  FReg.Add(Spy('one'));
  FReg.Add(Spy('two'));
  Load;
  CheckEquals('register:one,register:two,boot:one,boot:two', FLog.CommaText);
end;

procedure TTestMuses.RequirementsLoadFirst;
begin
  FReg.Add(Spy('admin', 'auth, mailer'));
  FReg.Add(Spy('mailer'));
  FReg.Add(Spy('auth', 'mailer'));
  Load;
  CheckEquals('register:mailer,register:auth,register:admin,boot:mailer,boot:auth,boot:admin',
    FLog.CommaText);
end;

procedure TTestMuses.MissingRequirementFailsBeforeAnythingRuns;
begin
  FReg.Add(Spy('first'));
  FReg.Add(Spy('admin', 'auth'));
  ExpectError('requires "auth", which is not installed');
  CheckEquals(0, FLog.Count, 'nothing ran');
  Check(not FReg.Loaded);
end;

procedure TTestMuses.CircleIsDetected;
begin
  FReg.Add(Spy('a', 'b'));
  FReg.Add(Spy('b', 'c'));
  FReg.Add(Spy('c', 'a'));
  ExpectError('circle');
  CheckEquals(0, FLog.Count);
end;

procedure TTestMuses.FailureNamesTheMuse;
var
  M: TSpyMuse;
begin
  M := TSpyMuse.Create('bad', '', FLog);
  M.FailRegister := True;
  FReg.Add(M);
  ExpectError('Muse "bad" failed to register: no register');
end;

procedure TTestMuses.LoadsOnlyOnce;
begin
  FReg.Add(Spy('one'));
  Load;
  Check(FReg.Loaded);
  ExpectError('already loaded');
  try
    FReg.Add(Spy('late'));
    Fail('added after loading');
  except
    on EMuseError do ;
  end;
  CheckEquals(2, FLog.Count, 'ran once');
end;

procedure TTestMuses.MuseAddsRoutesServicesAndReadsConfig;
var
  Res: TCastaliaResponse;
begin
  FConfig.SetValue('greeter.text', 'olá from config');
  FReg.Add(TGreeterMuse.Create);
  Load;
  Res := Call('/greet');
  try
    CheckEquals(200, Res.Status);
    CheckEquals('olá from config', Res.Body);
  finally
    Res.Free;
  end;
end;

procedure TTestMuses.BootSeesServicesOfLaterMuses;
var
  Reader: TReaderMuse;
  IReader: IMuse;
begin
  Reader := TReaderMuse.Create;
  IReader := Reader;
  FReg.Add(IReader);                 { added first, but boots after greeter registered }
  FReg.Add(TGreeterMuse.Create);
  Load;
  CheckEquals('hello', Reader.Seen);
end;

{ TTestMailerMuse }

function NewMessage: TMailMessage;
begin
  Result := TMailMessage.Create;
  Result.FromAddress := 'noreply@example.com';
  Result.AddTo('ana@example.com');
  Result.Subject := 'Hi';
  Result.Text := 'Body';
end;

procedure TTestMailerMuse.ProvidesTheMailerAndTheMailJob;
var
  App: TCastaliaApp;
  Reg: TMuseRegistry;
  Ctx: TMuseContext;
  Memory: TMemoryMailer;
  IMemory: IMailer;
  Store: IJobStore;
  Worker: IJobWorker;
  Found: IMailer;
  M: TMailMessage;
begin
  Memory := TMemoryMailer.Create;
  IMemory := Memory;
  Store := TMemoryJobStore.Create;
  Worker := TJobWorker.Create(Store);
  App := TCastaliaApp.Create(0);
  Reg := TMuseRegistry.Create;
  Ctx := TMuseContext.Create(App, nil);
  try
    App.Worker := Worker;
    Reg.Add(TMailerMuse.Create(IMemory));
    Reg.LoadAll(Ctx);
    Check(App.Container.Resolve(IMailer, Found), 'IMailer is in the container');
    Check(Found = IMemory, 'the one the muse was given');
    M := NewMessage;
    try
      QueueMail(Store, M);
    finally
      M.Free;
    end;
    CheckEquals(1, Worker.Work, 'the mail job has a handler');
    CheckEquals(1, Memory.Count);
    CheckEquals(0, Store.Failed);
  finally
    Ctx.Free;
    App.Worker := nil;
    Reg.Free;
    App.Free;
  end;
end;

procedure TTestMailerMuse.WithoutAWorkerOnlyTheMailerIsRegistered;
var
  App: TCastaliaApp;
  Reg: TMuseRegistry;
  Ctx: TMuseContext;
  Found: IMailer;
begin
  App := TCastaliaApp.Create(0);
  Reg := TMuseRegistry.Create;
  Ctx := TMuseContext.Create(App, nil);
  try
    Reg.Add(TMailerMuse.Create(TMemoryMailer.Create));
    Reg.LoadAll(Ctx);
    Check(App.Container.Resolve(IMailer, Found));
  finally
    Ctx.Free;
    Reg.Free;
    App.Free;
  end;
end;

procedure TTestMailerMuse.BuildsAnSmtpMailerFromConfigByDefault;
var
  App: TCastaliaApp;
  Reg: TMuseRegistry;
  Ctx: TMuseContext;
  Config: TCastaliaConfig;
  Lines: TStringList;
  Found: IMailer;
begin
  App := TCastaliaApp.Create(0);
  Reg := TMuseRegistry.Create;
  Config := TCastaliaConfig.Create;
  Lines := TStringList.Create;
  Lines.Add('mail.host=mail.example.test');
  Lines.Add('mail.from=app@example.test');
  Config.LoadFromStrings(Lines);
  Lines.Free;
  Ctx := TMuseContext.Create(App, Config);
  try
    Reg.Add(TMailerMuse.Create);
    Reg.LoadAll(Ctx);
    Check(App.Container.Resolve(IMailer, Found));
    Check(Found <> nil);
  finally
    Ctx.Free;
    Config.Free;
    Reg.Free;
    App.Free;
  end;
end;

initialization
  RegisterTest(TTestMailerMuse.Suite);
  RegisterTest(TTestMuses.Suite);

end.
