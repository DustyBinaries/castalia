program Magister;

{ The Castalia command line. See MagisterCommands for the commands. }

{$APPTYPE CONSOLE}

uses
  Classes,
  SysUtils,
  CastaliaVersion in '..\src\CastaliaVersion.pas',
  MagisterGenerators in 'MagisterGenerators.pas',
  MagisterProject in 'MagisterProject.pas',
  MagisterCommands in 'MagisterCommands.pas';

var
  Args, Output: TStringList;
  I: Integer;
begin
  Args := TStringList.Create;
  Output := TStringList.Create;
  try
    for I := 1 to ParamCount do Args.Add(ParamStr(I));
    ExitCode := RunCommand(Args, Output);
    if Output.Count > 0 then WriteLn(TrimRight(Output.Text));
  finally
    Output.Free;
    Args.Free;
  end;
end.
