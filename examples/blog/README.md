# Castalia Blog (example, skeleton)

A small blog that exercises the data layer end to end: a public list (paginated) and post
pages, and a signed-in admin area to create, edit and delete posts. Posts live in a
database through the query builder; the page templates are Glass Bead views.

| Where | What |
|---|---|
| `GET /` | published posts, newest first, 5 per page (`?page=N`) |
| `GET /posts/:slug` | one published post (404 otherwise) |
| `GET /login`, `POST /login`, `POST /logout` | sign in and out |
| `GET /admin` | all posts, with a flash notice |
| `GET /admin/posts/new`, `POST /admin/posts` | new post (validated, slug made from the title) |
| `GET /admin/posts/:id/edit`, `POST /admin/posts/:id` | edit title, text, published |
| `POST /admin/posts/:id/delete` | delete |

## Build and run

```
make                      # needs COMPONENTES with Indy 10, json4delphi and zeos-7.2.4-stable
set CASTALIA_DB_LIBRARY=C:\path\to\sqlite3.dll     # a 32-bit sqlite3.dll
build\CastaliaBlog.exe    # run from this directory; port 8082
```

The table comes from migrations (`BlogMigrations`), applied at start (set `db.auto_migrate=false` or `CASTALIA_DB_AUTO_MIGRATE=false` to apply them yourself with `magister migrate` or `CastaliaBlog.exe -castalia-migrate`). Posts have comments (`BlogComment`, read through `Post.HasMany`); there is no form to add one yet. `db.auto_seed=true` (`CASTALIA_DB_AUTO_SEED`) or `magister db:seed` adds a welcome post (`BlogSeeders`). The admin user is `admin`; set
`CASTALIA_AUTH_PASSWORD`, otherwise a password is generated and printed. Set
`CASTALIA_APP_KEY` to a long random string for anything but local play.

Firebird 2.5 instead of SQLite: in `blog.ini` (or the `CASTALIA_DB_*` variables) set
`driver=firebird`, `host`, `database` (path on the server), `user`, `password`. The table,
generator and trigger are created on first start.

## Layout

- `CastaliaBlog.dpr`: wiring (config, connection factory, views, auth, routes).
- `BlogController.pas`: `TBlogController` (public) and `TAdminController`; `RegisterBlogRoutes`.
- `BlogView.pas`: the `IBlogView` service controllers get from `Req.Scope`.
- `BlogAuth.pas`: sessions, CSRF, `/admin` guard, login and logout.
- `BlogMigrations.pas`: the schema as migrations (`RegisterBlogMigrations`).
- `BlogText.pas`: `Slugify` (folds accents: "Ação" gives "acao").
- `views/`: layout, pages, admin pages.

Tests: `tests/TestBlog.pas` (in `make test`, fake connection) and the migration test in
`tests/TestCastaliaDataAdapters.pas` (`make test-data`, real SQLite and Firebird).

## Known gaps (skeleton)

- No comments, tags or images.
- Post text is plain text (shown with line breaks), at most 8000 characters on Firebird.
- A page number past the last page shows an empty list instead of the last page.
- Input that is not valid UTF-8 is stored as sent.
- One admin user from config; the password check uses the framework's PBKDF2 (about half a
  second per sign-in on D7).
