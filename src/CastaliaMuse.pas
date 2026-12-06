unit CastaliaMuse;

{$I Castalia.inc}

{ Muses: compile-time plugins (ROADMAP phase 7, see docs/muses.md). A muse is a unit with
  a class implementing IMuse that adds services, routes, middleware, jobs, tasks or
  commands to an app. Everything links statically: `magister muse:install` writes the
  unit that lists the installed muses, and the app loads them once at start-up.

      type
        TMailerMuse = class(TCastaliaMuse)
        public
          function Name: TCString; override;                 // 'mailer'
          procedure Register(AContext: TMuseContext); override;
        end;

      Registry := TMuseRegistry.Create;
      Registry.Add(TMailerMuse.Create);                      // or: RegisterMuses(Registry)
      Registry.LoadAll(TMuseContext.Create(App, Config));    // before App.Start

  Loading runs Register for every muse (requirements first, otherwise in the order they
  were added), then Boot for every muse in the same order, so Boot can rely on what any
  other muse registered. A muse that fails is reported as EMuseError naming it. Names
  are 1..50 letters, digits, "_" and "-", unique ignoring case. Requires lists the names
  a muse needs, separated by commas: a missing one or a cycle is an error before anything
  runs. Muses are loaded once, on the thread that starts the app (like every other
  registration, before Start). }

interface

uses
  SysUtils, Classes, CastaliaStrings, CastaliaConfig, CastaliaApp;

const
  MaxMuseNameLength = 50;

type
  EMuseError = class(Exception);

  { What a muse may touch. Later hooks (template directives, commands) go here, so the
    IMuse signatures stay as they are. }
  TMuseContext = class
  private
    FApp: TCastaliaApp;
    FConfig: TCastaliaConfig;
    FOwnConfig: TCastaliaConfig;
  public
    { AConfig nil = an empty configuration (every Get gives its default). }
    constructor Create(AApp: TCastaliaApp; AConfig: TCastaliaConfig);
    destructor Destroy; override;
    property App: TCastaliaApp read FApp;
    { Never nil. Keys of a muse start with its name: "mailer.host". }
    property Config: TCastaliaConfig read FConfig;
  end;

  IMuse = interface
    ['{2D8C5A41-7F36-4B09-A1E5-93C0B6D27E58}']
    function Name: TCString;
    { Comma separated names of muses that must be installed. }
    function Requires: TCString;
    { Services, routes, middleware, jobs, tasks. Other muses may not be registered yet
      unless they are in Requires. }
    procedure Register(AContext: TMuseContext);
    { Runs after every muse registered. }
    procedure Boot(AContext: TMuseContext);
  end;

  { Default implementation: override Name, and whichever of the others you need. }
  TCastaliaMuse = class(TInterfacedObject, IMuse)
  public
    function Name: TCString; virtual; abstract;
    function Requires: TCString; virtual;
    procedure Register(AContext: TMuseContext); virtual;
    procedure Boot(AContext: TMuseContext); virtual;
  end;

  TMuseRegistry = class
  private
    FMuses: array of IMuse;
    FLoaded: Boolean;
    function IndexOfName(const AName: string): Integer;
    function LoadOrder: TList;
    function GetCount: Integer;
  public
    { Raises EMuseError for a bad or duplicate name. }
    procedure Add(const AMuse: IMuse);
    function Has(const AName: TCString): Boolean;
    function NameAt(AIndex: Integer): TCString;
    { Registers then boots every muse; the registry is single use. The context is freed
      by the caller. }
    procedure LoadAll(AContext: TMuseContext);
    property Count: Integer read GetCount;
    property Loaded: Boolean read FLoaded;
  end;

function ValidMuseName(const AName: string): Boolean;

implementation

function ValidMuseName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (Length(AName) >= 1) and (Length(AName) <= MaxMuseNameLength);
  if not Result then Exit;
  for I := 1 to Length(AName) do
    if not (AName[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then
    begin
      Result := False;
      Exit;
    end;
end;

{ TMuseContext }

constructor TMuseContext.Create(AApp: TCastaliaApp; AConfig: TCastaliaConfig);
begin
  inherited Create;
  FApp := AApp;
  FConfig := AConfig;
  if FConfig = nil then
  begin
    FOwnConfig := TCastaliaConfig.Create;
    FConfig := FOwnConfig;
  end;
end;

destructor TMuseContext.Destroy;
begin
  FOwnConfig.Free;
  inherited Destroy;
end;

{ TCastaliaMuse }

function TCastaliaMuse.Requires: TCString;
begin
  Result := '';
end;

procedure TCastaliaMuse.Register(AContext: TMuseContext);
begin
end;

procedure TCastaliaMuse.Boot(AContext: TMuseContext);
begin
end;

{ TMuseRegistry }

function TMuseRegistry.GetCount: Integer;
begin
  Result := Length(FMuses);
end;

function TMuseRegistry.IndexOfName(const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FMuses) do
    if SameText(FMuses[I].Name, AName) then
    begin
      Result := I;
      Exit;
    end;
  Result := -1;
end;

procedure TMuseRegistry.Add(const AMuse: IMuse);
begin
  if FLoaded then
    raise EMuseError.Create('Muses are already loaded: add them before LoadAll');
  if AMuse = nil then raise EMuseError.Create('No muse given');
  if not ValidMuseName(AMuse.Name) then
    raise EMuseError.Create('Bad muse name "' + Copy(AMuse.Name, 1, 60) +
      '": use 1..50 letters, digits, _ and -');
  if IndexOfName(AMuse.Name) >= 0 then
    raise EMuseError.Create('Muse "' + AMuse.Name + '" is already added');
  SetLength(FMuses, Length(FMuses) + 1);
  FMuses[High(FMuses)] := AMuse;
end;

function TMuseRegistry.Has(const AName: TCString): Boolean;
begin
  Result := IndexOfName(AName) >= 0;
end;

function TMuseRegistry.NameAt(AIndex: Integer): TCString;
begin
  Result := FMuses[AIndex].Name;
end;

{ Indexes in load order: a muse after everything it requires, otherwise as added. }
function TMuseRegistry.LoadOrder: TList;
var
  State: array of Byte;     { 0 = not visited, 1 = visiting, 2 = done }

  procedure Visit(AIndex: Integer; const AFrom: string);
  var
    Needs: TStringList;
    I, J: Integer;
    Need: string;
  begin
    if State[AIndex] = 2 then Exit;
    if State[AIndex] = 1 then
      raise EMuseError.Create('Muses require each other in a circle: ' + AFrom + ' -> ' +
        FMuses[AIndex].Name);
    State[AIndex] := 1;
    Needs := TStringList.Create;
    try
      Needs.CommaText := StringReplace(FMuses[AIndex].Requires, ' ', '', [rfReplaceAll]);
      for I := 0 to Needs.Count - 1 do
      begin
        Need := Needs[I];
        if Need = '' then Continue;
        J := IndexOfName(Need);
        if J < 0 then
          raise EMuseError.Create('Muse "' + FMuses[AIndex].Name + '" requires "' + Need +
            '", which is not installed');
        Visit(J, AFrom + ' -> ' + FMuses[AIndex].Name);
      end;
    finally
      Needs.Free;
    end;
    State[AIndex] := 2;
    Result.Add(Pointer(AIndex));
  end;

var
  I: Integer;
begin
  Result := TList.Create;
  try
    SetLength(State, Length(FMuses));
    for I := 0 to High(FMuses) do
      Visit(I, FMuses[I].Name);
  except
    Result.Free;
    raise;
  end;
end;

procedure TMuseRegistry.LoadAll(AContext: TMuseContext);
var
  Order: TList;
  I: Integer;
begin
  if FLoaded then raise EMuseError.Create('Muses are already loaded');
  if AContext = nil then raise EMuseError.Create('LoadAll needs a context');
  Order := LoadOrder;       { checks requirements and cycles before anything runs }
  try
    FLoaded := True;
    for I := 0 to Order.Count - 1 do
      try
        FMuses[Integer(Order[I])].Register(AContext);
      except
        on E: Exception do
          raise EMuseError.Create('Muse "' + FMuses[Integer(Order[I])].Name +
            '" failed to register: ' + E.Message);
      end;
    for I := 0 to Order.Count - 1 do
      try
        FMuses[Integer(Order[I])].Boot(AContext);
      except
        on E: Exception do
          raise EMuseError.Create('Muse "' + FMuses[Integer(Order[I])].Name +
            '" failed to boot: ' + E.Message);
      end;
  finally
    Order.Free;
  end;
end;

end.
