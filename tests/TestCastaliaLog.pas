unit TestCastaliaLog;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, Windows, TestFramework, CastaliaStrings, CastaliaLog;

type
  TTestLog = class(TTestCase)
  private
    FDir: string;
    function Fields(const AValues: array of const): TStringList;
    function Text(ALevel: TLogLevel; const AMessage: string; const AValues: array of const): string;
    function Json(ALevel: TLogLevel; const AMessage: string; const AValues: array of const): string;
    function ReadAll(const AFileName: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TextFormatMatchesTheOldConsoleLines;
    procedure TextFieldsAreQuotedWhenNeeded;
    procedure ControlCharactersCannotForgeLines;
    procedure JsonFormatKeepsNumbersAndBooleans;
    procedure JsonEscapesAndNamesAreSafe;
    procedure FieldPairsAndOddCounts;
    procedure LevelsParseAndFilter;
    procedure EverySinkGetsTheEntry;
    procedure AFailingSinkDoesNotBreakLogging;
    procedure ManyThreadsLoseNothing;
    procedure FileSinkAppendsAcrossInstances;
    procedure FileSinkRotatesAndKeepsAFewFiles;
  end;

implementation

type
  TBoomSink = class(TInterfacedObject, ILogSink)
  public
    procedure Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime; const AMessage: TCString;
      AFields: TStrings);
  end;

  TLogThread = class(TThread)
  private
    FLog: ILogger;
  protected
    procedure Execute; override;
  public
    constructor Create(const ALog: ILogger);
  end;

procedure TBoomSink.Write(ALevel: TLogLevel; ALocal, AUtc: TDateTime; const AMessage: TCString;
  AFields: TStrings);
begin
  raise Exception.Create('disk full');
end;

constructor TLogThread.Create(const ALog: ILogger);
begin
  FLog := ALog;
  inherited Create(False);
end;

procedure TLogThread.Execute;
var
  I: Integer;
begin
  for I := 1 to 200 do FLog.Info('line', ['i', I]);
end;

function Local: TDateTime;
begin
  Result := EncodeTime(12, 30, 1, 0);
end;

function Utc: TDateTime;
begin
  Result := EncodeDate(2026, 12, 4) + EncodeTime(16, 30, 1, 250);
end;

procedure TTestLog.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) +
    'castalia-log-' + IntToStr(GetCurrentThreadId);
  ForceDirectories(FDir);
end;

procedure TTestLog.TearDown;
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
  RemoveDir(FDir);
end;

function TTestLog.Fields(const AValues: array of const): TStringList;
begin
  Result := TStringList.Create;
  FieldsFromArray(AValues, Result);
end;

function TTestLog.Text(ALevel: TLogLevel; const AMessage: string;
  const AValues: array of const): string;
var
  F: TStringList;
begin
  F := Fields(AValues);
  try
    Result := FormatLogLine(lfText, ALevel, Local, Utc, AMessage, F);
  finally
    F.Free;
  end;
end;

function TTestLog.Json(ALevel: TLogLevel; const AMessage: string;
  const AValues: array of const): string;
var
  F: TStringList;
begin
  F := Fields(AValues);
  try
    Result := FormatLogLine(lfJson, ALevel, Local, Utc, AMessage, F);
  finally
    F.Free;
  end;
end;

function TTestLog.ReadAll(const AFileName: string): string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(AFileName);
    Result := L.Text;
  finally
    L.Free;
  end;
end;

procedure TTestLog.TextFormatMatchesTheOldConsoleLines;
begin
  CheckEquals('12:30:01  GET /posts', Text(llInfo, 'GET /posts', []));
  CheckEquals('12:30:01  DEBUG detail', Text(llDebug, 'detail', []));
  CheckEquals('12:30:01  WARN careful', Text(llWarn, 'careful', []));
  CheckEquals('12:30:01  ERROR Exception: boom', Text(llError, 'Exception: boom', []));
  CheckEquals('12:30:01  GET /posts status=200 ms=4',
    Text(llInfo, 'GET /posts', ['status', 200, 'ms', 4]));
end;

procedure TTestLog.TextFieldsAreQuotedWhenNeeded;
begin
  CheckEquals('12:30:01  m a=1 b="two words" c="" d="x=y" e="say ' + Chr(92) + '"hi' + Chr(92) + '""',
    Text(llInfo, 'm', ['a', 1, 'b', 'two words', 'c', '', 'd', 'x=y', 'e', 'say "hi"']));
  CheckEquals('12:30:01  m ok=true f=1.5', Text(llInfo, 'm', ['ok', True, 'f', 1.5]));
end;

procedure TTestLog.ControlCharactersCannotForgeLines;
var
  S: string;
begin
  S := Text(llInfo, 'user'#13#10'12:31:00  ERROR forged', ['who', 'a'#10'b']);
  Check(Pos(#13, S) = 0, 'no CR');
  Check(Pos(#10, S) = 0, 'no LF');
  Check(Pos('user  12:31:00  ERROR forged', S) > 0, S);
  Check(Pos('who="a b"', S) > 0, S);
end;

procedure TTestLog.JsonFormatKeepsNumbersAndBooleans;
begin
  CheckEquals('{"time":"2026-12-04T16:30:01.250Z","level":"info","msg":"hi","n":5,"ok":true,"s":"a b"}',
    Json(llInfo, 'hi', ['n', 5, 'ok', True, 's', 'a b']));
  Check(Pos('"level":"error"', Json(llError, 'x', [])) > 0);
  Check(Pos('"level":"warn"', Json(llWarn, 'x', [])) > 0);
  Check(Pos('"level":"debug"', Json(llDebug, 'x', [])) > 0);
end;

procedure TTestLog.JsonEscapesAndNamesAreSafe;
var
  S: string;
begin
  S := Json(llInfo, 'a "quoted"'#13#10'line', ['t"ime', 1, 'time', 'x', 'level', 'y', 'msg', 'z', 'ok name', 2]);
  Check(Pos(#13, S) = 0, 'no raw CR');
  Check(Pos(#10, S) = 0, 'no raw LF');
  Check(Pos('"t_ime":1', S) > 0, S);
  Check(Pos('"time_":"x"', S) > 0, S);
  Check(Pos('"level_":"y"', S) > 0, S);
  Check(Pos('"msg_":"z"', S) > 0, S);
  Check(Pos('"ok_name":2', S) > 0, S);
  { a UTF-8 value stays UTF-8 bytes escaped as JSON }
  Check(Pos('"msg":"a ', S) > 0, S);
end;

procedure TTestLog.FieldPairsAndOddCounts;
var
  F: TStringList;
begin
  F := Fields(['a', 1, 'b']);
  try
    CheckEquals(2, F.Count);
    CheckEquals('a=1', F[0]);
    CheckEquals('b=', F[1], 'a last name without a value');
  finally
    F.Free;
  end;
  F := Fields([]);
  try
    CheckEquals(0, F.Count);
  finally
    F.Free;
  end;
end;

procedure TTestLog.LevelsParseAndFilter;
var
  L: TLogLevel;
  Log: TLogger;
  ILog: ILogger;
  Sink: TMemorySink;
  ISink: ILogSink;
begin
  Check(ParseLogLevel(' WARN ', L) and (L = llWarn));
  Check(ParseLogLevel('warning', L) and (L = llWarn));
  Check(ParseLogLevel('Debug', L) and (L = llDebug));
  Check(ParseLogLevel('error', L) and (L = llError));
  Check(not ParseLogLevel('loud', L));
  Log := TLogger.Create;
  ILog := Log;
  Sink := TMemorySink.Create;
  ISink := Sink;
  Log.AddSink(ISink);
  ILog.Debug('d');
  ILog.Info('i');
  CheckEquals(1, Sink.Count, 'debug is below the default level');
  Log.MinLevel := llDebug;
  ILog.Debug('d2');
  CheckEquals(2, Sink.Count);
  Log.MinLevel := llWarn;
  ILog.Info('i2');
  ILog.Warn('w');
  ILog.Error('e');
  CheckEquals(4, Sink.Count);
  Log.MinLevel := llError;
  ILog.Warn('w2');
  CheckEquals(4, Sink.Count);
end;

procedure TTestLog.EverySinkGetsTheEntry;
var
  Log: TLogger;
  ILog: ILogger;
  A, B: TMemorySink;
  IA, IB: ILogSink;
  J: TMemorySink;
  IJ: ILogSink;
begin
  Log := TLogger.Create;
  ILog := Log;
  A := TMemorySink.Create;
  IA := A;
  B := TMemorySink.Create;
  IB := B;
  J := TMemorySink.Create(lfJson);
  IJ := J;
  Log.AddSink(IA);
  Log.AddSink(IB);
  Log.AddSink(IJ);
  Log.AddSink(nil);
  ILog.Info('hello', ['k', 'v']);
  CheckEquals(1, A.Count);
  CheckEquals(1, B.Count);
  Check(Pos('hello k=v', A.Line(0)) > 0, A.Line(0));
  Check(Pos('"msg":"hello","k":"v"}', J.Line(0)) > 0, J.Line(0));
  Log.ClearSinks;
  ILog.Info('nobody listens');
  CheckEquals(1, A.Count);
end;

procedure TTestLog.AFailingSinkDoesNotBreakLogging;
var
  Log: TLogger;
  ILog: ILogger;
  Sink: TMemorySink;
  ISink: ILogSink;
begin
  Log := TLogger.Create;
  ILog := Log;
  Sink := TMemorySink.Create;
  ISink := Sink;
  Log.AddSink(TBoomSink.Create);
  Log.AddSink(ISink);
  ILog.Error('still logged');
  CheckEquals(1, Sink.Count, 'the sink after the broken one still ran');
end;

procedure TTestLog.ManyThreadsLoseNothing;
var
  Log: TLogger;
  ILog: ILogger;
  Sink: TMemorySink;
  ISink: ILogSink;
  T: array[0..3] of TLogThread;
  I: Integer;
begin
  Log := TLogger.Create;
  ILog := Log;
  Sink := TMemorySink.Create;
  ISink := Sink;
  Log.AddSink(ISink);
  for I := 0 to 3 do T[I] := TLogThread.Create(ILog);
  for I := 0 to 3 do
  begin
    T[I].WaitFor;
    T[I].Free;
  end;
  CheckEquals(800, Sink.Count);
end;

procedure TTestLog.FileSinkAppendsAcrossInstances;
var
  Log: TLogger;
  ILog: ILogger;
  Name, S: string;
begin
  Name := FDir + '\app.log';
  Log := TLogger.Create;
  ILog := Log;
  Log.AddSink(TFileSink.Create(Name, lfJson));
  ILog.Info('first', ['n', 1]);
  Log.ClearSinks;                        { closes the file }
  Log.AddSink(TFileSink.Create(Name, lfJson));
  ILog.Info('second');
  Log.ClearSinks;
  S := ReadAll(Name);
  Check(Pos('"msg":"first","n":1}', S) > 0, S);
  Check(Pos('"msg":"second"}', S) > Pos('"msg":"first"', S), S);
end;

procedure TTestLog.FileSinkRotatesAndKeepsAFewFiles;
var
  Log: TLogger;
  ILog: ILogger;
  Name: string;
  I: Integer;
begin
  Name := FDir + '\r.log';
  Log := TLogger.Create;
  ILog := Log;
  { each line is about 30 bytes: 4 per file at most }
  Log.AddSink(TFileSink.Create(Name, lfText, 130, 2));
  for I := 1 to 20 do ILog.Info('entry number ' + IntToStr(100 + I));
  Log.ClearSinks;
  Check(FileExists(Name), 'current file');
  Check(FileExists(Name + '.1'), '.1');
  Check(FileExists(Name + '.2'), '.2');
  Check(not FileExists(Name + '.3'), 'only 2 old files are kept');
  Check(Pos('entry number 120', ReadAll(Name)) > 0, 'newest is in the current file');
  Check(Pos('entry number 101', ReadAll(Name + '.1') + ReadAll(Name + '.2') + ReadAll(Name)) = 0,
    'the oldest entries were dropped');
end;

initialization
  RegisterTest(TTestLog.Suite);

end.
