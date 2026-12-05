# Configuration (`CastaliaConfig`)

`TCastaliaConfig` loads settings from an INI-style file and lets environment
variables override them.

## File format

```ini
; comment            # also a comment
name=demo            ; key "name"

[database]
host=localhost       ; key "database.host"
port=3050
```

- Lines without `=`, blank lines and comment lines (`;` or `#`) are ignored.
- Keys and section names are case-insensitive. Names and values are trimmed.
- A `[section]` prefixes the keys after it as `section.key`.

## Environment overrides

An environment variable always wins over the file. The key is upper-cased,
every non-alphanumeric character becomes `_`, and a prefix is prepended
(default `CASTALIA_`):

| Key | Environment variable |
|-----|----------------------|
| `database.host` | `CASTALIA_DATABASE_HOST` |
| `api-key` | `CASTALIA_API_KEY` |

Change the prefix with `Config.EnvPrefix := 'MYAPP_';`. An environment variable
set to an empty string counts as unset.

## API

```pascal
uses CastaliaConfig;

Cfg := TCastaliaConfig.Create;
try
  if not Cfg.LoadFromFile('app.ini') then
    ;                                   // file missing: config unchanged
  Host := Cfg.Get('database.host', 'localhost');
  Port := Cfg.GetInt('database.port', 3050);   // default if absent or not a number
  Debug := Cfg.GetBool('debug', False);        // 1/true/yes/on, 0/false/no/off
  Cfg.SetValue('name', 'demo');                // programmatic override of the file
finally
  Cfg.Free;
end;
```

`LoadFromStrings(TStrings)` parses the same format from memory. `Has(Key)` is
true when either the environment or the file provides the key.

## Thread safety

Load and `SetValue` during startup, then treat the object as read-only. The
`Get*` methods do not mutate state, so Indy threads can call them concurrently.

## Not yet supported

JSON config files (the roadmap mentions them), typed sections, and reloading
at runtime.
