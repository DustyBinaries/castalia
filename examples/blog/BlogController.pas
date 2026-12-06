unit BlogController;

{ The blog's two controllers. Published methods are the actions (D7: always
  `procedure Name;`), published properties receive route parameters.

    TBlogController   public pages     GET /              Index   (?page=N)
                                       GET /posts/:slug   Show
                                       GET  /posts/:slug/comments/new  CommentForm
                                       POST /posts/:slug/comments      AddComment
    TAdminController  behind sign-in   GET  /admin                 Index
                                       GET  /admin/posts/new       Compose (form)
                                       POST /admin/posts           Store
                                       GET  /admin/posts/:id/edit  Edit
                                       POST /admin/posts/:id       Update
                                       POST /admin/posts/:id/delete  Delete

  Data comes from the TPost model on the request's connection (Database(Scope)). }

interface

uses
  Classes, SysUtils, Variants, CastaliaStrings, CastaliaHttp, CastaliaController,
  CastaliaData, CastaliaQuery, CastaliaDatabase, CastaliaGlassBead, CastaliaValidation,
  CastaliaSession, CastaliaRouter, CastaliaModel, CastaliaDataGlass, BlogView,
  BlogText, BlogPost, BlogComment;

const
  PerPage = 5;
  TitleRules = 'title=required|max:200;body=required|max:8000';
  CommentRules = 'author=required|max:80;body=required|max:2000';

type
  TBlogBase = class(TCastaliaController)
  protected
    function Db: IConnection;
    function ViewService: IBlogView;
  end;

  TBlogController = class(TBlogBase)
  private
    FSlug: TCString;
    { The published post for the route's slug; 404 when there is none. Caller frees. }
    function PublishedPost: TPost;
    procedure ShowCommentForm(AStatus: Integer; APost: TPost; AAuthor, ABody: TCString;
      AErrors: TStrings);
  published
    property Slug: TCString read FSlug write FSlug;     { from /posts/:slug }
    procedure Index;
    procedure Show;
    procedure CommentForm;
    procedure AddComment;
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
  ARouter.Get('/posts/:slug(slug)/comments/new', TBlogController, 'CommentForm');
  ARouter.Post('/posts/:slug(slug)/comments', TBlogController, 'AddComment');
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

{ ---- TBlogController ---- }

procedure TBlogController.Index;
var
  Page: Integer;
  Total: Int64;
  Pages: Integer;
  Rows: TCastaliaRows;
  Posts: TModelList;
  Data: TGlassValue;
begin
  Page := StrToIntDef(Query('page', '1'), 1);
  if Page < 1 then Page := 1;
  Rows := ModelQuery(Db, TPost).Where('published', 1)
    .OrderBy('created_at', 'desc').OrderBy('id', 'desc')
    .Paginate(Page, PerPage, Total);
  try
    Posts := LoadModels(TPost, Rows);
  finally
    Rows.Free;
  end;
  try
    Pages := (Total + PerPage - 1) div PerPage;
    if Pages < 1 then Pages := 1;
    Data := TGlassValue.Create(gkMap);
    try
      Data.Put('posts', ModelsToGlass(Posts));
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
    Posts.Free;
  end;
end;

procedure TBlogController.Show;
var
  Post: TPost;
  Comments: TModelList;
  Data: TGlassValue;
begin
  Post := TPost(FirstModel(TPost,
    ModelQuery(Db, TPost).Where('slug', Slug).Where('published', 1)));
  if Post = nil then
    Fail(404, 'No such post');
  try
    Comments := AllModels(TComment,
      Post.HasMany(Db, TComment).OrderBy('created_at').OrderBy('id'));
    try
      Data := TGlassValue.Create(gkMap);
      try
        Data.Put('post', TGlassValue.CreateObject(Post));
        Data.Put('comments', ModelsToGlass(Comments));
        ViewService.RenderPublic(Request, Response, 200, 'show', Data);
      finally
        Data.Free;
      end;
    finally
      Comments.Free;
    end;
  finally
    Post.Free;
  end;
end;

function TBlogController.PublishedPost: TPost;
begin
  Result := TPost(FirstModel(TPost,
    ModelQuery(Db, TPost).Where('slug', Slug).Where('published', 1)));
  if Result = nil then
    Fail(404, 'No such post');
end;

{ The form needs the session (CSRF token), so it is Render, not RenderPublic: only
  readers who open the form get a cookie. }
procedure TBlogController.ShowCommentForm(AStatus: Integer; APost: TPost;
  AAuthor, ABody: TCString; AErrors: TStrings);
var
  Data, Comment, Errs: TGlassValue;
  I: Integer;
begin
  Data := TGlassValue.Create(gkMap);
  try
    Data.Put('post', TGlassValue.CreateObject(APost));
    Comment := Data.NewMap('comment');
    Comment.SetStr('author', AAuthor);
    Comment.SetStr('body', ABody);
    Errs := Data.NewMap('errors');
    if AErrors <> nil then
      for I := 0 to AErrors.Count - 1 do
        Errs.SetStr(AErrors.Names[I], AErrors.ValueFromIndex[I]);
    ViewService.Render(Request, Response, AStatus, 'comment_form', Data);
  finally
    Data.Free;
  end;
end;

procedure TBlogController.CommentForm;
var
  Post: TPost;
begin
  Post := PublishedPost;
  try
    ShowCommentForm(200, Post, '', '', nil);
  finally
    Post.Free;
  end;
end;

procedure TBlogController.AddComment;
var
  Post: TPost;
  Fields, Errors: TStringList;
  Comment: TComment;
begin
  Post := PublishedPost;
  try
    Fields := TStringList.Create;
    Errors := TStringList.Create;
    try
      Fields.Add('author=' + Trim(Request.Input('author')));
      Fields.Add('body=' + Trim(Request.Input('body')));
      if not ValidateFields(Fields, CommentRules, Errors) then
      begin
        ShowCommentForm(422, Post, Fields.Values['author'], Fields.Values['body'], Errors);
        Exit;
      end;
      Comment := TComment.Create;
      try
        Comment.PostId := Post.Id;                  { never from the form }
        Comment.Fill(Fields, 'author,body', nil);   { only these two }
        Comment.Save(Db);
      finally
        Comment.Free;
      end;
      Response.Redirect('/posts/' + Post.Slug + '#comments');
    finally
      Errors.Free;
      Fields.Free;
    end;
  finally
    Post.Free;
  end;
end;

{ ---- TAdminController ---- }

procedure TAdminController.Index;
var
  Posts: TModelList;
  Data: TGlassValue;
begin
  Posts := AllModels(TPost,
    ModelQuery(Db, TPost).OrderBy('created_at', 'desc').OrderBy('id', 'desc'));
  try
    Data := TGlassValue.Create(gkMap);
    try
      Data.Put('posts', ModelsToGlass(Posts));
      Data.SetStr('notice', Session.GetFlash('notice', ''));
      ViewService.Render(Request, Response, 200, 'admin.index', Data);
    finally
      Data.Free;
    end;
  finally
    Posts.Free;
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
  while ModelQuery(Db, TPost).Where('slug', Result).Exists do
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
  NewPost: TPost;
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
    NewPost := TPost.Create;
    try
      NewPost.Slug := NewSlug(Fields.Values['title']);
      NewPost.Title := Fields.Values['title'];
      NewPost.Body := Fields.Values['body'];
      NewPost.Published := Request.Input('published') <> '';
      NewPost.Save(Db);                   { stamps created_at }
    finally
      NewPost.Free;
    end;
    Session.Flash('notice', 'Post created.');
    Response.Redirect('/admin');
  finally
    Errors.Free;
    Fields.Free;
  end;
end;

procedure TAdminController.Edit;
var
  Post: TPost;
begin
  Post := TPost(FindModel(Db, TPost, Id));
  if Post = nil then Fail(404, 'No such post');
  try
    ShowForm(200, 'edit', TGlassValue.CreateObject(Post), nil);
  finally
    Post.Free;
  end;
end;

procedure TAdminController.Update;
var
  Fields, Errors: TStringList;
  Post: TPost;
  Shown: TGlassValue;
begin
  Post := TPost(FindModel(Db, TPost, Id));
  if Post = nil then Fail(404, 'No such post');
  try
    Fields := FormFields;
    Errors := TStringList.Create;
    try
      Post.Title := Fields.Values['title'];
      Post.Body := Fields.Values['body'];
      Post.Published := Request.Input('published') <> '';
      if not ValidateFields(Fields, TitleRules, Errors) then
      begin
        Shown := TGlassValue.CreateObject(Post);
        ShowForm(422, 'edit', Shown, Errors);
        Exit;
      end;
      Post.Save(Db);
      Session.Flash('notice', 'Post saved.');
      Response.Redirect('/admin');
    finally
      Errors.Free;
      Fields.Free;
    end;
  finally
    Post.Free;
  end;
end;

procedure TAdminController.Delete;
var
  Post: TPost;
begin
  Post := TPost(FindModel(Db, TPost, Id));
  if Post = nil then Fail(404, 'No such post');
  try
    Post.Delete(Db);
  finally
    Post.Free;
  end;
  Session.Flash('notice', 'Post deleted.');
  Response.Redirect('/admin');
end;

end.
