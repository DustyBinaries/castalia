unit MagisterGenerators;

{ Source generators for Magister (make:* commands). Pure text in, text out: no file
  or console access here, so they are easy to test. }

interface

uses
  Classes, SysUtils;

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

{ Same rules for middleware: 'auth', 'AuthMiddleware' and 'TAuthMiddleware' give
  'Auth'. }
function MiddlewareBaseName(const AInput: string): string;
function MiddlewareUnitName(const ABase: string): string;     { 'AuthMiddleware' }
function MiddlewareClassName(const ABase: string): string;    { 'TAuthMiddleware' }

{ The complete middleware unit: a plain class (not a controller) whose
  Handle(Req, Res, Proceed) matches TMiddlewareProc. The body is a stub that lets
  every request through. Line breaks are CRLF. }
function MiddlewareSource(const ABase: string): string;

{ The lines to paste into the program: create the object, Router.Use(X.Handle).
  Middleware runs in registration order. Lines are joined by CRLF. }
function MiddlewareRegistration(const ABase: string): string;

{ Models (CastaliaModel): a TCastaliaModel with published properties. They are the
  table columns (PublishedAt -> published_at), what Glass Bead templates can read and
  what Fill / Bind(Model, 'names') can fill from a request body. An Id: Integer
  key is added when --fields has none.

  'user', 'UserModel' and 'TUserModel' give 'User'; the unit is UserModel and the
  class TUser. }
function ModelBaseName(const AInput: string): string;
function ModelUnitName(const ABase: string): string;      { 'UserModel' }
function ModelClassName(const ABase: string): string;     { 'TUser' }

{ Migrations (CastaliaMigrate). 'create_posts_table', 'CreatePostsTable' and
  'TCreatePostsTableMigration' all give the base 'CreatePostsTable' (underscores are
  word breaks); the unit is CreatePostsTableMigration, the class TCreatePostsTable, and
  the migration's name in the history table is <stamp>_create_posts_table. }
function MigrationBaseName(const AInput: string): string;
function MigrationUnitName(const ABase: string): string;      { 'CreatePostsTableMigration' }
function MigrationClassName(const ABase: string): string;     { 'TCreatePostsTable' }
{ 'CreatePostsTable' gives 'create_posts_table'. }
function MigrationSnakeName(const ABase: string): string;
{ The migration unit; AStamp is the sortable prefix, e.g. '2026_12_04_103000'. Line
  breaks are CRLF. }
function MigrationSource(const ABase, AStamp: string): string;
{ The line to paste next to the other Migrator.Add calls. }
function MigrationRegistration(const ABase: string): string;

{ Seeders (CastaliaSeed). 'post', 'PostSeeder' and 'TPostSeeder' all give the base
  'Post'; the unit is PostSeeder, the class TPostSeeder, and the name the runner
  knows it by (db:seed --class=) is PostSeeder. }
function SeederBaseName(const AInput: string): string;
function SeederUnitName(const ABase: string): string;      { 'PostSeeder' }
function SeederClassName(const ABase: string): string;     { 'TPostSeeder' }
function SeederSource(const ABase: string): string;
{ The line to paste next to the other Seeds.Add calls. }
function SeederRegistration(const ABase: string): string;

{ Muses (CastaliaMuse, docs/muses.md). 'mailer', 'MailerMuse' and 'TMailerMuse' give the
  base 'Mailer'; the unit is MailerMuse, the class TMailerMuse and the muse's own name
  (what Requires lists, the folder under muses) the snake case 'mailer' ('BlogAdmin'
  gives 'blog_admin'). }
function MuseBaseName(const AInput: string): string;
function MuseUnitName(const ABase: string): string;       { 'MailerMuse' }
function MuseClassName(const ABase: string): string;      { 'TMailerMuse' }
function MuseName(const ABase: string): string;           { 'mailer' }
{ 1..50 ASCII letters, digits, '_' and '-' (the rule CastaliaMuse enforces). }
function ValidMuseName(const AName: string): Boolean;
{ A muse's unit skeleton and its muse.ini. Line breaks are CRLF. }
function MuseSource(const ABase: string): string;
function MuseManifestSource(const ABase: string): string;
{ The generated muses\Muses.pas: LoadMuses(App, Config) adds one instance of each class
  (AUnits and AClasses are parallel lists) to a registry and loads it. The registry lives
  until the program ends because routes call methods of the muse objects. Empty lists
  give a unit that loads nothing. Line breaks are CRLF. }
function MusesUnitSource(AUnits, AClasses: TStrings): string;

{ Parses a field list such as 'name:string,age:int,active:bool' into AFields as
  PropertyName=DelphiType lines ('Name=TCString', 'Age=Integer', 'Active=Boolean').
  A field without a type is a string. Types: string/str/text, int/integer,
  int64/bigint, bool/boolean, float/double/real, date/datetime, currency/money
  (any case). Property names get an upper-case first letter. Raises EMagisterError
  for an invalid or reserved name, a name that would hide a TObject member, a
  duplicate (any case), an unknown type or an empty field. }
procedure ParseModelFields(const ASpec: string; AFields: TStrings);

{ The model unit for AFields (PropertyName=DelphiType lines, as ParseModelFields
  gives; an empty list gives one 'Id: Integer'). Line breaks are CRLF. }
function ModelSource(const ABase: string; AFields: TStrings): string;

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
  MiddlewareSuffix = 'Middleware';
  ModelSuffix = 'Model';
  MigrationSuffix = 'Migration';
  SeederSuffix = 'Seeder';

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

function BaseNameWithSuffix(const AInput, ASuffix, AKind: string): string;
var
  HadSuffix: Boolean;
begin
  Result := Trim(AInput);
  HadSuffix := (Length(Result) > Length(ASuffix)) and
    SameText(Copy(Result, Length(Result) - Length(ASuffix) + 1, Length(ASuffix)), ASuffix);
  if HadSuffix then
  begin
    Delete(Result, Length(Result) - Length(ASuffix) + 1, Length(ASuffix));
    { TUserController: a class name was typed, drop the T }
    if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then
      Delete(Result, 1, 1);
  end;
  if Result = '' then
    raise EMagisterError.Create('The ' + AKind + ' name is empty.');
  if not IsValidIdentifier(Result) then
    raise EMagisterError.Create('"' + AInput + '" is not a valid ' + AKind + ' name: ' +
      'use letters, digits and "_", not starting with a digit.');
  Result[1] := UpCase(Result[1]);
end;

function ControllerBaseName(const AInput: string): string;
begin
  Result := BaseNameWithSuffix(AInput, ControllerSuffix, 'controller');
end;

function MiddlewareBaseName(const AInput: string): string;
begin
  Result := BaseNameWithSuffix(AInput, MiddlewareSuffix, 'middleware');
end;

function ModelBaseName(const AInput: string): string;
begin
  Result := BaseNameWithSuffix(AInput, ModelSuffix, 'model');
end;

function ModelUnitName(const ABase: string): string;
begin
  Result := ABase + ModelSuffix;
end;

function ModelClassName(const ABase: string): string;
begin
  Result := 'T' + ABase;
end;

const
  ReservedWords: array[0..64] of string = (
    'and', 'array', 'as', 'asm', 'begin', 'case', 'class', 'const', 'constructor',
    'destructor', 'dispinterface', 'div', 'do', 'downto', 'else', 'end', 'except',
    'exports', 'file', 'finalization', 'finally', 'for', 'function', 'goto', 'if',
    'implementation', 'in', 'inherited', 'initialization', 'inline', 'interface',
    'is', 'label', 'library', 'mod', 'nil', 'not', 'object', 'of', 'or', 'out',
    'packed', 'procedure', 'program', 'property', 'raise', 'record', 'repeat',
    'resourcestring', 'set', 'shl', 'shr', 'string', 'then', 'threadvar', 'to',
    'try', 'type', 'unit', 'until', 'uses', 'var', 'while', 'with', 'xor');
  { members every TPersistent has: a property of that name would hide them }
  ObjectMembers: array[0..22] of string = (
    'Assign', 'AfterConstruction', 'BeforeDestruction', 'ClassInfo', 'ClassName',
    'ClassNameIs', 'ClassParent', 'ClassType', 'CleanupInstance', 'Create',
    'DefaultHandler', 'Destroy', 'Dispatch', 'FieldAddress', 'Free', 'FreeInstance',
    'GetInterface', 'GetNamePath', 'InheritsFrom', 'InstanceSize', 'MethodAddress',
    'MethodName', 'NewInstance');
  { alias -> Delphi type, one row per alias }
  TypeAliases: array[0..16, 0..1] of string = (
    ('string', 'TCString'), ('str', 'TCString'), ('text', 'TCString'),
    ('int', 'Integer'), ('integer', 'Integer'), ('int64', 'Int64'),
    ('bigint', 'Int64'), ('bool', 'Boolean'), ('boolean', 'Boolean'),
    ('float', 'Double'), ('double', 'Double'), ('real', 'Double'),
    ('date', 'TDateTime'), ('datetime', 'TDateTime'), ('currency', 'Currency'),
    ('money', 'Currency'), ('decimal', 'Currency'));

function InList(const AList: array of string; const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := Low(AList) to High(AList) do
    if SameText(AList[I], S) then
    begin
      Result := True;
      Exit;
    end;
end;

function DelphiTypeFor(const AAlias: string): string;
var
  I: Integer;
begin
  for I := Low(TypeAliases) to High(TypeAliases) do
    if SameText(TypeAliases[I, 0], AAlias) then
    begin
      Result := TypeAliases[I, 1];
      Exit;
    end;
  Result := '';
end;

procedure ParseModelFields(const ASpec: string; AFields: TStrings);
var
  Rest, Item, FieldName, FieldType, TypeName: string;
  P: Integer;
  More: Boolean;
begin
  AFields.Clear;
  Rest := Trim(ASpec);
  if Rest = '' then Exit;
  More := True;
  while More do
  begin
    P := Pos(',', Rest);
    More := P > 0;      { a trailing comma leaves an empty last field: an error }
    if P > 0 then
    begin
      Item := Trim(Copy(Rest, 1, P - 1));
      Rest := Copy(Rest, P + 1, MaxInt);
    end
    else
    begin
      Item := Trim(Rest);
      Rest := '';
    end;
    if Item = '' then
      raise EMagisterError.Create('The field list has an empty field.');
    P := Pos(':', Item);
    if P > 0 then
    begin
      FieldName := Trim(Copy(Item, 1, P - 1));
      TypeName := Trim(Copy(Item, P + 1, MaxInt));
    end
    else
    begin
      FieldName := Item;
      TypeName := 'string';
    end;
    if not IsValidIdentifier(FieldName) then
      raise EMagisterError.Create('"' + FieldName + '" is not a valid field name: ' +
        'use letters, digits and "_", not starting with a digit.');
    FieldName[1] := UpCase(FieldName[1]);
    if InList(ReservedWords, FieldName) then
      raise EMagisterError.Create('"' + FieldName + '" is a reserved word and cannot be a field name.');
    if InList(ObjectMembers, FieldName) then
      raise EMagisterError.Create('"' + FieldName + '" would hide a member every object has; pick another name.');
    FieldType := DelphiTypeFor(TypeName);
    if FieldType = '' then
      raise EMagisterError.Create('Unknown type "' + TypeName + '" for field "' + FieldName +
        '". Use string, int, int64, bool, float, date or currency.');
    if AFields.IndexOfName(FieldName) >= 0 then
      raise EMagisterError.Create('The field "' + FieldName + '" is listed twice.');
    AFields.Add(FieldName + '=' + FieldType);
  end;
end;

function ModelSource(const ABase: string; AFields: TStrings): string;
var
  F: TStringList;
  I: Integer;
  Uses_, Privates, Props: string;
begin
  F := TStringList.Create;
  try
    F.AddStrings(AFields);
    if F.IndexOfName('Id') < 0 then F.Insert(0, 'Id=Integer');
    Uses_ := 'CastaliaModel';
    for I := 0 to F.Count - 1 do
    begin
      if F.Values[F.Names[I]] = 'TCString' then
        if Pos('CastaliaStrings', Uses_) = 0 then Uses_ := Uses_ + ', CastaliaStrings';
      Privates := Privates + '    F' + F.Names[I] + ': ' + F.Values[F.Names[I]] + ';' + CRLF;
      Props := Props + '    property ' + F.Names[I] + ': ' + F.Values[F.Names[I]] +
        ' read F' + F.Names[I] + ' write F' + F.Names[I] + ';' + CRLF;
    end;
  finally
    F.Free;
  end;
  Result :=
    'unit ' + ModelUnitName(ABase) + ';' + CRLF + CRLF +
    '{ A model: each published property is a column (PublishedAt is published_at),' + CRLF +
    '  the table is the plural of the class name (override TableName), and Id is the' + CRLF +
    '  key (0 = not saved yet). Glass Bead templates read the same properties.' + CRLF +
    '  Use ModelQuery(Db, ' + ModelClassName(ABase) + ') for queries, FindModel, Save,' + CRLF +
    '  Delete, and Fill(Source, ''names'', Errors) to take fields from a request.' + CRLF +
    '  Delphi 7 stores RTTI only for published members. }' + CRLF + CRLF +
    'interface' + CRLF + CRLF +
    'uses' + CRLF +
    '  ' + Uses_ + ';' + CRLF + CRLF +
    'type' + CRLF +
    '  {$M+}' + CRLF +
    '  ' + ModelClassName(ABase) + ' = class(TCastaliaModel)' + CRLF +
    '  private' + CRLF + Privates +
    '  published' + CRLF + Props +
    '  end;' + CRLF +
    '  {$M-}' + CRLF + CRLF +
    'implementation' + CRLF + CRLF +
    'end.' + CRLF;
end;

function MiddlewareUnitName(const ABase: string): string;
begin
  Result := ABase + MiddlewareSuffix;
end;

function MiddlewareClassName(const ABase: string): string;
begin
  Result := 'T' + ABase + MiddlewareSuffix;
end;

function MiddlewareRegistration(const ABase: string): string;
begin
  Result := ABase + ' := ' + MiddlewareClassName(ABase) +
    '.Create;   { free it when the app stops }' + CRLF +
    'Router.Use(' + ABase + '.Handle);';
end;

function MiddlewareSource(const ABase: string): string;
var
  C: string;
begin
  C := MiddlewareClassName(ABase);
  Result :=
    'unit ' + MiddlewareUnitName(ABase) + ';' + CRLF + CRLF +
    '{ Middleware runs for every request, in the order it was registered with' + CRLF +
    '  Router.Use. To stop the request, write a response and set Proceed := False;' + CRLF +
    '  leaving Proceed alone passes the request on. Indy serves each connection on its' + CRLF +
    '  own thread, so guard any shared state with a TCriticalSection. }' + CRLF + CRLF +
    'interface' + CRLF + CRLF +
    'uses' + CRLF +
    '  SysUtils, CastaliaHttp, CastaliaRouter;' + CRLF + CRLF +
    'type' + CRLF +
    '  ' + C + ' = class' + CRLF +
    '  public' + CRLF +
    '    procedure Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;' + CRLF +
    '      var Proceed: Boolean);' + CRLF +
    '  end;' + CRLF + CRLF +
    'implementation' + CRLF + CRLF +
    'procedure ' + C + '.Handle(Req: TCastaliaRequest; Res: TCastaliaResponse;' + CRLF +
    '  var Proceed: Boolean);' + CRLF +
    'begin' + CRLF +
    '  { e.g. if Req.Header(''X-Token'') = '''' then' + CRLF +
    '    begin' + CRLF +
    '      Res.Error(401, ''Missing token'');' + CRLF +
    '      Proceed := False;' + CRLF +
    '    end; }' + CRLF +
    'end;' + CRLF + CRLF +
    'end.' + CRLF;
end;

function MigrationBaseName(const AInput: string): string;
var
  Parts: TStringList;
  I, Start: Integer;
  Piece: string;
begin
  Result := BaseNameWithSuffix(AInput, MigrationSuffix, 'migration');
  if Pos('_', Result) > 0 then
  begin
    Parts := TStringList.Create;
    try
      Start := 1;
      for I := 1 to Length(Result) + 1 do
        if (I > Length(Result)) or (Result[I] = '_') then
        begin
          Piece := Copy(Result, Start, I - Start);
          if Piece <> '' then
          begin
            Piece[1] := UpCase(Piece[1]);
            Parts.Add(Piece);
          end;
          Start := I + 1;
        end;
      Result := '';
      for I := 0 to Parts.Count - 1 do Result := Result + Parts[I];
    finally
      Parts.Free;
    end;
    if (Result = '') or not IsValidIdentifier(Result) then
      raise EMagisterError.Create('"' + AInput + '" is not a valid migration name.');
  end;
end;

function MigrationUnitName(const ABase: string): string;
begin
  Result := ABase + MigrationSuffix;
end;

function MigrationClassName(const ABase: string): string;
begin
  Result := 'T' + ABase;
end;

function MigrationSnakeName(const ABase: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(ABase) do
  begin
    if (ABase[I] in ['A'..'Z']) then
    begin
      if I > 1 then Result := Result + '_';
      Result := Result + Chr(Ord(ABase[I]) + 32);
    end
    else
      Result := Result + ABase[I];
  end;
end;

function MigrationRegistration(const ABase: string): string;
begin
  Result := 'Migrator.Add(' + MigrationClassName(ABase) + '.Create);';
end;

function MigrationSource(const ABase, AStamp: string): string;
var
  C: string;
begin
  C := MigrationClassName(ABase);
  Result :=
    'unit ' + MigrationUnitName(ABase) + ';' + CRLF + CRLF +
    '{ A migration: Up changes the schema, Down undoes it. Names sort in the order they' + CRLF +
    '  run, so keep the date prefix. Register it with Migrator.Add(' + C + '.Create).' + CRLF +
    '  Firebird: do not create a table and fill it in the same migration. }' + CRLF + CRLF +
    'interface' + CRLF + CRLF +
    'uses' + CRLF +
    '  CastaliaStrings, CastaliaSchema, CastaliaMigrate;' + CRLF + CRLF +
    'type' + CRLF +
    '  ' + C + ' = class(TMigration)' + CRLF +
    '  public' + CRLF +
    '    function Name: TCString; override;' + CRLF +
    '    procedure Up(ASchema: TSchema); override;' + CRLF +
    '    procedure Down(ASchema: TSchema); override;' + CRLF +
    '  end;' + CRLF + CRLF +
    'implementation' + CRLF + CRLF +
    'function ' + C + '.Name: TCString;' + CRLF +
    'begin' + CRLF +
    '  Result := ''' + AStamp + '_' + MigrationSnakeName(ABase) + ''';' + CRLF +
    'end;' + CRLF + CRLF +
    'procedure ' + C + '.Up(ASchema: TSchema);' + CRLF +
    'begin' + CRLF +
    '  { ASchema.CreateTable(''things'')' + CRLF +
    '      .Id' + CRLF +
    '      .Str(''name'', 100).NotNull' + CRLF +
    '      .Timestamp(''created_at'').NotNull' + CRLF +
    '      .Run; }' + CRLF +
    'end;' + CRLF + CRLF +
    'procedure ' + C + '.Down(ASchema: TSchema);' + CRLF +
    'begin' + CRLF +
    '  { ASchema.DropTable(''things''); }' + CRLF +
    'end;' + CRLF + CRLF +
    'end.' + CRLF;
end;

function SeederBaseName(const AInput: string): string;
begin
  Result := BaseNameWithSuffix(AInput, SeederSuffix, 'seeder');
end;

function SeederUnitName(const ABase: string): string;
begin
  Result := ABase + SeederSuffix;
end;

function SeederClassName(const ABase: string): string;
begin
  Result := 'T' + ABase + SeederSuffix;
end;

function MuseBaseName(const AInput: string): string;
begin
  Result := BaseNameWithSuffix(AInput, 'Muse', 'muse');
end;

function MuseUnitName(const ABase: string): string;
begin
  Result := ABase + 'Muse';
end;

function MuseClassName(const ABase: string): string;
begin
  Result := 'T' + ABase + 'Muse';
end;

function MuseName(const ABase: string): string;
begin
  Result := MigrationSnakeName(ABase);
end;

function ValidMuseName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := (Length(AName) >= 1) and (Length(AName) <= 50);
  if not Result then Exit;
  for I := 1 to Length(AName) do
    if not (AName[I] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-']) then
    begin
      Result := False;
      Exit;
    end;
end;

function MuseManifestSource(const ABase: string): string;
begin
  Result :=
    '; Read by `magister muse:install`, `muse:list` and when muses' + CRLF +
    '; Muses.pas is written. Keep it next to the muse unit.' + CRLF +
    '[muse]' + CRLF +
    'name=' + MuseName(ABase) + CRLF +
    'version=0.1.0' + CRLF +
    'description=' + CRLF +
    'unit=' + MuseUnitName(ABase) + CRLF +
    'class=' + MuseClassName(ABase) + CRLF +
    '; comma separated names of muses this one needs' + CRLF +
    'requires=' + CRLF;
end;

function MusesUnitBody(AUnits, AClasses: TStrings): string; forward;

function MuseSource(const ABase: string): string;
var
  U, C, N: string;
begin
  U := MuseUnitName(ABase);
  C := MuseClassName(ABase);
  N := MuseName(ABase);
  Result :=
    'unit ' + U + ';' + CRLF +
    CRLF +
    '{ The "' + N + '" muse. Register runs for every muse first, then Boot for every muse,' + CRLF +
    '  so Boot can use what other muses registered. Keep what you need from the context' + CRLF +
    '  (the app, a config value), not the context itself: it is freed after loading.' + CRLF +
    '  Config keys of this muse start with "' + N + '.". }' + CRLF +
    CRLF +
    'interface' + CRLF +
    CRLF +
    'uses' + CRLF +
    '  CastaliaStrings, CastaliaMuse;' + CRLF +
    CRLF +
    'type' + CRLF +
    '  ' + C + ' = class(TCastaliaMuse)' + CRLF +
    '  public' + CRLF +
    '    function Name: TCString; override;' + CRLF +
    '    procedure Register(AContext: TMuseContext); override;' + CRLF +
    '    procedure Boot(AContext: TMuseContext); override;' + CRLF +
    '  end;' + CRLF +
    CRLF +
    'implementation' + CRLF +
    CRLF +
    'function ' + C + '.Name: TCString;' + CRLF +
    'begin' + CRLF +
    '  Result := ''' + N + ''';' + CRLF +
    'end;' + CRLF +
    CRLF +
    'procedure ' + C + '.Register(AContext: TMuseContext);' + CRLF +
    'begin' + CRLF +
    '  { AContext.App.Router.Get(''/' + N + ''', ...);' + CRLF +
    '    AContext.App.Container.AddSingleton(...);' + CRLF +
    '    AContext.Config.Get(''' + N + '.key'', ''default'') }' + CRLF +
    'end;' + CRLF +
    CRLF +
    'procedure ' + C + '.Boot(AContext: TMuseContext);' + CRLF +
    'begin' + CRLF +
    'end;' + CRLF +
    CRLF +
    'end.' + CRLF;
end;

function MusesUnitSource(AUnits, AClasses: TStrings): string;
var
  Empty: TStringList;
begin
  if (AUnits = nil) or (AClasses = nil) then
  begin
    Empty := TStringList.Create;
    try
      Result := MusesUnitSource(Empty, Empty);
    finally
      Empty.Free;
    end;
    Exit;
  end;
  Result := MusesUnitBody(AUnits, AClasses);
end;

function MusesUnitBody(AUnits, AClasses: TStrings): string;
var
  I: Integer;
begin
  Result :=
    'unit Muses;' + CRLF +
    CRLF +
    '{ Written by `magister muse:install`, `muse:remove`, `muse:sync` and `make:muse`: do' + CRLF +
    '  not edit it. It lists the folders under muses that hold a muse.ini. Call' + CRLF +
    '  LoadMuses once from the program, after your own routes and before App.Start. }' + CRLF +
    CRLF +
    'interface' + CRLF +
    CRLF +
    'uses' + CRLF +
    '  CastaliaConfig, CastaliaApp, CastaliaMuse;' + CRLF +
    CRLF +
    '{ AConfig may be nil. Raises EMuseError when a muse is missing or fails. }' + CRLF +
    'procedure LoadMuses(AApp: TCastaliaApp; AConfig: TCastaliaConfig);' + CRLF +
    CRLF +
    'implementation' + CRLF +
    CRLF;
  if AUnits.Count > 0 then
  begin
    Result := Result + 'uses' + CRLF;
    for I := 0 to AUnits.Count - 1 do
    begin
      Result := Result + '  ' + AUnits[I];
      if I < AUnits.Count - 1 then Result := Result + ',' else Result := Result + ';';
      Result := Result + CRLF;
    end;
    Result := Result + CRLF;
  end;
  Result := Result +
    'var' + CRLF +
    '  Registry: TMuseRegistry;     { alive until the program ends: routes call muse methods }' + CRLF +
    CRLF +
    'procedure LoadMuses(AApp: TCastaliaApp; AConfig: TCastaliaConfig);' + CRLF +
    'var' + CRLF +
    '  Context: TMuseContext;' + CRLF +
    'begin' + CRLF +
    '  if Registry <> nil then raise EMuseError.Create(''LoadMuses was already called'');' + CRLF +
    '  Registry := TMuseRegistry.Create;' + CRLF;
  for I := 0 to AUnits.Count - 1 do
    Result := Result + '  Registry.Add(' + AClasses[I] + '.Create);' + CRLF;
  Result := Result +
    '  Context := TMuseContext.Create(AApp, AConfig);' + CRLF +
    '  try' + CRLF +
    '    Registry.LoadAll(Context);' + CRLF +
    '  finally' + CRLF +
    '    Context.Free;' + CRLF +
    '  end;' + CRLF +
    'end;' + CRLF +
    CRLF +
    'initialization' + CRLF +
    CRLF +
    'finalization' + CRLF +
    '  Registry.Free;' + CRLF +
    CRLF +
    'end.' + CRLF;
end;

function SeederRegistration(const ABase: string): string;
begin
  Result := 'Seeds.Add(' + SeederClassName(ABase) + '.Create);';
end;

function SeederSource(const ABase: string): string;
var
  C: string;
begin
  C := SeederClassName(ABase);
  Result :=
    'unit ' + SeederUnitName(ABase) + ';' + CRLF + CRLF +
    '{ A seeder fills tables with starter rows. It leaves no history, so write Run to be' + CRLF +
    '  repeatable: look a row up before inserting it. Seeders run in the order they were' + CRLF +
    '  added with Seeds.Add(' + C + '.Create), each in its own transaction. }' + CRLF + CRLF +
    'interface' + CRLF + CRLF +
    'uses' + CRLF +
    '  CastaliaStrings, CastaliaData, CastaliaQuery, CastaliaSeed;' + CRLF + CRLF +
    'type' + CRLF +
    '  ' + C + ' = class(TSeeder)' + CRLF +
    '  public' + CRLF +
    '    function Name: TCString; override;' + CRLF +
    '    procedure Run(const ADb: IConnection); override;' + CRLF +
    '  end;' + CRLF + CRLF +
    'implementation' + CRLF + CRLF +
    'function ' + C + '.Name: TCString;' + CRLF +
    'begin' + CRLF +
    '  Result := ''' + ABase + SeederSuffix + ''';' + CRLF +
    'end;' + CRLF + CRLF +
    'procedure ' + C + '.Run(const ADb: IConnection);' + CRLF +
    'begin' + CRLF +
    '  { if not Table(ADb, ''things'').Where(''name'', ''first'').Exists then' + CRLF +
    '      Table(ADb, ''things'').Insert([''name'', ''first'']); }' + CRLF +
    'end;' + CRLF + CRLF +
    'end.' + CRLF;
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
