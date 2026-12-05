# Castalia todo app

A todo list whose data lives in a JSON file. It uses what the framework has
today: configuration, the service container, the router, and the JSON helpers.
Its pages are Glass Bead templates (`views/`), so you can use it from a browser.

## Build and run

    cd examples/castalia-todo-app
    make                       # needs %COMPONENTES%, see ..\..\CLAUDE.md
    build\CastaliaTodoApp.exe

Then open <http://localhost:8081/>. Press Enter in the console to stop.

Run it from this directory: `todo.ini` and `todos.json` are read relative to the
current directory.

## Configuration

`todo.ini` is optional. Environment variables override it:

| Setting | `todo.ini` | Environment variable | Default |
|---------|------------|----------------------|---------|
| port | `port=8081` | `CASTALIA_PORT` | `8081` |
| static folder | `[static]` `dir=public` | `CASTALIA_STATIC_DIR` | `public` |
| todo file | `[todos]` `file=todos.json` | `CASTALIA_TODOS_FILE` | `todos.json` |
| session folder | `[session]` `dir=sessions` | `CASTALIA_SESSION_DIR` | `sessions` |
| session signing key | `[app]` `key=...` | `CASTALIA_APP_KEY` | built-in dev key (warns) |
| views folder | `[views]` `dir=views` | `CASTALIA_VIEWS_DIR` | `views` |
| login user | `[auth]` `user=admin` | `CASTALIA_AUTH_USER` | `admin` |
| login password | `[auth]` `password=...` | `CASTALIA_AUTH_PASSWORD` | random, printed at startup |

## API

`GET /api/visits` is a small sessions demo (`curl -c jar -b jar http://localhost:8081/api/visits`): it counts this browser's visits and flashes a welcome message to its next request.

| Method and path | Body | Result |
|-----------------|------|--------|
| `GET /` | | the page, rendered from `views/todos.html` (any file in `public/` is served, e.g. `/app.js`) |
| `GET /api/todos` | | `{"data":[...],"meta":{"total":N}}`; `?done=true` or `?done=false` filters |
| `GET /api/todos/:id` | | `{"data":{...}}` or 404 |
| `POST /api/todos` | `{"title":"Buy milk"}` | 201, `Location` header, the new todo |
| `PATCH /api/todos/:id` | `{"title":"..."}` and/or `{"done":true}` | the updated todo, or 404 |
| `DELETE /api/todos/:id` | | 204, or 404 |

A todo looks like
`{"id":1,"title":"Buy milk","done":false,"created_at":"2026-12-03T10:15:00"}`.
Titles are trimmed, required, and at most 200 characters (validated with `Validate`, see docs/validation.md).
Validation problems return 422 with `{"error":"Validation failed","fields":{...}}`;
a body that is not a flat JSON object returns 400.

```
curl -X POST localhost:8081/api/todos -H "Content-Type: application/json" -d '{"title":"Buy milk"}'
curl -X PATCH localhost:8081/api/todos/1 -H "Content-Type: application/json" -d '{"done":true}'
curl localhost:8081/api/todos?done=true
curl -X DELETE localhost:8081/api/todos/1
```

## Login

The whole site is behind a login (`TodoAuth.pas`): sessions, then CSRF, then `Auth.Protect('/')`. Browsers are redirected to `/login`; API clients without `Accept: text/html` get 401 JSON. Writes (`POST`/`PATCH`/`DELETE`, including `/logout`) need the `X-CSRF-Token` header, which the page reads from `GET /api/csrf`. The single user comes from `[auth]` `user=` and `password=` (`CASTALIA_AUTH_USER`, `CASTALIA_AUTH_PASSWORD`); with no password set, a random one is generated and printed at startup. Failed logins are throttled (5 per 15 minutes per user).

    curl -c jar -b jar localhost:8081/login                  # find the hidden _token in the form
    curl -c jar -b jar -d "_token=...&user=admin&password=..." localhost:8081/login
    curl -c jar -b jar localhost:8081/api/csrf               # token for writes

## How it fits together

| File | Role |
|------|------|
| `CastaliaTodoApp.dpr` | loads config, registers `ITodoStore` as a **singleton** in `App.Container`, registers routes, starts the server |
| `TodoStore.pas` | `ITodoStore` and `TJsonFileTodoStore`, which keeps the list in memory and rewrites the file after each change |
| `TodoController.pas` | a `TCastaliaController`: published methods `Index`, `Show`, `Store`, `Update`, `Delete` are the actions, registered by `Router.Resource('/api/todos', TTodoController)`; the published `Id` property is filled from `:id`; the store comes from `Require(ITodoStore, ...)` |
| `TodoAuth.pas` | `TTodoAuth`: installs the session/CSRF/auth middleware in order and the `/login`, `/logout`, `/api/csrf` routes |
| `TodoPages.pas` | `TTodoPages.Home`: loads the todos and renders `views/todos.html` |
| `views/` | Glass Bead templates: `layouts/main.html` (CSS, CSRF meta tag, `@yield` slots), `login.html` and `todos.html` (`@extends` the layout), `partials/todo.html` (`@include`d per row) |
| `public/app.js` | the page script (plain `fetch` against the JSON API, CSRF token read from the meta tag), served by `CastaliaStatic` |

Things worth copying:

- **Services through the container.** The controller never creates the store. Tests
  register the same store with `AddInstance`, and a different implementation (a
  database, say) would only change the factory in the `.dpr`.
- **Thread safety.** Indy runs each request on its own thread, so the store
  guards everything, including the file write, with one `TCriticalSection`.
  `All` returns a copy, so handlers never iterate shared data.
- **Safe persistence.** The file is written to `todos.json.tmp` and then swapped
  in with `MoveFileEx`, so a crash cannot leave a half-written list. A file that
  exists but cannot be parsed stops startup with an error and is never
  overwritten.
- **Fail early.** The `.dpr` resolves the store once before starting, so a bad
  file is reported at startup rather than on the first request.
- **Static files last.** The `.dpr` mounts `public/` at the site root *after* the API
  routes, because the first matching route wins. Edit `public/index.html` and reload;
  no rebuild is needed.
- **UTF-8.** Titles are `TCString` (see `docs/strings.md`). Non-ASCII text is
  stored in the file as `\uXXXX` escapes and round-trips correctly.

## Limits

- The whole list is rewritten on every change, and an item lookup is a linear
  scan. Fine for a todo list, not for thousands of rows.
- Ids come from the highest id in the file. If you delete the newest todo and
  restart, its id is reused.
- Windows only (`MoveFileEx`).
- Only `public/` is served, and the data file and sources are outside it. Keep it that
  way: do not point the static folder at a directory holding `todos.json`.

## Tests

`tests/TestTodoApp.pas` covers the store (persistence, partial updates, Unicode,
BOM, corrupt file) and every API route, driving `TCastaliaApp.Handle` without a
network. Run `make test` in `tests/`.
