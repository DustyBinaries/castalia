unit CastaliaEvents;

{$I Castalia.inc}

{ Events and listeners (ROADMAP phase 6, see docs/services.md): decouple "something
  happened" from "what to do about it".

      Events := TEventDispatcher.Create;                 // IEventDispatcher
      Events.Listen('user.registered', SendWelcome);     // procedure(const AEvent, APayload: TCString) of object
      Events.Listen('*', AuditLog);                      // '*' hears every event
      Events.Fire('user.registered', 'id=7');            // returns how many listeners ran

  The payload is a TCString (usually flat JSON). Listeners run synchronously on the
  firing thread, in the order registered (named listeners first, then '*'). The
  dispatcher is thread-safe: Fire takes a snapshot of the listeners under the lock and
  calls them outside it, so a listener may Listen/Forget/Fire again. If a listener
  raises, the remaining ones still run and the first exception is re-raised as
  EEventError once all have run. Event names are non-empty, case-insensitive, up to
  100 bytes. The same method registered twice for one event is kept once. }

interface

uses
  SysUtils, Classes, SyncObjs, CastaliaStrings;

type
  EEventError = class(Exception);

  TEventListener = procedure(const AEvent, APayload: TCString) of object;

  IEventDispatcher = interface
    ['{2E7A94D1-58B3-4C0F-A6D2-91B8E3F40C77}']
    procedure Listen(const AEvent: TCString; AListener: TEventListener);
    { Removes that listener from that event; no-op when not registered. }
    procedure Forget(const AEvent: TCString; AListener: TEventListener);
    { Removes every listener of an event ('' = of all events). }
    procedure ForgetAll(const AEvent: TCString = '');
    function Fire(const AEvent, APayload: TCString): Integer;
    function ListenerCount(const AEvent: TCString): Integer;
  end;

  TEventDispatcher = class(TInterfacedObject, IEventDispatcher)
  private
    FLock: TCriticalSection;
    FEvents: TStringList;         { lower-case name -> TList of listener records, owned }
    function Normalize(const AEvent: TCString): string;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Listen(const AEvent: TCString; AListener: TEventListener);
    procedure Forget(const AEvent: TCString; AListener: TEventListener);
    procedure ForgetAll(const AEvent: TCString = '');
    function Fire(const AEvent, APayload: TCString): Integer;
    function ListenerCount(const AEvent: TCString): Integer;
  end;

implementation

type
  PListener = ^TEventListener;

  TListenerList = class
    Items: TList;
    constructor Create;
    destructor Destroy; override;
    function IndexOf(const AListener: TEventListener): Integer;
  end;

function SameListener(const A, B: TEventListener): Boolean;
begin
  Result := (TMethod(A).Code = TMethod(B).Code) and (TMethod(A).Data = TMethod(B).Data);
end;

constructor TListenerList.Create;
begin
  inherited Create;
  Items := TList.Create;
end;

destructor TListenerList.Destroy;
var
  I: Integer;
begin
  for I := 0 to Items.Count - 1 do Dispose(PListener(Items[I]));
  Items.Free;
  inherited;
end;

function TListenerList.IndexOf(const AListener: TEventListener): Integer;
begin
  for Result := 0 to Items.Count - 1 do
    if SameListener(PListener(Items[Result])^, AListener) then Exit;
  Result := -1;
end;

constructor TEventDispatcher.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FEvents := TStringList.Create;
  FEvents.Sorted := True;
  FEvents.Duplicates := dupError;
end;

destructor TEventDispatcher.Destroy;
begin
  ForgetAll;
  FEvents.Free;
  FLock.Free;
  inherited;
end;

function TEventDispatcher.Normalize(const AEvent: TCString): string;
begin
  if AEvent = '' then
    raise EEventError.Create('Event name cannot be empty');
  if Length(AEvent) > 100 then
    raise EEventError.Create('Event name is longer than 100 bytes');
  Result := LowerCase(AEvent);
end;

procedure TEventDispatcher.Listen(const AEvent: TCString; AListener: TEventListener);
var
  Key: string;
  I: Integer;
  L: TListenerList;
  P: PListener;
begin
  if not Assigned(AListener) then
    raise EEventError.Create('Listener is nil');
  Key := Normalize(AEvent);
  FLock.Enter;
  try
    I := FEvents.IndexOf(Key);
    if I < 0 then
    begin
      L := TListenerList.Create;
      FEvents.AddObject(Key, L);
    end
    else
      L := TListenerList(FEvents.Objects[I]);
    if L.IndexOf(AListener) >= 0 then Exit;
    New(P);
    P^ := AListener;
    L.Items.Add(P);
  finally
    FLock.Leave;
  end;
end;

procedure TEventDispatcher.Forget(const AEvent: TCString; AListener: TEventListener);
var
  I, J: Integer;
  L: TListenerList;
begin
  FLock.Enter;
  try
    I := FEvents.IndexOf(Normalize(AEvent));
    if I < 0 then Exit;
    L := TListenerList(FEvents.Objects[I]);
    J := L.IndexOf(AListener);
    if J >= 0 then
    begin
      Dispose(PListener(L.Items[J]));
      L.Items.Delete(J);
    end;
    if L.Items.Count = 0 then
    begin
      L.Free;
      FEvents.Delete(I);
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TEventDispatcher.ForgetAll(const AEvent: TCString);
var
  I: Integer;
begin
  FLock.Enter;
  try
    if AEvent = '' then
    begin
      for I := 0 to FEvents.Count - 1 do FEvents.Objects[I].Free;
      FEvents.Clear;
    end
    else
    begin
      I := FEvents.IndexOf(Normalize(AEvent));
      if I >= 0 then
      begin
        FEvents.Objects[I].Free;
        FEvents.Delete(I);
      end;
    end;
  finally
    FLock.Leave;
  end;
end;

function TEventDispatcher.ListenerCount(const AEvent: TCString): Integer;
var
  I: Integer;
begin
  Result := 0;
  FLock.Enter;
  try
    I := FEvents.IndexOf(Normalize(AEvent));
    if I >= 0 then Result := TListenerList(FEvents.Objects[I]).Items.Count;
  finally
    FLock.Leave;
  end;
end;

function TEventDispatcher.Fire(const AEvent, APayload: TCString): Integer;
var
  Key, FirstError: string;
  Snapshot: array of TEventListener;
  N, I: Integer;
  Failed: Boolean;

  procedure Collect(const AName: string);
  var
    K, J: Integer;
    L: TListenerList;
  begin
    K := FEvents.IndexOf(AName);
    if K < 0 then Exit;
    L := TListenerList(FEvents.Objects[K]);
    SetLength(Snapshot, N + L.Items.Count);
    for J := 0 to L.Items.Count - 1 do
    begin
      Snapshot[N] := PListener(L.Items[J])^;
      Inc(N);
    end;
  end;

begin
  Key := Normalize(AEvent);
  N := 0;
  FLock.Enter;
  try
    Collect(Key);
    if Key <> '*' then Collect('*');
  finally
    FLock.Leave;
  end;
  Failed := False;
  FirstError := '';
  for I := 0 to N - 1 do
    try
      Snapshot[I](AEvent, APayload);
    except
      on E: Exception do
        if not Failed then
        begin
          Failed := True;
          FirstError := E.ClassName + ': ' + E.Message;
        end;
    end;
  Result := N;
  if Failed then
    raise EEventError.CreateFmt('Listener of "%s" failed (%s)', [AEvent, FirstError]);
end;

end.
