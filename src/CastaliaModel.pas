unit CastaliaModel;

{$I Castalia.inc}

{ Active-record style models over the query builder (ROADMAP phase 5, docs/data.md).

    type
      TPost = class(TCastaliaModel)
      private
        FId: Integer; FTitle: TCString; FPublishedAt: TDateTime;
      published
        property Id: Integer read FId write FId;
        property Title: TCString read FTitle write FTitle;
        property PublishedAt: TDateTime read FPublishedAt write FPublishedAt;
      end;

    Post := TPost.Create;  Post.Title := 'Hi';  Post.Save(Db);       -- INSERT, sets Id
    Post := TPost(FindModel(Db, TPost, 7));                          -- nil when absent
    List := LoadModels(TPost, ModelQuery(Db, TPost).Where('title', 'Hi').Get);

  Delphi 7 has no generics, so finders return TCastaliaModel and you cast.

  Mapping: every published, writable property of a plain type (Integer, Int64, Float,
  TDateTime, Boolean, string, enumerations as their ordinal) is a column named in
  snake_case (PublishedAt -> published_at). The table is the snake_case class name
  without the T, pluralised (TBlogPost -> blog_posts); override TableName,
  KeyProperty or ColumnFor to change that. The key property (Id) is 0 for a new
  record. A NULL column leaves the property at its default; a TDateTime of 0 is
  written as NULL, every other value as itself. Booleans are stored as 1/0 (Firebird 2.5 has none).
  CreatedAt and UpdatedAt TDateTime properties, when present, are stamped by Save.

  Mass assignment is never implicit: Fill(Source, 'title,body', Errors) binds only
  the names you list (see CastaliaBinder). A model is not thread safe and not
  shared: load one per request. Values always travel as parameters. }

interface

uses
  SysUtils, Classes, Contnrs, Variants, TypInfo, CastaliaStrings, CastaliaData,
  CastaliaQuery, CastaliaBinder;

type
  EModelError = class(EDataError);

  TCastaliaModel = class;
  TCastaliaModelClass = class of TCastaliaModel;

  TCastaliaModel = class(TPersistent)
  public
    { snake_case plural of the class name. }
    class function TableName: TCString; virtual;
    { Published property holding the primary key (Integer or Int64). }
    class function KeyProperty: TCString; virtual;
    { Column for a published property name. }
    class function ColumnFor(const APropName: TCString): TCString; virtual;

    { Copies the columns present in ARow into the properties. }
    procedure LoadRow(ARow: TCastaliaRow);
    { Key = 0. }
    function IsNew: Boolean;
    function KeyValue: Int64;
    { INSERT when new (sets the key), else UPDATE by key. Stamps CreatedAt/UpdatedAt. }
    procedure Save(const ADb: IConnection);
    { DELETE by key; raises when the model is new. The key is reset to 0. }
    procedure Delete(const ADb: IConnection);
    { Reloads from the database; False when the row is gone. }
    function Refresh(const ADb: IConnection): Boolean;
    { Relations. The foreign key is a published Integer/Int64 property holding the
      parent's key; AForeignKeyProp names it. Defaults: BelongsTo reads
      '<ParentClass>Id' on Self (TPost.CategoryId for TCategory), HasMany/HasOne use
      '<OwnClass>Id' on the child (TComment.PostId for a TPost). A missing property
      raises EModelError. No query runs until you call these. }
    { The parent row, or nil when the key is 0 or the row is gone. Caller frees. }
    function BelongsTo(const ADb: IConnection; AParent: TCastaliaModelClass;
      const AForeignKeyProp: TCString = ''): TCastaliaModel;
    { A query on the child table already filtered to this model's rows: chain
      OrderBy/Where, then AllModels(Child, Q), Q.Count, Q.Exists. Needs a saved model. }
    function HasMany(const ADb: IConnection; AChild: TCastaliaModelClass;
      const AForeignKeyProp: TCString = ''): IQuery;
    { The first child row, or nil. Caller frees. }
    function HasOne(const ADb: IConnection; AChild: TCastaliaModelClass;
      const AForeignKeyProp: TCString = ''): TCastaliaModel;
    { Binds listed fields from Name=Value lines. Returns False when a value was bad
      (messages in AErrors, may be nil). }
    function Fill(ASource: TStrings; const AAllowed: TCString;
      AErrors: TStrings): Boolean;
  end;

  { Owns its models unless created with AOwns = False. }
  TModelList = class(TObjectList)
  public
    constructor Create(AOwns: Boolean = True);
    function Model(AIndex: Integer): TCastaliaModel;
  end;

  { The result of eager loading: related models grouped by a key. Owns every model
    it holds, so keep it alive while you use them. ForKey never returns nil and its
    list is owned by this object (do not free it). }
  TRelatedModels = class
  private
    FOwned: TModelList;
    FIndex: TStringList;        { sorted key text -> borrowing TModelList }
    FGroups: TObjectList;
    FEmpty: TModelList;
    procedure Put(AKey: Int64; AModel: TCastaliaModel);
  public
    constructor Create;
    destructor Destroy; override;
    { The models stored under AKey (empty list when none). }
    function ForKey(AKey: Int64): TModelList;
    { The first model under AKey, or nil. }
    function First(AKey: Int64): TCastaliaModel;
    { Models held in total. }
    function Count: Integer;
  end;

{ A query on the model's table. Chain Where/OrderBy and finish with Get or First,
  then hand the rows to LoadModels / LoadModel. }
function ModelQuery(const ADb: IConnection; AClass: TCastaliaModelClass): IQuery;

{ nil when there is no such row. The caller frees the model. }
function FindModel(const ADb: IConnection; AClass: TCastaliaModelClass;
  AKey: Int64): TCastaliaModel;

{ The first row of AQuery (usually ModelQuery(...).Where(...)) as a model, or nil. }
function FirstModel(AClass: TCastaliaModelClass; const AQuery: IQuery): TCastaliaModel;

{ Every row of AQuery. }
function AllModels(AClass: TCastaliaModelClass; const AQuery: IQuery): TModelList;

{ One model per row; ARows stays the caller's. }
function LoadModels(AClass: TCastaliaModelClass; ARows: TCastaliaRows): TModelList;
function LoadModel(AClass: TCastaliaModelClass; ARow: TCastaliaRow): TCastaliaModel;

{ Eager loading: one query per 500 keys instead of one per model.

    Posts := AllModels(TPost, ModelQuery(Db, TPost).OrderBy('id'));
    Comments := EagerHasMany(Db, Posts, TComment, '', 'id');
    for I := 0 to Posts.Count - 1 do
      Comments.ForKey(Posts.Model(I).KeyValue)   -- that post's comments

  EagerHasMany groups the children of AParents by the foreign key (same defaults and
  errors as HasMany; every parent must be saved). AOrderBy is an optional child column
  (ascending) that orders each group. EagerBelongsTo loads the parents of AChildren
  (foreign key read from the children, as in BelongsTo) and indexes them by their own
  key: Parents.First(Child.CategoryId). Children with a foreign key of 0 are skipped.
  An empty list runs no query. AParents/AChildren must hold one class. }
function EagerHasMany(const ADb: IConnection; AParents: TModelList;
  AChild: TCastaliaModelClass; const AForeignKeyProp: TCString = '';
  const AOrderBy: TCString = ''): TRelatedModels;
function EagerBelongsTo(const ADb: IConnection; AChildren: TModelList;
  AParent: TCastaliaModelClass; const AForeignKeyProp: TCString = ''): TRelatedModels;

{ 'PublishedAt' -> 'published_at'. }
function SnakeCase(const AName: string): string;

implementation

function SnakeCase(const AName: string): string;
var
  I: Integer;
  C, Prev: Char;
begin
  Result := '';
  Prev := #0;
  for I := 1 to Length(AName) do
  begin
    C := AName[I];
    if (C in ['A'..'Z']) then
    begin
      if (I > 1) and ((Prev in ['a'..'z', '0'..'9']) or
         ((Prev in ['A'..'Z']) and (I < Length(AName)) and (AName[I + 1] in ['a'..'z']))) then
        Result := Result + '_';
      Result := Result + Chr(Ord(C) + 32);
    end
    else
      Result := Result + C;
    Prev := C;
  end;
end;

function Pluralize(const AWord: string): string;
var
  L: Integer;
begin
  L := Length(AWord);
  if L = 0 then
    Result := AWord
  else if (AWord[L] = 'y') and (L > 1) and not (AWord[L - 1] in ['a', 'e', 'i', 'o', 'u']) then
    Result := Copy(AWord, 1, L - 1) + 'ies'
  else if (AWord[L] in ['s', 'x', 'z']) or
     ((L > 1) and (Copy(AWord, L - 1, 2) = 'ch')) or
     ((L > 1) and (Copy(AWord, L - 1, 2) = 'sh')) then
    Result := AWord + 'es'
  else
    Result := AWord + 's';
end;

{ ---- property helpers ---- }

function IsMapped(P: PPropInfo): Boolean;
begin
  Result := (P^.SetProc <> nil) and (P^.GetProc <> nil) and
    (P^.PropType^^.Kind in [tkInteger, tkInt64, tkEnumeration, tkFloat,
                            tkString, tkLString]);
end;

function IsDateTimeProp(P: PPropInfo): Boolean;
begin
  Result := (P^.PropType^^.Kind = tkFloat) and (P^.PropType^^.Name = 'TDateTime');
end;

function IsBooleanProp(P: PPropInfo): Boolean;
begin
  Result := (P^.PropType^^.Kind = tkEnumeration) and
    ((P^.PropType^^.Name = 'Boolean') or (P^.PropType^^.Name = 'ByteBool') or
     (P^.PropType^^.Name = 'WordBool') or (P^.PropType^^.Name = 'LongBool'));
end;

{ All published properties of the object's class, inherited ones included. }
procedure ListProps(AObj: TObject; out AList: PPropList; out ACount: Integer);
var
  TD: PTypeData;
begin
  TD := GetTypeData(AObj.ClassInfo);
  ACount := TD^.PropCount;
  AList := nil;
  if ACount > 0 then
  begin
    GetMem(AList, ACount * SizeOf(PPropInfo));
    GetPropList(AObj.ClassInfo, tkAny, AList);
  end;
end;

function PropValue(AObj: TObject; P: PPropInfo): Variant;
begin
  case P^.PropType^^.Kind of
    tkInteger: Result := GetOrdProp(AObj, P);
    tkInt64: Result := GetInt64Prop(AObj, P);
    tkEnumeration:
      if IsBooleanProp(P) then
        Result := Integer(GetOrdProp(AObj, P) <> 0)
      else
        Result := GetOrdProp(AObj, P);
    tkFloat:
      if IsDateTimeProp(P) then
      begin
        if GetFloatProp(AObj, P) = 0 then
          Result := Null
        else
          Result := VarFromDateTime(GetFloatProp(AObj, P));
      end
      else
        Result := GetFloatProp(AObj, P);
    tkString, tkLString: Result := TCString(GetStrProp(AObj, P));
  else
    Result := Null;
  end;
end;

procedure SetFromRow(AObj: TObject; P: PPropInfo; ARow: TCastaliaRow;
  const AColumn: TCString);
begin
  case P^.PropType^^.Kind of
    tkInteger: SetOrdProp(AObj, P, Longint(ARow.AsInteger(AColumn)));
    tkInt64: SetInt64Prop(AObj, P, ARow.AsInteger(AColumn));
    tkEnumeration:
      if IsBooleanProp(P) then
        SetOrdProp(AObj, P, Ord(ARow.AsInteger(AColumn) <> 0))
      else
        SetOrdProp(AObj, P, Longint(ARow.AsInteger(AColumn)));
    tkFloat:
      if IsDateTimeProp(P) then
        SetFloatProp(AObj, P, ARow.AsDateTime(AColumn))
      else
        SetFloatProp(AObj, P, ARow.AsFloat(AColumn));
    tkString, tkLString: SetStrProp(AObj, P, ARow.AsString(AColumn));
  end;
end;

{ ---- TCastaliaModel ---- }

class function TCastaliaModel.TableName: TCString;
var
  N: string;
begin
  N := ClassName;
  if (Length(N) > 1) and (N[1] = 'T') and (N[2] in ['A'..'Z']) then
    N := Copy(N, 2, Length(N));
  N := SnakeCase(N);
  Result := Pluralize(N);
end;

class function TCastaliaModel.KeyProperty: TCString;
begin
  Result := 'Id';
end;

class function TCastaliaModel.ColumnFor(const APropName: TCString): TCString;
begin
  Result := SnakeCase(APropName);
end;

function TCastaliaModel.KeyValue: Int64;
var
  P: PPropInfo;
begin
  P := GetPropInfo(Self, KeyProperty);
  if (P = nil) or not (P^.PropType^^.Kind in [tkInteger, tkInt64]) then
    raise EModelError.Create(ClassName + ' needs a published Integer or Int64 key property "' +
      KeyProperty + '"');
  if P^.PropType^^.Kind = tkInt64 then
    Result := GetInt64Prop(Self, P)
  else
    Result := GetOrdProp(Self, P);
end;

function TCastaliaModel.IsNew: Boolean;
begin
  Result := KeyValue = 0;
end;

procedure TCastaliaModel.LoadRow(ARow: TCastaliaRow);
var
  List: PPropList;
  Count, I: Integer;
  Col: TCString;
begin
  ListProps(Self, List, Count);
  try
    for I := 0 to Count - 1 do
    begin
      if not IsMapped(List^[I]) then Continue;
      Col := ColumnFor(List^[I]^.Name);
      if not ARow.Has(Col) then Continue;
      if ARow.IsNull(Col) then Continue;
      SetFromRow(Self, List^[I], ARow, Col);
    end;
  finally
    if List <> nil then FreeMem(List);
  end;
end;

procedure TCastaliaModel.Save(const ADb: IConnection);
var
  List: PPropList;
  Count, I, N: Integer;
  Pairs: TVariantArray;
  PCreated, PUpdated, PKey: PPropInfo;
  Now_: TDateTime;
  NewKey: Int64;
  Fresh: Boolean;
begin
  Fresh := IsNew;                         { also checks the key property }
  PKey := GetPropInfo(Self, KeyProperty);
  Now_ := Now;
  PCreated := GetPropInfo(Self, 'CreatedAt');
  PUpdated := GetPropInfo(Self, 'UpdatedAt');
  if (PUpdated <> nil) and IsDateTimeProp(PUpdated) and (PUpdated^.SetProc <> nil) then
    SetFloatProp(Self, PUpdated, Now_);
  if Fresh and (PCreated <> nil) and IsDateTimeProp(PCreated) and
     (PCreated^.SetProc <> nil) and (GetFloatProp(Self, PCreated) = 0) then
    SetFloatProp(Self, PCreated, Now_);

  ListProps(Self, List, Count);
  try
    N := 0;
    SetLength(Pairs, Count * 2);
    for I := 0 to Count - 1 do
    begin
      if not IsMapped(List^[I]) then Continue;
      if List^[I] = PKey then Continue;
      if (not Fresh) and (List^[I] = PCreated) then Continue;
      Pairs[N] := ColumnFor(List^[I]^.Name);
      Pairs[N + 1] := PropValue(Self, List^[I]);
      Inc(N, 2);
    end;
    SetLength(Pairs, N);
  finally
    if List <> nil then FreeMem(List);
  end;
  if N = 0 then
    raise EModelError.Create(ClassName + ' has no mapped properties besides the key');

  if Fresh then
  begin
    NewKey := ModelQuery(ADb, TCastaliaModelClass(ClassType)).Key(ColumnFor(KeyProperty))
      .Insert(Pairs);
    if PKey^.PropType^^.Kind = tkInt64 then
      SetInt64Prop(Self, PKey, NewKey)
    else
      SetOrdProp(Self, PKey, Longint(NewKey));
  end
  else
    ModelQuery(ADb, TCastaliaModelClass(ClassType))
      .Where(ColumnFor(KeyProperty), KeyValue).Update(Pairs);
end;

procedure TCastaliaModel.Delete(const ADb: IConnection);
var
  PKey: PPropInfo;
begin
  if IsNew then
    raise EModelError.Create('Cannot delete a ' + ClassName + ' that was never saved');
  ModelQuery(ADb, TCastaliaModelClass(ClassType))
    .Where(ColumnFor(KeyProperty), KeyValue).Delete;
  PKey := GetPropInfo(Self, KeyProperty);
  if PKey^.PropType^^.Kind = tkInt64 then
    SetInt64Prop(Self, PKey, 0)
  else
    SetOrdProp(Self, PKey, 0);
end;

function TCastaliaModel.Refresh(const ADb: IConnection): Boolean;
var
  Row: TCastaliaRow;
begin
  if IsNew then
    raise EModelError.Create('Cannot refresh a ' + ClassName + ' that was never saved');
  Row := ModelQuery(ADb, TCastaliaModelClass(ClassType))
    .Where(ColumnFor(KeyProperty), KeyValue).First;
  Result := Row <> nil;
  if Row <> nil then
  try
    LoadRow(Row);
  finally
    Row.Free;
  end;
end;

function TCastaliaModel.Fill(ASource: TStrings; const AAllowed: TCString;
  AErrors: TStrings): Boolean;
begin
  Result := BindFields(Self, ASource, AAllowed, AErrors);
end;

function ClassBase(AClass: TClass): string;
begin
  Result := AClass.ClassName;
  if (Length(Result) > 1) and (Result[1] = 'T') and (Result[2] in ['A'..'Z']) then
    Result := Copy(Result, 2, Length(Result));
end;

function TCastaliaModel.BelongsTo(const ADb: IConnection; AParent: TCastaliaModelClass;
  const AForeignKeyProp: TCString): TCastaliaModel;
var
  Prop: TCString;
  P: PPropInfo;
  Key: Int64;
begin
  Prop := AForeignKeyProp;
  if Prop = '' then Prop := ClassBase(AParent) + 'Id';
  P := GetPropInfo(Self, Prop);
  if (P = nil) or not (P^.PropType^^.Kind in [tkInteger, tkInt64]) then
    raise EModelError.Create(ClassName + ' has no published Integer or Int64 property "' +
      Prop + '" to relate it to ' + AParent.ClassName);
  if P^.PropType^^.Kind = tkInt64 then Key := GetInt64Prop(Self, P)
  else Key := GetOrdProp(Self, P);
  if Key = 0 then
    Result := nil
  else
    Result := FindModel(ADb, AParent, Key);
end;

function TCastaliaModel.HasMany(const ADb: IConnection; AChild: TCastaliaModelClass;
  const AForeignKeyProp: TCString): IQuery;
var
  Prop: TCString;
  P: PPropInfo;
begin
  Prop := AForeignKeyProp;
  if Prop = '' then Prop := ClassBase(ClassType) + 'Id';
  P := GetPropInfo(AChild.ClassInfo, Prop);
  if (P = nil) or not (P^.PropType^^.Kind in [tkInteger, tkInt64]) then
    raise EModelError.Create(AChild.ClassName + ' has no published Integer or Int64 property "' +
      Prop + '" to relate it to ' + ClassName);
  if IsNew then
    raise EModelError.Create('Cannot read the ' + AChild.ClassName + ' of a ' + ClassName +
      ' that was never saved');
  Result := ModelQuery(ADb, AChild).Where(AChild.ColumnFor(Prop), KeyValue);
end;

function TCastaliaModel.HasOne(const ADb: IConnection; AChild: TCastaliaModelClass;
  const AForeignKeyProp: TCString): TCastaliaModel;
begin
  Result := FirstModel(AChild, HasMany(ADb, AChild, AForeignKeyProp));
end;

{ ---- TModelList ---- }

constructor TModelList.Create(AOwns: Boolean);
begin
  inherited Create(AOwns);
end;

function TModelList.Model(AIndex: Integer): TCastaliaModel;
begin
  Result := TCastaliaModel(Items[AIndex]);
end;

{ ---- TRelatedModels ---- }

constructor TRelatedModels.Create;
begin
  inherited Create;
  FOwned := TModelList.Create;
  FGroups := TObjectList.Create(True);
  FIndex := TStringList.Create;
  FIndex.Sorted := True;
  FIndex.Duplicates := dupError;
  FEmpty := TModelList.Create(False);
end;

destructor TRelatedModels.Destroy;
begin
  FIndex.Free;
  FGroups.Free;         { the group lists only borrow }
  FOwned.Free;
  FEmpty.Free;
  inherited Destroy;
end;

procedure TRelatedModels.Put(AKey: Int64; AModel: TCastaliaModel);
var
  I: Integer;
  G: TModelList;
begin
  FOwned.Add(AModel);
  I := FIndex.IndexOf(IntToStr(AKey));
  if I < 0 then
  begin
    G := TModelList.Create(False);
    FGroups.Add(G);
    FIndex.AddObject(IntToStr(AKey), G);
  end
  else
    G := TModelList(FIndex.Objects[I]);
  G.Add(AModel);
end;

function TRelatedModels.ForKey(AKey: Int64): TModelList;
var
  I: Integer;
begin
  I := FIndex.IndexOf(IntToStr(AKey));
  if I < 0 then
    Result := FEmpty
  else
    Result := TModelList(FIndex.Objects[I]);
end;

function TRelatedModels.First(AKey: Int64): TCastaliaModel;
var
  L: TModelList;
begin
  L := ForKey(AKey);
  if L.Count = 0 then Result := nil else Result := L.Model(0);
end;

function TRelatedModels.Count: Integer;
begin
  Result := FOwned.Count;
end;

{ ---- finders ---- }

function ModelQuery(const ADb: IConnection; AClass: TCastaliaModelClass): IQuery;
begin
  Result := Table(ADb, AClass.TableName);
end;

function LoadModel(AClass: TCastaliaModelClass; ARow: TCastaliaRow): TCastaliaModel;
begin
  Result := AClass.Create;
  try
    Result.LoadRow(ARow);
  except
    Result.Free;
    raise;
  end;
end;

function LoadModels(AClass: TCastaliaModelClass; ARows: TCastaliaRows): TModelList;
var
  I: Integer;
begin
  Result := TModelList.Create;
  try
    for I := 0 to ARows.Count - 1 do
      Result.Add(LoadModel(AClass, ARows.Row(I)));
  except
    Result.Free;
    raise;
  end;
end;

function FirstModel(AClass: TCastaliaModelClass; const AQuery: IQuery): TCastaliaModel;
var
  Row: TCastaliaRow;
begin
  Result := nil;
  Row := AQuery.First;
  if Row = nil then Exit;
  try
    Result := LoadModel(AClass, Row);
  finally
    Row.Free;
  end;
end;

function AllModels(AClass: TCastaliaModelClass; const AQuery: IQuery): TModelList;
var
  Rows: TCastaliaRows;
begin
  Rows := AQuery.Get;
  try
    Result := LoadModels(AClass, Rows);
  finally
    Rows.Free;
  end;
end;

function FindModel(const ADb: IConnection; AClass: TCastaliaModelClass;
  AKey: Int64): TCastaliaModel;
begin
  Result := FirstModel(AClass,
    ModelQuery(ADb, AClass).Where(AClass.ColumnFor(AClass.KeyProperty), AKey));
end;

{ ---- eager loading ---- }

const
  EagerChunk = 500;     { keys per IN list: SQLite allows 999 variables, Firebird 1500 items }

function IntPropOf(AObj: TObject; P: PPropInfo): Int64;
begin
  if P^.PropType^^.Kind = tkInt64 then Result := GetInt64Prop(AObj, P)
  else Result := GetOrdProp(AObj, P);
end;

function FkProp(AHolder: TClass; const AProp: TCString; const AOther: string): PPropInfo;
begin
  Result := GetPropInfo(AHolder.ClassInfo, AProp);
  if (Result = nil) or not (Result^.PropType^^.Kind in [tkInteger, tkInt64]) then
    raise EModelError.Create(AHolder.ClassName + ' has no published Integer or Int64 property "' +
      AProp + '" to relate it to ' + AOther);
end;

{ Loads AClass rows whose ACol is in AKeys (chunked, one query each) into AResult,
  grouped by the AGroupBy property, or by the model's own key when that is nil. }
procedure LoadChunks(const ADb: IConnection; AClass: TCastaliaModelClass;
  const ACol, AOrderBy: TCString; const AKeys: TVariantArray; AResult: TRelatedModels;
  AGroupBy: PPropInfo);
var
  Start, N, I: Integer;
  Chunk: TVariantArray;
  Q: IQuery;
  Rows: TCastaliaRows;
  Loaded: TModelList;
  M: TCastaliaModel;
begin
  Start := 0;
  while Start < Length(AKeys) do
  begin
    N := Length(AKeys) - Start;
    if N > EagerChunk then N := EagerChunk;
    SetLength(Chunk, N);
    for I := 0 to N - 1 do Chunk[I] := AKeys[Start + I];
    Q := ModelQuery(ADb, AClass).WhereIn(ACol, Chunk);
    if AOrderBy <> '' then Q := Q.OrderBy(AOrderBy);
    Rows := Q.Get;
    try
      Loaded := LoadModels(AClass, Rows);
    finally
      Rows.Free;
    end;
    try
      Loaded.OwnsObjects := False;      { the result takes the models over }
      for I := 0 to Loaded.Count - 1 do
      begin
        M := Loaded.Model(I);
        if AGroupBy = nil then
          AResult.Put(M.KeyValue, M)
        else
          AResult.Put(IntPropOf(M, AGroupBy), M);
      end;
    finally
      Loaded.Free;
    end;
    Inc(Start, N);
  end;
end;

procedure AddDistinct(var AKeys: TVariantArray; ASeen: TStringList; AKey: Int64);
begin
  if ASeen.IndexOf(IntToStr(AKey)) >= 0 then Exit;
  ASeen.Add(IntToStr(AKey));
  SetLength(AKeys, Length(AKeys) + 1);
  AKeys[High(AKeys)] := AKey;
end;

function EagerHasMany(const ADb: IConnection; AParents: TModelList;
  AChild: TCastaliaModelClass; const AForeignKeyProp: TCString;
  const AOrderBy: TCString): TRelatedModels;
var
  Prop: TCString;
  P: PPropInfo;
  Keys: TVariantArray;
  Seen: TStringList;
  I: Integer;
  K: Int64;
begin
  Result := TRelatedModels.Create;
  try
    if AParents.Count = 0 then Exit;
    Prop := AForeignKeyProp;
    if Prop = '' then Prop := ClassBase(AParents.Model(0).ClassType) + 'Id';
    P := FkProp(AChild, Prop, AParents.Model(0).ClassName);
    Seen := TStringList.Create;
    try
      Seen.Sorted := True;
      for I := 0 to AParents.Count - 1 do
      begin
        K := AParents.Model(I).KeyValue;
        if K = 0 then
          raise EModelError.Create('Cannot read the ' + AChild.ClassName + ' of a ' +
            AParents.Model(I).ClassName + ' that was never saved');
        AddDistinct(Keys, Seen, K);
      end;
    finally
      Seen.Free;
    end;
    LoadChunks(ADb, AChild, AChild.ColumnFor(Prop), AOrderBy, Keys, Result, P);
  except
    Result.Free;
    raise;
  end;
end;

function EagerBelongsTo(const ADb: IConnection; AChildren: TModelList;
  AParent: TCastaliaModelClass; const AForeignKeyProp: TCString): TRelatedModels;
var
  Prop: TCString;
  P: PPropInfo;
  Keys: TVariantArray;
  Seen: TStringList;
  I: Integer;
  K: Int64;
begin
  Result := TRelatedModels.Create;
  try
    if AChildren.Count = 0 then Exit;
    Prop := AForeignKeyProp;
    if Prop = '' then Prop := ClassBase(AParent) + 'Id';
    P := FkProp(AChildren.Model(0).ClassType, Prop, AParent.ClassName);
    Seen := TStringList.Create;
    try
      Seen.Sorted := True;
      for I := 0 to AChildren.Count - 1 do
      begin
        K := IntPropOf(AChildren.Model(I), P);
        if K <> 0 then AddDistinct(Keys, Seen, K);
      end;
    finally
      Seen.Free;
    end;
    LoadChunks(ADb, AParent, AParent.ColumnFor(AParent.KeyProperty), '', Keys, Result, nil);
  except
    Result.Free;
    raise;
  end;
end;

end.
