unit TestMagister;

{ Magister: name handling, generated controller source, make:controller on disk,
  the route table printed by apps, and the route:list output parser. }

{$I ..\src\Castalia.inc}

interface

uses
  Classes, SysUtils, Windows, TestFramework, CastaliaHttp, CastaliaRouter, CastaliaController,
  CastaliaRouteList, MagisterGenerators, MagisterCommands;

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
  end;

  TTestMagisterSource = class(TTestCase)
  published
    procedure PlainControllerHasOnlyIndex;
    procedure ResourceControllerHasAllActionsAndId;
    procedure EveryActionHasABody;
    procedure RegistrationLines;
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

{ TTestMagisterSource }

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
  CheckEquals(0, Run('help'));
  Check(Pos('route:list', FOut.Text) > 0);
  Check(Pos('make:controller', FOut.Text) > 0);
  CheckEquals(0, Run(''), 'no arguments shows usage');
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

initialization
  RegisterTest(TTestMagisterNames.Suite);
  RegisterTest(TTestMagisterSource.Suite);
  RegisterTest(TTestMakeController.Suite);
  RegisterTest(TTestRouteList.Suite);

end.
