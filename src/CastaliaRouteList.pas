unit CastaliaRouteList;

{$I Castalia.inc}

{ Route table listing, the app side of `magister route:list`.

  Routes only exist once the app has registered them, so Magister cannot read them
  from source. Instead the app prints its own table when started with the switch
  -castalia-routes. Add one line after the routes are registered and before Start:

      if RunRouteListCommand(App.Router) then Exit;     // or Halt

  `magister route:list [exe]` runs the app with that switch and relays the output.

  Output (one header line, then one line per route, columns padded):

      METHOD  URI              NAME         ACTION
      GET     /api/users       users.index  TUserController@Index
      GET     /api/health                   TCastaliaApp

  ACTION is Controller@Action for controller routes and Class.Method for plain
  handlers (the method name needs published RTTI, otherwise only the Class is
  shown). A handler's own middleware is global, so it is not listed per route. }

interface

uses
  Classes, SysUtils, CastaliaStrings, CastaliaRouter, CastaliaController;

const
  RouteListSwitch = 'castalia-routes';

{ Controller@Action, Class.Method, or just Class when the handler's method has no
  published name (Delphi 7 keeps no names for other methods), for one route. }
function DescribeRouteHandler(ARoute: TRoute): TCString;

{ The padded table described above, lines joined by #13#10, no trailing break. }
function FormatRouteTable(ARouter: TCastaliaRouter): TCString;

{ If the process was started with -castalia-routes (or /castalia-routes): writes
  the table to standard output and returns True, so the caller can exit instead of
  starting the server. Returns False otherwise. }
function RunRouteListCommand(ARouter: TCastaliaRouter): Boolean;

implementation

function DescribeRouteHandler(ARoute: TRoute): TCString;
var
  M: TMethod;
  Obj: TObject;
  Name: string;
begin
  M := TMethod(ARoute.Handler);
  Obj := TObject(M.Data);
  if Obj = nil then
  begin
    Result := '(unbound)';
    Exit;
  end;
  if Obj is TControllerRoute then
  begin
    Result := TControllerRoute(Obj).ControllerClass.ClassName + '@' +
      TControllerRoute(Obj).Action;
    Exit;
  end;
  Name := Obj.MethodName(M.Code);
  if Name = '' then Result := Obj.ClassName
  else Result := Obj.ClassName + '.' + Name;
end;

function Pad(const S: string; AWidth: Integer): string;
begin
  Result := S;
  while Length(Result) < AWidth do Result := Result + ' ';
end;

function FormatRouteTable(ARouter: TCastaliaRouter): TCString;
var
  I, WMethod, WUri, WName: Integer;
  R: TRoute;
  Lines: TStringList;
begin
  WMethod := Length('METHOD');
  WUri := Length('URI');
  WName := Length('NAME');
  for I := 0 to ARouter.RouteCount - 1 do
  begin
    R := ARouter.RouteAt(I);
    if Length(R.Method) > WMethod then WMethod := Length(R.Method);
    if Length(R.Pattern) > WUri then WUri := Length(R.Pattern);
    if Length(R.Name) > WName then WName := Length(R.Name);
  end;
  Lines := TStringList.Create;
  try
    Lines.Add(Pad('METHOD', WMethod) + '  ' + Pad('URI', WUri) + '  ' +
      Pad('NAME', WName) + '  ACTION');
    for I := 0 to ARouter.RouteCount - 1 do
    begin
      R := ARouter.RouteAt(I);
      Lines.Add(TrimRight(Pad(R.Method, WMethod) + '  ' + Pad(R.Pattern, WUri) + '  ' +
        Pad(R.Name, WName) + '  ' + DescribeRouteHandler(R)));
    end;
    Result := TrimRight(Lines.Text);
  finally
    Lines.Free;
  end;
end;

function RunRouteListCommand(ARouter: TCastaliaRouter): Boolean;
begin
  Result := FindCmdLineSwitch(RouteListSwitch, ['-', '/'], True);
  if Result then
    WriteLn(FormatRouteTable(ARouter));
end;

end.
