unit BlogMigrations;

{ The blog's schema as migrations. Add new ones to RegisterBlogMigrations, with a Name
  that sorts after the existing ones. Run them with `CastaliaBlog.exe
  -castalia-migrate` (or let the program do it at start, see db.auto_migrate). }

interface

uses
  CastaliaStrings, CastaliaSchema, CastaliaMigrate;

type
  TCreatePostsTable = class(TMigration)
  public
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

  { comments.post_id points at posts.id. The index is a migration of its own because
    on Firebird a table made by DDL is only usable after its transaction commits. }
  TCreateCommentsTable = class(TMigration)
  public
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

  TIndexCommentsByPost = class(TMigration)
  public
    function Name: TCString; override;
    procedure Up(ASchema: TSchema); override;
    procedure Down(ASchema: TSchema); override;
  end;

procedure RegisterBlogMigrations(AMigrator: TMigrator);

implementation

function TCreatePostsTable.Name: TCString;
begin
  Result := '2026_12_04_000001_create_posts_table';
end;

procedure TCreatePostsTable.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('posts')
    .Id
    .Str('slug', 120).NotNull.Unique
    .Str('title', 200).NotNull
    .Text('body').NotNull
    .Bool('published').Default(True).NotNull
    .Timestamp('created_at').NotNull
    .Run;
end;

procedure TCreatePostsTable.Down(ASchema: TSchema);
begin
  ASchema.DropTable('posts');
end;

function TCreateCommentsTable.Name: TCString;
begin
  Result := '2026_12_05_000001_create_comments_table';
end;

procedure TCreateCommentsTable.Up(ASchema: TSchema);
begin
  ASchema.CreateTable('comments')
    .Id
    .Int('post_id').NotNull
    .Str('author', 80).NotNull
    .Text('body').NotNull
    .Timestamp('created_at').NotNull
    .Run;
end;

procedure TCreateCommentsTable.Down(ASchema: TSchema);
begin
  ASchema.DropTable('comments');
end;

function TIndexCommentsByPost.Name: TCString;
begin
  Result := '2026_12_05_000002_index_comments_by_post';
end;

procedure TIndexCommentsByPost.Up(ASchema: TSchema);
begin
  ASchema.CreateIndex('comments_post', 'comments', 'post_id');
end;

procedure TIndexCommentsByPost.Down(ASchema: TSchema);
begin
  ASchema.DropIndex('comments_post');
end;

procedure RegisterBlogMigrations(AMigrator: TMigrator);
begin
  AMigrator.Add(TCreatePostsTable.Create);
  AMigrator.Add(TCreateCommentsTable.Create);
  AMigrator.Add(TIndexCommentsByPost.Create);
end;

end.
