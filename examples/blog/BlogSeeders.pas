unit BlogSeeders;

{ Starter content for the blog. Run it with `CastaliaBlog.exe -castalia-seed`
  (`magister db:seed`), or set db.auto_seed=true to run it at start. It can run any
  number of times: it only adds a post whose slug is missing. }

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
  CastaliaModel, BlogPost;

function TWelcomePostSeeder.Name: TCString;
begin
  Result := 'WelcomePostSeeder';
end;

procedure TWelcomePostSeeder.Run(const ADb: IConnection);
var
  Post: TPost;
begin
  if ModelQuery(ADb, TPost).Where('slug', 'welcome').Exists then Exit;
  Post := TPost.Create;
  try
    Post.Slug := 'welcome';
    Post.Title := 'Welcome to the Castalia blog';
    Post.Body := 'This post was added by a seeder. Sign in at /admin to write your own.';
    Post.Published := True;
    Post.Save(ADb);
  finally
    Post.Free;
  end;
end;

procedure RegisterBlogSeeders(ASeeds: TSeederRunner);
begin
  ASeeds.Add(TWelcomePostSeeder.Create);
end;

end.
