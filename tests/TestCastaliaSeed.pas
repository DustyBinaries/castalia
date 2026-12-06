unit TestCastaliaSeed;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, Variants, TestFramework, CastaliaStrings, CastaliaData, CastaliaDataFake,
  CastaliaQuery, CastaliaSeed;

type
  TSeedProbe = class(TSeeder)
  private
    FName: string;
    FFail: Boolean;
  public
    constructor Create(const AName: string; AFail: Boolean = False);
    function Name: TCString; override;
    procedure Run(const ADb: IConnection); override;
  end;

  TTestCastaliaSeed = class(TTestCase)
  private
    FFake: TFakeConnection;
    FDb: IConnection;
    FRunner: TSeederRunner;
    FLog: TStringList;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RunsAllInTheOrderAdded;
    procedure EachSeederIsItsOwnTransaction;
    procedure RunOneByNameIgnoringCase;
    procedure UnknownNameRaises;
    procedure FailureRollsBackThatSeederAndStops;
    procedure BadAndDuplicateNamesRaise;
    procedure NoSeedersSaysSo;
    procedure NamesAreListed;
  end;

implementation

constructor TSeedProbe.Create(const AName: string; AFail: Boolean);
begin
  inherited Create;
  FName := AName;
  FFail := AFail;
end;

function TSeedProbe.Name: TCString;
begin
  Result := FName;
end;

procedure TSeedProbe.Run(const ADb: IConnection);
begin
  Table(ADb, 'things').InsertNoKey(['name', FName]);
  if FFail then raise Exception.Create('boom');
end;

procedure TTestCastaliaSeed.SetUp;
begin
  FFake := TFakeConnection.Create(dSQLite);
  FDb := FFake;
  FRunner := TSeederRunner.Create(FDb);
  FLog := TStringList.Create;
  FRunner.Log := FLog;
end;

procedure TTestCastaliaSeed.TearDown;
begin
  FRunner.Free;
  FLog.Free;
  FDb := nil;
end;

procedure TTestCastaliaSeed.RunsAllInTheOrderAdded;
begin
  FRunner.Add(TSeedProbe.Create('Users'));
  FRunner.Add(TSeedProbe.Create('Posts'));
  CheckEquals(2, FRunner.Run);
  CheckEquals(2, FFake.StatementCount);
  CheckEquals('Users', VarToStr(FFake.ParamsAt(0)[0]));
  CheckEquals('Posts', VarToStr(FFake.ParamsAt(1)[0]));
  CheckEquals('Seeded Users' + #13#10 + 'Seeded Posts', Trim(FLog.Text));
end;

procedure TTestCastaliaSeed.EachSeederIsItsOwnTransaction;
begin
  FRunner.Add(TSeedProbe.Create('A'));
  FRunner.Add(TSeedProbe.Create('B'));
  FRunner.Run;
  CheckEquals(2, FFake.Commits);
  CheckEquals(0, FFake.Rollbacks);
end;

procedure TTestCastaliaSeed.RunOneByNameIgnoringCase;
begin
  FRunner.Add(TSeedProbe.Create('Users'));
  FRunner.Add(TSeedProbe.Create('Posts'));
  FRunner.Run('posts');
  CheckEquals(1, FFake.StatementCount);
  CheckEquals('Posts', VarToStr(FFake.LastParams[0]));
end;

procedure TTestCastaliaSeed.UnknownNameRaises;
begin
  FRunner.Add(TSeedProbe.Create('Users'));
  try
    FRunner.Run('Nope');
    Fail('must raise');
  except
    on E: ESeedError do
      Check(Pos('No seeder named Nope', E.Message) > 0, E.Message);
  end;
  CheckEquals(0, FFake.StatementCount);
end;

procedure TTestCastaliaSeed.FailureRollsBackThatSeederAndStops;
begin
  FRunner.Add(TSeedProbe.Create('First'));
  FRunner.Add(TSeedProbe.Create('Second', True));
  FRunner.Add(TSeedProbe.Create('Third'));
  try
    FRunner.Run;
    Fail('must raise');
  except
    on E: ESeedError do
      Check(Pos('Seeder Second failed: boom', E.Message) > 0, E.Message);
  end;
  CheckEquals(1, FFake.Commits, 'First stays committed');
  CheckEquals(1, FFake.Rollbacks, 'Second rolled back');
  CheckEquals(2, FFake.StatementCount, 'Third never ran');
  Check(Pos('Seeded First', FLog.Text) > 0);
  Check(Pos('Seeded Second', FLog.Text) = 0);
end;

procedure TTestCastaliaSeed.BadAndDuplicateNamesRaise;
begin
  FRunner.Add(TSeedProbe.Create('Users'));
  try
    FRunner.Add(TSeedProbe.Create('USERS'));
    Fail('duplicate');
  except
    on ESeedError do ;
  end;
  try
    FRunner.Add(TSeedProbe.Create('bad name'));
    Fail('bad name');
  except
    on ESeedError do ;
  end;
  try
    FRunner.Add(TSeedProbe.Create(''));
    Fail('empty name');
  except
    on ESeedError do ;
  end;
  CheckEquals(1, FRunner.Count);
end;

procedure TTestCastaliaSeed.NoSeedersSaysSo;
begin
  CheckEquals(0, FRunner.Run);
  Check(Pos('No seeders registered', FLog.Text) > 0, FLog.Text);
end;

procedure TTestCastaliaSeed.NamesAreListed;
begin
  FRunner.Add(TSeedProbe.Create('B'));
  FRunner.Add(TSeedProbe.Create('A'));
  CheckEquals('B', FRunner.NameAt(0));
  CheckEquals('A', FRunner.NameAt(1));
end;

initialization
  RegisterTest(TTestCastaliaSeed.Suite);

end.
