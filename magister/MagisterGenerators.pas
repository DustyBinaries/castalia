unit MagisterGenerators;

{ Source generators for Magister (make:* commands). Pure text in, text out: no file
  or console access here, so they are easy to test. }

interface

uses
  SysUtils;

type
  EMagisterError = class(Exception);

{ True for a Pascal identifier made of ASCII letters, digits and '_' that does not
  start with a digit. }
function IsValidIdentifier(const S: string): Boolean;

{ The controller's base name from what the user typed: 'user', 'User',
  'UserController' and 'TUserController' all give 'User'. The first letter is
  upper-cased, the rest is kept as typed. Raises EMagisterError if the result is
  empty or not a valid identifier. }
function ControllerBaseName(const AInput: string): string;

{ 'User' -> 'UserController' (the unit name, and the file name without .pas). }
function ControllerUnitName(const ABase: string): string;
{ 'User' -> 'TUserController'. }
function ControllerClassName(const ABase: string): string;

{ The suggested route path: '/' + lower-case base name ('BlogPost' -> '/blogpost').
  It is only a hint printed after generation; there is no pluralisation. }
function ControllerRoutePath(const ABase: string): string;

{ The complete controller unit. With AResource the five REST actions (Index, Show,
  Store, Update, Delete) and the route-bound Id property are generated, otherwise
  only Index. Line breaks are CRLF. }
function ControllerSource(const ABase: string; AResource: Boolean): string;

{ The router line to paste into the program, e.g.
  Router.Resource('/user', TUserController); }
function ControllerRegistration(const ABase: string; AResource: Boolean): string;

implementation

const
  CRLF = #13#10;
  ControllerSuffix = 'Controller';

function IsValidIdentifier(const S: string): Boolean;
var
  I: Integer;
begin
  Result := S <> '';
  for I := 1 to Length(S) do
    if not (S[I] in ['A'..'Z', 'a'..'z', '_', '0'..'9']) then
      Result := False
    else if (I = 1) and (S[I] in ['0'..'9']) then
      Result := False;
end;

function ControllerBaseName(const AInput: string): string;
var
  HadSuffix: Boolean;
begin
  Result := Trim(AInput);
  HadSuffix := (Length(Result) > Length(ControllerSuffix)) and
    SameText(Copy(Result, Length(Result) - Length(ControllerSuffix) + 1,
      Length(ControllerSuffix)), ControllerSuffix);
  if HadSuffix then
  begin
    Delete(Result, Length(Result) - Length(ControllerSuffix) + 1, Length(ControllerSuffix));
    { TUserController: a class name was typed, drop the T }
    if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then
      Delete(Result, 1, 1);
  end;
  if Result = '' then
    raise EMagisterError.Create('The controller name is empty.');
  if not IsValidIdentifier(Result) then
    raise EMagisterError.Create('"' + AInput + '" is not a valid controller name: ' +
      'use letters, digits and "_", not starting with a digit.');
  Result[1] := UpCase(Result[1]);
end;

function ControllerUnitName(const ABase: string): string;
begin
  Result := ABase + ControllerSuffix;
end;

function ControllerClassName(const ABase: string): string;
begin
  Result := 'T' + ABase + ControllerSuffix;
end;

function ControllerRoutePath(const ABase: string): string;
begin
  Result := '/' + LowerCase(ABase);
end;

function ControllerRegistration(const ABase: string; AResource: Boolean): string;
begin
  if AResource then
    Result := 'Router.Resource(''' + ControllerRoutePath(ABase) + ''', ' +
      ControllerClassName(ABase) + ');'
  else
    Result := 'Router.Get(''' + ControllerRoutePath(ABase) + ''', ' +
      ControllerClassName(ABase) + ', ''Index'');';
end;

function ControllerSource(const ABase: string; AResource: Boolean): string;
var
  C: string;

  procedure Action(const AName, ABody: string);
  begin
    Result := Result + CRLF + 'procedure ' + C + '.' + AName + ';' + CRLF +
      'begin' + CRLF + '  ' + ABody + CRLF + 'end;' + CRLF;
  end;

begin
  C := ControllerClassName(ABase);
  Result :=
    'unit ' + ControllerUnitName(ABase) + ';' + CRLF + CRLF +
    '{ Published methods are the actions, declared exactly as  procedure Name;' + CRLF +
    '  (Delphi 7 stores no parameter information, see CastaliaController).' + CRLF +
    '  A new controller object is created for every request. }' + CRLF + CRLF +
    'interface' + CRLF + CRLF +
    'uses' + CRLF +
    '  SysUtils, CastaliaController;' + CRLF + CRLF +
    'type' + CRLF +
    '  ' + C + ' = class(TCastaliaController)' + CRLF;
  if AResource then
    Result := Result +
      '  private' + CRLF +
      '    FId: Integer;' + CRLF +
      '  published' + CRLF +
      '    property Id: Integer read FId write FId;     { from the ":id" route parameter }' + CRLF +
      '    procedure Index;' + CRLF +
      '    procedure Show;' + CRLF +
      '    procedure Store;' + CRLF +
      '    procedure Update;' + CRLF +
      '    procedure Delete;' + CRLF
  else
    Result := Result +
      '  published' + CRLF +
      '    procedure Index;' + CRLF;
  Result := Result + '  end;' + CRLF + CRLF + 'implementation' + CRLF;

  Action('Index', 'Respond(200, ''{"data":[]}'');');
  if AResource then
  begin
    Action('Show', 'Respond(200, ''{"data":{"id":'' + IntToStr(Id) + ''}}'');');
    Action('Store', 'Created(Request.Path + ''/1'', ''{"data":{"id":1}}'');');
    Action('Update', 'Respond(200, ''{"data":{"id":'' + IntToStr(Id) + ''}}'');');
    Action('Delete', 'NoContent;');
  end;
  Result := Result + CRLF + 'end.' + CRLF;
end;

end.
