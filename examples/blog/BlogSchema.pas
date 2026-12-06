unit BlogSchema;

{ Creates the blog's table when it is missing. A stand-in until Magister has
  migrations (ROADMAP phase 4/5): it only ever creates, never alters. }

interface

uses
  CastaliaData;

procedure EnsureSchema(ADb: IConnection);

implementation

uses
  CastaliaQuery;

procedure EnsureSchema(ADb: IConnection);
begin
  if ADb.Dialect = dSQLite then
  begin
    ADb.Execute('create table if not exists posts (' +
      'id integer primary key autoincrement, ' +
      'slug varchar(120) not null unique, ' +
      'title varchar(200) not null, ' +
      'body text not null, ' +
      'published smallint not null default 1, ' +
      'created_at timestamp not null)', []);
  end
  else
  begin
    if Table(ADb, 'rdb$relations').Where('rdb$relation_name', 'POSTS').Exists then Exit;
    { Firebird 2.5: no identity columns, so a generator and a before-insert trigger;
      text is VARCHAR (8000 characters of UTF-8 at most) }
    ADb.Execute('create table posts (' +
      'id integer not null primary key, ' +
      'slug varchar(120) not null unique, ' +
      'title varchar(200) not null, ' +
      'body varchar(8000) not null, ' +
      'published smallint default 1 not null, ' +
      'created_at timestamp not null)', []);
    ADb.Execute('create generator gen_posts_id', []);
    ADb.Execute('create trigger posts_bi for posts active before insert position 0 as ' +
      'begin if (new.id is null) then new.id = gen_id(gen_posts_id, 1); end', []);
  end;
end;

end.
