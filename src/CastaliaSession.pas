unit CastaliaSession;

{$I Castalia.inc}

{ Server-side sessions (ROADMAP phase 6).

      Sessions := TSessionManager.Create(TMemorySessionStore.Create(7200), AppKey);
      App.Router.Use(Sessions.Middleware);        // before the handlers
      App.AddFinisher(Sessions.Finish);           // after them: saves and sets the cookie
      ...
      Req.Session.Put('user_id', '42')            // in a handler
      (Req.Session as TCastaliaSession)           // typed access; controllers have Session

  How it works
    - The browser only holds an opaque, random 256-bit id in a signed cookie; the data
      lives on the server in a store (memory, or one file per session). A client can
      neither read nor edit its session, and cannot choose its own id: an id that the
      store does not know is ignored and a fresh one is issued (no session fixation).
    - Sessions are LAZY. Nothing touches the store or sets a cookie until a handler
      reads or writes the session, so static files and API calls that never use it
      stay cookie-free and cheap.
    - A session that ends up empty is not stored and its cookie is removed.
    - Values are strings (TCString). Names may not be empty, contain '=' or control
      characters, or start with '_flash.' (reserved). Lookups are case-sensitive.
    - Flash data (Flash/GetFlash) is for one message to the NEXT request, such as
      "saved" after a redirect: it is readable on the next request that uses the
      session, then gone.
    - Call Regenerate after any change of privilege (login, logout, role change): it
      keeps the data under a NEW id and deletes the old one, so an id an attacker
      learned earlier becomes useless. Invalidate wipes everything (logout).
    - Two requests of one browser that change the session at the same moment race:
      the last save wins. Keep session data small and avoid read-modify-write on hot
      keys across parallel requests.
    - Idle sessions expire on the server after the store's timeout; every request that
      uses the session renews it.

  Cookie: name "castalia_session", HttpOnly, SameSite=Lax, Path=/, and NOT Secure by
  default (development runs on http); it becomes Secure by itself on a TLS request
  (Req.IsSecure, App.EnableTls), and behind a proxy that ends TLS set CookieOptions.Secure := True.
  The signing key must be at least 16 bytes; use 32+ random bytes from configuration. }

interface

uses
  Classes, SysUtils, SyncObjs, CastaliaStrings, CastaliaCrypto, CastaliaCookies,
  CastaliaJson, CastaliaHttp;

type
  ESessionError = class(Exception);

  ISessionStore = interface
    ['{5C0C6C57-93B0-4E0B-A7A5-3D6E5F0B2A11}']
    { Fills AData (Name=Value lines) and renews the idle timer. False when there is
      no such session or it has expired (expired ones are removed). AId is checked
      with IsValidSessionId. }
    function Load(const AId: string; AData: TStrings): Boolean;
    procedure Save(const AId: string; AData: TStrings);
    procedure Delete(const AId: string);
    { Removes expired sessions; returns how many. Stores also do this now and then
      by themselves, so calling it is optional (e.g. from a timer). }
    function Collect: Integer;
  end;

  TMemorySessionStore = class(TInterfacedObject, ISessionStore)
  private
    FLock: TCriticalSection;
    FItems: TStringList;           { id -> TSessionRecord, sorted }
    FIdleSeconds: Integer;
    FSaves: Integer;
    function CollectLocked: Integer;
  public
    { Sessions are lost when the program stops. AIdleSeconds <= 0 means 7200. }
    constructor Create(AIdleSeconds: Integer = 7200);
    destructor Destroy; override;
    function Load(const AId: string; AData: TStrings): Boolean;
    procedure Save(const AId: string; AData: TStrings);
    procedure Delete(const AId: string);
    function Collect: Integer;
    function Count: Integer;
  end;

  { One file per session ("sess_<id>.json") in a folder that only the application
    should be able to read and write (never inside a served folder such as public/).
    Survives restarts. One lock serialises access: fine for a modest site; the
    database store of the data layer is the answer for more. Idle time is taken from
    the file's modification time. }
  TFileSessionStore = class(TInterfacedObject, ISessionStore)
  private
    FLock: TCriticalSection;
    FDir: string;                  { OS file name form, ends with a path delimiter }
    FIdleSeconds: Integer;
    FSaves: Integer;
    function FileFor(const AId: string): string;
    function CollectLocked: Integer;
  public
    constructor Create(const ADirectory: TCString; AIdleSeconds: Integer = 7200);
    destructor Destroy; override;
    function Load(const AId: string; AData: TStrings): Boolean;
    procedure Save(const AId: string; AData: TStrings);
    procedure Delete(const AId: string);
    function Collect: Integer;
  end;

  TCastaliaSession = class(TCastaliaSessionBase)
  private
    FStore: ISessionStore;
    FCookieId: string;             { id the browser sent ('' if none or not valid) }
    FLoaded: Boolean;
    FId: string;
    FIsNew: Boolean;
    FDirty: Boolean;
    FRegenerated: Boolean;
    FData: TStringList;            { Name=Value, exact-case lookups }
    FFlashRead: TStringList;       { flash from the previous request }
    FFlashNext: TStringList;       { flash for the next request }
    FRetired: TStringList;         { ids to delete from the store at the end }
    procedure EnsureLoaded;
    function FindKey(AList: TStringList; const AName: string): Integer;
    procedure SetPair(AList: TStringList; const AName, AValue: string);
    procedure CheckName(const AName: string);
  public
    constructor Create(AStore: ISessionStore; const ACookieId: string);
    destructor Destroy; override;

    function Id: string;
    { True when the browser had no (valid, unexpired) session: this one was just made. }
    function IsNew: Boolean;
    function Has(const AName: TCString): Boolean;
    function Get(const AName: TCString; const ADefault: TCString = ''): TCString;
    procedure Put(const AName, AValue: TCString);
    procedure Forget(const AName: TCString);
    { Removes every value (the session itself stays; see Invalidate). }
    procedure Clear;
    function Count: Integer;

    { A message for the next request only. }
    procedure Flash(const AName, AValue: TCString);
    function HasFlash(const AName: TCString): Boolean;
    function GetFlash(const AName: TCString; const ADefault: TCString = ''): TCString;

    { New id, same data; the old id stops working. Do this after login/logout. }
    procedure Regenerate;
    { Wipes the session completely and drops the cookie (logout). Anything stored
      afterwards starts a brand-new session. }
    procedure Invalidate;

    { Used by TSessionManager. }
    property Loaded: Boolean read FLoaded;
    property CookieId: string read FCookieId;
    property Dirty: Boolean read FDirty;
    property Regenerated: Boolean read FRegenerated;
    property Retired: TStringList read FRetired;
    { Data plus pending flash, as it must be stored. }
    procedure BuildStorable(AInto: TStrings);
    function IsEmpty: Boolean;
  end;

  TSessionManager = class
  private
    FStore: ISessionStore;
    FKey: TCString;
    FCookieName: TCString;
    FCookieOptions: TCookieOptions;
  public
    { AKey signs the cookie; at least 16 bytes (ECookieError otherwise). }
    constructor Create(AStore: ISessionStore; const AKey: TCString);
    { Router.Use(Sessions.Middleware) }
    procedure Middleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
      var Proceed: Boolean);
    { App.AddFinisher(Sessions.Finish) }
    procedure Finish(Req: TCastaliaRequest; Res: TCastaliaResponse);
    property CookieName: TCString read FCookieName write FCookieName;
    property CookieOptions: TCookieOptions read FCookieOptions write FCookieOptions;
    property Store: ISessionStore read FStore;
  end;

{ 64 lowercase hex digits (what NewSessionId makes). Anything else is never used as a
  store key, so a client cannot smuggle path characters into a file name. }
function IsValidSessionId(const AId: string): Boolean;
function NewSessionId: string;

{ The request's session, or nil when the session middleware has not run. }
function SessionOf(Req: TCastaliaRequest): TCastaliaSession;

implementation

uses
  Windows;

const
  FlashPrefix = '_flash.';
  SessionIdBytes = 32;

function IsValidSessionId(const AId: string): Boolean;
var
  I: Integer;
begin
  Result := Length(AId) = SessionIdBytes * 2;
  if not Result then Exit;
  for I := 1 to Length(AId) do
    if not (AId[I] in ['0'..'9', 'a'..'f']) then
    begin
      Result := False;
      Exit;
    end;
end;

function NewSessionId: string;
begin
  Result := RandomHex(SessionIdBytes);
end;

function SessionOf(Req: TCastaliaRequest): TCastaliaSession;
begin
  if Req.Session is TCastaliaSession then
    Result := TCastaliaSession(Req.Session)
  else
    Result := nil;
end;

{ ---- (de)serialisation shared by the stores: a flat JSON object ---- }

function EncodeData(AData: TStrings): TCString;
var
  I: Integer;
begin
  Result := '{';
  for I := 0 to AData.Count - 1 do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + JsonStr(AData.Names[I]) + ':' +
      JsonStr(Copy(AData[I], Pos('=', AData[I]) + 1, MaxInt));
  end;
  Result := Result + '}';
end;

function DecodeData(const AText: TCString; AData: TStrings): Boolean;
begin
  AData.Clear;
  Result := JsonParseFlat(AText, AData);
  if not Result then AData.Clear;
end;

{ ---- memory store ---- }

type
  TSessionRecord = class
    Json: TCString;
    LastAccess: TDateTime;
  end;

const
  CollectEvery = 200;       { saves between automatic sweeps }

function IdleExpired(ALast: TDateTime; AIdleSeconds: Integer): Boolean;
begin
  Result := (Now - ALast) * 86400 > AIdleSeconds;
end;

constructor TMemorySessionStore.Create(AIdleSeconds: Integer);
begin
  inherited Create;
  if AIdleSeconds <= 0 then AIdleSeconds := 7200;
  FIdleSeconds := AIdleSeconds;
  FLock := TCriticalSection.Create;
  FItems := TStringList.Create;
  FItems.Sorted := True;
  FItems.CaseSensitive := True;
  FItems.Duplicates := dupError;
end;

destructor TMemorySessionStore.Destroy;
var
  I: Integer;
begin
  for I := 0 to FItems.Count - 1 do
    FItems.Objects[I].Free;
  FItems.Free;
  FLock.Free;
  inherited Destroy;
end;

function TMemorySessionStore.Load(const AId: string; AData: TStrings): Boolean;
var
  I: Integer;
  Rec: TSessionRecord;
begin
  Result := False;
  if not IsValidSessionId(AId) then Exit;
  FLock.Enter;
  try
    I := FItems.IndexOf(AId);
    if I < 0 then Exit;
    Rec := TSessionRecord(FItems.Objects[I]);
    if IdleExpired(Rec.LastAccess, FIdleSeconds) then
    begin
      Rec.Free;
      FItems.Delete(I);
      Exit;
    end;
    Rec.LastAccess := Now;
    Result := DecodeData(Rec.Json, AData);
  finally
    FLock.Leave;
  end;
end;

procedure TMemorySessionStore.Save(const AId: string; AData: TStrings);
var
  I: Integer;
  Rec: TSessionRecord;
begin
  if not IsValidSessionId(AId) then
    raise ESessionError.Create('Invalid session id');
  FLock.Enter;
  try
    I := FItems.IndexOf(AId);
    if I >= 0 then
      Rec := TSessionRecord(FItems.Objects[I])
    else
    begin
      Rec := TSessionRecord.Create;
      FItems.AddObject(AId, Rec);
    end;
    Rec.Json := EncodeData(AData);
    Rec.LastAccess := Now;
    Inc(FSaves);
    if FSaves mod CollectEvery = 0 then CollectLocked;
  finally
    FLock.Leave;
  end;
end;

procedure TMemorySessionStore.Delete(const AId: string);
var
  I: Integer;
begin
  FLock.Enter;
  try
    I := FItems.IndexOf(AId);
    if I >= 0 then
    begin
      FItems.Objects[I].Free;
      FItems.Delete(I);
    end;
  finally
    FLock.Leave;
  end;
end;

function TMemorySessionStore.CollectLocked: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := FItems.Count - 1 downto 0 do
    if IdleExpired(TSessionRecord(FItems.Objects[I]).LastAccess, FIdleSeconds) then
    begin
      FItems.Objects[I].Free;
      FItems.Delete(I);
      Inc(Result);
    end;
end;

function TMemorySessionStore.Collect: Integer;
begin
  FLock.Enter;
  try
    Result := CollectLocked;
  finally
    FLock.Leave;
  end;
end;

function TMemorySessionStore.Count: Integer;
begin
  FLock.Enter;
  try
    Result := FItems.Count;
  finally
    FLock.Leave;
  end;
end;

{ ---- file store ---- }

constructor TFileSessionStore.Create(const ADirectory: TCString; AIdleSeconds: Integer);
begin
  inherited Create;
  if AIdleSeconds <= 0 then AIdleSeconds := 7200;
  FIdleSeconds := AIdleSeconds;
  FDir := IncludeTrailingPathDelimiter(ExpandFileName(CStrToFileName(ADirectory)));   { D7 ForceDirectories raises on a bare relative name }
  FLock := TCriticalSection.Create;
  if not ForceDirectories(FDir) then
    raise ESessionError.Create('Cannot create the session folder "' + FDir + '"');
end;

destructor TFileSessionStore.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TFileSessionStore.FileFor(const AId: string): string;
begin
  if not IsValidSessionId(AId) then
    raise ESessionError.Create('Invalid session id');
  Result := FDir + 'sess_' + AId + '.json';
end;

function ReadWholeFile(AStream: TStream): TCString;
var
  Raw: TUtf8Bytes;
begin
  SetLength(Raw, AStream.Size);
  if AStream.Size > 0 then
  begin
    AStream.Position := 0;
    AStream.ReadBuffer(Raw[1], AStream.Size);
  end;
  Result := Utf8ToCStr(Raw);
end;

function TFileSessionStore.Load(const AId: string; AData: TStrings): Boolean;
var
  Name: string;
  Stream: TFileStream;
  Stamp: TDateTime;
begin
  Result := False;
  if not IsValidSessionId(AId) then Exit;
  Name := FileFor(AId);
  FLock.Enter;
  try
    if not FileExists(Name) then Exit;
    Stamp := FileDateToDateTime(FileAge(Name));
    if IdleExpired(Stamp, FIdleSeconds) then
    begin
      SysUtils.DeleteFile(Name);
      Exit;
    end;
    try
      Stream := TFileStream.Create(Name, fmOpenReadWrite or fmShareDenyWrite);
    except
      on EFOpenError do Exit;
    end;
    try
      Result := DecodeData(ReadWholeFile(Stream), AData);
      if Result then
        FileSetDate(Stream.Handle, DateTimeToFileDate(Now));     { renew the idle timer }
    finally
      Stream.Free;
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TFileSessionStore.Save(const AId: string; AData: TStrings);
var
  Name, Temp: string;
  Raw: TUtf8Bytes;
  Stream: TFileStream;
begin
  Name := FileFor(AId);
  Temp := ChangeFileExt(Name, '.tmp');
  Raw := CStrToUtf8(EncodeData(AData));
  FLock.Enter;
  try
    { write a temp file and swap it in, so a crash never leaves half a session }
    Stream := TFileStream.Create(Temp, fmCreate);
    try
      if Length(Raw) > 0 then Stream.WriteBuffer(Raw[1], Length(Raw));
    finally
      Stream.Free;
    end;
    if not MoveFileEx(PChar(Temp), PChar(Name), MOVEFILE_REPLACE_EXISTING) then
    begin
      SysUtils.DeleteFile(Temp);
      raise ESessionError.Create('Cannot write the session file: ' +
        SysErrorMessage(GetLastError));
    end;
    Inc(FSaves);
    if FSaves mod (CollectEvery * 2) = 0 then CollectLocked;
  finally
    FLock.Leave;
  end;
end;

procedure TFileSessionStore.Delete(const AId: string);
begin
  if not IsValidSessionId(AId) then Exit;
  FLock.Enter;
  try
    SysUtils.DeleteFile(FileFor(AId));
  finally
    FLock.Leave;
  end;
end;

function TFileSessionStore.CollectLocked: Integer;
var
  SR: TSearchRec;
  Names: TStringList;
  I: Integer;
begin
  Result := 0;
  Names := TStringList.Create;
  try
    if FindFirst(FDir + 'sess_*.json', faAnyFile and not faDirectory, SR) = 0 then
    try
      repeat
        if IdleExpired(FileDateToDateTime(SR.Time), FIdleSeconds) then
          Names.Add(FDir + SR.Name);
      until FindNext(SR) <> 0;
    finally
      SysUtils.FindClose(SR);
    end;
    for I := 0 to Names.Count - 1 do
      if SysUtils.DeleteFile(Names[I]) then Inc(Result);
  finally
    Names.Free;
  end;
end;

function TFileSessionStore.Collect: Integer;
begin
  FLock.Enter;
  try
    Result := CollectLocked;
  finally
    FLock.Leave;
  end;
end;

{ ---- the per-request session ---- }

constructor TCastaliaSession.Create(AStore: ISessionStore; const ACookieId: string);
begin
  inherited Create;
  FStore := AStore;
  FCookieId := ACookieId;
  FData := TStringList.Create;
  FFlashRead := TStringList.Create;
  FFlashNext := TStringList.Create;
  FRetired := TStringList.Create;
end;

destructor TCastaliaSession.Destroy;
begin
  FRetired.Free;
  FFlashNext.Free;
  FFlashRead.Free;
  FData.Free;
  inherited Destroy;
end;

function TCastaliaSession.FindKey(AList: TStringList; const AName: string): Integer;
var
  I: Integer;
begin
  for I := 0 to AList.Count - 1 do
    if AList.Names[I] = AName then          { exact: Names/IndexOfName ignore case }
    begin
      Result := I;
      Exit;
    end;
  Result := -1;
end;

procedure TCastaliaSession.SetPair(AList: TStringList; const AName, AValue: string);
var
  I: Integer;
begin
  I := FindKey(AList, AName);
  if I >= 0 then
    AList[I] := AName + '=' + AValue
  else
    AList.Add(AName + '=' + AValue);        { Values[] would drop an empty value }
end;

procedure TCastaliaSession.CheckName(const AName: string);
var
  I: Integer;
begin
  if AName = '' then
    raise ESessionError.Create('A session key cannot be empty');
  for I := 1 to Length(AName) do
    if (AName[I] = '=') or (Ord(AName[I]) < 32) then
      raise ESessionError.Create('A session key cannot contain "=" or control characters');
  if Copy(AName, 1, Length(FlashPrefix)) = FlashPrefix then
    raise ESessionError.Create('Session keys starting with "' + FlashPrefix +
      '" are reserved (use Flash)');
end;

procedure TCastaliaSession.EnsureLoaded;
var
  I: Integer;
  Stored: TStringList;
begin
  if FLoaded then Exit;
  FLoaded := True;
  Stored := TStringList.Create;
  try
    if (FCookieId <> '') and FStore.Load(FCookieId, Stored) then
    begin
      FId := FCookieId;
      { flash from the last request becomes readable now and is not kept }
      for I := 0 to Stored.Count - 1 do
        if Copy(Stored.Names[I], 1, Length(FlashPrefix)) = FlashPrefix then
          FFlashRead.Add(Copy(Stored[I], Length(FlashPrefix) + 1, MaxInt))
        else
          FData.Add(Stored[I]);
      if FFlashRead.Count > 0 then FDirty := True;       { so the old flash is erased }
    end
    else
    begin
      FId := NewSessionId;                  { never adopt an id the client chose }
      FIsNew := True;
    end;
  finally
    Stored.Free;
  end;
end;

function TCastaliaSession.Id: string;
begin
  EnsureLoaded;
  Result := FId;
end;

function TCastaliaSession.IsNew: Boolean;
begin
  EnsureLoaded;
  Result := FIsNew;
end;

function TCastaliaSession.Has(const AName: TCString): Boolean;
begin
  EnsureLoaded;
  Result := FindKey(FData, AName) >= 0;
end;

function TCastaliaSession.Get(const AName, ADefault: TCString): TCString;
var
  I: Integer;
begin
  EnsureLoaded;
  I := FindKey(FData, AName);
  if I < 0 then
    Result := ADefault
  else
    Result := Copy(FData[I], Length(AName) + 2, MaxInt);
end;

procedure TCastaliaSession.Put(const AName, AValue: TCString);
begin
  CheckName(AName);
  EnsureLoaded;
  SetPair(FData, AName, AValue);
  FDirty := True;
end;

procedure TCastaliaSession.Forget(const AName: TCString);
var
  I: Integer;
begin
  EnsureLoaded;
  I := FindKey(FData, AName);
  if I >= 0 then
  begin
    FData.Delete(I);
    FDirty := True;
  end;
end;

procedure TCastaliaSession.Clear;
begin
  EnsureLoaded;
  if FData.Count > 0 then FDirty := True;
  FData.Clear;
end;

function TCastaliaSession.Count: Integer;
begin
  EnsureLoaded;
  Result := FData.Count;
end;

procedure TCastaliaSession.Flash(const AName, AValue: TCString);
begin
  CheckName(AName);
  EnsureLoaded;
  SetPair(FFlashNext, AName, AValue);
  FDirty := True;
end;

function TCastaliaSession.HasFlash(const AName: TCString): Boolean;
begin
  EnsureLoaded;
  Result := FindKey(FFlashRead, AName) >= 0;
end;

function TCastaliaSession.GetFlash(const AName, ADefault: TCString): TCString;
var
  I: Integer;
begin
  EnsureLoaded;
  I := FindKey(FFlashRead, AName);
  if I < 0 then
    Result := ADefault
  else
    Result := Copy(FFlashRead[I], Length(AName) + 2, MaxInt);
end;

procedure TCastaliaSession.Regenerate;
begin
  EnsureLoaded;
  FRetired.Add(FId);
  FId := NewSessionId;
  FRegenerated := True;
  FDirty := True;
end;

procedure TCastaliaSession.Invalidate;
begin
  EnsureLoaded;
  FRetired.Add(FId);
  FData.Clear;
  FFlashRead.Clear;
  FFlashNext.Clear;
  FId := NewSessionId;
  FIsNew := True;
  FRegenerated := False;
  FDirty := False;
end;

function TCastaliaSession.IsEmpty: Boolean;
begin
  Result := (FData.Count = 0) and (FFlashNext.Count = 0);
end;

procedure TCastaliaSession.BuildStorable(AInto: TStrings);
var
  I: Integer;
begin
  AInto.Clear;
  AInto.AddStrings(FData);
  for I := 0 to FFlashNext.Count - 1 do
    AInto.Add(FlashPrefix + FFlashNext[I]);
end;

{ ---- manager ---- }

constructor TSessionManager.Create(AStore: ISessionStore; const AKey: TCString);
begin
  inherited Create;
  if AStore = nil then
    raise ESessionError.Create('A session store is required');
  if Length(AKey) < MinCookieKeyLength then
    raise ECookieError.Create('The session key must be at least ' +
      IntToStr(MinCookieKeyLength) + ' bytes');
  FStore := AStore;
  FKey := AKey;
  FCookieName := 'castalia_session';
  FCookieOptions := DefaultCookieOptions;
end;

procedure TSessionManager.Middleware(Req: TCastaliaRequest; Res: TCastaliaResponse;
  var Proceed: Boolean);
var
  Id: TCString;
begin
  if Req.Session <> nil then Exit;                  { already attached }
  Id := '';
  if not Req.SignedCookie(FCookieName, FKey, Id) or not IsValidSessionId(Id) then
    Id := '';
  Req.Session := TCastaliaSession.Create(FStore, Id);
end;

procedure TSessionManager.Finish(Req: TCastaliaRequest; Res: TCastaliaResponse);
var
  Opts: TCookieOptions;
  S: TCastaliaSession;
  Data: TStringList;
  I: Integer;
begin
  S := SessionOf(Req);
  if (S = nil) or not S.Loaded then Exit;           { never used: nothing to do }
  Opts := FCookieOptions;
  if Req.IsSecure then Opts.Secure := True;         { https: never send it over http }
  for I := 0 to S.Retired.Count - 1 do
    FStore.Delete(S.Retired[I]);
  if S.IsEmpty then
  begin
    { no point keeping an empty session }
    if not S.IsNew then FStore.Delete(S.Id);
    if S.CookieId <> '' then Res.DeleteCookie(FCookieName, Opts);
    Exit;
  end;
  if S.Dirty or S.IsNew or S.Regenerated then
  begin
    Data := TStringList.Create;
    try
      S.BuildStorable(Data);
      FStore.Save(S.Id, Data);
    finally
      Data.Free;
    end;
  end;
  if S.Id <> S.CookieId then                        { new or regenerated }
    Res.SetSignedCookie(FCookieName, S.Id, FKey, Opts);
end;

end.
