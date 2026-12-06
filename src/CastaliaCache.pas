unit CastaliaCache;

{$I Castalia.inc}

{ Cache (ROADMAP phase 6, see docs/services.md): string values by string key, with an
  optional time to live.

      Cache := TMemoryCache.Create;            // ICache, refcounted: hold it in an ICache
      Cache.Put('rates', Json, 60);            // 60 seconds; 0 = until forgotten/evicted
      if Cache.Get('rates', Json) then ...
      Json := Cache.Remember('rates', 60, Load);   // Load: function(const AKey): TCString of object
      Cache.Forget('rates');

  Values are TCString (UTF-8), so a cached JSON or rendered fragment goes in as is.
  Keys are compared exactly (case-sensitive), may not be empty and are capped at 250
  bytes. TMemoryCache is safe to share between Indy threads (one lock; Remember runs
  the loader outside it, so two threads that miss together may both load, last write
  wins). MaxEntries (default 1000, 0 = unlimited) evicts the entry closest to expiry,
  or the oldest when none expires, after dropping the expired ones.
  Time comes from Clock (a function returning a TDateTime) so tests need no sleeping. }

interface

uses
  SysUtils, Classes, SyncObjs, CastaliaStrings;

const
  MaxCacheKeyBytes = 250;

type
  ECacheError = class(Exception);

  TCacheLoader = function(const AKey: TCString): TCString of object;
  TCacheClock = function: TDateTime of object;

  ICache = interface
    ['{6C1B0F55-3A8E-4D6B-9E2A-5F7D1C0A9B31}']
    { False when missing or expired. AValue is left alone on a miss. }
    function Get(const AKey: TCString; var AValue: TCString): Boolean;
    { ATtlSeconds <= 0 = no expiry. Replaces any existing value. }
    procedure Put(const AKey, AValue: TCString; ATtlSeconds: Integer = 0);
    function Has(const AKey: TCString): Boolean;
    procedure Forget(const AKey: TCString);
    procedure Clear;
    { Returns the cached value, or calls ALoader, stores its result and returns it. }
    function Remember(const AKey: TCString; ATtlSeconds: Integer;
      ALoader: TCacheLoader): TCString;
  end;

  TMemoryCache = class(TInterfacedObject, ICache)
  private
    FLock: TCriticalSection;
    FItems: TStringList;          { key -> TCacheEntry, sorted, owned }
    FMaxEntries: Integer;
    FClock: TCacheClock;
    function Now: TDateTime;
    procedure CheckKey(const AKey: TCString);
    procedure DropExpired;
    procedure EvictOne;
    procedure SetMaxEntries(AValue: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    function Get(const AKey: TCString; var AValue: TCString): Boolean;
    procedure Put(const AKey, AValue: TCString; ATtlSeconds: Integer = 0);
    function Has(const AKey: TCString): Boolean;
    procedure Forget(const AKey: TCString);
    procedure Clear;
    function Remember(const AKey: TCString; ATtlSeconds: Integer;
      ALoader: TCacheLoader): TCString;
    { Entries held, expired ones not yet dropped included. }
    function Count: Integer;
    property MaxEntries: Integer read FMaxEntries write SetMaxEntries;
    { nil = the system clock. }
    property Clock: TCacheClock read FClock write FClock;
  end;

implementation

type
  TCacheEntry = class
    Value: TCString;
    Expires: TDateTime;           { 0 = never }
    Stored: TDateTime;
  end;

const
  SecondsPerDay = 86400;

constructor TMemoryCache.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FItems := TStringList.Create;
  FItems.Sorted := True;
  FItems.Duplicates := dupError;
  FItems.CaseSensitive := True;
  FMaxEntries := 1000;
end;

destructor TMemoryCache.Destroy;
begin
  Clear;
  FItems.Free;
  FLock.Free;
  inherited;
end;

function TMemoryCache.Now: TDateTime;
begin
  if Assigned(FClock) then
    Result := FClock
  else
    Result := SysUtils.Now;
end;

procedure TMemoryCache.CheckKey(const AKey: TCString);
begin
  if AKey = '' then
    raise ECacheError.Create('Cache key cannot be empty');
  if Length(AKey) > MaxCacheKeyBytes then
    raise ECacheError.CreateFmt('Cache key is longer than %d bytes', [MaxCacheKeyBytes]);
end;

procedure TMemoryCache.DropExpired;
var
  I: Integer;
  T: TDateTime;
  E: TCacheEntry;
begin
  T := Now;
  for I := FItems.Count - 1 downto 0 do
  begin
    E := TCacheEntry(FItems.Objects[I]);
    if (E.Expires <> 0) and (E.Expires <= T) then
    begin
      E.Free;
      FItems.Delete(I);
    end;
  end;
end;

procedure TMemoryCache.EvictOne;
var
  I, Best: Integer;
  E, B: TCacheEntry;
begin
  Best := -1;
  B := nil;
  for I := 0 to FItems.Count - 1 do
  begin
    E := TCacheEntry(FItems.Objects[I]);
    if (B = nil) or
       ((E.Expires <> 0) and ((B.Expires = 0) or (E.Expires < B.Expires))) or
       ((E.Expires = 0) and (B.Expires = 0) and (E.Stored < B.Stored)) then
    begin
      Best := I;
      B := E;
    end;
  end;
  if Best >= 0 then
  begin
    B.Free;
    FItems.Delete(Best);
  end;
end;

procedure TMemoryCache.SetMaxEntries(AValue: Integer);
begin
  FLock.Enter;
  try
    if AValue < 0 then AValue := 0;
    FMaxEntries := AValue;
    if FMaxEntries > 0 then
    begin
      if FItems.Count > FMaxEntries then DropExpired;
      while FItems.Count > FMaxEntries do EvictOne;
    end;
  finally
    FLock.Leave;
  end;
end;

function TMemoryCache.Get(const AKey: TCString; var AValue: TCString): Boolean;
var
  I: Integer;
  E: TCacheEntry;
begin
  CheckKey(AKey);
  Result := False;
  FLock.Enter;
  try
    I := FItems.IndexOf(AKey);
    if I < 0 then Exit;
    E := TCacheEntry(FItems.Objects[I]);
    if (E.Expires <> 0) and (E.Expires <= Now) then
    begin
      E.Free;
      FItems.Delete(I);
      Exit;
    end;
    AValue := E.Value;
    Result := True;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryCache.Put(const AKey, AValue: TCString; ATtlSeconds: Integer);
var
  I: Integer;
  E: TCacheEntry;
begin
  CheckKey(AKey);
  FLock.Enter;
  try
    I := FItems.IndexOf(AKey);
    if I >= 0 then
      E := TCacheEntry(FItems.Objects[I])
    else
    begin
      if (FMaxEntries > 0) and (FItems.Count >= FMaxEntries) then
      begin
        DropExpired;
        while FItems.Count >= FMaxEntries do EvictOne;
      end;
      E := TCacheEntry.Create;
      FItems.AddObject(AKey, E);
    end;
    E.Value := AValue;
    E.Stored := Now;
    if ATtlSeconds > 0 then
      E.Expires := E.Stored + ATtlSeconds / SecondsPerDay
    else
      E.Expires := 0;
  finally
    FLock.Leave;
  end;
end;

function TMemoryCache.Has(const AKey: TCString): Boolean;
var
  Dummy: TCString;
begin
  Result := Get(AKey, Dummy);
end;

procedure TMemoryCache.Forget(const AKey: TCString);
var
  I: Integer;
begin
  CheckKey(AKey);
  FLock.Enter;
  try
    I := FItems.IndexOf(AKey);
    if I >= 0 then
    begin
      FItems.Objects[I].Free;
      FItems.Delete(I);
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TMemoryCache.Clear;
var
  I: Integer;
begin
  FLock.Enter;
  try
    for I := 0 to FItems.Count - 1 do FItems.Objects[I].Free;
    FItems.Clear;
  finally
    FLock.Leave;
  end;
end;

function TMemoryCache.Remember(const AKey: TCString; ATtlSeconds: Integer;
  ALoader: TCacheLoader): TCString;
begin
  if Get(AKey, Result) then Exit;
  if not Assigned(ALoader) then
    raise ECacheError.Create('Remember needs a loader');
  Result := ALoader(AKey);
  Put(AKey, Result, ATtlSeconds);
end;

function TMemoryCache.Count: Integer;
begin
  FLock.Enter;
  try
    Result := FItems.Count;
  finally
    FLock.Leave;
  end;
end;

end.
