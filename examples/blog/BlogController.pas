unit BlogController;

{ The blog's two controllers. Published methods are the actions (D7: always
  `procedure Name;`), published properties receive route parameters.

    TBlogController   public pages     GET /              Index   (?page=N)
                                       GET /posts/:slug   Show
    TAdminController  behind sign-in   GET  /admin                 Index
                                       GET  /admin/posts/new       Compose (form)
                                       POST /admin/posts           Store
                                       GET  /admin/posts/:id/edit  Edit
                                       POST /admin/posts/:id       Update
                                       POST /admin/posts/:id/delete  Delete

  Data comes from the query builder on the request's connection (Database(Scope)). }

interface

uses
  Classes, SysUtils, Variants, CastaliaStrings, CastaliaHttp, CastaliaController,
  CastaliaData, CastaliaQuery, CastaliaDatabase, CastaliaGlassBead, CastaliaValidation,
  CastaliaSession, CastaliaRouter, BlogView, BlogText;

const
  PerPage = 5;
  TitleRules = 'title=required|max:200;body=required|max:8000';

type
  TBlogBase = class(TCastaliaController)
  protected
    function Db: IConnection;
    function ViewService: IBlogView;
    { Adds one post row to a list or map as id, slug, title, body, published, date. }
    procedure FillPost(ATarget: TGlassValue; ARow: TCastaliaRow);
  end;

  TBlogController = class(TBlogBase)
  private
    FSlug: TCString;
  published
    property Slug: TCString read FSlug write FSlug;     { from /posts/:slug }
    procedure Index;
    procedure Show;
  end;

  TAdminController = class(TBlogBase)
  private
    FId: Integer;
    function NewSlug(const ATitle: TCString): TCString;
    procedure ShowForm(AStatus: Integer; const AMode: TCString; APost: TGlassValue;
      AErrors: TStrings);
    function FormFields: TStringList;
  published
    property Id: Integer read FId write FId;            { from /admin/posts/:id }
    procedure Index;
    procedure Compose;
    procedure Store;
    procedure Edit;
    procedure Update;
    procedure Delete;
  end;

{ Registers every blog route (the program and the tests share it). Order matters:
  /admin/posts/new must come before the :id routes. }
procedure RegisterBlogRoutes(ARouter: TCastaliaRouter);

implementation

procedure RegisterBlogRoutes(ARouter: TCastaliaRouter);
begin
  ARouter.Get('/', TBlogController, 'Index');
  ARouter.Get('/posts/:slug(slug)', TBlogController, 'Show');
  ARouter.Get('/admin', TAdminController, 'Index');
  ARouter.Get('/admin/posts/new', TAdminController, 'Compose');
  ARouter.Post('/admin/posts', TAdminController, 'Store');
  ARouter.Get('/admin/posts/:id(int)/edit', TAdminController, 'Edit');
  ARouter.Post('/admin/posts/:id(int)', TAdminController, 'Update');
  ARouter.Post('/admin/posts/:id(int)/delete', TAdminController, 'Delete');
end;

{ ---- TBlogBase ---- }

function TBlogBase.Db: IConnection;
begin
  Result := Database(Request.Scope);
end;

function TBlogBase.ViewService: IBlogView;
begin
  Require(IBlogView, Result);
end;

procedure TBlogBase.FillPost(ATarget: TGlassValue; ARow: TCastaliaRow);
var
  When: TDateTime;
begin
  ATarget.SetInt('id', ARow.AsInteger('id'));
  ATarget.SetStr('slug', ARow.AsString('slug'));
  ATarget.SetStr('title', ARow.AsString('title'));
  ATarget.SetStr('body', ARow.AsString('body'));
  ATarget.SetBool('published', ARow.AsInteger('published') <> 0);
  When := ARow.AsDateTime('created_at');
  ATarget.SetStr('date', FormatDateTime('yyyy-mm-dd', When));
end;

{ ---- TBlogController ---- }

procedure TBlogController.Index;
var
  Page: Integer;
  Total: Int64;
  Pages: Integer;
  Rows: TCastaliaRows;
  Data, List: TGlassValue;
  I: Integer;
begin
  Page := StrToIntDef(Query('page', '1'), 1);
  if Page < 1 then Page := 1;
  Rows := Table(Db, 'posts').Where('published', 1)
    .OrderBy('created_at', 'desc').OrderBy('id', 'desc')
    .Paginate(Page, PerPage, Total);
  try
    Pages := (Total + PerPage - 1) div PerPage;
    if Pages < 1 then Pages := 1;
    Data := TGlassValue.Create(gkMap);
    try
      List := Data.NewList('posts');
      for I := 0 to Rows.Count - 1 do
        FillPost(List.AddMap, Rows.Row(I));
      Data.SetInt('page', Page);
      Data.SetInt('pages', Pages);
      Data.SetBool('has_prev', Page > 1);
      Data.SetBool('has_next', Page < Pages);
      Data.SetInt('prev', Page - 1);
      Data.SetInt('next', Page + 1);
      ViewService.RenderPublic(Request, Response, 200, 'index', Data);
    finally
      Data.Free;
    end;
  finally
    Rows.Free;
  end;
end;

procedure TBlogController.Show;
var
  Row: TCastaliaRow;
  Data: TGlassValue;
begin
  Row := Table(Db, 'posts').Where('slug', Slug).Where('published', 1).First;
  if Row = nil then
    Fail(404, 'No such post');
  try
    Data := TGlassValue.Create(gkMap);
    try
      FillPost(Data.NewMap('post'), Row);
      ViewService.RenderPublic(Request, Response, 200, 'show', Data);
    finally
      Data.Free;
    end;
  finally
    Row.Free;
  end;
end;

{ ---- TAdminController ---- }

procedure TAdminController.Index;
var
  Rows: TCastaliaRows;
  Data, List: TGlassValue;
  I: Integer;
begin
  Rows := Table(Db, 'posts').OrderBy('created_at', 'desc').OrderBy('id', 'desc').Get;
  try
    Data := TGlassValue.Create(gkMap);
    try
      List := Data.NewList('posts');
      for I := 0 to Rows.Count - 1 do
        FillPost(List.AddMap, Rows.Row(I));
      Data.SetStr('notice', Session.GetFlash('notice', ''));
      ViewService.Render(Request, Response, 200, 'admin.index', Data);
    finally
      Data.Free;
    end;
  finally
    Rows.Free;
  end;
end;

procedure TAdminController.ShowForm(AStatus: Integer; const AMode: TCString;
  APost: TGlassValue; AErrors: TStrings);
var
  Data, Errs: TGlassValue;
  I: Integer;
begin
  Data := TGlassValue.Create(gkMap);
  try
    Data.SetStr('mode', AMode);
    Data.Put('post', APost);              { the map takes ownership }
    APost := nil;
    Errs := Data.NewMap('errors');
    if AErrors <> nil then
      for I := 0 to AErrors.Count - 1 do
        Errs.SetStr(AErrors.Names[I], AErrors.ValueFromIndex[I]);
    ViewService.Render(Request, Response, AStatus, 'admin.form', Data);
  finally
    Data.Free;
    APost.Free;
  end;
end;

function TAdminController.FormFields: TStringList;
begin
  Result := TStringList.Create;
  Result.Add('title=' + Trim(Request.Input('title')));
  Result.Add('body=' + Trim(Request.Input('body')));
end;

procedure TAdminController.Compose;
var
  Post: TGlassValue;
begin
  Post := TGlassValue.Create(gkMap);
  Post.SetBool('published', True);
  ShowForm(200, 'new', Post, nil);
end;

{ A slug no post has yet: the title's slug, then -2, -3... }
function TAdminController.NewSlug(const ATitle: TCString): TCString;
var
  Base: TCString;
  N: Integer;
begin
  Base := Slugify(ATitle, 100);
  if Base = '' then Base := 'post';
  Result := Base;
  N := 1;
  while Table(Db, 'posts').Where('slug', Result).Exists do
  begin
    Inc(N);
    if N > 200 then Fail(409, 'Could not find a free slug');
    Result := Base + '-' + IntToStr(N);
  end;
end;

procedure TAdminController.Store;
var
  Fields: TStringList;
  Errors: TStringList;
  Post: TGlassValue;
  Published: Integer;
begin
  Fields := FormFields;
  Errors := TStringList.Create;
  try
    if not ValidateFields(Fields, TitleRules, Errors) then
    begin
      Post := TGlassValue.Create(gkMap);
      Post.SetStr('title', Fields.Values['title']);
      Post.SetStr('body', Fields.Values['body']);
      Post.SetBool('published', Request.Input('published') <> '');
      ShowForm(422, 'new', Post, Errors);
      Exit;
    end;
    if Request.Input('published') <> '' then Published := 1 else Published := 0;
    Table(Db, 'posts').Insert(['slug', NewSlug(Fields.Values['title']),
      'title', Fields.Values['title'], 'body', Fields.Values['body'],
      'published', Published, 'created_at', Now]);
    Session.Flash('notice', 'Post created.');
    Response.Redirect('/admin');
  finally
    Errors.Free;
    Fields.Free;
  end;
end;

procedure TAdminController.Edit;
var
  Row: TCastaliaRow;
  Post: TGlassValue;
begin
  Row := Table(Db, 'posts').Where('id', Id).First;
  if Row = nil then Fail(404, 'No such post');
  try
    Post := TGlassValue.Create(gkMap);
    FillPost(Post, Row);
  finally
    Row.Free;
  end;
  ShowForm(200, 'edit', Post, nil);
end;

procedure TAdminController.Update;
var
  Fields, Errors: TStringList;
  Post: TGlassValue;
  Published: Integer;
begin
  if not Table(Db, 'posts').Where('id', Id).Exists then Fail(404, 'No such post');
  Fields := FormFields;
  Errors := TStringList.Create;
  try
    if not ValidateFields(Fields, TitleRules, Errors) then
    begin
      Post := TGlassValue.Create(gkMap);
      Post.SetInt('id', Id);
      Post.SetStr('title', Fields.Values['title']);
      Post.SetStr('body', Fields.Values['body']);
      Post.SetBool('published', Request.Input('published') <> '');
      ShowForm(422, 'edit', Post, Errors);
      Exit;
    end;
    if Request.Input('published') <> '' then Published := 1 else Published := 0;
    Table(Db, 'posts').Where('id', Id).Update(['title', Fields.Values['title'],
      'body', Fields.Values['body'], 'published', Published]);
    Session.Flash('notice', 'Post saved.');
    Response.Redirect('/admin');
  finally
    Errors.Free;
    Fields.Free;
  end;
end;

procedure TAdminController.Delete;
begin
  if Table(Db, 'posts').Where('id', Id).Delete = 0 then Fail(404, 'No such post');
  Session.Flash('notice', 'Post deleted.');
  Response.Redirect('/admin');
end;

end.
