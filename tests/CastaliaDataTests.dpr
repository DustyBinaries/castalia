program CastaliaDataTests;

{ Adapter tests (Zeos, SQLite, optional Firebird). Build: `make test-data`. }

{$APPTYPE CONSOLE}

uses
  SysUtils,
  TestFramework,
  TextTestRunner,
  TestCastaliaDataAdapters in 'TestCastaliaDataAdapters.pas';

var
  R: TTestResult;
begin
  R := TextTestRunner.RunRegisteredTests;
  try
    if not R.WasSuccessful then Halt(1);
  finally
    R.Free;
  end;
end.
