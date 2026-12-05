unit TestCastaliaContainer;

{$I ..\src\Castalia.inc}

interface

uses
  Windows, Classes, SysUtils, TestFramework, CastaliaContainer;

type
  IClock = interface
    ['{A1B2C3D4-0001-4000-8000-000000000001}']
    function Now: string;
  end;

  IGreeter = interface
    ['{A1B2C3D4-0002-4000-8000-000000000002}']
    function Greet: string;
  end;

  IUnregistered = interface
    ['{A1B2C3D4-0003-4000-8000-000000000003}']
  end;

  ILoopA = interface
    ['{A1B2C3D4-0004-4000-8000-000000000004}']
  end;

  ILoopB = interface
    ['{A1B2C3D4-0005-4000-8000-000000000005}']
  end;

  TTestCastaliaContainer = class(TTestCase)
  private
    FContainer: TCastaliaContainer;
    FClockMade: Integer;
    FGreeterMade: Integer;
    function MakeClock(AResolver: TCastaliaResolver): IInterface;
    function MakeGreeter(AResolver: TCastaliaResolver): IInterface;
    function MakeLoopA(AResolver: TCastaliaResolver): IInterface;
    function MakeLoopB(AResolver: TCastaliaResolver): IInterface;
    function MakeNil(AResolver: TCastaliaResolver): IInterface;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure SingletonIsShared;
    procedure TransientIsNew;
    procedure ScopedIsPerScope;
    procedure ScopedWithoutScopeRaises;
    procedure UnknownServiceNotResolved;
    procedure RequireRaisesWhenMissing;
    procedure FactoryResolvesDependencies;
    procedure AddInstanceWorks;
    procedure AddInstanceRejectsWrongInterface;
    procedure ProviderRegistersServices;
    procedure CircularDependencyRaises;
    procedure NilFactoryResultRaises;
    procedure ReRegisterReplaces;
    procedure SingletonCreatedOnceAcrossThreads;
  end;

implementation

type
  TClock = class(TInterfacedObject, IClock)
  public
    function Now: string;
  end;

  TGreeter = class(TInterfacedObject, IGreeter)
  private
    FClock: IClock;
  public
    constructor Create(AClock: IClock);
    function Greet: string;
  end;

  TLoopA = class(TInterfacedObject, ILoopA);
  TLoopB = class(TInterfacedObject, ILoopB);

  TTestProvider = class(TInterfacedObject, ICastaliaServiceProvider)
  private
    FOwner: TTestCastaliaContainer;
  public
    procedure RegisterServices(AContainer: TCastaliaContainer);
  end;

  TResolveThread = class(TThread)
  public
    Container: TCastaliaContainer;
    Same: Boolean;
    Seen: Pointer;
    procedure Execute; override;
  end;

function TClock.Now: string;
begin
  Result := '12:00';
end;

constructor TGreeter.Create(AClock: IClock);
begin
  inherited Create;
  FClock := AClock;
end;

function TGreeter.Greet: string;
begin
  Result := 'hello at ' + FClock.Now;
end;

procedure TResolveThread.Execute;
var
  C: IClock;
begin
  Container.Require(IClock, C);
  Seen := Pointer(C);
end;

{ TTestCastaliaContainer }

procedure TTestCastaliaContainer.SetUp;
begin
  FContainer := TCastaliaContainer.Create;
  FClockMade := 0;
  FGreeterMade := 0;
end;

procedure TTestCastaliaContainer.TearDown;
begin
  FContainer.Free;
end;

function TTestCastaliaContainer.MakeClock(AResolver: TCastaliaResolver): IInterface;
begin
  Sleep(20);       { widen the race window for the threaded test }
  InterlockedIncrement(FClockMade);
  Result := TClock.Create;
end;

function TTestCastaliaContainer.MakeGreeter(AResolver: TCastaliaResolver): IInterface;
var
  Clock: IClock;
begin
  Inc(FGreeterMade);
  AResolver.Require(IClock, Clock);
  Result := TGreeter.Create(Clock);
end;

function TTestCastaliaContainer.MakeLoopA(AResolver: TCastaliaResolver): IInterface;
var
  B: ILoopB;
begin
  AResolver.Require(ILoopB, B);
  Result := TLoopA.Create;
end;

function TTestCastaliaContainer.MakeLoopB(AResolver: TCastaliaResolver): IInterface;
var
  A: ILoopA;
begin
  AResolver.Require(ILoopA, A);
  Result := TLoopB.Create;
end;

function TTestCastaliaContainer.MakeNil(AResolver: TCastaliaResolver): IInterface;
begin
  Result := nil;
end;

procedure TTestCastaliaContainer.SingletonIsShared;
var
  A, B: IClock;
begin
  FContainer.AddSingleton(IClock, MakeClock);
  FContainer.Require(IClock, A);
  FContainer.Require(IClock, B);
  Check(Pointer(A) = Pointer(B), 'same instance');
  CheckEquals(1, FClockMade);
end;

procedure TTestCastaliaContainer.TransientIsNew;
var
  A, B: IClock;
begin
  FContainer.AddTransient(IClock, MakeClock);
  FContainer.Require(IClock, A);
  FContainer.Require(IClock, B);
  Check(Pointer(A) <> Pointer(B), 'distinct instances');
  CheckEquals(2, FClockMade);
end;

procedure TTestCastaliaContainer.ScopedIsPerScope;
var
  S1, S2: TCastaliaScope;
  A, B, C: IClock;
begin
  FContainer.AddScoped(IClock, MakeClock);
  S1 := TCastaliaScope.Create(FContainer);
  S2 := TCastaliaScope.Create(FContainer);
  try
    S1.Require(IClock, A);
    S1.Require(IClock, B);
    S2.Require(IClock, C);
    Check(Pointer(A) = Pointer(B), 'same within scope');
    Check(Pointer(A) <> Pointer(C), 'different across scopes');
  finally
    S2.Free;
    S1.Free;
  end;
end;

procedure TTestCastaliaContainer.ScopedWithoutScopeRaises;
var
  A: IClock;
begin
  FContainer.AddScoped(IClock, MakeClock);
  try
    FContainer.Resolve(IClock, A);
    Fail('expected EServiceError');
  except
    on EServiceError do ;
  end;
end;

procedure TTestCastaliaContainer.UnknownServiceNotResolved;
var
  U: IUnregistered;
begin
  CheckFalse(FContainer.Resolve(IUnregistered, U));
  CheckFalse(FContainer.Has(IUnregistered));
end;

procedure TTestCastaliaContainer.RequireRaisesWhenMissing;
var
  U: IUnregistered;
begin
  try
    FContainer.Require(IUnregistered, U);
    Fail('expected EServiceNotFound');
  except
    on EServiceNotFound do ;
  end;
end;

procedure TTestCastaliaContainer.FactoryResolvesDependencies;
var
  G: IGreeter;
begin
  FContainer.AddSingleton(IClock, MakeClock);
  FContainer.AddTransient(IGreeter, MakeGreeter);
  FContainer.Require(IGreeter, G);
  CheckEquals('hello at 12:00', G.Greet);
end;

procedure TTestCastaliaContainer.AddInstanceWorks;
var
  Clock: IClock;
  Got: IClock;
begin
  Clock := TClock.Create;
  FContainer.AddInstance(IClock, Clock);
  FContainer.Require(IClock, Got);
  Check(Pointer(Clock) = Pointer(Got));
end;

procedure TTestCastaliaContainer.AddInstanceRejectsWrongInterface;
begin
  try
    FContainer.AddInstance(IGreeter, TClock.Create);
    Fail('expected EServiceError');
  except
    on EServiceError do ;
  end;
end;

procedure TTestProvider.RegisterServices(AContainer: TCastaliaContainer);
begin
  AContainer.AddSingleton(IClock, FOwner.MakeClock);
end;

procedure TTestCastaliaContainer.ProviderRegistersServices;
var
  P: TTestProvider;
  Clock: IClock;
begin
  P := TTestProvider.Create;
  P.FOwner := Self;
  FContainer.AddProvider(P);
  FContainer.Require(IClock, Clock);
  CheckEquals('12:00', Clock.Now);
end;

procedure TTestCastaliaContainer.CircularDependencyRaises;
var
  A: ILoopA;
begin
  FContainer.AddTransient(ILoopA, MakeLoopA);
  FContainer.AddTransient(ILoopB, MakeLoopB);
  try
    FContainer.Require(ILoopA, A);
    Fail('expected EServiceCircular');
  except
    on EServiceCircular do ;
  end;
end;

procedure TTestCastaliaContainer.NilFactoryResultRaises;
var
  C: IClock;
begin
  FContainer.AddTransient(IClock, MakeNil);
  try
    FContainer.Require(IClock, C);
    Fail('expected EServiceError');
  except
    on EServiceError do ;
  end;
end;

procedure TTestCastaliaContainer.ReRegisterReplaces;
var
  Clock: IClock;
begin
  FContainer.AddSingleton(IClock, MakeNil);
  FContainer.AddSingleton(IClock, MakeClock);
  FContainer.Require(IClock, Clock);
  CheckEquals('12:00', Clock.Now);
end;

procedure TTestCastaliaContainer.SingletonCreatedOnceAcrossThreads;
var
  Threads: array[0..7] of TResolveThread;
  I: Integer;
begin
  FContainer.AddSingleton(IClock, MakeClock);
  for I := 0 to High(Threads) do
  begin
    Threads[I] := TResolveThread.Create(True);
    Threads[I].Container := FContainer;
  end;
  for I := 0 to High(Threads) do
    Threads[I].Resume;
  for I := 0 to High(Threads) do
    Threads[I].WaitFor;
  CheckEquals(1, FClockMade, 'factory ran once');
  for I := 1 to High(Threads) do
    Check(Threads[I].Seen = Threads[0].Seen, 'all threads got the same instance');
  for I := 0 to High(Threads) do
    Threads[I].Free;
end;

initialization
  RegisterTest(TTestCastaliaContainer.Suite);

end.
