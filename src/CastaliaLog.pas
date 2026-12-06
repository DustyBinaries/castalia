unit CastaliaLog;

{$I Castalia.inc}

(* Logging (ROADMAP phase 8, see docs/logging.md): a logger with levels, key/value fields and
  pluggable sinks.

      Log := TLogger.Create;                          // hold it in an ILogger
      Log.AddSink(TConsoleSink.Create);               // "12:30:01  GET /posts 200 4ms"
      Log.AddSink(TFileSink.Create('app.log', lfJson, 5 * 1024 * 1024, 5));
      Log.Info('user signed in', ['user', 42, 'ip', '10.0.0.7']);
      Log.Error('payment failed', ['order', 'A-17']);

  Fields are name, value pairs (an odd last name gets an empty value). Strings, integers,
  booleans and floats are supported; in JSON the numbers and booleans stay numbers and
  booleans.

  Formats. lfText (the default, what the console always showed): "hh:nn:ss  " then the
  level (nothing for info, "DEBUG ", "WARN ", "ERROR ") and the message, then " name=value"
  for each field; a value with a space, quote, "=" or no characters is quoted. lfJson is one
  JSON object per line: {"time":"<UTC ISO>","level":"info","msg":"...", fields...}, which
  log shippers read directly.

  Control characters in a message or a value (a line break from user input) never reach
  the output as such: text format turns them into spaces, JSON escapes them, so a client
  cannot forge log lines. Field names are limited to letters, digits, "_", "." and "-"
  (anything else becomes "_"); "time", "level" and "msg" are renamed with a trailing "_".

  Thread safety: TLogger and the sinks here can be used from any thread; a sink that fails
  (disk full) is ignored, logging never raises into the caller. *)

interface

uses
  SysUtils, Classes, SyncObjs, CastaliaStrings;

type
  TLogLevel = (llDebug, llInfo, llWarn, llError);
  TLogFormat = (lfText, lfJson);

  ILogSink = interface
    ['{8E3A5D17-2C94-4B60-A7F1-0D6B9C84E352}']
    { AFields holds name=value lines; Objects[i] is 0 (text), 1 (number) or 2 (boolean). }
    procedure Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime; const AMessage: TCString;
      AFields: TStrings);
  end;

  ILogger = interface
    ['{4B7C1E92-6A38-4F05-9D2B-83E0A5C71F64}']
    procedure Log(ALevel: TLogLevel; const AMessage: TCString); overload;
    procedure Log(ALevel: TLogLevel; const AMessage: TCString; const AFields: array of const); overload;
    procedure Debug(const AMessage: TCString); overload;
    procedure Debug(const AMessage: TCString; const AFields: array of const); overload;
    procedure Info(const AMessage: TCString); overload;
    procedure Info(const AMessage: TCString; const AFields: array of const); overload;
    procedure Warn(const AMessage: TCString); overload;
    procedure Warn(const AMessage: TCString; const AFields: array of const); overload;
    procedure Error(const AMessage: TCString); overload;
    procedure Error(const AMessage: TCString; const AFields: array of const); overload;
  end;

  TLogger = class(TInterfacedObject, ILogger)
  private
    FLock: TCriticalSection;
    FSinks: array of ILogSink;
    FMinLevel: TLogLevel;
    function GetMinLevel: TLogLevel;
    procedure SetMinLevel(AValue: TLogLevel);
  public
    constructor Create;
    destructor Destroy; override;
    procedure AddSink(const ASink: ILogSink);
    procedure ClearSinks;
    procedure Log(ALevel: TLogLevel; const AMessage: TCString); overload;
    procedure Log(ALevel: TLogLevel; const AMessage: TCString; const AFields: array of const); overload;
    procedure Debug(const AMessage: TCString); overload;
    procedure Debug(const AMessage: TCString; const AFields: array of const); overload;
    procedure Info(const AMessage: TCString); overload;
    procedure Info(const AMessage: TCString; const AFields: array of const); overload;
    procedure Warn(const AMessage: TCString); overload;
    procedure Warn(const AMessage: TCString; const AFields: array of const); overload;
    procedure Error(const AMessage: TCString); overload;
    procedure Error(const AMessage: TCString; const AFields: array of const); overload;
    { Entries below this level are dropped. Default llInfo. }
    property MinLevel: TLogLevel read GetMinLevel write SetMinLevel;
  end;

  { Standard output. }
  TConsoleSink = class(TInterfacedObject, ILogSink)
  private
    FFormat: TLogFormat;
    FLock: TCriticalSection;
  public
    constructor Create(AFormat: TLogFormat = lfText);
    destructor Destroy; override;
    procedure Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime; const AMessage: TCString;
      AFields: TStrings);
  end;

  { Appends to a file; when it would pass AMaxBytes (0 = never) the file becomes
    <name>.1, the old .1 becomes .2 and so on, keeping AMaxFiles old files (at least 1). }
  TFileSink = class(TInterfacedObject, ILogSink)
  private
    FFileName: string;
    FFormat: TLogFormat;
    FMaxBytes: Int64;
    FMaxFiles: Integer;
    FLock: TCriticalSection;
    FStream: TFileStream;
    procedure OpenFile;
    procedure Rotate;
  public
    constructor Create(const AFileName: string; AFormat: TLogFormat = lfText;
      AMaxBytes: Int64 = 0; AMaxFiles: Integer = 5);
    destructor Destroy; override;
    procedure Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime; const AMessage: TCString;
      AFields: TStrings);
  end;

  { Keeps the formatted lines, for tests. }
  TMemorySink = class(TInterfacedObject, ILogSink)
  private
    FLock: TCriticalSection;
    FLines: TStringList;
    FFormat: TLogFormat;
    function GetCount: Integer;
  public
    constructor Create(AFormat: TLogFormat = lfText);
    destructor Destroy; override;
    procedure Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime; const AMessage: TCString;
      AFields: TStrings);
    function Line(AIndex: Integer): string;
    procedure Clear;
    property Count: Integer read GetCount;
  end;

{ The output line for one entry (no line break). Exposed for sinks and tests. }
function FormatLogLine(AFormat: TLogFormat; ALevel: TLogLevel; ALocal, AUtc: TDateTime;
  const AMessage: TCString; AFields: TStrings): string;
{ AFields (cleared first) from name, value pairs, with the kinds in Objects. }
procedure FieldsFromArray(const AValues: array of const; AFields: TStrings);
{ 'debug', 'info', 'warn'/'warning', 'error' (any case); False for anything else. }
function ParseLogLevel(const AText: string; out ALevel: TLogLevel): Boolean;
function LogLevelName(ALevel: TLogLevel): string;
{ The current UTC time. }
function UtcNow: TDateTime;

implementation

uses
  Windows, CastaliaJson;

const
  KindText = 0;
  KindNumber = 1;
  KindBool = 2;

function UtcNow: TDateTime;
var
  ST: TSystemTime;
begin
  GetSystemTime(ST);
  Result := EncodeDate(ST.wYear, ST.wMonth, ST.wDay) +
    EncodeTime(ST.wHour, ST.wMinute, ST.wSecond, ST.wMilliseconds);
end;

function LogLevelName(ALevel: TLogLevel): string;
begin
  case ALevel of
    llDebug: Result := 'debug';
    llWarn: Result := 'warn';
    llError: Result := 'error';
  else
    Result := 'info';
  end;
end;

function ParseLogLevel(const AText: string; out ALevel: TLogLevel): Boolean;
var
  S: string;
begin
  S := LowerCase(Trim(AText));
  Result := True;
  if S = 'debug' then ALevel := llDebug
  else if S = 'info' then ALevel := llInfo
  else if (S = 'warn') or (S = 'warning') then ALevel := llWarn
  else if S = 'error' then ALevel := llError
  else Result := False;
end;

function CleanName(const AName: string): string;
var
  I: Integer;
begin
  Result := AName;
  if Result = '' then Result := '_';
  for I := 1 to Length(Result) do
    if not (Result[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '.', '-']) then Result[I] := '_';
  if (Result = 'time') or (Result = 'level') or (Result = 'msg') then Result := Result + '_';
end;

{ Numbers in logs (and JSON) always use a dot, whatever the user's locale. }
function InvariantFormat: TFormatSettings;
begin
  GetLocaleFormatSettings(LOCALE_USER_DEFAULT, Result);
  Result.DecimalSeparator := '.';
end;

procedure FieldsFromArray(const AValues: array of const; AFields: TStrings);
var
  I: Integer;
  Name, Value: TCString;
  Kind: Integer;
  V: TVarRec;
begin
  AFields.Clear;
  I := 0;
  while I <= High(AValues) do
  begin
    if not VarRecToCStr(AValues[I], Name) then Name := '?';
    Value := '';
    Kind := KindText;
    if I + 1 <= High(AValues) then
    begin
      V := AValues[I + 1];
      case V.VType of
        vtInteger, vtInt64: Kind := KindNumber;
        vtBoolean: Kind := KindBool;
        vtExtended:
          begin
            Kind := KindNumber;
            Value := FloatToStr(V.VExtended^, InvariantFormat);
          end;
        vtCurrency:
          begin
            Kind := KindNumber;
            Value := CurrToStr(V.VCurrency^, InvariantFormat);
          end;
      end;
      if Value = '' then
        if not VarRecToCStr(V, Value) then Value := '?';
    end;
    AFields.AddObject(CleanName(Name) + '=' + Value, TObject(Kind));
    Inc(I, 2);
  end;
end;

{ Control characters become spaces (text format). }
function Flat(const S: string): string;
var
  I: Integer;
begin
  Result := S;
  for I := 1 to Length(Result) do
    if (Result[I] < ' ') or (Result[I] = #127) then Result[I] := ' ';
end;

function QuoteIfNeeded(const S: string): string;
var
  I: Integer;
  Needs: Boolean;
  BS: string;
begin
  Needs := S = '';
  for I := 1 to Length(S) do
    if (S[I] in [' ', '"', '=']) then Needs := True;
  if not Needs then
  begin
    Result := S;
    Exit;
  end;
  BS := Chr(92);
  Result := '';
  for I := 1 to Length(S) do
  begin
    if (S[I] = '"') or (S[I] = BS) then Result := Result + BS;
    Result := Result + S[I];
  end;
  Result := '"' + Result + '"';
end;

function FormatLogLine(AFormat: TLogFormat; ALevel: TLogLevel; ALocal, AUtc: TDateTime;
  const AMessage: TCString; AFields: TStrings): string;
var
  I, P: Integer;
  Name, Value: string;
  Kind: Integer;
begin
  if AFormat = lfJson then
  begin
    Result := '{"time":"' + FormatDateTime('yyyy"-"mm"-"dd"T"hh":"nn":"ss"."zzz"Z"', AUtc) +
      '","level":"' + LogLevelName(ALevel) + '","msg":' + JsonStr(AMessage);
    for I := 0 to AFields.Count - 1 do
    begin
      P := Pos('=', AFields[I]);
      Name := Copy(AFields[I], 1, P - 1);
      Value := Copy(AFields[I], P + 1, MaxInt);
      Kind := Integer(AFields.Objects[I]);
      Result := Result + ',"' + Name + '":';
      if (Kind = KindNumber) or (Kind = KindBool) then Result := Result + Value
      else Result := Result + JsonStr(Value);
    end;
    Result := Result + '}';
    Exit;
  end;
  Result := FormatDateTime('hh:nn:ss', ALocal) + '  ';
  case ALevel of
    llDebug: Result := Result + 'DEBUG ';
    llWarn: Result := Result + 'WARN ';
    llError: Result := Result + 'ERROR ';
  end;
  Result := Result + Flat(AMessage);
  for I := 0 to AFields.Count - 1 do
  begin
    P := Pos('=', AFields[I]);
    Result := Result + ' ' + Copy(AFields[I], 1, P - 1) + '=' +
      QuoteIfNeeded(Flat(Copy(AFields[I], P + 1, MaxInt)));
  end;
end;

{ TLogger }

constructor TLogger.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FMinLevel := llInfo;
end;

destructor TLogger.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TLogger.GetMinLevel: TLogLevel;
begin
  Result := FMinLevel;
end;

procedure TLogger.SetMinLevel(AValue: TLogLevel);
begin
  FMinLevel := AValue;
end;

procedure TLogger.AddSink(const ASink: ILogSink);
begin
  if ASink = nil then Exit;
  FLock.Enter;
  try
    SetLength(FSinks, Length(FSinks) + 1);
    FSinks[High(FSinks)] := ASink;
  finally
    FLock.Leave;
  end;
end;

procedure TLogger.ClearSinks;
begin
  FLock.Enter;
  try
    SetLength(FSinks, 0);
  finally
    FLock.Leave;
  end;
end;

procedure TLogger.Log(ALevel: TLogLevel; const AMessage: TCString);
begin
  Log(ALevel, AMessage, []);
end;

procedure TLogger.Log(ALevel: TLogLevel; const AMessage: TCString; const AFields: array of const);
var
  Sinks: array of ILogSink;
  I: Integer;
  Fields: TStringList;
  Local, Utc: TDateTime;
begin
  if Ord(ALevel) < Ord(FMinLevel) then Exit;
  FLock.Enter;
  try
    SetLength(Sinks, Length(FSinks));
    for I := 0 to High(FSinks) do Sinks[I] := FSinks[I];
  finally
    FLock.Leave;
  end;
  if Length(Sinks) = 0 then Exit;
  Local := Now;
  Utc := UtcNow;
  Fields := TStringList.Create;
  try
    FieldsFromArray(AFields, Fields);
    for I := 0 to High(Sinks) do
      try
        Sinks[I].Write(ALevel, Local, Utc, AMessage, Fields);
      except
        { a failing sink must not break the request that logged }
      end;
  finally
    Fields.Free;
  end;
end;

procedure TLogger.Debug(const AMessage: TCString);
begin
  Log(llDebug, AMessage, []);
end;

procedure TLogger.Debug(const AMessage: TCString; const AFields: array of const);
begin
  Log(llDebug, AMessage, AFields);
end;

procedure TLogger.Info(const AMessage: TCString);
begin
  Log(llInfo, AMessage, []);
end;

procedure TLogger.Info(const AMessage: TCString; const AFields: array of const);
begin
  Log(llInfo, AMessage, AFields);
end;

procedure TLogger.Warn(const AMessage: TCString);
begin
  Log(llWarn, AMessage, []);
end;

procedure TLogger.Warn(const AMessage: TCString; const AFields: array of const);
begin
  Log(llWarn, AMessage, AFields);
end;

procedure TLogger.Error(const AMessage: TCString);
begin
  Log(llError, AMessage, []);
end;

procedure TLogger.Error(const AMessage: TCString; const AFields: array of const);
begin
  Log(llError, AMessage, AFields);
end;

{ TConsoleSink }

constructor TConsoleSink.Create(AFormat: TLogFormat);
begin
  inherited Create;
  FFormat := AFormat;
  FLock := TCriticalSection.Create;
end;

destructor TConsoleSink.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TConsoleSink.Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime;
  const AMessage: TCString; AFields: TStrings);
var
  Line: string;
begin
  Line := FormatLogLine(FFormat, ALevel, ALocal, AUtc, AMessage, AFields);
  FLock.Enter;
  try
    try
      WriteLn(Line);
    except
      { no console (a service): nothing to write to }
    end;
  finally
    FLock.Leave;
  end;
end;

{ TFileSink }

constructor TFileSink.Create(const AFileName: string; AFormat: TLogFormat;
  AMaxBytes: Int64; AMaxFiles: Integer);
begin
  inherited Create;
  FFileName := AFileName;
  FFormat := AFormat;
  FMaxBytes := AMaxBytes;
  FMaxFiles := AMaxFiles;
  if FMaxFiles < 1 then FMaxFiles := 1;
  FLock := TCriticalSection.Create;
end;

destructor TFileSink.Destroy;
begin
  FStream.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TFileSink.OpenFile;
begin
  if FStream <> nil then Exit;
  if FileExists(FFileName) then
    FStream := TFileStream.Create(FFileName, fmOpenReadWrite or fmShareDenyWrite)
  else
    FStream := TFileStream.Create(FFileName, fmCreate or fmShareDenyWrite);
  FStream.Seek(0, soFromEnd);
end;

procedure TFileSink.Rotate;
var
  I: Integer;
begin
  FreeAndNil(FStream);
  SysUtils.DeleteFile(FFileName + '.' + IntToStr(FMaxFiles));
  for I := FMaxFiles - 1 downto 1 do
    SysUtils.RenameFile(FFileName + '.' + IntToStr(I), FFileName + '.' + IntToStr(I + 1));
  SysUtils.RenameFile(FFileName, FFileName + '.1');
end;

procedure TFileSink.Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime;
  const AMessage: TCString; AFields: TStrings);
var
  Line: string;
begin
  Line := FormatLogLine(FFormat, ALevel, ALocal, AUtc, AMessage, AFields) + #13#10;
  FLock.Enter;
  try
    OpenFile;
    if (FMaxBytes > 0) and (FStream.Size > 0) and (FStream.Size + Length(Line) > FMaxBytes) then
    begin
      Rotate;
      OpenFile;
    end;
    FStream.WriteBuffer(Line[1], Length(Line));
  finally
    FLock.Leave;
  end;
end;

{ TMemorySink }

constructor TMemorySink.Create(AFormat: TLogFormat);
begin
  inherited Create;
  FFormat := AFormat;
  FLock := TCriticalSection.Create;
  FLines := TStringList.Create;
end;

destructor TMemorySink.Destroy;
begin
  FLines.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TMemorySink.Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime;
  const AMessage: TCString; AFields: TStrings);
var
  Line: string;
begin
  Line := FormatLogLine(FFormat, ALevel, ALocal, AUtc, AMessage, AFields);
  FLock.Enter;
  try
    FLines.Add(Line);
  finally
    FLock.Leave;
  end;
end;

function TMemorySink.GetCount: Integer;
begin
  FLock.Enter;
  try
    Result := FLines.Count;
  finally
    FLock.Leave;
  end;
end;

function TMemorySink.Line(AIndex: Integer): string;
begin
  FLock.Enter;
  try
    Result := FLines[AIndex];
  finally
    FLock.Leave;
  end;
end;

procedure TMemorySink.Clear;
begin
  FLock.Enter;
  try
    FLines.Clear;
  finally
    FLock.Leave;
  end;
end;

end.
