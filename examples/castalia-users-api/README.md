# Castalia Users API (example)

A REST API built on the first Castalia slice: Indy-backed HTTP kernel, router with
route params / groups / middleware, JSON helpers, and a resource-style controller.

```
src/   CastaliaApp, CastaliaHttp, CastaliaRouter, CastaliaJson, Castalia.inc   (framework)
app/   UserController, ApiKeyGuard                                              (your code)
CastaliaUsersApi.dpr
```

Requires Indy 10 from `%COMPONENTES%\Indy10` (recent revision, so PUT/PATCH/DELETE bodies are read). Build with the IDE, or:

    dcc32 CastaliaUsersApi.dpr

## Endpoints

| Method | Path               | Auth        | Notes                                  |
|--------|--------------------|-------------|----------------------------------------|
| GET    | /api/health        | -           |                                        |
| GET    | /api/users         | -           | `?q=` name filter, `?limit=` `?offset=`|
| GET    | /api/users/:id     | -           | 404 if missing                         |
| POST   | /api/users         | X-API-Key   | 201 + Location; 422 validation; 409 dup|
| PUT    | /api/users/:id     | X-API-Key   | full replace                           |
| DELETE | /api/users/:id     | X-API-Key   | 204                                    |

Key comes from env `CASTALIA_API_KEY` (default `dev-key`).

## Try it

    curl localhost:8080/api/users
    curl -X POST localhost:8080/api/users -H "X-API-Key: dev-key" \
         -H "Content-Type: application/json" \
         -d '{"name":"Grace Hopper","email":"grace@example.com"}'
    curl -X PUT localhost:8080/api/users/2 -H "X-API-Key: dev-key" \
         -d '{"name":"Grace H.","email":"grace@example.com"}'
    curl -X DELETE localhost:8080/api/users/2 -H "X-API-Key: dev-key"

## Known limits (by design, for now)

- JSON input is a flat-object parser (no nested objects/arrays) until the real JSON DOM exists.
- Storage is in-memory (lost on restart); swap `TUserController` internals for the data layer.
- PATCH is routable (`Router.Patch`) but the example doesn't implement it.
