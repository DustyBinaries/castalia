unit CastaliaContainer;

{$I Castalia.inc}

{ Service container (ROADMAP phase 1; roadmap decision: DI via interfaces/GUIDs).

  Services are looked up by interface GUID and produced by factory methods
  (no generics/anonymous methods, so D7 compatible). Three lifetimes:

    singleton  one instance for the whole app, created lazily, thread-safe
    scoped     one instance per TCastaliaScope (create one scope per request)
    transient  a new instance on every resolve

  Register services at startup, from a single thread, before the server starts
  (typically from ICastaliaServiceProvider.RegisterServices). After that the
  container may be resolved from any number of Indy threads. A TCastaliaScope
  belongs to one request/thread and is not itself thread-safe.

  Usage:
      Container.AddSingleton(IClock, MyFactory);   // MyFactory: TServiceFactory
      Scope := TCastaliaScope.Create(Container);
      try
        if Scope.Resolve(IMailer, Mailer) then ...
        Scope.Require(IMailer, Mailer);            // raises EServiceNotFound
      finally
        Scope.Free;
      end;

  Singletons must not depend on scoped services (resolving one from a
  singleton's factory raises). Lifetime of objects is reference counting: use
  TInterfacedObject descendants and do not keep object references. }

interface

uses
  Classes, SysUtils, SyncObjs;

type
  EServiceError = class(Exception);
  EServiceNotFound = class(EServiceError);
  EServiceCircular = class(EServiceError);

  TServiceLifetime = (slSingleton, slScoped, slTransient);

  TCastaliaContainer = class;
  TCastaliaScope = class;

  { Anything that can hand out services; factories receive one so they can
    resolve their own dependencies (scope-aware when called from a scope). }
  TCastaliaResolver = class
  public
    function Resolve(const IID: TGUID; out Intf): Boolean; virtual; abstract;
    { Like Resolve but raises EServiceNotFound. }
    procedure Require(const IID: TGUID; out Intf);
  end;

  TServiceFactory = function(AResolver: TCastaliaResolver): IInterface of object;

  TServiceEntry = class
  public
    IID: TGUID;
    Lifetime: TServiceLifetime;
    Factory: TServiceFactory;
    Instance: IInterface;      { singleton cache }
  end;

  { A module that registers its services; see Muses (ROADMAP phase 7). }
  ICastaliaServiceProvider = interface
    ['{7B1F4C52-3A0E-4D8B-9C61-5E2A8D0F4B13}']
    procedure RegisterServices(AContainer: TCastaliaContainer);
  end;

  TCastaliaContainer = class(TCastaliaResolver)
  private
    FLock: TCriticalSection;
    FKeys: TStringList;        { GUID string -> TServiceEntry (owned) }
    function FindEntry(const IID: TGUID): TServiceEntry;
    function AddEntry(const IID: TGUID; ALifetime: TServiceLifetime;
      AFactory: TServiceFactory): TServiceEntry;
  public
    constructor Create;
    destructor Destroy; override;
    procedure AddSingleton(const IID: TGUID; AFactory: TServiceFactory);
    procedure AddScoped(const IID: TGUID; AFactory: TServiceFactory);
    procedure AddTransient(const IID: TGUID; AFactory: TServiceFactory);
    { Registers a ready-made singleton; raises if it does not support IID. }
    procedure AddInstance(const IID: TGUID; AInstance: IInterface);
    procedure AddProvider(AProvider: ICastaliaServiceProvider);
    function Has(const IID: TGUID): Boolean;
    function Resolve(const IID: TGUID; out Intf): Boolean; override;
    { Used by TCastaliaScope; AScope may be nil. }
    function ResolveIn(AScope: TCastaliaScope; const IID: TGUID; out Intf): Boolean;
  end;

  TCastaliaScope = class(TCastaliaResolver)
  private
    FContainer: TCastaliaContainer;
    FKeys: TStringList;
    FInstances: TInterfaceList;
  public
    constructor Create(AContainer: TCastaliaContainer);
    destructor Destroy; override;
    function Resolve(const IID: TGUID; out Intf): Boolean; override;
    { Cached scoped instance for AEntry, built on first use. }
    function ScopedInstance(AEntry: TServiceEntry): IInterface;
  end;

implementation

const
  MaxDepth = 64;     { dependency chain longer than this is treated as circular }

threadvar
  GDepth: Integer;

function CallFactory(AEntry: TServiceEntry; AResolver: TCastaliaResolver): IInterface;
begin
  if GDepth >= MaxDepth then
    raise EServiceCircular.Create('Circular service dependency while building ' +
      GUIDToString(AEntry.IID));
  Inc(GDepth);
  try
    Result := AEntry.Factory(AResolver);
  finally
    Dec(GDepth);
  end;
  if Result = nil then
    raise EServiceError.Create('Factory returned nil for ' + GUIDToString(AEntry.IID));
end;

{ TCastaliaResolver }

procedure TCastaliaResolver.Require(const IID: TGUID; out Intf);
begin
  if not Resolve(IID, Intf) then
    raise EServiceNotFound.Create('Service not registered: ' + GUIDToString(IID));
end;

{ TCastaliaContainer }

constructor TCastaliaContainer.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FKeys := TStringList.Create;
end;

destructor TCastaliaContainer.Destroy;
var
  I: Integer;
begin
  for I := 0 to FKeys.Count - 1 do
    FKeys.Objects[I].Free;
  FKeys.Free;
  FLock.Free;
  inherited Destroy;
end;

function TCastaliaContainer.FindEntry(const IID: TGUID): TServiceEntry;
var
  I: Integer;
begin
  I := FKeys.IndexOf(GUIDToString(IID));
  if I >= 0 then
    Result := TServiceEntry(FKeys.Objects[I])
  else
    Result := nil;
end;

function TCastaliaContainer.AddEntry(const IID: TGUID; ALifetime: TServiceLifetime;
  AFactory: TServiceFactory): TServiceEntry;
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FKeys.IndexOf(GUIDToString(IID));
    if I >= 0 then
    begin
      FKeys.Objects[I].Free;      { re-registering replaces }
      FKeys.Delete(I);
    end;
    Result := TServiceEntry.Create;
    Result.IID := IID;
    Result.Lifetime := ALifetime;
    Result.Factory := AFactory;
    FKeys.AddObject(GUIDToString(IID), Result);
  finally
    FLock.Leave;
  end;
end;

procedure TCastaliaContainer.AddSingleton(const IID: TGUID; AFactory: TServiceFactory);
begin
  AddEntry(IID, slSingleton, AFactory);
end;

procedure TCastaliaContainer.AddScoped(const IID: TGUID; AFactory: TServiceFactory);
begin
  AddEntry(IID, slScoped, AFactory);
end;

procedure TCastaliaContainer.AddTransient(const IID: TGUID; AFactory: TServiceFactory);
begin
  AddEntry(IID, slTransient, AFactory);
end;

procedure TCastaliaContainer.AddInstance(const IID: TGUID; AInstance: IInterface);
var
  Probe: IInterface;
  Entry: TServiceEntry;
begin
  if (AInstance = nil) or (AInstance.QueryInterface(IID, Probe) <> 0) then
    raise EServiceError.Create('Instance does not support ' + GUIDToString(IID));
  Entry := AddEntry(IID, slSingleton, nil);
  Entry.Instance := AInstance;
end;

procedure TCastaliaContainer.AddProvider(AProvider: ICastaliaServiceProvider);
begin
  AProvider.RegisterServices(Self);
end;

function TCastaliaContainer.Has(const IID: TGUID): Boolean;
begin
  Result := FindEntry(IID) <> nil;
end;

function TCastaliaContainer.Resolve(const IID: TGUID; out Intf): Boolean;
begin
  Result := ResolveIn(nil, IID, Intf);
end;

function TCastaliaContainer.ResolveIn(AScope: TCastaliaScope; const IID: TGUID;
  out Intf): Boolean;
var
  Entry: TServiceEntry;
  Inst: IInterface;
  Resolver: TCastaliaResolver;
begin
  Entry := FindEntry(IID);
  Result := Entry <> nil;
  if not Result then Exit;

  if AScope <> nil then
    Resolver := AScope
  else
    Resolver := Self;

  case Entry.Lifetime of
    slSingleton:
      begin
        FLock.Enter;      { reentrant: a singleton factory may resolve others }
        try
          if Entry.Instance = nil then
            Entry.Instance := CallFactory(Entry, Self);
          Inst := Entry.Instance;
        finally
          FLock.Leave;
        end;
      end;
    slScoped:
      begin
        if AScope = nil then
          raise EServiceError.Create('Scoped service ' + GUIDToString(IID) +
            ' requires a TCastaliaScope');
        Inst := AScope.ScopedInstance(Entry);
      end;
  else
    Inst := CallFactory(Entry, Resolver);
  end;

  if Inst.QueryInterface(IID, Intf) <> 0 then
    raise EServiceError.Create('Service does not implement ' + GUIDToString(IID));
end;

{ TCastaliaScope }

constructor TCastaliaScope.Create(AContainer: TCastaliaContainer);
begin
  inherited Create;
  FContainer := AContainer;
  FKeys := TStringList.Create;
  FInstances := TInterfaceList.Create;
end;

destructor TCastaliaScope.Destroy;
begin
  FInstances.Free;      { releases scoped instances }
  FKeys.Free;
  inherited Destroy;
end;

function TCastaliaScope.Resolve(const IID: TGUID; out Intf): Boolean;
begin
  Result := FContainer.ResolveIn(Self, IID, Intf);
end;

function TCastaliaScope.ScopedInstance(AEntry: TServiceEntry): IInterface;
var
  I: Integer;
  Key: string;
begin
  Key := GUIDToString(AEntry.IID);
  I := FKeys.IndexOf(Key);
  if I >= 0 then
    Result := FInstances[I]
  else
  begin
    Result := CallFactory(AEntry, Self);
    FKeys.Add(Key);
    FInstances.Add(Result);
  end;
end;

end.
