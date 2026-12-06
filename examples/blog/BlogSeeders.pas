unit BlogSeeders;

{ Starter content for the blog. Run it with `CastaliaBlog.exe -castalia-seed`
  (`magister db:seed`), or set db.auto_seed=true to run it at start. It can run any
  number of times: it only adds a post (and its comment) when the slug is missing. }

interface

uses
  CastaliaStrings, CastaliaData, CastaliaSeed;

type
  TWelcomePostSeeder = class(TSeeder)
  public
    function Name: TCString; override;
    procedure Run(const ADb: IConnection); override;
  end;

procedure RegisterBlogSeeders(ASeeds: TSeederRunner);

implementation

uses
  CastaliaModel, BlogPost, BlogComment;

function TWelcomePostSeeder.Name: TCString;
begin
  Result := 'WelcomePostSeeder';
end;

procedure TWelcomePostSeeder.Run(const ADb: IConnection);
var
  Post: TPost;
  Comment: TComment;
begin
  if ModelQuery(ADb, TPost).Where('slug', 'welcome').Exists then Exit;
  Post := TPost.Create;
  Comment := TComment.Create;
  try
    Post.Slug := 'welcome';
    Post.Title := 'Welcome to the Castalia blog';
    Post.Body := 'This post was added by a seeder. Sign in at /admin to write your own.';
    Post.Published := True;
    Post.Save(ADb);
    Comment.PostId := Post.Id;           { the foreign key HasMany reads back }
    Comment.Author := 'Castalia';
    Comment.Body := 'Comments are a second model, related to posts with HasMany.';
    Comment.Save(ADb);
  finally
    Comment.Free;
    Post.Free;
  end;
end;

procedure RegisterBlogSeeders(ASeeds: TSeederRunner);
begin
  ASeeds.Add(TWelcomePostSeeder.Create);
end;

end.
