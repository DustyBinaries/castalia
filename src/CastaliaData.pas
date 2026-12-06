unit CastaliaData;

{$I Castalia.inc}

{ Data layer interfaces (ROADMAP phase 5, see docs/data.md).

  Nothing here knows a database component set: an adapter unit (CastaliaDataZeos)
  implements IConnection, the same way CastaliaHttp keeps Indy out of the rest.

  SQL text uses '?' placeholders and every value travels in a parameter array;
  there is no call that puts a value into SQL text. A Null Variant binds SQL NULL.
  Text values are TCString (UTF-8 on D7); the adapter converts at the edge. }

interface

uses
  SysUtils, Classes, Contnrs, Variants, CastaliaStrings;

type
  { Any database failure. Sql is the statement text (never the parameter values,
    which may hold secrets). }
  EDataError = class(Exception)
  private
    FSql: TCString;
    FSqlState: string;
    FErrorCode: Integer;
  public
    constructor CreateSql(const AMessage: string; const ASql: TCString;
      AErrorCode: Integer = 0; const ASqlState: string = '');
    property Sql: TCString read FSql;
    property SqlState: string read FSqlState;
    property ErrorCode: Integer read FErrorCode;
  end;

  { A query that cannot be built: bad identifier, operator, missing WHERE... }
  EQueryError = class(EDataError);

  { Drives SQL generation only. }
  TDialect = (dFirebird, dSQLite);

  TVariantArray = array of Variant;

  { One result row: field names in select order, values as Variants.
    Names match ignoring case (Firebird reports upper case). }
  TCastaliaRow = class
  private
    FNames: TStringList;
    FValues: TVariantArray;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Add(const AName: TCString; const AValue: Variant);
    function Clone: TCastaliaRow;
    function Count: Integer;
    function Name(AIndex: Integer): TCString;
    function Value(AIndex: Integer): Variant;
    function IndexOf(const AName: TCString): Integer;
    function Has(const AName: TCString): Boolean;
    { These raise EDataError for an unknown field. }
    function Get(const AName: TCString): Variant;
    function IsNull(const AName: TCString): Boolean;
    function AsString(const AName: TCString): TCString;
    function AsInteger(const AName: TCString): Int64;
    function AsFloat(const AName: TCString): Double;
    function AsBoolean(const AName: TCString): Boolean;
    function AsDateTime(const AName: TCString): TDateTime;
    property Items[const AName: TCString]: Variant read Get; default;
  end;

  { Owns its rows. }
  TCastaliaRows = class(TObjectList)
  public
    constructor Create;
    function Row(AIndex: Integer): TCastaliaRow;
  end;

  IResultSet = interface
    ['{7C1D2E3A-5B4F-4A60-9D81-0F2E3C4B5A61}']
    { Advances to the next row; False when there is none. Call it before the first read. }
    function Next: Boolean;
    function FieldCount: Integer;
    function FieldName(AIndex: Integer): TCString;
    function IsNull(const AField: TCString): Boolean;
    function AsString(const AField: TCString): TCString;
    function AsInteger(const AField: TCString): Int64;
    function AsFloat(const AField: TCString): Double;
    function AsBoolean(const AField: TCString): Boolean;
    function AsDateTime(const AField: TCString): TDateTime;
    function AsVariant(const AField: TCString): Variant;
    { The rows not read yet, as a new list the caller frees. }
    function ToRows: TCastaliaRows;
  end;

  { Rolls back when released without Commit/Rollback, so an exception cannot
    leave a transaction open. }
  ITransaction = interface
    ['{7C1D2E3A-5B4F-4A60-9D81-0F2E3C4B5A62}']
    procedure Commit;
    procedure Rollback;
  end;

  { One database connection. NOT thread safe: use one per request. }
  IConnection = interface
    ['{7C1D2E3A-5B4F-4A60-9D81-0F2E3C4B5A63}']
    function Dialect: TDialect;
    function Query(const ASql: TCString; const AParams: array of Variant): IResultSet;
    { Returns the number of rows affected. }
    function Execute(const ASql: TCString; const AParams: array of Variant): Integer;
    { Raises EDataError when one is already open (no savepoints yet). }
    function BeginTransaction: ITransaction;
    function InTransaction: Boolean;
  end;

  { An IResultSet over rows already in memory (the fake connection and adapters
    that read everything up front use it). Owns the rows. }
  TRowsResultSet = class(TInterfacedObject, IResultSet)
  private
    FRows: TCastaliaRows;
    FPos: Integer;
    function Current: TCastaliaRow;
  public
    constructor Create(ARows: TCastaliaRows);
    destructor Destroy; override;
    function Next: Boolean;
    function FieldCount: Integer;
    function FieldName(AIndex: Integer): TCString;
    function IsNull(const AField: TCString): Boolean;
    function AsString(const AField: TCString): TCString;
    function AsInteger(const AField: TCString): Int64;
    function AsFloat(const AField: TCString): Double;
    function AsBoolean(const AField: TCString): Boolean;
    function AsDateTime(const AField: TCString): TDateTime;
    function AsVariant(const AField: TCString): Variant;
    function ToRows: TCastaliaRows;
  end;

implementation

{ ---- EDataError ---- }

constructor EDataError.CreateSql(const AMessage: string; const ASql: TCString;
  AErrorCode: Integer; const ASqlState: string);
begin
  inherited Create(AMessage);
  FSql := ASql;
  FErrorCode := AErrorCode;
  FSqlState := ASqlState;
end;

{ ---- TCastaliaRow ---- }

constructor TCastaliaRow.Create;
begin
  inherited Create;
  FNames := TStringList.Create;
end;

destructor TCastaliaRow.Destroy;
begin
  FNames.Free;
  inherited;
end;

procedure TCastaliaRow.Add(const AName: TCString; const AValue: Variant);
begin
  FNames.Add(AName);
  SetLength(FValues, Length(FValues) + 1);
  FValues[High(FValues)] := AValue;
end;

function TCastaliaRow.Clone: TCastaliaRow;
var
  I: Integer;
begin
  Result := TCastaliaRow.Create;
  for I := 0 to Count - 1 do
    Result.Add(FNames[I], FValues[I]);
end;

function TCastaliaRow.Count: Integer;
begin
  Result := FNames.Count;
end;

function TCastaliaRow.Name(AIndex: Integer): TCString;
begin
  Result := FNames[AIndex];
end;

function TCastaliaRow.Value(AIndex: Integer): Variant;
begin
  Result := FValues[AIndex];
end;

function TCastaliaRow.IndexOf(const AName: TCString): Integer;
var
  I: Integer;
begin
  { plain loop: TStringList.IndexOf honours the locale, field names are ASCII }
  Result := -1;
  for I := 0 to FNames.Count - 1 do
    if SameText(FNames[I], AName) then
    begin
      Result := I;
      Exit;
    end;
end;

function TCastaliaRow.Has(const AName: TCString): Boolean;
begin
  Result := IndexOf(AName) >= 0;
end;

function TCastaliaRow.Get(const AName: TCString): Variant;
var
  I: Integer;
begin
  I := IndexOf(AName);
  if I < 0 then
    raise EDataError.Create('Unknown field: ' + AName);
  Result := FValues[I];
end;

function TCastaliaRow.IsNull(const AName: TCString): Boolean;
begin
  Result := VarIsNull(Get(AName));
end;

function TCastaliaRow.AsString(const AName: TCString): TCString;
var
  V: Variant;
begin
  V := Get(AName);
  if VarIsNull(V) then Result := '' else Result := VarToStr(V);
end;

function TCastaliaRow.AsInteger(const AName: TCString): Int64;
var
  V: Variant;
begin
  V := Get(AName);
  if VarIsNull(V) then Result := 0 else Result := V;
end;

function TCastaliaRow.AsFloat(const AName: TCString): Double;
var
  V: Variant;
begin
  V := Get(AName);
  if VarIsNull(V) then Result := 0 else Result := V;
end;

function TCastaliaRow.AsBoolean(const AName: TCString): Boolean;
var
  V: Variant;
begin
  V := Get(AName);
  if VarIsNull(V) then Result := False else Result := V;
end;

function TCastaliaRow.AsDateTime(const AName: TCString): TDateTime;
var
  V: Variant;
begin
  V := Get(AName);
  if VarIsNull(V) then Result := 0 else Result := VarToDateTime(V);
end;

{ ---- TCastaliaRows ---- }

constructor TCastaliaRows.Create;
begin
  inherited Create(True);
end;

function TCastaliaRows.Row(AIndex: Integer): TCastaliaRow;
begin
  Result := TCastaliaRow(Items[AIndex]);
end;

{ ---- TRowsResultSet ---- }

constructor TRowsResultSet.Create(ARows: TCastaliaRows);
begin
  inherited Create;
  if ARows = nil then
    FRows := TCastaliaRows.Create
  else
    FRows := ARows;
  FPos := -1;
end;

destructor TRowsResultSet.Destroy;
begin
  FRows.Free;
  inherited;
end;

function TRowsResultSet.Current: TCastaliaRow;
begin
  if (FPos < 0) or (FPos >= FRows.Count) then
    raise EDataError.Create('No current row: call Next first');
  Result := FRows.Row(FPos);
end;

function TRowsResultSet.Next: Boolean;
begin
  if FPos < FRows.Count then Inc(FPos);
  Result := FPos < FRows.Count;
end;

function TRowsResultSet.FieldCount: Integer;
begin
  if FRows.Count = 0 then Result := 0 else Result := FRows.Row(0).Count;
end;

function TRowsResultSet.FieldName(AIndex: Integer): TCString;
begin
  Result := FRows.Row(0).Name(AIndex);
end;

function TRowsResultSet.IsNull(const AField: TCString): Boolean;
begin
  Result := Current.IsNull(AField);
end;

function TRowsResultSet.AsString(const AField: TCString): TCString;
begin
  Result := Current.AsString(AField);
end;

function TRowsResultSet.AsInteger(const AField: TCString): Int64;
begin
  Result := Current.AsInteger(AField);
end;

function TRowsResultSet.AsFloat(const AField: TCString): Double;
begin
  Result := Current.AsFloat(AField);
end;

function TRowsResultSet.AsBoolean(const AField: TCString): Boolean;
begin
  Result := Current.AsBoolean(AField);
end;

function TRowsResultSet.AsDateTime(const AField: TCString): TDateTime;
begin
  Result := Current.AsDateTime(AField);
end;

function TRowsResultSet.AsVariant(const AField: TCString): Variant;
begin
  Result := Current.Get(AField);
end;

function TRowsResultSet.ToRows: TCastaliaRows;
var
  I: Integer;
begin
  Result := TCastaliaRows.Create;
  for I := FPos + 1 to FRows.Count - 1 do
    Result.Add(FRows.Row(I).Clone);
  FPos := FRows.Count;
end;

end.
