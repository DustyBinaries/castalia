unit CastaliaSeed;

{$I Castalia.inc}

{ Database seeders (ROADMAP phase 5, see docs/data.md): code that fills tables with
  starter or demo rows.

      TPostSeeder = class(TSeeder)
        function Name: TCString; override;               // 'PostSeeder'
        procedure Run(const ADb: IConnection); override;
      end;

      Seeds := TSeederRunner.Create(Db);
      Seeds.Add(TPostSeeder.Create);                      // the runner owns it
      Seeds.Run;                                          // all, in the order added
      Seeds.Run('PostSeeder');                            // just one

  Unlike migrations a seeder leaves no history: running it twice runs it twice, so
  write it to be repeatable (look a row up before inserting, as the blog's does).
  Each seeder runs in its own transaction: an exception rolls that seeder back, stops
  the run and raises ESeedError naming it (the seeders before it stay committed).
  Firebird note: a table created by a migration is usable once that migration has
  committed, which is always the case by the time seeders run.

  Command line, for `magister db:seed` and for scripts: the app calls
  RunSeedCommand(Seeds) after registering seeders (and running migrations) and before
  Start, and starts with
      -castalia-seed           run every seeder
      -castalia-seed=Name      run one seeder
  It prints what happened, sets the exit code (1 on error) and returns True. }

interface

uses
  SysUtils, Classes, Contnrs, CastaliaStrings, CastaliaData;

const
  SeedSwitch = 'castalia-seed';

type
  ESeedError = class(EDataError);

  TSeeder = class
  public
    { Unique; letters, digits and '_', up to 100. }
    function Name: TCString; virtual; abstract;
    procedure Run(const ADb: IConnection); virtual; abstract;
  end;

  TSeederRunner = class
  private
    FDb: IConnection;
    FList: TObjectList;          { of TSeeder, in the order added, owned }
    FLog: TStrings;
    procedure Say(const AText: string);
    function IndexOfName(const AName: string): Integer;
    procedure RunAt(AIndex: Integer);
  public
    constructor Create(ADb: IConnection);
    destructor Destroy; override;
    { Takes ownership (also when it raises). Names must be valid and unique,
      compared ignoring case. }
    procedure Add(ASeeder: TSeeder);
    function Count: Integer;
    function NameAt(AIndex: Integer): TCString;
    { Runs every seeder in the order added. Returns how many ran. }
    function Run: Integer; overload;
    { Runs the named seeder (ignoring case); raises ESeedError when there is none. }
    procedure Run(const AName: TCString); overload;
    { Where progress lines go (not owned); nil = silent. }
    property Log: TStrings read FLog write FLog;
  end;

{ See the unit comment. }
function RunSeedCommand(ARunner: TSeederRunner): Boolean;

implementation

function ValidName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (AName <> '') and (Length(AName) <= 100);
  if Result then
    for I := 1 to Length(AName) do
      if not (AName[I] in ['A'..'Z', 'a'..'z', '0'..'9', '_']) then
      begin
        Result := False;
        Exit;
      end;
end;

constructor TSeederRunner.Create(ADb: IConnection);
begin
  inherited Create;
  FDb := ADb;
  FList := TObjectList.Create(True);
end;

destructor TSeederRunner.Destroy;
begin
  FList.Free;
  inherited;
end;

procedure TSeederRunner.Say(const AText: string);
begin
  if FLog <> nil then FLog.Add(AText);
end;

function TSeederRunner.IndexOfName(const AName: string): Integer;
begin
  for Result := 0 to FList.Count - 1 do
    if SameText(TSeeder(FList[Result]).Name, AName) then Exit;
  Result := -1;
end;

procedure TSeederRunner.Add(ASeeder: TSeeder);
var
  N: string;
begin
  try
    N := ASeeder.Name;
    if not ValidName(N) then
      raise ESeedError.Create('Bad seeder name "' + N + '": use letters, digits and "_"');
    if IndexOfName(N) >= 0 then
      raise ESeedError.Create('Seeder ' + N + ' is registered twice');
  except
    ASeeder.Free;
    raise;
  end;
  FList.Add(ASeeder);
end;

function TSeederRunner.Count: Integer;
begin
  Result := FList.Count;
end;

function TSeederRunner.NameAt(AIndex: Integer): TCString;
begin
  Result := TSeeder(FList[AIndex]).Name;
end;

procedure TSeederRunner.RunAt(AIndex: Integer);
var
  S: TSeeder;
  Tx: ITransaction;
begin
  S := TSeeder(FList[AIndex]);
  try
    Tx := FDb.BeginTransaction;
    S.Run(FDb);
    Tx.Commit;
  except
    on E: Exception do
    begin
      Tx := nil;                             { released uncommitted: rolls back }
      raise ESeedError.Create('Seeder ' + S.Name + ' failed: ' + E.Message);
    end;
  end;
  Say('Seeded ' + S.Name);
end;

function TSeederRunner.Run: Integer;
var
  I: Integer;
begin
  for I := 0 to FList.Count - 1 do
    RunAt(I);
  Result := FList.Count;
  if Result = 0 then Say('No seeders registered.');
end;

procedure TSeederRunner.Run(const AName: TCString);
var
  I: Integer;
begin
  I := IndexOfName(AName);
  if I < 0 then
    raise ESeedError.Create('No seeder named ' + AName);
  RunAt(I);
end;

function RunSeedCommand(ARunner: TSeederRunner): Boolean;
var
  I: Integer;
  P, Only: string;
  Found: Boolean;
  Lines: TStringList;
begin
  Found := False;
  Only := '';
  for I := 1 to ParamCount do
  begin
    P := ParamStr(I);
    if (P <> '') and (P[1] in ['-', '/']) then
    begin
      P := Copy(P, 2, MaxInt);
      if SameText(P, SeedSwitch) then Found := True
      else if SameText(Copy(P, 1, Length(SeedSwitch) + 1), SeedSwitch + '=') then
      begin
        Found := True;
        Only := Copy(P, Length(SeedSwitch) + 2, MaxInt);
      end;
    end;
  end;
  Result := Found;
  if not Result then Exit;
  Lines := TStringList.Create;
  try
    ARunner.Log := Lines;
    try
      if Only <> '' then ARunner.Run(Only) else ARunner.Run;
    except
      on E: Exception do
      begin
        Lines.Add('error: ' + E.Message);
        ExitCode := 1;
      end;
    end;
    ARunner.Log := nil;
    if Lines.Count > 0 then WriteLn(TrimRight(Lines.Text));
  finally
    Lines.Free;
  end;
end;

end.
