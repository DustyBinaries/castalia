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

procedure RegisterBlogMigrations(AMigrator: TMigrator);
begin
  AMigrator.Add(TCreatePostsTable.Create);
end;

end.
