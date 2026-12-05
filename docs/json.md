# JSON (`CastaliaJson`)

A thin layer over json4delphi (unit `Jsons`). It exposes
three functions.

**Rule:** all JSON reading and writing in Castalia goes through json4delphi.
Do not hand-roll a parser or serializer. The unit only adds the UTF-8 handling
that json4delphi lacks.

## Build requirements

- `Jsons.pas` from `%COMPONENTES%\ACBr\Fontes\Terceiros\json4delphi\src` on the
  unit search path.
- The folder containing `ACBr.inc` (for example
  `%COMPONENTES%\ACBr\Fontes\ACBrComum`) on the **include** path, because
  `Jsons.pas` includes it.

## `JsonStr`

```pascal
function JsonStr(const AText: TCString): TCString;
```

Returns `AText` as a quoted, escaped JSON string literal. Use it for every string
you splice into hand-built JSON:

```pascal
Json := Format('{"id":%d,"name":%s}', [User.Id, JsonStr(User.Name)]);
```

- Quotes, backslashes and control characters are escaped by json4delphi.
- Non-ASCII text is written as `\uXXXX` escapes; characters outside the Basic
  Multilingual Plane become surrogate pairs. So `cafe` with an accent becomes
  `"café"`, which every JSON parser reads back correctly.
- Input that is not valid UTF-8 is not rejected: each bad byte is kept as the
  Latin-1 character with the same value.
- Numbers, booleans and `null` are not strings, so format them yourself (`%d`,
  `true`, `false`, `null`).

## `JsonParseFlat`

```pascal
function JsonParseFlat(const AJson: TCString; Dest: TStrings): Boolean;
```

Parses a **flat** JSON object into `Name=Value` pairs in `Dest`:

```pascal
Data := TStringList.Create;
try
  if not JsonParseFlat(Req.Body, Data) then
    raise EHttpError.Create(400, 'Body must be a flat JSON object');
  Name := Data.Values['name'];
finally
  Data.Free;
end;
```

| Input | Result |
|-------|--------|
| `{"name":"Ada","age":36,"ok":true}` | `name=Ada`, `age=36`, `ok=true` (all as text) |
| `{"x":null}` | `x=` (null becomes the empty string) |
| nested object or array value | returns `False`, `Dest` empty |
| malformed JSON, or an empty string | returns `False`, `Dest` empty |

`Dest` is cleared first. Because values are text, an empty string, a `null` and a
missing key all read as `''` through `Dest.Values['x']`. To tell "present" from
"missing", use `Dest.IndexOfName('x') >= 0`: keys with empty or `null` values are
kept. (Note that assigning `''` to `TStringList.Values[...]` deletes the entry, which
is why the unit adds the pair with `Add` instead.) If a key appears twice, the last
value wins. Parse numbers yourself with `StrToIntDef`.

`\uXXXX` escapes in the input decode to correct text, including surrogate pairs.

## `JsonParseFlatArray`

```pascal
function JsonParseFlatArray(const AJson: TCString; Items: TObjectList): Boolean;
```

Parses a JSON **array of flat objects**, such as a list stored in a file. Each element
becomes a new `TStringList` of `Name=Value` pairs, with the same value rules as
`JsonParseFlat`. `Items` must be a `TObjectList` that owns its objects:

```pascal
Rows := TObjectList.Create(True);
try
  if not JsonParseFlatArray(Text, Rows) then
    raise Exception.Create('bad file');
  for I := 0 to Rows.Count - 1 do
    Title := TStringList(Rows[I]).Values['title'];
finally
  Rows.Free;
end;
```

| Input | Result |
|-------|--------|
| `[{"id":1},{"id":2}]` | two rows |
| `[]` | `True`, no rows |
| not an array, an element that is not an object, a nested value, malformed JSON, or an empty string | `False`, `Items` empty |

`examples/castalia-todo-app` uses it to load its todo file; to write one it builds the
text with `JsonStr` and `Format`.

## Why the extra handling

json4delphi processes strings one `Char` at a time. On Delphi 7 a `Char` is one
byte of UTF-8, so it would escape each byte of a multi-byte character separately,
and it decodes `\uXXXX` into a single `Char`, which loses everything above `$FF`.
`CastaliaJson` therefore:

- decodes UTF-8 to code points itself in `JsonStr` and emits `\uXXXX` escapes, and
- on D7, rewrites `\uXXXX` escapes (above ASCII) in the input into raw UTF-8 bytes
  before json4delphi parses it.

Keep this behaviour when extending the unit. See [Strings](strings.md) for the
`TCString` convention.

## Caveats

- Only flat objects (and arrays of them) are parsed. Nested payloads need a new function built on
  json4delphi's `TJsonObject`/`TJsonArray`; `Jsons` types should stay inside this
  unit.
- On modern Delphi (`CASTALIA_MODERN`) the input is passed to json4delphi
  unchanged and `\uXXXX` decoding is left to it. That branch has not been compiled
  or tested yet.
- There is no serializer for objects or arrays; responses are assembled from
  `JsonStr` and `Format`.

## Testing

`tests/TestCastaliaJson.pas` covers escaping, UTF-8 to `\u` conversion, flat
parsing, `\u` to UTF-8 decoding, and rejection of nested and malformed input.
