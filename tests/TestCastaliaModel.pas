unit TestCastaliaModel;

{$I ..\src\Castalia.inc}

interface

uses
  SysUtils, Classes, Variants, TestFramework, CastaliaStrings, CastaliaData,
  CastaliaDataFake, CastaliaDataGlass, CastaliaGlassBead, CastaliaQuery,
  CastaliaModel;

type
  TBlogPost = class(TCastaliaModel)
  private
    FId: Integer;
    FTitle: TCString;
    FWordCount: Int64;
    FPublished: Boolean;
    FRating: Double;
    FCreatedAt: TDateTime;
    FUpdatedAt: TDateTime;
    FPublishedAt: TDateTime;
    FSecret: TCString;
  public
    property Secret: TCString read FSecret write FSecret;     { not published }
  published
    property Id: Integer read FId write FId;
    property Title: TCString read FTitle write FTitle;
    property WordCount: Int64 read FWordCount write FWordCount;
    property Published: Boolean read FPublished write FPublished;
    property Rating: Double read FRating write FRating;
    property CreatedAt: TDateTime read FCreatedAt write FCreatedAt;
    property UpdatedAt: TDateTime read FUpdatedAt write FUpdatedAt;
    property PublishedAt: TDateTime read FPublishedAt write FPublishedAt;
  end;

  TCategory = class(TCastaliaModel)
  private
    FId: Integer;
    FName: TCString;
  published
    property Id: Integer read FId write FId;
    property Name: TCString read FName write FName;
  end;

  TComment = class(TCastaliaModel)
  private
    FId: Integer;
    FBlogPostId: Integer;
    FAuthorId: Int64;
    FBody: TCString;
  published
    property Id: Integer read FId write FId;
    property BlogPostId: Integer read FBlogPostId write FBlogPostId;
    property AuthorId: Int64 read FAuthorId write FAuthorId;
    property Body: TCString read FBody write FBody;
  end;

  TNamedKey = class(TCastaliaModel)
  private
    FCode: Integer;
    FLabel: TCString;
  public
    class function TableName: TCString; override;
    class function KeyProperty: TCString; override;
  published
    property Code: Integer read FCode write FCode;
    property Label_: TCString read FLabel write FLabel;
  end;

  TNoKey = class(TCastaliaModel)
  private
    FName: TCString;
  published
    property Name: TCString read FName write FName;
  end;

  TTestCastaliaModel = class(TTestCase)
  private
    FFake: TFakeConnection;
    FDb: IConnection;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure SnakeCaseNames;
    procedure TableNameIsPluralSnakeCase;
    procedure TableAndKeyCanBeOverridden;
    procedure LoadRowFillsProperties;
    procedure LoadRowKeepsDefaultsForNullAndMissing;
    procedure SaveInsertsAndSetsKey;
    procedure SaveStampsTimestamps;
    procedure SaveUpdatesExistingByKey;
    procedure SaveKeepsCreatedAtOnUpdate;
    procedure SaveSkipsUnpublishedProperties;
    procedure ZeroDateBecomesNull;
    procedure DeleteRemovesByKeyAndResetsIt;
    procedure DeleteOfNewModelRaises;
    procedure RefreshReloadsOrReportsGone;
    procedure FindModelBuildsWhereOnKey;
    procedure FindModelReturnsNilWhenAbsent;
    procedure AllModelsLoadsEveryRow;
    procedure FirstModelWithWhere;
    procedure FillBindsOnlyListedFields;
    procedure FillReportsBadValues;
    procedure MissingKeyPropertyRaises;
    procedure ModelsRenderInGlassBead;
    procedure BelongsToFindsTheParent;
    procedure BelongsToUsesACustomProperty;
    procedure BelongsToWithoutKeyIsNilAndRunsNoQuery;
    procedure BelongsToMissingPropertyRaises;
    procedure HasManyFiltersOnTheKey;
    procedure HasManyChainsAndLoads;
    procedure HasManyNeedsASavedModel;
    procedure HasManyMissingPropertyRaises;
    procedure HasOneReturnsFirstOrNil;
    procedure EagerHasManyGroupsInOneQuery;
    procedure EagerHasManyChunksLargeLists;
    procedure EagerHasManyGuards;
    procedure EagerBelongsToIndexesParents;
  end;

implementation

class function TNamedKey.TableName: TCString;
begin
  Result := 'lookup';
end;

class function TNamedKey.KeyProperty: TCString;
begin
  Result := 'Code';
end;

procedure TTestCastaliaModel.SetUp;
begin
  FFake := TFakeConnection.Create(dFirebird);
  FDb := FFake;
end;

procedure TTestCastaliaModel.TearDown;
begin
  FDb := nil;
end;

procedure TTestCastaliaModel.SnakeCaseNames;
begin
  CheckEquals('published_at', SnakeCase('PublishedAt'));
  CheckEquals('id', SnakeCase('Id'));
  CheckEquals('blog_post', SnakeCase('BlogPost'));
  CheckEquals('user_id', SnakeCase('UserID'));
  CheckEquals('html_body', SnakeCase('HTMLBody'));
  CheckEquals('word_count2', SnakeCase('WordCount2'));
end;

procedure TTestCastaliaModel.TableNameIsPluralSnakeCase;
begin
  CheckEquals('blog_posts', TBlogPost.TableName);
  CheckEquals('categories', TCategory.TableName);
  CheckEquals('no_keys', TNoKey.TableName);
end;

procedure TTestCastaliaModel.TableAndKeyCanBeOverridden;
var
  M: TNamedKey;
begin
  M := TNamedKey.Create;
  try
    M.Code := 4;
    M.Label_ := 'x';
    M.Save(FDb);
    CheckEquals('UPDATE "LOOKUP" SET "LABEL_" = ? WHERE "CODE" = ?', FFake.LastSql);
  finally
    M.Free;
  end;
end;

procedure TTestCastaliaModel.LoadRowFillsProperties;
var
  Row: TCastaliaRow;
  P: TBlogPost;
begin
  Row := TCastaliaRow.Create;
  try
    Row.Add('ID', 7);
    Row.Add('TITLE', 'Caf' + #$C3#$A9);
    Row.Add('WORD_COUNT', Int64(5000000000));
    Row.Add('PUBLISHED', 1);
    Row.Add('RATING', 4.5);
    Row.Add('CREATED_AT', EncodeDate(2026, 12, 4));
    P := TBlogPost(LoadModel(TBlogPost, Row));
    try
      CheckEquals(7, P.Id);
      CheckEquals('Caf' + #$C3#$A9, P.Title);
      Check(P.WordCount = Int64(5000000000), 'int64');
      Check(P.Published, 'boolean');
      CheckEquals(4.5, P.Rating, 0.0001);
      CheckEquals(EncodeDate(2026, 12, 4), P.CreatedAt, 0.0001);
    finally
      P.Free;
    end;
  finally
    Row.Free;
  end;
end;

procedure TTestCastaliaModel.LoadRowKeepsDefaultsForNullAndMissing;
var
  Row: TCastaliaRow;
  P: TBlogPost;
begin
  Row := TCastaliaRow.Create;
  try
    Row.Add('id', 3);
    Row.Add('title', Null);
    P := TBlogPost(LoadModel(TBlogPost, Row));
    try
      CheckEquals(3, P.Id);
      CheckEquals('', P.Title);
      CheckEquals(0, P.WordCount);
      Check(not P.Published);
    finally
      P.Free;
    end;
  finally
    Row.Free;
  end;
end;

procedure TTestCastaliaModel.SaveInsertsAndSetsKey;
var
  C: TCategory;
begin
  FFake.EnqueueRow(['ID', 42]);
  C := TCategory.Create;
  try
    C.Name := 'News';
    C.Save(FDb);
    CheckEquals(42, C.Id);
    CheckEquals('INSERT INTO "CATEGORIES" ("NAME") VALUES (?) RETURNING "ID"', FFake.LastSql);
    CheckEquals('News', string(FFake.LastParams[0]));
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.SaveStampsTimestamps;
var
  P: TBlogPost;
  Before: TDateTime;
begin
  FFake.EnqueueRow(['ID', 1]);
  Before := Now;
  P := TBlogPost.Create;
  try
    P.Title := 'Hi';
    P.Save(FDb);
    Check(P.CreatedAt >= Before, 'created_at set');
    Check(P.UpdatedAt >= Before, 'updated_at set');
    CheckEquals(P.CreatedAt, P.UpdatedAt, 0.0001);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.SaveUpdatesExistingByKey;
var
  C: TCategory;
begin
  C := TCategory.Create;
  try
    C.Id := 9;
    C.Name := 'Tech';
    C.Save(FDb);
    CheckEquals('UPDATE "CATEGORIES" SET "NAME" = ? WHERE "ID" = ?', FFake.LastSql);
    CheckEquals('Tech', string(FFake.LastParams[0]));
    CheckEquals(9, Integer(FFake.LastParams[1]));
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.SaveKeepsCreatedAtOnUpdate;
var
  P: TBlogPost;
begin
  P := TBlogPost.Create;
  try
    P.Id := 2;
    P.CreatedAt := EncodeDate(2020, 1, 1);
    P.Save(FDb);
    Check(Pos('"CREATED_AT"', FFake.LastSql) = 0, 'created_at not rewritten: ' + FFake.LastSql);
    Check(Pos('"UPDATED_AT"', FFake.LastSql) > 0, 'updated_at written');
    CheckEquals(EncodeDate(2020, 1, 1), P.CreatedAt, 0.0001);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.SaveSkipsUnpublishedProperties;
var
  P: TBlogPost;
begin
  FFake.EnqueueRow(['ID', 1]);
  P := TBlogPost.Create;
  try
    P.Secret := 'hidden';
    P.Save(FDb);
    Check(Pos('SECRET', FFake.LastSql) = 0, FFake.LastSql);
    { D7 lists published properties alphabetically, whatever the declaration order }
    CheckEquals('INSERT INTO "BLOG_POSTS" ("CREATED_AT", "PUBLISHED", "PUBLISHED_AT", ' +
      '"RATING", "TITLE", "UPDATED_AT", "WORD_COUNT") VALUES (?, ?, ?, ?, ?, ?, ?) ' +
      'RETURNING "ID"', FFake.LastSql);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.ZeroDateBecomesNull;
var
  P: TBlogPost;
  When: TDateTime;
begin
  { columns in order: created_at, published, published_at, rating, ... }
  P := TBlogPost.Create;
  try
    P.Published := True;
    P.Save(FDb);
    CheckEquals(1, Integer(FFake.LastParams[1]), 'boolean stored as 1');
    Check(VarIsNull(FFake.LastParams[2]), 'published_at 0 is NULL');
    Check(not VarIsNull(FFake.LastParams[0]), 'created_at stamped');
  finally
    P.Free;
  end;
  P := TBlogPost.Create;
  try
    When := EncodeDate(2026, 5, 6);
    P.PublishedAt := When;
    P.Save(FDb);
    CheckEquals(When, TDateTime(FFake.LastParams[2]), 0.0001);
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.DeleteRemovesByKeyAndResetsIt;
var
  C: TCategory;
begin
  C := TCategory.Create;
  try
    C.Id := 5;
    C.Delete(FDb);
    CheckEquals('DELETE FROM "CATEGORIES" WHERE "ID" = ?', FFake.LastSql);
    CheckEquals(5, Integer(FFake.LastParams[0]));
    CheckEquals(0, C.Id);
    Check(C.IsNew);
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.DeleteOfNewModelRaises;
var
  C: TCategory;
  Raised: Boolean;
begin
  C := TCategory.Create;
  try
    Raised := False;
    try
      C.Delete(FDb);
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'raised');
    CheckEquals(0, FFake.StatementCount);
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.RefreshReloadsOrReportsGone;
var
  C: TCategory;
begin
  C := TCategory.Create;
  try
    C.Id := 5;
    C.Name := 'old';
    FFake.EnqueueRow(['ID', 5, 'NAME', 'fresh']);
    Check(C.Refresh(FDb), 'found');
    CheckEquals('fresh', C.Name);
    Check(not C.Refresh(FDb), 'gone');
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.FindModelBuildsWhereOnKey;
var
  C: TCategory;
begin
  FFake.EnqueueRow(['ID', 8, 'NAME', 'Life']);
  C := TCategory(FindModel(FDb, TCategory, 8));
  try
    Check(C <> nil, 'found');
    CheckEquals('Life', C.Name);
    Check(Pos('FROM "CATEGORIES" WHERE "ID" = ?', FFake.LastSql) > 0, FFake.LastSql);
    CheckEquals(8, Integer(FFake.LastParams[0]));
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.FindModelReturnsNilWhenAbsent;
begin
  Check(FindModel(FDb, TCategory, 99) = nil);
end;

procedure TTestCastaliaModel.AllModelsLoadsEveryRow;
var
  Rows: TCastaliaRows;
  L: TModelList;
begin
  Rows := TCastaliaRows.Create;
  Rows.Add(TCastaliaRow.Create);
  Rows.Row(0).Add('ID', 1);
  Rows.Row(0).Add('NAME', 'a');
  Rows.Add(TCastaliaRow.Create);
  Rows.Row(1).Add('ID', 2);
  Rows.Row(1).Add('NAME', 'b');
  FFake.Enqueue(Rows);
  L := AllModels(TCategory, ModelQuery(FDb, TCategory).OrderBy('name'));
  try
    CheckEquals(2, L.Count);
    CheckEquals('b', TCategory(L.Model(1)).Name);
    Check(Pos('ORDER BY "NAME" ASC', FFake.LastSql) > 0, FFake.LastSql);
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaModel.FirstModelWithWhere;
var
  C: TCategory;
begin
  FFake.EnqueueRow(['ID', 3, 'NAME', 'x']);
  C := TCategory(FirstModel(TCategory, ModelQuery(FDb, TCategory).Where('name', 'x')));
  try
    CheckEquals(3, C.Id);
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.FillBindsOnlyListedFields;
var
  Src: TStringList;
  P: TBlogPost;
begin
  Src := TStringList.Create;
  P := TBlogPost.Create;
  try
    Src.Add('Title=Hello');
    Src.Add('Id=999');
    Src.Add('WordCount=12');
    Check(P.Fill(Src, 'Title,WordCount', nil));
    CheckEquals('Hello', P.Title);
    CheckEquals(12, P.WordCount);
    CheckEquals(0, P.Id, 'Id was not allowed');
  finally
    P.Free;
    Src.Free;
  end;
end;

procedure TTestCastaliaModel.FillReportsBadValues;
var
  Src, Errs: TStringList;
  P: TBlogPost;
begin
  Src := TStringList.Create;
  Errs := TStringList.Create;
  P := TBlogPost.Create;
  try
    Src.Add('WordCount=lots');
    Check(not P.Fill(Src, 'WordCount', Errs));
    CheckEquals('WordCount=must be an integer', Errs[0]);
  finally
    P.Free;
    Errs.Free;
    Src.Free;
  end;
end;

procedure TTestCastaliaModel.MissingKeyPropertyRaises;
var
  M: TNoKey;
  Raised: Boolean;
begin
  M := TNoKey.Create;
  try
    Raised := False;
    try
      M.Save(FDb);
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'raised');
  finally
    M.Free;
  end;
end;

procedure TTestCastaliaModel.ModelsRenderInGlassBead;
var
  Rows: TCastaliaRows;
  L: TModelList;
  Data: TGlassValue;
  T: TGlassTemplate;
begin
  Rows := TCastaliaRows.Create;
  Rows.Add(TCastaliaRow.Create);
  Rows.Row(0).Add('ID', 1);
  Rows.Row(0).Add('NAME', 'a<b');
  Rows.Add(TCastaliaRow.Create);
  Rows.Row(1).Add('ID', 2);
  Rows.Row(1).Add('NAME', 'c');
  FFake.Enqueue(Rows);
  L := AllModels(TCategory, ModelQuery(FDb, TCategory));
  try
    Data := TGlassValue.Create(gkMap);
    try
      Data.Put('cats', ModelsToGlass(L));
      T := TGlassTemplate.Create('@foreach(cats as c){{ c.Id }}={{ c.Name }};@endforeach');
      try
        CheckEquals('1=a&lt;b;2=c;', T.Render(Data));
      finally
        T.Free;
      end;
    finally
      Data.Free;
    end;
  finally
    L.Free;
  end;
end;

procedure TTestCastaliaModel.BelongsToFindsTheParent;
var
  Post: TBlogPost;
  C: TComment;
begin
  C := TComment.Create;
  try
    C.BlogPostId := 4;
    FFake.EnqueueRow(['ID', 4, 'TITLE', 'Parent']);
    Post := TBlogPost(C.BelongsTo(FDb, TBlogPost));
    try
      Check(Post <> nil, 'found');
      CheckEquals('Parent', Post.Title);
      Check(Pos('FROM "BLOG_POSTS" WHERE "ID" = ?', FFake.LastSql) > 0, FFake.LastSql);
      CheckEquals(4, Integer(FFake.LastParams[0]));
    finally
      Post.Free;
    end;
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.BelongsToUsesACustomProperty;
var
  C: TComment;
  Cat: TCategory;
begin
  C := TComment.Create;
  try
    C.AuthorId := 77;
    FFake.EnqueueRow(['ID', 77, 'NAME', 'Ann']);
    Cat := TCategory(C.BelongsTo(FDb, TCategory, 'AuthorId'));
    try
      CheckEquals('Ann', Cat.Name);
      CheckEquals(77, Integer(FFake.LastParams[0]));
    finally
      Cat.Free;
    end;
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.BelongsToWithoutKeyIsNilAndRunsNoQuery;
var
  C: TComment;
begin
  C := TComment.Create;
  try
    Check(C.BelongsTo(FDb, TBlogPost) = nil);
    CheckEquals(0, FFake.StatementCount);
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.BelongsToMissingPropertyRaises;
var
  C: TComment;
  Raised: Boolean;
begin
  C := TComment.Create;
  try
    Raised := False;
    try
      C.BelongsTo(FDb, TCategory);       { no CategoryId on TComment }
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'raised');
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.HasManyFiltersOnTheKey;
var
  P: TBlogPost;
  Q: IQuery;
begin
  P := TBlogPost.Create;
  try
    P.Id := 12;
    Q := P.HasMany(FDb, TComment);
    CheckEquals('SELECT * FROM "COMMENTS" WHERE "BLOG_POST_ID" = ?', Q.ToSql);
    CheckEquals(12, Integer(Q.Param(0)));
    Q := nil;
    CheckEquals(0, FFake.StatementCount, 'building the query runs nothing');
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.HasManyChainsAndLoads;
var
  P: TBlogPost;
  Rows: TCastaliaRows;
  L: TModelList;
begin
  Rows := TCastaliaRows.Create;
  Rows.Add(TCastaliaRow.Create);
  Rows.Row(0).Add('ID', 1);
  Rows.Row(0).Add('BLOG_POST_ID', 12);
  Rows.Row(0).Add('BODY', 'first!');
  FFake.Enqueue(Rows);
  P := TBlogPost.Create;
  try
    P.Id := 12;
    L := AllModels(TComment, P.HasMany(FDb, TComment).OrderBy('id', 'desc'));
    try
      CheckEquals(1, L.Count);
      CheckEquals('first!', TComment(L.Model(0)).Body);
      CheckEquals(12, TComment(L.Model(0)).BlogPostId);
      Check(Pos('WHERE "BLOG_POST_ID" = ? ORDER BY "ID" DESC', FFake.LastSql) > 0, FFake.LastSql);
    finally
      L.Free;
    end;
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.HasManyNeedsASavedModel;
var
  P: TBlogPost;
  Raised: Boolean;
begin
  P := TBlogPost.Create;
  try
    Raised := False;
    try
      P.HasMany(FDb, TComment);
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'raised');
  finally
    P.Free;
  end;
end;

procedure TTestCastaliaModel.HasManyMissingPropertyRaises;
var
  C: TCategory;
  Raised: Boolean;
begin
  C := TCategory.Create;
  try
    C.Id := 1;
    Raised := False;
    try
      C.HasMany(FDb, TComment);          { no CategoryId on TComment }
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'raised');
    C.HasMany(FDb, TComment, 'AuthorId');   { an explicit property works }
  finally
    C.Free;
  end;
end;

procedure TTestCastaliaModel.HasOneReturnsFirstOrNil;
var
  P: TBlogPost;
  C: TComment;
begin
  P := TBlogPost.Create;
  try
    P.Id := 3;
    Check(P.HasOne(FDb, TComment) = nil, 'none');
    FFake.EnqueueRow(['ID', 9, 'BLOG_POST_ID', 3, 'BODY', 'only']);
    C := TComment(P.HasOne(FDb, TComment));
    try
      CheckEquals('only', C.Body);
    finally
      C.Free;
    end;
  finally
    P.Free;
  end;
end;

function QueuedComments(AFake: TFakeConnection; const AData: array of Integer): TCastaliaRows;
var
  I: Integer;
begin
  { AData holds (id, blog_post_id) pairs }
  Result := TCastaliaRows.Create;
  I := 0;
  while I < Length(AData) do
  begin
    Result.Add(TCastaliaRow.Create);
    Result.Row(Result.Count - 1).Add('ID', AData[I]);
    Result.Row(Result.Count - 1).Add('BLOG_POST_ID', AData[I + 1]);
    Inc(I, 2);
  end;
  AFake.Enqueue(Result);
end;

procedure TTestCastaliaModel.EagerHasManyGroupsInOneQuery;
var
  Posts: TModelList;
  R: TRelatedModels;
  P: TBlogPost;
  I: Integer;
begin
  Posts := TModelList.Create;
  try
    for I := 1 to 4 do
    begin
      P := TBlogPost.Create;
      P.Id := I;
      Posts.Add(P);
    end;
    QueuedComments(FFake, [10, 1, 11, 2, 12, 1, 13, 4]);
    R := EagerHasMany(FDb, Posts, TComment, '', 'id');
    try
      CheckEquals(1, FFake.StatementCount, 'one query for all posts');
      CheckEquals('SELECT * FROM "COMMENTS" WHERE "BLOG_POST_ID" IN (?, ?, ?, ?) ORDER BY "ID" ASC',
        FFake.LastSql);
      CheckEquals(4, R.Count);
      CheckEquals(2, R.ForKey(1).Count);
      CheckEquals(10, TComment(R.ForKey(1).Model(0)).Id);
      CheckEquals(12, TComment(R.ForKey(1).Model(1)).Id);
      CheckEquals(1, R.ForKey(2).Count);
      CheckEquals(0, R.ForKey(3).Count, 'a post without comments');
      CheckEquals(0, R.ForKey(99).Count, 'an unknown key');
      Check(R.First(3) = nil, 'First on none');
      CheckEquals(13, TComment(R.First(4)).Id);
    finally
      R.Free;
    end;
  finally
    Posts.Free;
  end;
end;

procedure TTestCastaliaModel.EagerHasManyChunksLargeLists;
var
  Posts: TModelList;
  R: TRelatedModels;
  P: TBlogPost;
  I: Integer;
begin
  Posts := TModelList.Create;
  try
    for I := 1 to 501 do
    begin
      P := TBlogPost.Create;
      P.Id := I;
      Posts.Add(P);
    end;
    P := TBlogPost.Create;       { a duplicate key is queried once }
    P.Id := 1;
    Posts.Add(P);
    QueuedComments(FFake, [1, 1]);
    QueuedComments(FFake, [2, 501]);
    R := EagerHasMany(FDb, Posts, TComment);
    try
      CheckEquals(2, FFake.StatementCount, '500 keys per statement');
      CheckEquals(1, R.ForKey(1).Count);
      CheckEquals(1, R.ForKey(501).Count, 'rows of the second chunk');
    finally
      R.Free;
    end;
  finally
    Posts.Free;
  end;
end;

procedure TTestCastaliaModel.EagerHasManyGuards;
var
  Posts: TModelList;
  R: TRelatedModels;
  Raised: Boolean;
begin
  Posts := TModelList.Create;
  try
    R := EagerHasMany(FDb, Posts, TComment);
    try
      CheckEquals(0, R.Count);
      CheckEquals(0, FFake.StatementCount, 'an empty list runs no query');
    finally
      R.Free;
    end;
    Posts.Add(TBlogPost.Create);      { never saved }
    Raised := False;
    try
      EagerHasMany(FDb, Posts, TComment).Free;
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'unsaved parent');
    TBlogPost(Posts.Model(0)).Id := 5;
    Raised := False;
    try
      EagerHasMany(FDb, Posts, TCategory).Free;     { no BlogPostId on TCategory }
    except
      on EModelError do Raised := True;
    end;
    Check(Raised, 'missing foreign key property');
    CheckEquals(0, FFake.StatementCount);
  finally
    Posts.Free;
  end;
end;

procedure TTestCastaliaModel.EagerBelongsToIndexesParents;
var
  Comments: TModelList;
  R: TRelatedModels;
  C: TComment;
  Rows: TCastaliaRows;
  I: Integer;
const
  Fks: array[0..3] of Integer = (7, 7, 9, 0);
begin
  Comments := TModelList.Create;
  try
    for I := 0 to 3 do
    begin
      C := TComment.Create;
      C.BlogPostId := Fks[I];
      Comments.Add(C);
    end;
    Rows := TCastaliaRows.Create;
    Rows.Add(TCastaliaRow.Create);
    Rows.Row(0).Add('ID', 7);
    Rows.Row(0).Add('TITLE', 'seven');
    Rows.Add(TCastaliaRow.Create);
    Rows.Row(1).Add('ID', 9);
    Rows.Row(1).Add('TITLE', 'nine');
    FFake.Enqueue(Rows);
    R := EagerBelongsTo(FDb, Comments, TBlogPost);
    try
      CheckEquals(1, FFake.StatementCount);
      CheckEquals('SELECT * FROM "BLOG_POSTS" WHERE "ID" IN (?, ?)', FFake.LastSql);
      CheckEquals('seven', TBlogPost(R.First(7)).Title);
      CheckEquals('nine', TBlogPost(R.First(9)).Title);
      Check(R.First(0) = nil, 'a foreign key of 0 is skipped');
    finally
      R.Free;
    end;
  finally
    Comments.Free;
  end;
end;

initialization
  RegisterTest(TTestCastaliaModel.Suite);

end.
