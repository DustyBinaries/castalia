unit TestMagister;

{ Magister: name handling, generated controller source, make:controller on disk,
  the route table printed by apps, and the route:list output parser. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, Windows, TestFramework, CastaliaHttp, CastaliaRouter, CastaliaController,
  CastaliaRouteList, CastaliaVersion, MagisterGenerators, MagisterProject, MagisterCommands;

type
  TListedController = class(TCastaliaController)
  published
    procedure Index;
    procedure Show;
  end;

  {$M+}
  TListedHandler = class
  published
    procedure Ping(Req: TCastaliaRequest; Res: TCastaliaResponse);
  public
    procedure Hidden(Req: TCastaliaRequest; Res: TCastaliaResponse);
  end;
  {$M-}

  TTestMagisterNames = class(TTestCase)
  published
    procedure BaseNameAcceptsAllSpellings;
    procedure BaseNameKeepsInnerCase;
    procedure BaseNameKeepsRealTNames;
    procedure BaseNameRejectsBadInput;
    procedure DerivedNames;
    procedure ValidIdentifiers;
    procedure MiddlewareNames;
    procedure ModelNames;
    procedure MigrationNames;
    procedure SeederNames;
  end;

  TTestMagisterSource = class(TTestCase)
  published
    procedure PlainControllerHasOnlyIndex;
    procedure ResourceControllerHasAllActionsAndId;
    procedure EveryActionHasABody;
    procedure RegistrationLines;
    procedure MiddlewareSourceShape;
    procedure MuseNames;
    procedure MuseSkeletonAndManifest;
    procedure MusesUnitListsTheMuses;
    procedure ModelSourceFromFields;
    procedure ModelSourceDefaultsToId;
    procedure ModelSourceOnlyUsesStringsUnitWhenNeeded;
    procedure FieldTypesAndAliases;
    procedure FieldNamesAreCapitalisedAndValidated;
    procedure BadFieldSpecs;
  end;

  TTestMakeController = class(TTestCase)
  private
    FDir: string;
    FOut: TStringList;
    function DirArg(const ASub: string = ''): string;
    function Run(const AArgs: string): Integer;
    function ReadFile(const AName: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure WritesTheFileAndPrintsTheRegistration;
    procedure ResourceFlag;
    procedure RefusesToOverwriteWithoutForce;
    procedure ForceOverwrites;
    procedure CreatesMissingFolder;
    procedure UsageErrors;
    procedure InvalidNameFailsWithoutWriting;
    procedure UnknownCommandAndHelp;
    procedure MakeMiddlewareWritesTheFile;
    procedure MakeMiddlewareHasNoResourceFlag;
    procedure MakeMiddlewareNeverOverwritesWithoutForce;
    procedure MakeMiddlewareRejectsBadNames;
    procedure MakeModelWritesTheFile;
    procedure MakeModelDefaultsAndFlags;
    procedure MakeModelBadFieldsWriteNothing;
    procedure MakeMigrationWritesTheFile;
    procedure MakeMigrationRejectsBadInput;
    procedure MigrateCommandsNeedAnApp;
    procedure MakeSeederWritesTheFile;
    procedure DbSeedNeedsAnApp;
  end;

  TTestMagisterProject = class(TTestCase)
  private
    FDir: string;
    FOldDir: string;
    FOut: TStringList;
    function Run(const AArgs: string): Integer;
    function Src: string;
    function ReadFile(const AName: string): string;
    procedure NewProject;
    procedure MakeSourceMuse(const AFolder, AName, AClass, ARequires: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AppNames;
    procedure StarterSource;
    procedure ProjectFileHoldsTheSettings;
    procedure FindsDelphi7;
    procedure BuildCommandLineShape;
    procedure NewWritesTheProject;
    procedure NewNeverOverwritesWithoutForce;
    procedure NewUsageAndBadInput;
    procedure BuildAndServeNeedAProject;
    procedure BuildAndServeBadOptions;
    procedure ServeWithoutBuildNeedsTheExe;
    procedure ScaffoldedProjectBuilds;
    procedure NewScaffoldsTheMusesUnit;
    procedure MakeMuseWritesFilesAndTheRegistryUnit;
    procedure MakeMuseRefusesOverwriteAndBadNames;
    procedure MuseListShowsVersionsAndMissingRequirements;
    procedure MuseInstallCopiesAFolder;
    procedure MuseInstallRejectsBrokenManifests;
    procedure MuseRemoveDeletesAndWarns;
    procedure MuseCommandsNeedAProject;
    procedure ProgramWithoutLoadMusesGetsAHint;
    procedure ProjectWithMusesBuilds;
  end;

  TTestRouteList = class(TTestCase)
  private
    FRouter: TCastaliaRouter;
    FHandler: TListedHandler;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TableListsEveryRouteInOrder;
    procedure ControllerRoutesShowControllerAndAction;
    procedure PlainHandlersShowClassAndMethod;
    procedure NamesAndGroupPrefixesAppear;
    procedure ColumnsAreAligned;
    procedure ExtractTableSkipsStartupNoise;
    procedure ExtractTableFailsWithoutHeader;
    procedure CapturedProcessOutput;
  end;

implementation

procedure TListedController.Index;
begin
end;

procedure TListedController.Show;
begin
end;

procedure TListedHandler.Ping(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
end;

procedure TListedHandler.Hidden(Req: TCastaliaRequest; Res: TCastaliaResponse);
begin
end;

{ TTestMagisterNames }

procedure TTestMagisterNames.BaseNameAcceptsAllSpellings;
begin
  CheckEquals('User', ControllerBaseName('user'));
  CheckEquals('User', ControllerBaseName('User'));
  CheckEquals('User', ControllerBaseName('UserController'));
  CheckEquals('User', ControllerBaseName('usercontroller'));
  CheckEquals('User', ControllerBaseName('TUserController'));
  CheckEquals('User', ControllerBaseName('  User  '));
end;

procedure TTestMagisterNames.BaseNameKeepsInnerCase;
begin
  CheckEquals('BlogPost', ControllerBaseName('blogPost'));
  CheckEquals('Blog_post2', ControllerBaseName('Blog_post2'));
end;

procedure TTestMagisterNames.BaseNameKeepsRealTNames;
begin
  { not a class name: no Controller suffix, so the T stays }
  CheckEquals('Todo', ControllerBaseName('Todo'));
  CheckEquals('Todo', ControllerBaseName('TodoController'));
  CheckEquals('Tag', ControllerBaseName('tag'));
end;

procedure TTestMagisterNames.BaseNameRejectsBadInput;
  procedure Rejects(const S: string);
  begin
    try
      ControllerBaseName(S);
      Fail('accepted "' + S + '"');
    except
      on EMagisterError do ;
    end;
  end;
begin
  Rejects('');
  Rejects('   ');
  Rejects('1User');
  Rejects('User Name');
  Rejects('..\evil');
  Rejects('a/b');
  Rejects('User.pas');
  Rejects('Usér');
end;

procedure TTestMagisterNames.DerivedNames;
begin
  CheckEquals('UserController', ControllerUnitName('User'));
  CheckEquals('TUserController', ControllerClassName('User'));
  CheckEquals('/blogpost', ControllerRoutePath('BlogPost'));
end;

procedure TTestMagisterNames.ValidIdentifiers;
begin
  Check(IsValidIdentifier('A'));
  Check(IsValidIdentifier('_x1'));
  Check(not IsValidIdentifier(''));
  Check(not IsValidIdentifier('1a'));
  Check(not IsValidIdentifier('a-b'));
end;

procedure TTestMagisterNames.MiddlewareNames;
begin
  CheckEquals('Auth', MiddlewareBaseName('auth'));
  CheckEquals('Auth', MiddlewareBaseName('AuthMiddleware'));
  CheckEquals('Auth', MiddlewareBaseName('TAuthMiddleware'));
  CheckEquals('Tenant', MiddlewareBaseName('tenantmiddleware'));
  CheckEquals('AuthMiddleware', MiddlewareUnitName('Auth'));
  CheckEquals('TAuthMiddleware', MiddlewareClassName('Auth'));
  try
    MiddlewareBaseName('a b');
    Fail('accepted a bad name');
  except
    on E: EMagisterError do
      Check(Pos('middleware name', E.Message) > 0, E.Message);
  end;
end;

procedure TTestMagisterNames.SeederNames;
begin
  CheckEquals('Post', SeederBaseName('post'));
  CheckEquals('Post', SeederBaseName('PostSeeder'));
  CheckEquals('Post', SeederBaseName('TPostSeeder'));
  CheckEquals('PostSeeder', SeederUnitName('Post'));
  CheckEquals('TPostSeeder', SeederClassName('Post'));
  CheckEquals('Seeds.Add(TPostSeeder.Create);', SeederRegistration('Post'));
  try
    SeederBaseName('a-b');
    Fail('a dash must raise');
  except
    on EMagisterError do ;
  end;
end;

procedure TTestMagisterNames.MigrationNames;
begin
  CheckEquals('CreatePostsTable', MigrationBaseName('create_posts_table'));
  CheckEquals('CreatePostsTable', MigrationBaseName('CreatePostsTable'));
  CheckEquals('CreatePostsTable', MigrationBaseName('TCreatePostsTableMigration'));
  CheckEquals('AddViewsToPosts', MigrationBaseName('add_views_to_posts'));
  CheckEquals('CreatePostsTableMigration', MigrationUnitName('CreatePostsTable'));
  CheckEquals('TCreatePostsTable', MigrationClassName('CreatePostsTable'));
  CheckEquals('create_posts_table', MigrationSnakeName('CreatePostsTable'));
  CheckEquals('Migrator.Add(TCreatePostsTable.Create);', MigrationRegistration('CreatePostsTable'));
  try
    MigrationBaseName('9lives');
    Fail('a leading digit must raise');
  except
    on EMagisterError do ;
  end;
  try
    MigrationBaseName('a b');
    Fail('a space must raise');
  except
    on EMagisterError do ;
  end;
end;

procedure TTestMagisterNames.ModelNames;
begin
  CheckEquals('User', ModelBaseName('user'));
  CheckEquals('User', ModelBaseName('UserModel'));
  CheckEquals('User', ModelBaseName('TUserModel'));
  CheckEquals('UserModel', ModelUnitName('User'));
  CheckEquals('TUser', ModelClassName('User'));
end;

{ TTestMagisterSource }

procedure TTestMagisterSource.MuseNames;
begin
  CheckEquals('Mailer', MuseBaseName('mailer'));
  CheckEquals('Mailer', MuseBaseName('MailerMuse'));
  CheckEquals('Mailer', MuseBaseName('TMailerMuse'));
  CheckEquals('BlogAdmin', MuseBaseName('blogAdmin'));
  CheckEquals('MailerMuse', MuseUnitName('Mailer'));
  CheckEquals('TMailerMuse', MuseClassName('Mailer'));
  CheckEquals('mailer', MuseName('Mailer'));
  CheckEquals('blog_admin', MuseName('BlogAdmin'));
  Check(ValidMuseName('a-b_9'));
  Check(not ValidMuseName(''));
  Check(not ValidMuseName('a b'));
  Check(not ValidMuseName('a.b'));
  Check(not ValidMuseName(StringOfChar('a', 51)));
  try
    MuseBaseName('1bad');
    Fail('bad identifier');
  except
    on EMagisterError do ;
  end;
end;

procedure TTestMagisterSource.MuseSkeletonAndManifest;
var
  S, M: string;
begin
  S := MuseSource('Mailer');
  Check(Pos('unit MailerMuse;', S) = 1, S);
  Check(Pos('TMailerMuse = class(TCastaliaMuse)', S) > 0, S);
  Check(Pos('function TMailerMuse.Name: TCString;', S) > 0, S);
  Check(Pos('Result := ''mailer'';', S) > 0, S);
  Check(Pos('procedure TMailerMuse.Register(AContext: TMuseContext);', S) > 0, S);
  Check(Pos('procedure TMailerMuse.Boot(AContext: TMuseContext);', S) > 0, S);
  Check(Pos(#13#10, S) > 0, 'CRLF');
  M := MuseManifestSource('BlogAdmin');
  Check(Pos('name=blog_admin', M) > 0, M);
  Check(Pos('unit=BlogAdminMuse', M) > 0, M);
  Check(Pos('class=TBlogAdminMuse', M) > 0, M);
  Check(Pos('requires=', M) > 0, M);
end;

procedure TTestMagisterSource.MusesUnitListsTheMuses;
var
  U, C: TStringList;
  S: string;
begin
  S := MusesUnitSource(nil, nil);
  Check(Pos('unit Muses;', S) = 1, S);
  Check(Pos('procedure LoadMuses(AApp: TCastaliaApp; AConfig: TCastaliaConfig);', S) > 0, S);
  Check(Pos('Registry.Add', S) = 0, 'no muses');
  Check(Pos('  Registry.Free;', S) > 0, 'freed at the end');
  U := TStringList.Create;
  C := TStringList.Create;
  try
    U.Add('AuthMuse'); C.Add('TAuthMuse');
    U.Add('MailerMuse'); C.Add('TMailerMuse');
    S := MusesUnitSource(U, C);
  finally
    C.Free;
    U.Free;
  end;
  Check(Pos('  AuthMuse,' + #13#10 + '  MailerMuse;', S) > 0, S);
  Check(Pos('Registry.Add(TAuthMuse.Create);', S) > 0, S);
  Check(Pos('Registry.Add(TMailerMuse.Create);', S) > 0, S);
end;

procedure TTestMagisterSource.PlainControllerHasOnlyIndex;
var
  S: string;
begin
  S := ControllerSource('User', False);
  Check(Pos('unit UserController;', S) = 1, 'unit line');
  Check(Pos('TUserController = class(TCastaliaController)', S) > 0, 'class');
  Check(Pos('procedure Index;', S) > 0, 'Index declared');
  Check(Pos('procedure Show;', S) = 0, 'no Show');
  Check(Pos('property Id', S) = 0, 'no Id');
  Check(Pos('procedure TUserController.Index;', S) > 0, 'Index body');
  Check(Pos(#13#10'end.' + #13#10, S) > 0, 'ends with end.');
end;

procedure TTestMagisterSource.ResourceControllerHasAllActionsAndId;
var
  S: string;
  I: Integer;
const
  Actions: array[0..4] of string = ('Index', 'Show', 'Store', 'Update', 'Delete');
begin
  S := ControllerSource('Order', True);
  Check(Pos('property Id: Integer', S) > 0, 'Id property');
  for I := 0 to 4 do
  begin
    Check(Pos('    procedure ' + Actions[I] + ';', S) > 0, Actions[I] + ' declared');
    Check(Pos('procedure TOrderController.' + Actions[I] + ';', S) > 0, Actions[I] + ' body');
  end;
end;

procedure TTestMagisterSource.EveryActionHasABody;
var
  S: string;
  P, Count: Integer;
begin
  S := ControllerSource('Order', True);
  Count := 0;
  P := Pos('begin' + #13#10, S);
  while P > 0 do
  begin
    Inc(Count);
    Delete(S, 1, P + 4);
    P := Pos('begin' + #13#10, S);
  end;
  CheckEquals(5, Count, 'five begin..end bodies');
end;

procedure TTestMagisterSource.RegistrationLines;
begin
  CheckEquals('Router.Resource(''/user'', TUserController);',
    ControllerRegistration('User', True));
  CheckEquals('Router.Get(''/user'', TUserController, ''Index'');',
    ControllerRegistration('User', False));
end;

procedure TTestMagisterSource.MiddlewareSourceShape;
var
  S: string;
begin
  S := MiddlewareSource('Auth');
  Check(Pos('unit AuthMiddleware;', S) = 1, 'unit line');
  Check(Pos('TAuthMiddleware = class' + #13#10, S) > 0, 'plain class');
  Check(Pos('TCastaliaController', S) = 0, 'not a controller');
  Check(Pos('procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;' + #13#10 +
    '      var Proceed: Boolean);', S) > 0, 'TMiddlewareProc signature');
  Check(Pos('procedure TAuthMiddleware.Handle(', S) > 0, 'body');
  Check(Pos(#13#10'end.' + #13#10, S) > 0, 'ends with end.');
  CheckEquals('Auth := TAuthMiddleware.Create;   { free it when the app stops }' + #13#10 +
    'Router.Use(Auth.Handle);', MiddlewareRegistration('Auth'));
end;

procedure TTestMagisterSource.ModelSourceFromFields;
var
  F: TStringList;
  S: string;
begin
  F := TStringList.Create;
  try
    ParseModelFields('name:string,age:int', F);
    S := ModelSource('User', F);
  finally
    F.Free;
  end;
  Check(Pos('unit UserModel;', S) = 1, 'unit line');
  Check(Pos('  CastaliaModel, CastaliaStrings;', S) > 0, 'uses');
  Check(Pos('{$M+}', S) > 0, 'RTTI on');
  Check(Pos('TUser = class(TCastaliaModel)', S) > 0, 'class');
  Check(Pos('    property Id: Integer read FId write FId;', S) > 0, 'key added');
  Check(Pos('    FName: TCString;', S) > 0, 'private field');
  Check(Pos('    property Name: TCString read FName write FName;', S) > 0, 'property');
  Check(Pos('    property Age: Integer read FAge write FAge;', S) > 0, 'second property');
  Check(Pos('  published' + #13#10 + '    property Id', S) > 0, 'properties are published');
  Check(Pos(#13#10'end.' + #13#10, S) > 0, 'ends with end.');
end;

procedure TTestMagisterSource.ModelSourceDefaultsToId;
var
  F: TStringList;
  S: string;
begin
  F := TStringList.Create;
  try
    ParseModelFields('', F);
    CheckEquals(0, F.Count);
    S := ModelSource('Tag', F);
  finally
    F.Free;
  end;
  Check(Pos('    property Id: Integer read FId write FId;', S) > 0, S);
end;

procedure TTestMagisterSource.ModelSourceOnlyUsesStringsUnitWhenNeeded;
var
  F: TStringList;
  S: string;
begin
  F := TStringList.Create;
  try
    ParseModelFields('age:int,paid:bool', F);
    S := ModelSource('Order', F);
  finally
    F.Free;
  end;
  Check(Pos('CastaliaStrings', S) = 0, 'no TCString field, no unit');
  Check(Pos('  CastaliaModel;', S) > 0);
end;

procedure TTestMagisterSource.FieldTypesAndAliases;
var
  F: TStringList;
begin
  F := TStringList.Create;
  try
    ParseModelFields('a:string,b:STR,c:text,d,e:int,f:Integer,g:int64,h:bigint,' +
      'i:bool,j:boolean,k:float,l:double,m:real,n:date,o:datetime,p:currency,q:money', F);
    CheckEquals(17, F.Count);
    CheckEquals('TCString', F.Values['A']);
    CheckEquals('TCString', F.Values['B']);
    CheckEquals('TCString', F.Values['C']);
    CheckEquals('TCString', F.Values['D'], 'no type means string');
    CheckEquals('Integer', F.Values['E']);
    CheckEquals('Integer', F.Values['F']);
    CheckEquals('Int64', F.Values['G']);
    CheckEquals('Int64', F.Values['H']);
    CheckEquals('Boolean', F.Values['I']);
    CheckEquals('Boolean', F.Values['J']);
    CheckEquals('Double', F.Values['K']);
    CheckEquals('Double', F.Values['L']);
    CheckEquals('Double', F.Values['M']);
    CheckEquals('TDateTime', F.Values['N']);
    CheckEquals('TDateTime', F.Values['O']);
    CheckEquals('Currency', F.Values['P']);
    CheckEquals('Currency', F.Values['Q']);
  finally
    F.Free;
  end;
end;

procedure TTestMagisterSource.FieldNamesAreCapitalisedAndValidated;
var
  F: TStringList;
begin
  F := TStringList.Create;
  try
    ParseModelFields(' first_name : string , zipCode:int ', F);
    CheckEquals('First_name=TCString', F[0]);
    CheckEquals('ZipCode=Integer', F[1]);
  finally
    F.Free;
  end;
end;

procedure TTestMagisterSource.BadFieldSpecs;
var
  F: TStringList;
  procedure Rejects(const ASpec, AWhat: string);
  begin
    try
      ParseModelFields(ASpec, F);
      Fail('accepted "' + ASpec + '" (' + AWhat + ')');
    except
      on E: EMagisterError do
        Check(Pos(AWhat, E.Message) > 0, ASpec + ' -> ' + E.Message);
    end;
  end;
begin
  F := TStringList.Create;
  try
    Rejects('a,,b', 'empty field');
    Rejects('a,', 'empty field');
    Rejects('1a', 'not a valid field name');
    Rejects('a b:int', 'not a valid field name');
    Rejects(':int', 'not a valid field name');
    Rejects('end:int', 'reserved word');
    Rejects('label', 'reserved word');
    Rejects('Class', 'reserved word');
    Rejects('free', 'hide a member');
    Rejects('ClassName:string', 'hide a member');
    Rejects('a:int,A:string', 'listed twice');
    Rejects('a:blob', 'Unknown type');
    Rejects('a:', 'Unknown type');
  finally
    F.Free;
  end;
end;

{ TTestMakeController }

procedure TTestMakeController.SetUp;
begin
  FOut := TStringList.Create;
  FDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) +
    'magister-test-' + IntToStr(GetCurrentProcessId);
  ForceDirectories(FDir);
end;

procedure TTestMakeController.TearDown;
var
  SR: TSearchRec;
begin
  if FindFirst(FDir + '\*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Attr and faDirectory) = 0 then SysUtils.DeleteFile(FDir + '\' + SR.Name);
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
  RemoveDir(FDir + '\sub');
  RemoveDir(FDir);
  FOut.Free;
end;

function TTestMakeController.DirArg(const ASub: string): string;
begin
  Result := '"--dir=' + FDir + ASub + '"';
end;

function TTestMakeController.Run(const AArgs: string): Integer;
var
  A: TStringList;
begin
  A := TStringList.Create;
  try
    A.Delimiter := ' ';
    A.DelimitedText := AArgs;
    FOut.Clear;
    Result := RunCommand(A, FOut);
  finally
    A.Free;
  end;
end;

function TTestMakeController.ReadFile(const AName: string): string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(FDir + '\' + AName);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

procedure TTestMakeController.WritesTheFileAndPrintsTheRegistration;
begin
  CheckEquals(0, Run('make:controller user ' + DirArg), FOut.Text);
  Check(FileExists(FDir + '\UserController.pas'), 'file written');
  Check(Pos('unit UserController;', ReadFile('UserController.pas')) = 1);
  Check(Pos('UserController.pas', FOut.Text) > 0, 'path reported');
  Check(Pos('Router.Get(''/user'', TUserController, ''Index'');', FOut.Text) > 0,
    'registration hint');
end;

procedure TTestMakeController.ResourceFlag;
begin
  CheckEquals(0, Run('make:controller Order -r ' + DirArg), FOut.Text);
  Check(Pos('procedure Delete;', ReadFile('OrderController.pas')) > 0);
  Check(Pos('Router.Resource(''/order'', TOrderController);', FOut.Text) > 0);
  CheckEquals(0, Run('make:controller Item --resource ' + DirArg), FOut.Text);
  Check(Pos('procedure Show;', ReadFile('ItemController.pas')) > 0);
end;

procedure TTestMakeController.RefusesToOverwriteWithoutForce;
var
  Before: string;
begin
  CheckEquals(0, Run('make:controller User ' + DirArg));
  Before := ReadFile('UserController.pas');
  CheckEquals(1, Run('make:controller User --resource ' + DirArg));
  Check(Pos('already exists', FOut.Text) > 0, FOut.Text);
  CheckEquals(Before, ReadFile('UserController.pas'), 'file untouched');
end;

procedure TTestMakeController.ForceOverwrites;
begin
  CheckEquals(0, Run('make:controller User ' + DirArg));
  CheckEquals(0, Run('make:controller User --resource --force ' + DirArg), FOut.Text);
  Check(Pos('procedure Delete;', ReadFile('UserController.pas')) > 0);
end;

procedure TTestMakeController.CreatesMissingFolder;
begin
  CheckEquals(0, Run('make:controller User ' + DirArg('\sub')), FOut.Text);
  Check(FileExists(FDir + '\sub\UserController.pas'));
  SysUtils.DeleteFile(FDir + '\sub\UserController.pas');
end;

procedure TTestMakeController.UsageErrors;
begin
  CheckEquals(2, Run('make:controller'), 'no name');
  CheckEquals(2, Run('make:controller A B ' + DirArg), 'two names');
  CheckEquals(2, Run('make:controller A --bogus ' + DirArg), 'unknown flag');
  CheckEquals(2, Run('make:controller A --dir='), 'empty dir');
  Check(not FileExists(FDir + '\AController.pas'), 'nothing written on usage errors');
end;

procedure TTestMakeController.InvalidNameFailsWithoutWriting;
begin
  CheckEquals(1, Run('make:controller 1bad ' + DirArg));
  Check(Pos('not a valid controller name', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('make:controller ..\x ' + DirArg));
  Check(not FileExists(FDir + '\1badController.pas'), 'nothing written');
end;

procedure TTestMakeController.UnknownCommandAndHelp;
begin
  CheckEquals(2, Run('frobnicate'));
  Check(Pos('Unknown command', FOut.Text) > 0);
  CheckEquals(0, Run('--version'));
  CheckEquals('Castalia ' + CastaliaRelease, Trim(FOut.Text));
  CheckEquals(0, Run('help'));
  Check(Pos(CastaliaRelease, FOut.Text) > 0, 'help shows the version');
  Check(Pos('route:list', FOut.Text) > 0);
  Check(Pos('make:controller', FOut.Text) > 0);
  Check(Pos('make:middleware', FOut.Text) > 0);
  Check(Pos('make:model', FOut.Text) > 0);
  CheckEquals(0, Run(''), 'no arguments shows usage');
end;

procedure TTestMakeController.MakeMiddlewareWritesTheFile;
begin
  CheckEquals(0, Run('make:middleware auth ' + DirArg), FOut.Text);
  Check(FileExists(FDir + '\AuthMiddleware.pas'), 'file written');
  Check(Pos('unit AuthMiddleware;', ReadFile('AuthMiddleware.pas')) = 1);
  Check(Pos('Router.Use(Auth.Handle);', FOut.Text) > 0, FOut.Text);
  Check(Pos('Auth := TAuthMiddleware.Create;', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.MakeMiddlewareHasNoResourceFlag;
begin
  CheckEquals(2, Run('make:middleware auth --resource ' + DirArg));
  Check(Pos('unknown or incomplete option', FOut.Text) > 0, FOut.Text);
  Check(not FileExists(FDir + '\AuthMiddleware.pas'));
  CheckEquals(2, Run('make:middleware'), 'no name');
  Check(Pos('middleware name is required', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.MakeMiddlewareNeverOverwritesWithoutForce;
var
  Before: string;
begin
  CheckEquals(0, Run('make:middleware Auth ' + DirArg));
  Before := ReadFile('AuthMiddleware.pas');
  CheckEquals(1, Run('make:middleware Auth ' + DirArg));
  Check(Pos('already exists', FOut.Text) > 0, FOut.Text);
  CheckEquals(0, Run('make:middleware Auth --force ' + DirArg), FOut.Text);
  CheckEquals(Before, ReadFile('AuthMiddleware.pas'));
end;

procedure TTestMakeController.MakeMiddlewareRejectsBadNames;
begin
  CheckEquals(1, Run('make:middleware ..\x ' + DirArg));
  Check(Pos('not a valid middleware name', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('make:middleware 9lives ' + DirArg));
end;

procedure TTestMakeController.MakeModelWritesTheFile;
begin
  CheckEquals(0, Run('make:model user --fields=name:string,age:int ' + DirArg), FOut.Text);
  Check(FileExists(FDir + '\UserModel.pas'), 'file written');
  Check(Pos('TUser = class(TCastaliaModel)', ReadFile('UserModel.pas')) > 0);
  Check(Pos('property Age: Integer', ReadFile('UserModel.pas')) > 0);
  Check(Pos('UserModel', FOut.Text) > 0, FOut.Text);
  Check(Pos('Bind(Model', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.MakeModelDefaultsAndFlags;
begin
  CheckEquals(0, Run('make:model TagModel ' + DirArg), FOut.Text);
  Check(Pos('property Id: Integer', ReadFile('TagModel.pas')) > 0);
  CheckEquals(1, Run('make:model Tag ' + DirArg), 'exists');
  CheckEquals(0, Run('make:model Tag --force --fields=title ' + DirArg), FOut.Text);
  Check(Pos('property Title: TCString', ReadFile('TagModel.pas')) > 0);
  CheckEquals(2, Run('make:model Tag --resource ' + DirArg), '--resource is for controllers');
  CheckEquals(2, Run('make:model Tag --fields= ' + DirArg), 'empty --fields');
  CheckEquals(2, Run('make:controller Tag --fields=a ' + DirArg), '--fields is for models');
  CheckEquals(2, Run('make:model'), 'no name');
  Check(Pos('model name is required', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.MakeModelBadFieldsWriteNothing;
begin
  CheckEquals(1, Run('make:model Bad --fields=end:int ' + DirArg));
  Check(Pos('reserved word', FOut.Text) > 0, FOut.Text);
  Check(not FileExists(FDir + '\BadModel.pas'), 'nothing written');
  CheckEquals(1, Run('make:model ..\x ' + DirArg));
  Check(Pos('not a valid model name', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.MakeMigrationWritesTheFile;
var
  Src: string;
begin
  CheckEquals(0, Run('make:migration create_posts_table ' + DirArg), FOut.Text);
  Check(FileExists(FDir + '\CreatePostsTableMigration.pas'), 'file written');
  Src := ReadFile('CreatePostsTableMigration.pas');
  Check(Pos('unit CreatePostsTableMigration;', Src) > 0);
  Check(Pos('TCreatePostsTable = class(TMigration)', Src) > 0);
  Check(Pos('_create_posts_table''', Src) > 0, 'name ends with the snake case name');
  Check(Pos('Result := ''20', Src) > 0, 'date stamp');
  Check(Pos('Migrator.Add(TCreatePostsTable.Create);', FOut.Text) > 0, FOut.Text);
  Check(Pos('magister migrate', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('make:migration CreatePostsTable ' + DirArg), 'same unit name exists');
  Check(Pos('already exists', FOut.Text) > 0, FOut.Text);
  CheckEquals(0, Run('make:migration CreatePostsTable --force ' + DirArg), FOut.Text);
end;

procedure TTestMakeController.MakeMigrationRejectsBadInput;
begin
  CheckEquals(1, Run('make:migration ..\x ' + DirArg));
  Check(Pos('not a valid migration name', FOut.Text) > 0, FOut.Text);
  CheckEquals(2, Run('make:migration'), 'no name');
  Check(Pos('migration name is required', FOut.Text) > 0, FOut.Text);
  CheckEquals(2, Run('make:migration a --resource ' + DirArg));
  CheckEquals(2, Run('make:migration a --fields=x ' + DirArg));
end;

procedure TTestMakeController.MigrateCommandsNeedAnApp;
begin
  CheckEquals(1, Run('migrate ' + FDir + '\nope.exe'));
  Check(Pos('does not exist', FOut.Text) > 0, FOut.Text);
  CheckEquals(2, Run('migrate --steps=2'), '--steps is for rollback only');
  CheckEquals(2, Run('migrate:rollback --steps=0 x.exe'), 'steps must be positive');
  CheckEquals(2, Run('migrate:status a.exe b.exe'), 'two apps');
  Check(Pos('unexpected argument', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.MakeSeederWritesTheFile;
var
  Src: string;
begin
  CheckEquals(0, Run('make:seeder post ' + DirArg), FOut.Text);
  Check(FileExists(FDir + '\PostSeeder.pas'), 'file written');
  Src := ReadFile('PostSeeder.pas');
  Check(Pos('unit PostSeeder;', Src) = 1, 'unit line');
  Check(Pos('TPostSeeder = class(TSeeder)', Src) > 0, 'class');
  Check(Pos('Result := ''PostSeeder'';', Src) > 0, 'name');
  Check(Pos('procedure TPostSeeder.Run(const ADb: IConnection);', Src) > 0, 'run');
  Check(Pos('Seeds.Add(TPostSeeder.Create);', FOut.Text) > 0, FOut.Text);
  Check(Pos('magister db:seed --class=PostSeeder', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('make:seeder PostSeeder ' + DirArg), 'exists');
  CheckEquals(1, Run('make:seeder ..\x ' + DirArg));
  Check(Pos('not a valid seeder name', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMakeController.DbSeedNeedsAnApp;
begin
  CheckEquals(1, Run('db:seed ' + FDir + '\nope.exe'));
  Check(Pos('does not exist', FOut.Text) > 0, FOut.Text);
  CheckEquals(2, Run('db:seed --steps=2'), '--steps is not a seed option');
  CheckEquals(2, Run('db:seed --class=bad-name x.exe'), 'class must be a plain name');
  CheckEquals(2, Run('db:seed --class=A b.exe c.exe'), 'two apps');
end;

{ TTestRouteList }

procedure TTestRouteList.SetUp;
begin
  FRouter := TCastaliaRouter.Create;
  FHandler := TListedHandler.Create;
end;

procedure TTestRouteList.TearDown;
begin
  FHandler.Free;
  FRouter.Free;
end;

function TableLines(const S: string): TStringList;
begin
  Result := TStringList.Create;
  Result.Text := S;
end;

procedure TTestRouteList.TableListsEveryRouteInOrder;
var
  L: TStringList;
begin
  FRouter.Get('/a', TListedController, 'Index');
  FRouter.Post('/b', TListedController, 'Show');
  L := TableLines(FormatRouteTable(FRouter));
  try
    CheckEquals(3, L.Count, 'header + 2 routes');
    Check(Pos('METHOD', L[0]) = 1);
    Check(Pos('GET', L[1]) = 1);
    Check(Pos('POST', L[2]) = 1);
  finally
    L.Free;
  end;
end;

procedure TTestRouteList.ControllerRoutesShowControllerAndAction;
begin
  FRouter.Resource('/items', TListedController, 'items');
  Check(Pos('TListedController@Index', FormatRouteTable(FRouter)) > 0);
  Check(Pos('TListedController@Show', FormatRouteTable(FRouter)) > 0);
  CheckEquals('TListedController@Index', DescribeRouteHandler(FRouter.RouteAt(0)));
end;

procedure TTestRouteList.PlainHandlersShowClassAndMethod;
begin
  FRouter.Get('/ping', FHandler.Ping);
  FRouter.Get('/hidden', FHandler.Hidden);
  CheckEquals('TListedHandler.Ping', DescribeRouteHandler(FRouter.RouteAt(0)));
  CheckEquals('TListedHandler', DescribeRouteHandler(FRouter.RouteAt(1)),
    'unpublished method has no RTTI name');
end;

procedure TTestRouteList.NamesAndGroupPrefixesAppear;
var
  T: string;
begin
  FRouter.Group('/api');
  FRouter.Get('/users/:id(int)', TListedController, 'Show').Named('users.show');
  FRouter.EndGroup;
  T := FormatRouteTable(FRouter);
  Check(Pos('/api/users/:id(int)', T) > 0, T);
  Check(Pos('users.show', T) > 0, T);
end;

procedure TTestRouteList.ColumnsAreAligned;
var
  L: TStringList;
  Col: Integer;
begin
  FRouter.Get('/a', TListedController, 'Index').Named('x');
  FRouter.Delete('/a/very/long/path/:id', TListedController, 'Show');
  L := TableLines(FormatRouteTable(FRouter));
  try
    Col := Pos('NAME', L[0]);
    Check(Col > 0);
    CheckEquals('x', Trim(Copy(L[1], Col, 4)), 'name starts under the NAME header');
    CheckEquals('TListedController@Show', Trim(Copy(L[2], Pos('ACTION', L[0]), 100)));
    CheckEquals('TListedController@Index', Trim(Copy(L[1], Pos('ACTION', L[0]), 100)));
  finally
    L.Free;
  end;
end;

procedure TTestRouteList.ExtractTableSkipsStartupNoise;
var
  Raw, Table: TStringList;
begin
  Raw := TStringList.Create;
  Table := TStringList.Create;
  try
    Raw.Text := 'WARNING: dev key'#13#10'Sign in as "admin"'#13#10 +
      'METHOD  URI  NAME  ACTION'#13#10'GET     /a        T@Index';
    Check(ExtractRouteTable(Raw, Table));
    CheckEquals(2, Table.Count);
    Check(Pos('METHOD', Table[0]) = 1);
  finally
    Table.Free;
    Raw.Free;
  end;
end;

procedure TTestRouteList.ExtractTableFailsWithoutHeader;
var
  Raw, Table: TStringList;
begin
  Raw := TStringList.Create;
  Table := TStringList.Create;
  try
    Raw.Text := 'listening on 8080';
    Check(not ExtractRouteTable(Raw, Table));
    CheckEquals(0, Table.Count);
  finally
    Table.Free;
    Raw.Free;
  end;
end;

procedure TTestRouteList.CapturedProcessOutput;
var
  Raw: TStringList;
  Code: Cardinal;
begin
  Raw := TStringList.Create;
  try
    Code := RunCaptured('cmd.exe /c "echo hello&& exit 3"', Raw);
    CheckEquals(3, Integer(Code), 'exit code');
    CheckEquals('hello', Trim(Raw.Text));
    try
      RunCaptured('C:\definitely\not\here.exe', Raw);
      Fail('expected EMagisterError');
    except
      on EMagisterError do ;
    end;
  finally
    Raw.Free;
  end;
end;

{ TTestMagisterProject }

procedure RemoveTree(const ADir: string);
var
  SR: TSearchRec;
begin
  if FindFirst(ADir + '\*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then RemoveTree(ADir + '\' + SR.Name)
      else SysUtils.DeleteFile(ADir + '\' + SR.Name);
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
  RemoveDir(ADir);
end;

procedure TTestMagisterProject.SetUp;
begin
  FOut := TStringList.Create;
  FOldDir := GetCurrentDir;
  FDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) +
    'magister-proj-' + IntToStr(GetCurrentProcessId);
  ForceDirectories(FDir);
end;

procedure TTestMagisterProject.TearDown;
begin
  SetCurrentDir(FOldDir);
  RemoveTree(FDir);
  FOut.Free;
end;

function TTestMagisterProject.Src: string;
begin
  Result := ExpandFileName(FOldDir + '\..\src');
end;

function TTestMagisterProject.Run(const AArgs: string): Integer;
var
  Args: TStringList;
begin
  Args := TStringList.Create;
  try
    Args.CommaText := StringReplace(AArgs, ' ', ',', [rfReplaceAll]);
    FOut.Clear;
    Result := RunCommand(Args, FOut);
  finally
    Args.Free;
  end;
end;

function TTestMagisterProject.ReadFile(const AName: string): string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(AName);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

function WriteText(const AFileName, AText: string): Boolean;
var
  L: TStringList;
begin
  ForceDirectories(ExtractFilePath(AFileName));
  L := TStringList.Create;
  try
    L.Text := AText;
    L.SaveToFile(AFileName);
  finally
    L.Free;
  end;
  Result := True;
end;

procedure TTestMagisterProject.NewProject;
begin
  CheckEquals(0, Run('new Shop --dir=' + FDir + ' --castalia=' + Src));
  SetCurrentDir(FDir + '\Shop');
end;

{ A folder with muse.ini and the unit, like one found on the web. }
procedure TTestMagisterProject.MakeSourceMuse(const AFolder, AName, AClass, ARequires: string);
begin
  WriteText(FDir + '\' + AFolder + '\muse.ini',
    '[muse]'#13#10'name=' + AName + #13#10'version=1.2.3'#13#10'description=Does things'#13#10 +
    'unit=' + AClass + 'Unit'#13#10'class=T' + AClass + #13#10'requires=' + ARequires + #13#10);
  WriteText(FDir + '\' + AFolder + '\' + AClass + 'Unit.pas',
    'unit ' + AClass + 'Unit; interface implementation end.');
  WriteText(FDir + '\' + AFolder + '\assets\style.css', 'body {}');
end;

procedure TTestMagisterProject.AppNames;
var
  Bad: array[0..5] of string;
  I: Integer;
begin
  CheckEquals('Shop', AppBaseName('shop'));
  CheckEquals('MyApp', AppBaseName(' myApp '));
  CheckEquals('App_2', AppBaseName('App_2'));
  Bad[0] := ''; Bad[1] := 'my-app'; Bad[2] := '1app'; Bad[3] := 'a b';
  Bad[4] := 'SysUtils'; Bad[5] := 'castaliaapp';
  for I := 0 to 5 do
  begin
    try
      AppBaseName(Bad[I]);
      Fail('"' + Bad[I] + '" should be refused');
    except
      on EMagisterError do ;
    end;
  end;
end;

procedure TTestMagisterProject.StarterSource;
var
  S: string;
begin
  S := ProjectSource('Shop');
  Check(Pos('program Shop;', S) = 1, 'program line');
  Check(Pos('TShopPages = class', S) > 0, 'pages class');
  Check(Pos('Config.LoadFromFile(''shop.ini'')', S) > 0, 'config file');
  Check(Pos('RunRouteListCommand(App.Router)', S) > 0, 'route list hook');
  Check(Pos('App.Router.Get(''/health'', App.Health)', S) > 0, 'health route');
  Check(Pos('{$APPTYPE CONSOLE}', S) > 0, 'console');
  Check(Pos(#13#10, S) > 0, 'CRLF');
  Check(Pos('port=8080', ProjectConfigSource('Shop')) > 0, 'ini port');
end;

procedure TTestMagisterProject.ProjectFileHoldsTheSettings;
var
  S: string;
begin
  S := ProjectFileSource('Shop', '..\..\src');
  Check(Pos('[project]', S) > 0, 'section');
  Check(Pos('app=Shop', S) > 0, 'app');
  Check(Pos('castalia=..\..\src', S) > 0, 'castalia');
  Check(Pos('[paths]', S) > 0, 'paths');
end;

procedure TTestMagisterProject.FindsDelphi7;
var
  Dcc: string;
begin
  Dcc := FindDelphi7Compiler;
  if Dcc <> '' then
    Check(FileExists(Dcc), 'the path it returns exists: ' + Dcc);     { '' = not installed }
end;

procedure TTestMagisterProject.BuildCommandLineShape;
var
  S: TBuildSettings;
begin
  S.Compiler := 'C:\D7\Bin\dcc32.exe';
  S.ProjectFile := 'Shop.dpr';
  S.OutputDir := 'build';
  S.UnitPaths := 'C:\c\src;C:\indy';
  S.IncludePaths := '';
  CheckEquals('"C:\D7\Bin\dcc32.exe" -Q -N"build" -E"build" -U"C:\c\src;C:\indy" "Shop.dpr"',
    BuildCommandLine(S));
  S.IncludePaths := 'C:\inc';
  CheckEquals('"C:\D7\Bin\dcc32.exe" -Q -N"build" -E"build" -U"C:\c\src;C:\indy" ' +
    '-I"C:\inc" "Shop.dpr"', BuildCommandLine(S));
  S.UnitPaths := '';
  Check(Pos(' -U', BuildCommandLine(S)) = 0, 'no -U without paths');
end;

procedure TTestMagisterProject.NewWritesTheProject;
var
  Ini: string;
begin
  CheckEquals(0, Run('new Shop --dir=' + FDir + ' --castalia=' + Src), FOut.Text);
  Check(FileExists(FDir + '\Shop\Shop.dpr'), 'dpr');
  Check(FileExists(FDir + '\Shop\shop.ini'), 'ini');
  Check(FileExists(FDir + '\Shop\.gitignore'), 'gitignore');
  Ini := ReadFile(FDir + '\Shop\magister.ini');
  Check(Pos('app=Shop', Ini) > 0, 'app');
  Check(Pos('castalia=' + Src, Ini) > 0, 'castalia (too far up for a relative path)');
  Check(Pos('program Shop;', ReadFile(FDir + '\Shop\Shop.dpr')) = 1, 'dpr content');
  Check(Pos('magister serve', FOut.Text) > 0, 'prints the next step');

  { a project close to the framework gets a relative path }
  ForceDirectories(FDir + '\fw\src');
  FileClose(FileCreate(FDir + '\fw\src\Castalia.inc'));
  CheckEquals(0, Run('new Near --dir=' + FDir + ' --castalia=' + FDir + '\fw\src'), FOut.Text);
  Check(Pos('castalia=..\fw\src', ReadFile(FDir + '\Near\magister.ini')) > 0, 'relative');
end;

procedure TTestMagisterProject.NewNeverOverwritesWithoutForce;
var
  Before: string;
begin
  CheckEquals(0, Run('new Shop --dir=' + FDir + ' --castalia=' + Src));
  Before := ReadFile(FDir + '\Shop\shop.ini');
  with TStringList.Create do
  try
    Text := 'edited';
    SaveToFile(FDir + '\Shop\shop.ini');
  finally
    Free;
  end;
  CheckEquals(1, Run('new Shop --dir=' + FDir + ' --castalia=' + Src), 'second run');
  Check(Pos('already exists', FOut.Text) > 0, FOut.Text);
  CheckEquals('edited', Trim(ReadFile(FDir + '\Shop\shop.ini')), 'left alone');
  CheckEquals(0, Run('new Shop --dir=' + FDir + ' --castalia=' + Src + ' --force'), 'forced');
  CheckEquals(Before, ReadFile(FDir + '\Shop\shop.ini'), 'rewritten');
end;

procedure TTestMagisterProject.NewUsageAndBadInput;
begin
  CheckEquals(2, Run('new'), 'no name');
  CheckEquals(2, Run('new my-app --dir=' + FDir), 'bad name');
  Check(not DirectoryExists(FDir + '\my-app'), 'nothing written');
  CheckEquals(2, Run('new A B --dir=' + FDir), 'two names');
  CheckEquals(2, Run('new Shop --bogus'), 'unknown option');
  CheckEquals(2, Run('new Shop --dir='), 'empty option value');
  ForceDirectories(FDir + '\empty');
  CheckEquals(1, Run('new Shop --dir=' + FDir + ' --castalia=' + FDir + '\empty'), 'no Castalia.inc');
  Check(Pos('Castalia.inc', FOut.Text) > 0, FOut.Text);
  Check(not DirectoryExists(FDir + '\Shop'), 'nothing written');
end;

procedure TTestMagisterProject.BuildAndServeNeedAProject;
begin
  SetCurrentDir(FDir);
  CheckEquals(1, Run('build'));
  Check(Pos('magister.ini', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('serve'));
  Check(Pos('magister.ini', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMagisterProject.BuildAndServeBadOptions;
begin
  CheckEquals(2, Run('build --nope'), 'build option');
  CheckEquals(2, Run('build extra'), 'build argument');
  CheckEquals(2, Run('build --dcc'), 'build option without value');
  CheckEquals(2, Run('build --delphi=7'), 'removed option');
  CheckEquals(2, Run('serve --port=0'), 'port 0');
  CheckEquals(2, Run('serve --port=70000'), 'port too big');
  CheckEquals(2, Run('serve --port=abc'), 'port text');
  CheckEquals(2, Run('serve extra'), 'serve argument');
  CheckEquals(2, Run('serve --nope'), 'serve option');
end;

procedure TTestMagisterProject.ServeWithoutBuildNeedsTheExe;
begin
  CheckEquals(0, Run('new Shop --dir=' + FDir + ' --castalia=' + Src));
  SetCurrentDir(FDir + '\Shop');
  CheckEquals(1, Run('serve --no-build'));
  Check(Pos('does not exist', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('build --dcc=' + FDir + '\none\dcc32.exe'));
  Check(Pos('cannot start', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMagisterProject.ScaffoldedProjectBuilds;
begin
  if FindDelphi7Compiler = '' then Exit;      { needs Delphi 7, Indy and json4delphi }
  CheckEquals(0, Run('new Shop --dir=' + FDir + ' --castalia=' + Src));
  SetCurrentDir(FDir + '\Shop');
  CheckEquals(0, Run('build'), FOut.Text);
  Check(FileExists(FDir + '\Shop\build\Shop.exe'), 'exe: ' + FOut.Text);
  Check(Pos('Built build\Shop.exe', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMagisterProject.NewScaffoldsTheMusesUnit;
var
  Dpr, U: string;
begin
  NewProject;
  Check(FileExists(FDir + '\Shop\muses\Muses.pas'), 'Muses.pas');
  U := ReadFile(FDir + '\Shop\muses\Muses.pas');
  Check(Pos('procedure LoadMuses', U) > 0, U);
  Dpr := ReadFile(FDir + '\Shop\Shop.dpr');
  Check(Pos('Muses;', Dpr) > 0, 'uses Muses');
  Check(Pos('LoadMuses(App, Config);', Dpr) > 0, 'calls LoadMuses');
  Check(Pos('LoadMuses(App', Dpr) < Pos('RunRouteListCommand(App.Router)', Dpr), 'before route:list');
  CheckEquals(2, Run('new Muses --dir=' + FDir + ' --castalia=' + Src), 'an app may not be called Muses');
end;

procedure TTestMagisterProject.MakeMuseWritesFilesAndTheRegistryUnit;
var
  U: string;
begin
  NewProject;
  CheckEquals(0, Run('make:muse Mailer'), FOut.Text);
  Check(FileExists(FDir + '\Shop\muses\mailer\muse.ini'), 'manifest');
  Check(FileExists(FDir + '\Shop\muses\mailer\MailerMuse.pas'), 'unit');
  U := ReadFile(FDir + '\Shop\muses\Muses.pas');
  Check(Pos('MailerMuse;', U) > 0, U);
  Check(Pos('Registry.Add(TMailerMuse.Create);', U) > 0, U);
  Check(Pos('(1 muse)', FOut.Text) > 0, FOut.Text);
  CheckEquals(0, Run('make:muse BlogAdmin'), FOut.Text);
  U := ReadFile(FDir + '\Shop\muses\Muses.pas');
  Check(Pos('blog_admin', ReadFile(FDir + '\Shop\muses\blog_admin\muse.ini')) > 0);
  Check(Pos('BlogAdminMuse', U) > 0, U);
  Check(Pos('(2 muses)', FOut.Text) > 0, FOut.Text);
  Check(Pos('does not load muses', FOut.Text) = 0, 'the scaffolded program already loads them');
end;

procedure TTestMagisterProject.MakeMuseRefusesOverwriteAndBadNames;
begin
  NewProject;
  CheckEquals(2, Run('make:muse'), 'no name');
  CheckEquals(2, Run('make:muse A B'), 'two names');
  CheckEquals(2, Run('make:muse A --nope'), 'option');
  CheckEquals(1, Run('make:muse 1bad'), 'bad identifier');
  CheckEquals(0, Run('make:muse Mailer'));
  WriteText(FDir + '\Shop\muses\mailer\MailerMuse.pas', 'edited');
  CheckEquals(1, Run('make:muse Mailer'), 'again');
  Check(Pos('already exists', FOut.Text) > 0, FOut.Text);
  CheckEquals('edited', Trim(ReadFile(FDir + '\Shop\muses\mailer\MailerMuse.pas')), 'left alone');
end;

procedure TTestMagisterProject.MuseListShowsVersionsAndMissingRequirements;
begin
  NewProject;
  CheckEquals(0, Run('muse:list'));
  Check(Pos('No muses installed', FOut.Text) > 0, FOut.Text);
  MakeSourceMuse('src1', 'admin', 'Admin', 'auth, mailer');
  MakeSourceMuse('src2', 'mailer', 'Mailer', '');
  CheckEquals(0, Run('muse:install ' + FDir + '\src1'), FOut.Text);
  CheckEquals(0, Run('muse:install ' + FDir + '\src2'), FOut.Text);
  CheckEquals(0, Run('muse:list'));
  Check(Pos('admin 1.2.3  Does things  [MISSING: auth]', FOut.Text) > 0, FOut.Text);
  Check(Pos('mailer 1.2.3  Does things', FOut.Text) > 0, FOut.Text);
  CheckEquals(2, Run('muse:list extra'));
end;

procedure TTestMagisterProject.MuseInstallCopiesAFolder;
var
  U: string;
begin
  NewProject;
  MakeSourceMuse('download\muse-mailer-main', 'mailer', 'Mailer', '');
  CheckEquals(0, Run('muse:install ' + FDir + '\download\muse-mailer-main'), FOut.Text);
  Check(FileExists(FDir + '\Shop\muses\mailer\MailerUnit.pas'), 'unit copied under the muse name');
  Check(FileExists(FDir + '\Shop\muses\mailer\assets\style.css'), 'sub folders copied');
  U := ReadFile(FDir + '\Shop\muses\Muses.pas');
  Check(Pos('Registry.Add(TMailer.Create);', U) > 0, U);
  CheckEquals(1, Run('muse:install ' + FDir + '\download\muse-mailer-main'), 'again');
  Check(Pos('already exists', FOut.Text) > 0, FOut.Text);
  CheckEquals(0, Run('muse:install ' + FDir + '\download\muse-mailer-main --force'), 'forced');
  CheckEquals(1, Run('muse:install ' + FDir + '\Shop\muses\mailer'), 'from itself');
  Check(Pos('already in', FOut.Text) > 0, FOut.Text);
  CheckEquals(2, Run('muse:install'), 'no folder');
  CheckEquals(2, Run('muse:install a b'), 'two folders');
  CheckEquals(2, Run('muse:install a --nope'), 'option');
end;

procedure TTestMagisterProject.MuseInstallRejectsBrokenManifests;
begin
  NewProject;
  CheckEquals(1, Run('muse:install ' + FDir + '\nothing'), 'no folder');
  Check(Pos('muse.ini', FOut.Text) > 0, FOut.Text);
  MakeSourceMuse('bad1', 'has space', 'Bad1', '');
  CheckEquals(1, Run('muse:install ' + FDir + '\bad1'), 'bad name');
  Check(Pos('name=', FOut.Text) > 0, FOut.Text);
  MakeSourceMuse('bad2', 'ok', 'Bad2', 'bad.name');
  CheckEquals(1, Run('muse:install ' + FDir + '\bad2'), 'bad requires');
  MakeSourceMuse('bad3', 'ok3', 'Bad3', '');
  SysUtils.DeleteFile(FDir + '\bad3\Bad3Unit.pas');
  CheckEquals(1, Run('muse:install ' + FDir + '\bad3'), 'unit file missing');
  Check(Pos('Bad3Unit.pas', FOut.Text) > 0, FOut.Text);
  Check(not DirectoryExists(FDir + '\Shop\muses\ok3'), 'nothing copied');
end;

procedure TTestMagisterProject.MuseRemoveDeletesAndWarns;
begin
  NewProject;
  MakeSourceMuse('s1', 'mailer', 'Mailer', '');
  MakeSourceMuse('s2', 'admin', 'Admin', 'mailer');
  CheckEquals(0, Run('muse:install ' + FDir + '\s1'));
  CheckEquals(0, Run('muse:install ' + FDir + '\s2'));
  CheckEquals(0, Run('muse:remove mailer'), FOut.Text);
  Check(Pos('admin still requires mailer', FOut.Text) > 0, FOut.Text);
  Check(not DirectoryExists(FDir + '\Shop\muses\mailer'), 'folder gone');
  Check(Pos('TMailer', ReadFile(FDir + '\Shop\muses\Muses.pas')) = 0, 'unit rewritten');
  CheckEquals(1, Run('muse:remove mailer'), 'again');
  CheckEquals(2, Run('muse:remove'), 'no name');
  CheckEquals(2, Run('muse:remove ..'), 'path-like name');
  CheckEquals(2, Run('muse:remove a b'), 'two names');
end;

procedure TTestMagisterProject.MuseCommandsNeedAProject;
begin
  SetCurrentDir(FDir);
  CheckEquals(1, Run('muse:list'));
  Check(Pos('magister.ini', FOut.Text) > 0, FOut.Text);
  CheckEquals(1, Run('muse:sync'));
  CheckEquals(1, Run('make:muse Mailer'));
  CheckEquals(1, Run('muse:remove mailer'));
  CheckEquals(1, Run('muse:install ' + FDir));
  Check(not DirectoryExists(FDir + '\muses'), 'nothing created');
end;

procedure TTestMagisterProject.ProgramWithoutLoadMusesGetsAHint;
begin
  NewProject;
  WriteText(FDir + '\Shop\Shop.dpr', 'program Shop; begin end.');
  CheckEquals(0, Run('make:muse Mailer'), FOut.Text);
  Check(Pos('Shop.dpr does not load muses yet', FOut.Text) > 0, FOut.Text);
  Check(Pos('LoadMuses(App, Config);', FOut.Text) > 0, FOut.Text);
end;

procedure TTestMagisterProject.ProjectWithMusesBuilds;
begin
  if FindDelphi7Compiler = '' then Exit;
  NewProject;
  CheckEquals(0, Run('make:muse Mailer'), FOut.Text);
  CheckEquals(0, Run('make:muse BlogAdmin'), FOut.Text);
  CheckEquals(0, Run('build'), FOut.Text);
  Check(FileExists(FDir + '\Shop\build\Shop.exe'), 'exe: ' + FOut.Text);
end;

initialization
  RegisterTest(TTestMagisterNames.Suite);
  RegisterTest(TTestMagisterSource.Suite);
  RegisterTest(TTestMakeController.Suite);
  RegisterTest(TTestMagisterProject.Suite);
  RegisterTest(TTestRouteList.Suite);

end.
