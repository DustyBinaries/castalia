unit TestBlog;

{$I ..\src\Castalia.inc}

{ The blog example: Slugify, and the controllers driven through the real router, views,
  sessions, CSRF and auth with a fake database connection (no Zeos needed). }

interface

uses
  Classes, SysUtils, Contnrs, Variants, TestFramework, CastaliaStrings, CastaliaContainer,
  CastaliaHttp, CastaliaApp, CastaliaSession, CastaliaPassword, CastaliaAuth,
  CastaliaGlassBead, CastaliaData, CastaliaDataFake, CastaliaDatabase,
  BlogText, BlogView, BlogAuth, BlogController;

type
  TTestBlogText = class(TTestCase)
  published
    procedure PlainTitle;
    procedure AccentsAreFolded;
    procedure PunctuationCollapsesToOneHyphen;
    procedure EdgesAreTrimmed;
    procedure NoLettersGivesEmpty;
    procedure LengthIsLimitedWithoutTrailingHyphen;
    procedure NonLatinCharactersAreSeparators;
  end;

  TTestBlog = class(TTestCase)
  private
    FApp: TCastaliaApp;
    FSessions: TSessionManager;
    FAuth: TBlogAuth;
    FViews: TGlassEngine;
    FView: IBlogView;
    FFake: TFakeConnection;
    FDb: IConnection;
    FResponses: TObjectList;
    FJar: string;
    FSavedIterations: Integer;
    function OpenDb: IConnection;
    function Send(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
    function Page(const APath: string): TCastaliaResponse;
    function Form(const APath, ABody, AToken: string): TCastaliaResponse;
    function TokenFrom(R: TCastaliaResponse): string;
    procedure SignIn;
    procedure QueuePost(const ASlug, ATitle, ABody: string; APublished: Integer = 1);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure HomeListsPublishedPostsAndEscapesTitles;
    procedure HomeAsksOnlyForPublishedPostsNewestFirst;
    procedure HomePagination;
    procedure PublicPagesSetNoCookie;
    procedure ShowRendersThePost;
    procedure ShowListsTheCommentsAndEscapesThem;
    procedure ShowLinksToTheCommentForm;
    procedure CommentFormHasFieldsAndAToken;
    procedure CommentFormForUnknownPostIs404;
    procedure AddCommentWithoutTokenIsForbidden;
    procedure AddCommentInsertsAndRedirects;
    procedure AddCommentCannotChooseThePost;
    procedure AddCommentRejectsBlankFieldsAndKeepsInput;
    procedure ShowUnknownSlugIsAnHtml404;
    procedure AdminNeedsALogin;
    procedure CreateWithoutTokenIsForbidden;
    procedure CreateRejectsAnEmptyTitleAndKeepsTheText;
    procedure CreateInsertsWithSlugAndRedirects;
    procedure CreateAvoidsATakenSlug;
    procedure UpdateWritesOnlyEditableFields;
    procedure DeleteMissingIs404;
    procedure DeleteRemovesAndRedirects;
  end;

implementation

const
  UserName = 'ana';
  UserPassword = 'correct horse';
  HtmlAccept = 'Accept=text/html';
  FormHeader = 'Content-Type=application/x-www-form-urlencoded';

{ ---- Slugify ---- }

procedure TTestBlogText.PlainTitle;
begin
  CheckEquals('hello-world', Slugify('Hello World'));
  CheckEquals('delphi-7-rocks', Slugify('Delphi 7 Rocks'));
end;

procedure TTestBlogText.AccentsAreFolded;
begin
  { UTF-8 bytes spelled out so the test file stays ASCII }
  CheckEquals('acao-rapida', Slugify('A' + #$C3#$A7 + #$C3#$A3 + 'o r' + #$C3#$A1 + 'pida'));
  CheckEquals('cafe-ole', Slugify('Caf' + #$C3#$A9 + ' ol' + #$C3#$A9));
  CheckEquals('ecafe', Slugify(#$C3#$89 + 'caf' + #$C3#$A9), 'upper case folds too');
  CheckEquals('strasse', Slugify('Stra' + #$C3#$9F + 'e'));
end;

procedure TTestBlogText.PunctuationCollapsesToOneHyphen;
begin
  CheckEquals('a-b-c', Slugify('a -- b,, c!!'));
  CheckEquals('b-ola-b-b', Slugify('<b>ola</b>b'));
end;

procedure TTestBlogText.EdgesAreTrimmed;
begin
  CheckEquals('x', Slugify('  --x--  '));
end;

procedure TTestBlogText.NoLettersGivesEmpty;
begin
  CheckEquals('', Slugify('!!! ???'));
  CheckEquals('', Slugify(''));
end;

procedure TTestBlogText.LengthIsLimitedWithoutTrailingHyphen;
begin
  CheckEquals('abc', Slugify('abc def', 4));
  CheckEquals(5, Length(Slugify('abcde fghij', 5)));
end;

procedure TTestBlogText.NonLatinCharactersAreSeparators;
begin
  CheckEquals('a-b', Slugify('a' + #$E6#$97#$A5#$E6#$9C#$AC + 'b'));
end;

{ ---- the controllers ---- }

procedure TTestBlog.SetUp;
var
  Users: TMemoryUserProvider;
begin
  FSavedIterations := PasswordIterations;
  PasswordIterations := 1000;                 { fast hashes: the cost is not under test }
  FResponses := TObjectList.Create(True);
  FJar := '';
  FFake := TFakeConnection.Create(dSQLite);
  FDb := FFake;
  FSessions := TSessionManager.Create(TMemorySessionStore.Create(60),
    'test-key-test-key-test-key-1234');
  Users := TMemoryUserProvider.Create;
  Users.Add(UserName, '1', UserPassword);
  FAuth := TBlogAuth.Create(Users);
  FViews := TGlassEngine.Create(ExtractFilePath(ParamStr(0)) + '..\..\examples\blog\views');
  FView := TBlogView.Create(FViews, FAuth.Csrf, FAuth.Auth);
  FAuth.SetView(FView);
  FApp := TCastaliaApp.Create(0);
  AddDatabase(FApp.Container, OpenDb);
  FApp.Container.AddInstance(IBlogView, FView);
  FAuth.Install(FApp, FSessions);
  RegisterBlogRoutes(FApp.Router);
end;

procedure TTestBlog.TearDown;
begin
  FApp.Free;
  FView := nil;
  FAuth.Free;
  FViews.Free;
  FSessions.Free;
  FResponses.Free;
  FDb := nil;
  FFake := nil;
  PasswordIterations := FSavedIterations;
end;

function TTestBlog.OpenDb: IConnection;
begin
  Result := FDb;
end;

function TTestBlog.Send(const AMethod, APath, ABody, AHeaders: string): TCastaliaResponse;
var
  Req: TCastaliaRequest;
  Headers: string;
  Cookies: TStringList;
  I, P: Integer;
  V, Q, Path: string;
begin
  Headers := AHeaders;
  if FJar <> '' then
  begin
    if Headers <> '' then Headers := Headers + '|';
    Headers := Headers + 'Cookie=' + FSessions.CookieName + '=' + UrlEncode(FJar);
  end;
  Q := '';
  Path := APath;
  P := Pos('?', Path);
  if P > 0 then
  begin
    Q := Copy(Path, P + 1, MaxInt);
    Path := Copy(Path, 1, P - 1);
  end;
  Req := TCastaliaRequest.Create(AMethod, Path, ABody, Headers, Q);
  Result := TCastaliaResponse.Create;
  FResponses.Add(Result);
  try
    FApp.Handle(Req, Result);
  finally
    Req.Free;
  end;
  Cookies := TStringList.Create;
  try
    Result.HeaderAll('Set-Cookie', Cookies);
    for I := 0 to Cookies.Count - 1 do
      if Pos(FSessions.CookieName + '=', Cookies[I]) = 1 then
        if Pos('Max-Age=0', Cookies[I]) > 0 then
          FJar := ''
        else
        begin
          V := Copy(Cookies[I], Pos('=', Cookies[I]) + 1, MaxInt);
          P := Pos(';', V);
          if P > 0 then V := Copy(V, 1, P - 1);
          FJar := UrlDecode(V);
        end;
  finally
    Cookies.Free;
  end;
end;

function TTestBlog.Page(const APath: string): TCastaliaResponse;
begin
  Result := Send('GET', APath, '', HtmlAccept);
end;

function TTestBlog.Form(const APath, ABody, AToken: string): TCastaliaResponse;
var
  Body: string;
begin
  Body := ABody;
  if AToken <> '' then Body := '_token=' + AToken + '&' + Body;
  Result := Send('POST', APath, Body, FormHeader + '|' + HtmlAccept);
end;

function TTestBlog.TokenFrom(R: TCastaliaResponse): string;
const
  Marker = 'name="_token" value="';
var
  P, E: Integer;
begin
  P := Pos(Marker, R.Body);
  Check(P > 0, 'the page has a hidden _token field');
  P := P + Length(Marker);
  E := P;
  while (E <= Length(R.Body)) and (R.Body[E] <> '"') do Inc(E);
  Result := Copy(R.Body, P, E - P);
end;

procedure TTestBlog.SignIn;
var
  R: TCastaliaResponse;
begin
  R := Form('/login', 'user=' + UserName + '&password=' + UrlEncode(UserPassword),
    TokenFrom(Page('/login')));
  CheckEquals(303, R.Status, 'sign in');
  CheckEquals('/admin', R.Header('Location'));
end;

procedure TTestBlog.QueuePost(const ASlug, ATitle, ABody: string; APublished: Integer);
begin
  FFake.EnqueueRow(['id', 1, 'slug', ASlug, 'title', ATitle, 'body', ABody,
    'published', APublished, 'created_at', EncodeDate(2026, 12, 4)]);
end;

procedure TTestBlog.HomeListsPublishedPostsAndEscapesTitles;
var
  R: TCastaliaResponse;
begin
  FFake.EnqueueRow(['c', 1]);
  QueuePost('first', '<b>Hi</b> & bye', 'text');
  R := Page('/');
  CheckEquals(200, R.Status);
  Check(Pos('href="/posts/first"', R.Body) > 0, 'links to the post');
  Check(Pos('&lt;b&gt;Hi&lt;/b&gt; &amp; bye', R.Body) > 0, 'title is escaped');
  Check(Pos('<b>Hi</b>', R.Body) = 0, 'no raw markup');
  Check(Pos('2026-12-04', R.Body) > 0, 'date shown');
end;

procedure TTestBlog.HomeAsksOnlyForPublishedPostsNewestFirst;
begin
  FFake.EnqueueRow(['c', 0]);
  Page('/');
  CheckEquals(2, FFake.StatementCount);
  CheckEquals('SELECT COUNT(*) AS C FROM "posts" WHERE "published" = ?', FFake.SqlAt(0));
  CheckEquals('SELECT * FROM "posts" WHERE "published" = ? ORDER BY "created_at" DESC, ' +
    '"id" DESC LIMIT 5', FFake.SqlAt(1));
  CheckEquals(1, Integer(FFake.ParamsAt(1)[0]));
end;

procedure TTestBlog.HomePagination;
var
  R: TCastaliaResponse;
begin
  FFake.EnqueueRow(['c', 12]);
  QueuePost('p', 'T', 'b');
  R := Page('/');
  Check(Pos('Page 1 of 3', R.Body) > 0);
  Check(Pos('/?page=2', R.Body) > 0, 'older link');
  Check(Pos('/?page=0', R.Body) = 0, 'no newer link on page 1');
  FFake.EnqueueRow(['c', 12]);
  QueuePost('p', 'T', 'b');
  R := Page('/?page=3');
  CheckEquals('SELECT * FROM "posts" WHERE "published" = ? ORDER BY "created_at" DESC, ' +
    '"id" DESC LIMIT 5 OFFSET 10', FFake.LastSql);
  Check(Pos('Page 3 of 3', R.Body) > 0);
  Check(Pos('/?page=2', R.Body) > 0, 'newer link');
  Check(Pos('/?page=4', R.Body) = 0, 'no older link on the last page');
end;

procedure TTestBlog.PublicPagesSetNoCookie;
var
  R: TCastaliaResponse;
  Cookies: TStringList;
begin
  FFake.EnqueueRow(['c', 0]);
  R := Page('/');
  Cookies := TStringList.Create;
  try
    R.HeaderAll('Set-Cookie', Cookies);
    CheckEquals(0, Cookies.Count, 'a reader gets no session cookie');
  finally
    Cookies.Free;
  end;
end;

procedure TTestBlog.ShowRendersThePost;
var
  R: TCastaliaResponse;
begin
  QueuePost('hello', 'Hello <i>there</i>', 'line one' + #10 + 'a & b');
  R := Page('/posts/hello');
  CheckEquals(200, R.Status);
  Check(Pos('<h1>Hello &lt;i&gt;there&lt;/i&gt;</h1>', R.Body) > 0);
  Check(Pos('a &amp; b', R.Body) > 0);
  CheckEquals('SELECT * FROM "posts" WHERE "slug" = ? AND "published" = ? LIMIT 1',
    FFake.SqlAt(0));
  CheckEquals('hello', VarToStr(FFake.ParamsAt(0)[0]));
  CheckEquals('SELECT * FROM "comments" WHERE "post_id" = ? ORDER BY "created_at" ASC, "id" ASC',
    FFake.SqlAt(1), 'comments come through the relation');
  CheckEquals(1, Integer(FFake.ParamsAt(1)[0]), 'filtered on the post key');
  Check(Pos('class="comments"', R.Body) = 0, 'no comments, no section');
end;

procedure TTestBlog.ShowListsTheCommentsAndEscapesThem;
var
  R: TCastaliaResponse;
  Rows: TCastaliaRows;
begin
  QueuePost('hello', 'Hello', 'text');
  Rows := TCastaliaRows.Create;
  Rows.Add(TCastaliaRow.Create);
  Rows.Row(0).Add('id', 1);
  Rows.Row(0).Add('post_id', 1);
  Rows.Row(0).Add('author', 'Eve <b>');
  Rows.Row(0).Add('body', 'nice & short');
  Rows.Row(0).Add('created_at', EncodeDate(2026, 12, 5));
  FFake.Enqueue(Rows);
  R := Page('/posts/hello');
  CheckEquals(200, R.Status);
  Check(Pos('<h2>Comments</h2>', R.Body) > 0, 'section');
  Check(Pos('Eve &lt;b&gt;, 2026-12-05', R.Body) > 0, 'author and date escaped');
  Check(Pos('nice &amp; short', R.Body) > 0, 'body escaped');
end;

procedure TTestBlog.ShowLinksToTheCommentForm;
var
  R: TCastaliaResponse;
begin
  QueuePost('hello', 'Hello', 'text');
  R := Page('/posts/hello');
  Check(Pos('href="/posts/hello/comments/new"', R.Body) > 0, 'link to the form');
  CheckEquals('', R.Header('Set-Cookie'), 'reading a post still sets no cookie');
end;

procedure TTestBlog.CommentFormHasFieldsAndAToken;
var
  R: TCastaliaResponse;
begin
  QueuePost('hello', 'Hello <i>', 'text');
  R := Page('/posts/hello/comments/new');
  CheckEquals(200, R.Status);
  Check(Pos('name="author"', R.Body) > 0, 'author field');
  Check(Pos('name="body"', R.Body) > 0, 'body field');
  Check(Pos('action="/posts/hello/comments"', R.Body) > 0, 'posts to the comments route');
  Check(Pos('&ldquo;Hello &lt;i&gt;&rdquo;', R.Body) > 0, 'title escaped');
  Check(TokenFrom(R) <> '', 'csrf token');
end;

procedure TTestBlog.CommentFormForUnknownPostIs404;
begin
  CheckEquals(404, Page('/posts/nope/comments/new').Status);
end;

procedure TTestBlog.AddCommentWithoutTokenIsForbidden;
var
  R: TCastaliaResponse;
  I: Integer;
begin
  QueuePost('hello', 'Hello', 'text');
  R := Form('/posts/hello/comments', 'author=Eve&body=Hi', '');
  CheckEquals(403, R.Status);
  for I := 0 to FFake.StatementCount - 1 do
    Check(Pos('INSERT', FFake.SqlAt(I)) = 0, 'nothing was written');
end;

procedure TTestBlog.AddCommentInsertsAndRedirects;
var
  R: TCastaliaResponse;
  Token: string;
  N: Integer;
begin
  QueuePost('hello', 'Hello', 'text');
  Token := TokenFrom(Page('/posts/hello/comments/new'));
  QueuePost('hello', 'Hello', 'text');             { the POST looks the post up again }
  FFake.EnqueueRow(['id', 5]);                     { last_insert_rowid }
  N := FFake.StatementCount;
  R := Form('/posts/hello/comments', 'author=' + UrlEncode('  Eve ') + '&body=' +
    UrlEncode('Nice <b>post</b>'), Token);
  CheckEquals(303, R.Status);
  CheckEquals('/posts/hello#comments', R.Header('Location'));
  CheckEquals('INSERT INTO "comments" ("author", "body", "created_at", "post_id") ' +
    'VALUES (?, ?, ?, ?)', FFake.SqlAt(N + 1));
  CheckEquals('Eve', VarToStr(FFake.ParamsAt(N + 1)[0]), 'trimmed');
  CheckEquals('Nice <b>post</b>', VarToStr(FFake.ParamsAt(N + 1)[1]), 'stored raw, escaped on output');
  CheckEquals(1, Integer(FFake.ParamsAt(N + 1)[3]), 'post id from the post, not the form');
end;

procedure TTestBlog.AddCommentCannotChooseThePost;
var
  Token: string;
  N: Integer;
begin
  QueuePost('hello', 'Hello', 'text');
  Token := TokenFrom(Page('/posts/hello/comments/new'));
  QueuePost('hello', 'Hello', 'text');
  FFake.EnqueueRow(['id', 5]);
  N := FFake.StatementCount;
  Form('/posts/hello/comments', 'author=Eve&body=Hi&post_id=99&PostId=99&id=7&created_at=2000-01-01',
    Token);
  CheckEquals(1, Integer(FFake.ParamsAt(N + 1)[3]), 'post_id');
  Check(Now - TDateTime(FFake.ParamsAt(N + 1)[2]) < 1, 'created_at is the server time');
end;

procedure TTestBlog.AddCommentRejectsBlankFieldsAndKeepsInput;
var
  R: TCastaliaResponse;
  Token: string;
  I: Integer;
begin
  QueuePost('hello', 'Hello', 'text');
  Token := TokenFrom(Page('/posts/hello/comments/new'));
  QueuePost('hello', 'Hello', 'text');
  R := Form('/posts/hello/comments', 'author=' + UrlEncode('<Eve>') + '&body=', Token);
  CheckEquals(422, R.Status);
  Check(Pos('is required', R.Body) > 0, 'error shown');
  Check(Pos('value="&lt;Eve&gt;"', R.Body) > 0, 'author kept and escaped');
  for I := 0 to FFake.StatementCount - 1 do
    Check(Pos('INSERT', FFake.SqlAt(I)) = 0, 'nothing was written');
end;

procedure TTestBlog.ShowUnknownSlugIsAnHtml404;
var
  R: TCastaliaResponse;
begin
  R := Page('/posts/nope');
  CheckEquals(404, R.Status);
  Check(Pos('<html', LowerCase(R.Body)) > 0, 'browsers get an HTML page');
end;

procedure TTestBlog.AdminNeedsALogin;
var
  R: TCastaliaResponse;
begin
  R := Page('/admin');
  CheckEquals(303, R.Status);
  CheckEquals('/login', R.Header('Location'));
  R := Page('/admin/posts/new');
  CheckEquals(303, R.Status);
  CheckEquals(0, FFake.StatementCount, 'nothing reached the database');
end;

procedure TTestBlog.CreateWithoutTokenIsForbidden;
var
  R: TCastaliaResponse;
begin
  SignIn;
  R := Form('/admin/posts', 'title=x&body=y', '');
  CheckEquals(403, R.Status);
  CheckEquals(0, FFake.StatementCount);
end;

procedure TTestBlog.CreateRejectsAnEmptyTitleAndKeepsTheText;
var
  R: TCastaliaResponse;
begin
  SignIn;
  R := Form('/admin/posts', 'title=&body=' + UrlEncode('keep <me>'), TokenFrom(Page('/admin/posts/new')));
  CheckEquals(422, R.Status);
  Check(Pos('is required', R.Body) > 0, 'error shown');
  Check(Pos('keep &lt;me&gt;', R.Body) > 0, 'the text stays in the form, escaped');
  CheckEquals(0, FFake.StatementCount, 'nothing was inserted');
end;

procedure TTestBlog.CreateInsertsWithSlugAndRedirects;
var
  R: TCastaliaResponse;
begin
  SignIn;
  FFake.EnqueueRow(['c', 0]);                  { slug is free }
  FFake.EnqueueRow(['id', 7]);                 { INSERT ... then last_insert_rowid }
  R := Form('/admin/posts', 'title=' + UrlEncode('Hello World') + '&body=Body&published=1',
    TokenFrom(Page('/admin/posts/new')));
  CheckEquals(303, R.Status);
  CheckEquals('/admin', R.Header('Location'));
  CheckEquals('SELECT COUNT(*) AS C FROM "posts" WHERE "slug" = ?', FFake.SqlAt(0));
  { the model writes its columns in alphabetical order (D7 RTTI) }
  CheckEquals('INSERT INTO "posts" ("body", "created_at", "published", "slug", "title") ' +
    'VALUES (?, ?, ?, ?, ?)', FFake.SqlAt(1));
  CheckEquals('hello-world', VarToStr(FFake.ParamsAt(1)[3]));
  CheckEquals('Hello World', VarToStr(FFake.ParamsAt(1)[4]));
  CheckEquals(1, Integer(FFake.ParamsAt(1)[2]), 'published');
  Check(Pos('Post created.', Page('/admin').Body) > 0, 'flash notice on the list');
end;

procedure TTestBlog.CreateAvoidsATakenSlug;
begin
  SignIn;
  FFake.EnqueueRow(['c', 1]);                  { hello-world is taken }
  FFake.EnqueueRow(['c', 0]);                  { hello-world-2 is free }
  FFake.EnqueueRow(['id', 8]);
  Form('/admin/posts', 'title=' + UrlEncode('Hello World') + '&body=Body',
    TokenFrom(Page('/admin/posts/new')));
  CheckEquals('hello-world-2', VarToStr(FFake.ParamsAt(2)[3]));
  CheckEquals(0, Integer(FFake.ParamsAt(2)[2]), 'unchecked box means draft');
end;

procedure TTestBlog.UpdateWritesOnlyEditableFields;
var
  R: TCastaliaResponse;
begin
  SignIn;
  FFake.EnqueueRow(['id', 5, 'slug', 'kept-slug', 'title', 'Old', 'body', 'Old body',
    'published', 0, 'created_at', EncodeDate(2026, 1, 2)]);   { the post exists }
  R := Form('/admin/posts/5', 'title=New&body=Text&published=1',
    TokenFrom(Page('/admin/posts/new')));
  CheckEquals(303, R.Status);
  { the slug is loaded, not taken from the form, and created_at is not rewritten }
  CheckEquals('UPDATE "posts" SET "body" = ?, "published" = ?, "slug" = ?, "title" = ? ' +
    'WHERE "id" = ?', FFake.LastSql);
  CheckEquals('Text', VarToStr(FFake.LastParams[0]));
  CheckEquals(1, Integer(FFake.LastParams[1]), 'published');
  CheckEquals('kept-slug', VarToStr(FFake.LastParams[2]));
  CheckEquals('New', VarToStr(FFake.LastParams[3]));
  CheckEquals(5, Integer(FFake.LastParams[4]));
end;

procedure TTestBlog.DeleteMissingIs404;
var
  R: TCastaliaResponse;
begin
  SignIn;
  FFake.Affected := 0;
  R := Form('/admin/posts/9/delete', '', TokenFrom(Page('/admin/posts/new')));
  CheckEquals(404, R.Status);
end;

procedure TTestBlog.DeleteRemovesAndRedirects;
var
  R: TCastaliaResponse;
begin
  SignIn;
  FFake.EnqueueRow(['id', 9, 'slug', 's', 'title', 't', 'body', 'b']);
  R := Form('/admin/posts/9/delete', '', TokenFrom(Page('/admin/posts/new')));
  CheckEquals(303, R.Status);
  CheckEquals('DELETE FROM "posts" WHERE "id" = ?', FFake.LastSql);
  CheckEquals(9, Integer(FFake.LastParams[0]));
end;

initialization
  RegisterTest(TTestBlogText.Suite);
  RegisterTest(TTestBlog.Suite);

end.
