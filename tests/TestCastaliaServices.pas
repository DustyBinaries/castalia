unit TestCastaliaServices;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, TestFramework, CastaliaStrings, CastaliaCache, CastaliaEvents;

type
  TTestCastaliaCache = class(TTestCase)
  private
    FNow: TDateTime;
    FLoads: Integer;
    function FakeClock: TDateTime;
    function Load(const AKey: TCString): TCString;
  published
    procedure PutGetForget;
    procedure MissLeavesValueAlone;
    procedure TtlExpiresAndZeroNeverDoes;
    procedure PutReplacesAndResetsTtl;
    procedure RememberLoadsOnce;
    procedure RememberAfterExpiryReloads;
    procedure KeysAreCaseSensitiveAndValidated;
    procedure EvictsClosestToExpiryThenOldest;
    procedure ExpiredAreDroppedBeforeEvicting;
    procedure ClearEmptiesIt;
    procedure Utf8ValuesSurvive;
  end;

  TTestCastaliaEvents = class(TTestCase)
  private
    FLog: TStringList;
    procedure A(const AEvent, APayload: TCString);
    procedure B(const AEvent, APayload: TCString);
    procedure Boom(const AEvent, APayload: TCString);
    procedure Any(const AEvent, APayload: TCString);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ListenersRunInOrderWithPayload;
    procedure WildcardHearsEverythingAfterNamed;
    procedure NamesIgnoreCase;
    procedure SameListenerTwiceKeptOnce;
    procedure ForgetRemovesOneListener;
    procedure ForgetAllByEventAndEverything;
    procedure FireWithNoListenersIsZero;
    procedure FailingListenerDoesNotStopOthers;
    procedure BadNamesRaise;
  end;

implementation

{ TTestCastaliaCache }

function TTestCastaliaCache.FakeClock: TDateTime;
begin
  Result := FNow;
end;

function TTestCastaliaCache.Load(const AKey: TCString): TCString;
begin
  Inc(FLoads);
  Result := 'loaded:' + AKey;
end;

procedure TTestCastaliaCache.PutGetForget;
var
  C: ICache;
  V: TCString;
begin
  C := TMemoryCache.Create;
  C.Put('a', '1');
  Check(C.Get('a', V));
  CheckEquals('1', V);
  Check(C.Has('a'));
  C.Forget('a');
  Check(not C.Has('a'));
  C.Forget('a');
end;

procedure TTestCastaliaCache.MissLeavesValueAlone;
var
  C: ICache;
  V: TCString;
begin
  C := TMemoryCache.Create;
  V := 'keep';
  Check(not C.Get('nope', V));
  CheckEquals('keep', V);
end;

procedure TTestCastaliaCache.TtlExpiresAndZeroNeverDoes;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  C.Put('short', 'x', 10);
  C.Put('forever', 'y');
  FNow := FNow + 9 / 86400;
  Check(C.Has('short'));
  FNow := FNow + 2 / 86400;
  Check(not C.Has('short'));
  Check(C.Has('forever'));
  FNow := FNow + 1000;
  Check(C.Has('forever'));
end;

procedure TTestCastaliaCache.PutReplacesAndResetsTtl;
var
  M: TMemoryCache;
  C: ICache;
  V: TCString;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  C.Put('k', 'old', 10);
  FNow := FNow + 8 / 86400;
  C.Put('k', 'new', 10);
  FNow := FNow + 8 / 86400;
  Check(C.Get('k', V));
  CheckEquals('new', V);
  C.Put('k', 'forever');
  FNow := FNow + 100;
  Check(C.Has('k'));
  CheckEquals(1, M.Count);
end;

procedure TTestCastaliaCache.RememberLoadsOnce;
var
  C: ICache;
begin
  C := TMemoryCache.Create;
  FLoads := 0;
  CheckEquals('loaded:k', C.Remember('k', 60, Load));
  CheckEquals('loaded:k', C.Remember('k', 60, Load));
  CheckEquals(1, FLoads);
end;

procedure TTestCastaliaCache.RememberAfterExpiryReloads;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  FLoads := 0;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  C.Remember('k', 5, Load);
  FNow := FNow + 6 / 86400;
  C.Remember('k', 5, Load);
  CheckEquals(2, FLoads);
end;

procedure TTestCastaliaCache.KeysAreCaseSensitiveAndValidated;
var
  C: ICache;
  V: TCString;
  Raised: Boolean;
begin
  C := TMemoryCache.Create;
  C.Put('Key', '1');
  Check(not C.Has('key'));
  Raised := False;
  try C.Put('', 'x'); except on ECacheError do Raised := True; end;
  Check(Raised, 'empty key');
  Raised := False;
  try C.Get(StringOfChar('k', MaxCacheKeyBytes + 1), V); except on ECacheError do Raised := True; end;
  Check(Raised, 'long key');
  Raised := False;
  try C.Remember('k', 1, nil); except on ECacheError do Raised := True; end;
  Check(Raised, 'nil loader');
end;

procedure TTestCastaliaCache.EvictsClosestToExpiryThenOldest;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  M.MaxEntries := 3;
  C.Put('late', '1', 100);
  C.Put('soon', '2', 10);
  C.Put('never', '3');
  C.Put('new', '4', 50);
  CheckEquals(3, M.Count);
  Check(not C.Has('soon'), 'closest to expiry goes first');
  Check(C.Has('late') and C.Has('never') and C.Has('new'));

  C.Clear;
  C.Put('first', '1');
  FNow := FNow + 1 / 86400;
  C.Put('second', '2');
  FNow := FNow + 1 / 86400;
  C.Put('third', '3');
  FNow := FNow + 1 / 86400;
  C.Put('fourth', '4');
  Check(not C.Has('first'), 'oldest non-expiring goes when nothing expires');
  Check(C.Has('fourth'));
end;

procedure TTestCastaliaCache.ExpiredAreDroppedBeforeEvicting;
var
  M: TMemoryCache;
  C: ICache;
begin
  FNow := 40000;
  M := TMemoryCache.Create;
  M.Clock := FakeClock;
  C := M;
  M.MaxEntries := 2;
  C.Put('stale', '1', 5);
  C.Put('live', '2');
  FNow := FNow + 10 / 86400;
  C.Put('fresh', '3');
  Check(C.Has('live'), 'a live entry is not evicted while an expired one exists');
  Check(C.Has('fresh'));
  CheckEquals(2, M.Count);
end;

procedure TTestCastaliaCache.ClearEmptiesIt;
var
  M: TMemoryCache;
  C: ICache;
begin
  M := TMemoryCache.Create;
  C := M;
  C.Put('a', '1');
  C.Put('b', '2');
  C.Clear;
  CheckEquals(0, M.Count);
end;

procedure TTestCastaliaCache.Utf8ValuesSurvive;
var
  C: ICache;
  V: TCString;
begin
  C := TMemoryCache.Create;
  C.Put('k', #$C3#$A7#$C3#$A3'o');
  Check(C.Get('k', V));
  CheckEquals(#$C3#$A7#$C3#$A3'o', V);
end;

{ TTestCastaliaEvents }

procedure TTestCastaliaEvents.SetUp;
begin
  FLog := TStringList.Create;
end;

procedure TTestCastaliaEvents.TearDown;
begin
  FLog.Free;
end;

procedure TTestCastaliaEvents.A(const AEvent, APayload: TCString);
begin
  FLog.Add('A:' + AEvent + ':' + APayload);
end;

procedure TTestCastaliaEvents.B(const AEvent, APayload: TCString);
begin
  FLog.Add('B:' + AEvent + ':' + APayload);
end;

procedure TTestCastaliaEvents.Any(const AEvent, APayload: TCString);
begin
  FLog.Add('*:' + AEvent);
end;

procedure TTestCastaliaEvents.Boom(const AEvent, APayload: TCString);
begin
  raise Exception.Create('boom');
end;

procedure TTestCastaliaEvents.ListenersRunInOrderWithPayload;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('x', B);
  CheckEquals(2, E.Fire('x', 'p'));
  CheckEquals('A:x:p|B:x:p', StringReplace(Trim(FLog.Text), #13#10, '|', [rfReplaceAll]));
end;

procedure TTestCastaliaEvents.WildcardHearsEverythingAfterNamed;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('*', Any);
  E.Listen('x', A);
  CheckEquals(2, E.Fire('x', ''));
  CheckEquals('A:x:', FLog[0]);
  CheckEquals('*:x', FLog[1]);
  CheckEquals(1, E.Fire('other', ''));
  CheckEquals(1, E.Fire('*', ''));
end;

procedure TTestCastaliaEvents.NamesIgnoreCase;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('User.Registered', A);
  CheckEquals(1, E.Fire('user.registered', ''));
  CheckEquals(1, E.ListenerCount('USER.REGISTERED'));
end;

procedure TTestCastaliaEvents.SameListenerTwiceKeptOnce;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('x', A);
  CheckEquals(1, E.ListenerCount('x'));
end;

procedure TTestCastaliaEvents.ForgetRemovesOneListener;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('x', B);
  E.Forget('x', A);
  E.Forget('x', A);
  E.Forget('nope', A);
  CheckEquals(1, E.ListenerCount('x'));
  E.Fire('x', '');
  CheckEquals('B:x:', FLog[0]);
end;

procedure TTestCastaliaEvents.ForgetAllByEventAndEverything;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', A);
  E.Listen('y', A);
  E.ForgetAll('x');
  CheckEquals(0, E.ListenerCount('x'));
  CheckEquals(1, E.ListenerCount('y'));
  E.ForgetAll;
  CheckEquals(0, E.ListenerCount('y'));
end;

procedure TTestCastaliaEvents.FireWithNoListenersIsZero;
var
  E: IEventDispatcher;
begin
  E := TEventDispatcher.Create;
  CheckEquals(0, E.Fire('x', ''));
end;

procedure TTestCastaliaEvents.FailingListenerDoesNotStopOthers;
var
  E: IEventDispatcher;
  Raised: Boolean;
begin
  E := TEventDispatcher.Create;
  E.Listen('x', Boom);
  E.Listen('x', B);
  Raised := False;
  try
    E.Fire('x', 'p');
  except
    on Ex: EEventError do
    begin
      Raised := True;
      Check(Pos('boom', Ex.Message) > 0, Ex.Message);
    end;
  end;
  Check(Raised);
  CheckEquals('B:x:p', FLog[0]);
end;

procedure TTestCastaliaEvents.BadNamesRaise;
var
  E: IEventDispatcher;
  Raised: Boolean;
begin
  E := TEventDispatcher.Create;
  Raised := False;
  try E.Listen('', A); except on EEventError do Raised := True; end;
  Check(Raised, 'empty name');
  Raised := False;
  try E.Listen('x', nil); except on EEventError do Raised := True; end;
  Check(Raised, 'nil listener');
end;

initialization
  RegisterTest(TTestCastaliaCache.Suite);
  RegisterTest(TTestCastaliaEvents.Suite);

end.
