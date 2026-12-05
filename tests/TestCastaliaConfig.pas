unit TestCastaliaConfig;

{$I ..\src\Castalia.inc}

interface

uses
  Windows, Classes, SysUtils, TestFramework, CastaliaConfig;

type
  TTestCastaliaConfig = class(TTestCase)
  private
    FCfg: TCastaliaConfig;
    FLines: TStringList;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure PlainAndSectionKeys;
    procedure CommentsAndBlankLinesIgnored;
    procedure KeysCaseInsensitive;
    procedure DefaultsWhenMissing;
    procedure TypedGetters;
    procedure EnvironmentOverridesFile;
    procedure MissingFileReturnsFalse;
  end;

implementation

procedure TTestCastaliaConfig.SetUp;
begin
  FCfg := TCastaliaConfig.Create;
  FLines := TStringList.Create;
end;

procedure TTestCastaliaConfig.TearDown;
begin
  FLines.Free;
  FCfg.Free;
end;

procedure TTestCastaliaConfig.PlainAndSectionKeys;
begin
  FLines.Text := 'name = demo'#13#10'[database]'#13#10'host=localhost'#13#10'port=3050';
  FCfg.LoadFromStrings(FLines);
  CheckEquals('demo', FCfg.Get('name'));
  CheckEquals('localhost', FCfg.Get('database.host'));
  CheckEquals(3050, FCfg.GetInt('database.port'));
end;

procedure TTestCastaliaConfig.CommentsAndBlankLinesIgnored;
begin
  FLines.Text := '; c1'#13#10'# c2'#13#10#13#10'a=1'#13#10'novalue'#13#10;
  FCfg.LoadFromStrings(FLines);
  CheckEquals('1', FCfg.Get('a'));
  Check(not FCfg.Has('novalue'));
end;

procedure TTestCastaliaConfig.KeysCaseInsensitive;
begin
  FLines.Text := '[DB]'#13#10'Host=x';
  FCfg.LoadFromStrings(FLines);
  CheckEquals('x', FCfg.Get('db.HOST'));
end;

procedure TTestCastaliaConfig.DefaultsWhenMissing;
begin
  CheckEquals('d', FCfg.Get('nope', 'd'));
  CheckEquals(7, FCfg.GetInt('nope', 7));
  CheckTrue(FCfg.GetBool('nope', True));
end;

procedure TTestCastaliaConfig.TypedGetters;
begin
  FLines.Text := 'a=yes'#13#10'b=off'#13#10'c=abc'#13#10'n=12x';
  FCfg.LoadFromStrings(FLines);
  CheckTrue(FCfg.GetBool('a'));
  CheckFalse(FCfg.GetBool('b', True));
  CheckTrue(FCfg.GetBool('c', True), 'garbage -> default');
  CheckEquals(5, FCfg.GetInt('n', 5), 'garbage -> default');
end;

procedure TTestCastaliaConfig.EnvironmentOverridesFile;
begin
  FCfg.EnvPrefix := 'CASTALIATEST_';
  FLines.Text := '[database]'#13#10'host=file';
  FCfg.LoadFromStrings(FLines);
  CheckEquals('file', FCfg.Get('database.host'));
  Windows.SetEnvironmentVariable('CASTALIATEST_DATABASE_HOST', 'env');
  try
    CheckEquals('env', FCfg.Get('database.host'));
    Check(FCfg.Has('database.host'));
  finally
    Windows.SetEnvironmentVariable('CASTALIATEST_DATABASE_HOST', nil);
  end;
  CheckEquals('file', FCfg.Get('database.host'));
end;

procedure TTestCastaliaConfig.MissingFileReturnsFalse;
begin
  CheckFalse(FCfg.LoadFromFile('C:\definitely\not\here.ini'));
end;

initialization
  RegisterTest(TTestCastaliaConfig.Suite);

end.
