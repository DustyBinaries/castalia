program CastaliaTests;

{ Console DUnit runner. Exit code 0 = all passed, 1 = failures/errors. }

{$APPTYPE CONSOLE}

uses
  SysUtils,
  TestFramework,
  TextTestRunner,
  TestCastaliaJson in 'TestCastaliaJson.pas',
  TestCastaliaRouter in 'TestCastaliaRouter.pas',
  TestCastaliaHttp in 'TestCastaliaHttp.pas';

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
