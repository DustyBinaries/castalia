unit TestCastaliaDatabase;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, TestFramework, CastaliaContainer, CastaliaData, CastaliaDataFake,
  CastaliaDatabase;

type
  TTestCastaliaDatabase = class(TTestCase)
  private
    FContainer: TCastaliaContainer;
    FOpened: Integer;
    function OpenFake: IConnection;
    function OpenNothing: IConnection;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure OpensLazilyOnFirstUse;
    procedure SameScopeSameConnection;
    procedure ScopesGetOwnConnections;
    procedure ConnectionReleasedWithScope;
    procedure NoScopeRaises;
    procedure NotRegisteredRaises;
    procedure FactoryReturningNilRaises;
    procedure MissingConnectFunctionRaises;
    procedure FactoryInterfaceIsRegistered;
  end;

implementation

var
  GFreed: Integer;

type
  TCountedFake = class(TFakeConnection)
  public
    destructor Destroy; override;
  end;

destructor TCountedFake.Destroy;
begin
  Inc(GFreed);
  inherited;
end;

procedure TTestCastaliaDatabase.SetUp;
begin
  FContainer := TCastaliaContainer.Create;
  FOpened := 0;
  GFreed := 0;
end;

procedure TTestCastaliaDatabase.TearDown;
begin
  FContainer.Free;
end;

function TTestCastaliaDatabase.OpenFake: IConnection;
begin
  Inc(FOpened);
  Result := TCountedFake.Create;
end;

function TTestCastaliaDatabase.OpenNothing: IConnection;
begin
  Result := nil;
end;

procedure TTestCastaliaDatabase.OpensLazilyOnFirstUse;
var
  Scope: TCastaliaScope;
begin
  AddDatabase(FContainer, OpenFake);
  Scope := TCastaliaScope.Create(FContainer);
  try
    CheckEquals(0, FOpened, 'registering or making a scope must not connect');
    Database(Scope);
    CheckEquals(1, FOpened);
  finally
    Scope.Free;
  end;
end;

procedure TTestCastaliaDatabase.SameScopeSameConnection;
var
  Scope: TCastaliaScope;
  A, B: IConnection;
begin
  AddDatabase(FContainer, OpenFake);
  Scope := TCastaliaScope.Create(FContainer);
  try
    A := Database(Scope);
    B := Database(Scope);
    Check(A = B);
    CheckEquals(1, FOpened);
  finally
    A := nil;
    B := nil;
    Scope.Free;
  end;
end;

procedure TTestCastaliaDatabase.ScopesGetOwnConnections;
var
  S1, S2: TCastaliaScope;
  A, B: IConnection;
begin
  AddDatabase(FContainer, OpenFake);
  S1 := TCastaliaScope.Create(FContainer);
  S2 := TCastaliaScope.Create(FContainer);
  try
    A := Database(S1);
    B := Database(S2);
    Check(A <> B);
    CheckEquals(2, FOpened);
  finally
    A := nil;
    B := nil;
    S1.Free;
    S2.Free;
  end;
end;

procedure TTestCastaliaDatabase.ConnectionReleasedWithScope;
var
  Scope: TCastaliaScope;
  Db: IConnection;
begin
  AddDatabase(FContainer, OpenFake);
  Scope := TCastaliaScope.Create(FContainer);
  Db := Database(Scope);
  Db := nil;                    { D7 would keep an ignored result alive until the end }
  CheckEquals(0, GFreed, 'the scope still holds it');
  Scope.Free;
  CheckEquals(1, GFreed, 'freeing the scope closes the connection');
end;

procedure TTestCastaliaDatabase.NoScopeRaises;
begin
  AddDatabase(FContainer, OpenFake);
  try
    Database(nil);
    Fail('no scope must raise');
  except
    on EServiceError do ;
  end;
end;

procedure TTestCastaliaDatabase.NotRegisteredRaises;
var
  Scope: TCastaliaScope;
begin
  Scope := TCastaliaScope.Create(FContainer);
  try
    try
      Database(Scope);
      Fail('unregistered database must raise');
    except
      on EServiceNotFound do ;
    end;
  finally
    Scope.Free;
  end;
end;

procedure TTestCastaliaDatabase.FactoryReturningNilRaises;
var
  Scope: TCastaliaScope;
begin
  AddDatabase(FContainer, OpenNothing);
  Scope := TCastaliaScope.Create(FContainer);
  try
    try
      Database(Scope);
      Fail('a nil connection must raise');
    except
      on EDataError do ;
    end;
  finally
    Scope.Free;
  end;
end;

procedure TTestCastaliaDatabase.MissingConnectFunctionRaises;
begin
  try
    AddDatabase(FContainer, nil);
    Fail('nil connect function must raise');
  except
    on EDataError do ;
  end;
end;

procedure TTestCastaliaDatabase.FactoryInterfaceIsRegistered;
var
  F: IConnectionFactory;
  C: IConnection;
begin
  AddDatabase(FContainer, OpenFake);
  FContainer.Require(IConnectionFactory, F);
  C := F.Open;
  CheckNotNull(C);
  CheckEquals(1, FOpened);
end;

initialization
  RegisterTest(TTestCastaliaDatabase.Suite);

end.
