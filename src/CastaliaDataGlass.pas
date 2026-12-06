unit CastaliaDataGlass;

{$I Castalia.inc}

{ Bridge between query results and Glass Bead views, kept apart so CastaliaData
  does not depend on the template engine. }

interface

uses
  SysUtils, CastaliaStrings, CastaliaData, CastaliaGlassBead, CastaliaModel;

{ A list of maps, one per row, for @foreach. The caller owns the result (or hands it
  to a map with Put, which takes it over). NULL columns become null values. }
function RowsToGlass(ARows: TCastaliaRows): TGlassValue;

{ One row as a map; nil row gives a null value. }
function RowToGlass(ARow: TCastaliaRow): TGlassValue;

{ A list that refers to the models (Glass Bead reads their published properties), so
  keep AModels alive until the view is rendered. The caller owns the result. }
function ModelsToGlass(AModels: TModelList): TGlassValue;

implementation

function RowToGlass(ARow: TCastaliaRow): TGlassValue;
var
  I: Integer;
begin
  if ARow = nil then
  begin
    Result := TGlassValue.Create(gkNull);
    Exit;
  end;
  Result := TGlassValue.Create(gkMap);
  try
    for I := 0 to ARow.Count - 1 do
      Result.Put(ARow.Name(I), TGlassValue.CreateScalar(ARow.Value(I)));
  except
    Result.Free;
    raise;
  end;
end;

function RowsToGlass(ARows: TCastaliaRows): TGlassValue;
var
  I: Integer;
begin
  Result := TGlassValue.Create(gkList);
  try
    for I := 0 to ARows.Count - 1 do
      Result.Add(RowToGlass(ARows.Row(I)));
  except
    Result.Free;
    raise;
  end;
end;

function ModelsToGlass(AModels: TModelList): TGlassValue;
var
  I: Integer;
begin
  Result := TGlassValue.Create(gkList);
  try
    for I := 0 to AModels.Count - 1 do
      Result.AddObject(AModels.Model(I));
  except
    Result.Free;
    raise;
  end;
end;

end.
