# Glass Bead templates (`CastaliaGlassBead`)

Castalia's template engine, **first slice**: parse a template once, render it many
times. Nothing is compiled or evaluated as Pascal at run time. Done so far: lexer/parser,
AST, interpreter, auto-escaping, filters, value model, errors with file and line.
Not built yet: `@extends`/`@section`/`@yield`, `@include`, the on-disk compiled cache,
plugin directives, more filters (see `ROADMAP.md`, phase 3).

```pascal
var
  Data, Todos: TGlassValue;
  Page: TGlassTemplate;
begin
  Data := TGlassValue.Create(gkMap);
  try
    Data.SetStr('title', 'My <todos>');
    Todos := Data.NewList('todos');
    Todos.AddMap.SetStr('title', 'Buy milk');
    Page := TGlassTemplate.FromFile('views\todos.html');   // raises EGlassError if it does not parse
    try
      Res.Body := Page.Render(Data);
    finally
      Page.Free;
    end;
  finally
    Data.Free;
  end;
end;
```

`GlassRender(Source, Data)` parses and renders in one call. A `TGlassTemplate` is
immutable after `Create`: **render it from as many threads as you like** (keep one per
file, e.g. in a singleton service). Each `Render` has its own state. The data you pass is
only read.

## Syntax

| Template | Result |
|----------|--------|
| `{{ expr }}` | value, HTML-escaped (`& < > " '`) |
| `{!! expr !!}` | value, **not** escaped: only for markup you built yourself |
| `{{-- text --}}` | nothing |
| `@if(expr)` `@elseif(expr)` `@else` `@endif` | conditional |
| `@foreach(list as item)` ... `@empty` ... `@endforeach` | loop; `@empty` part is optional |
| `@@` | a literal `@` |
| `@{{` | a literal `{{` (the rest is not evaluated) |

Text is copied as is, newlines included (a directive on its own line leaves its line
break behind). An `@` that does not start a known directive stays text, so
`user@example.com` is fine. Directly after a word character a directive is **not**
recognised (`a@if(x)` is text, as in Blade), with one exception: a closing or branch word
the open block is waiting for (`x@endif`, `L@else`) still counts, unless it is followed by
`.` or `-` (`a@else.org` stays text).

### Expressions

- Paths: `user.name`, `user.address.city`, `tags.0` (list index). Names ignore case.
  A missing name, or a step through something that is not there, is **empty**, never an
  error.
- Literals: `'text'` or `"text"` (backslash escapes the quote or a backslash), `12`, `-3`,
  `1.5`, `true`, `false`, `null`.
- Operators: `!`, `&&`, `||`, `( )`, `==` `!=` `<` `>` `<=` `>=`. `&&`/`||` give true/false,
  not an operand. A lone `=` is an error.
- Filters, left to right: `name | trim | upper`, `x | default('n/a')`.

| Filter | Does |
|--------|------|
| `upper`, `lower` | ASCII letters only: UTF-8 text is never damaged |
| `trim` | strips spaces and control characters at both ends |
| `length` | characters of a text (not bytes), items of a list/map/`TStrings`/`TObjectList` |
| `default(x)` | `x` when the value is false/empty |

Filter results are escaped like any other value in `{{ }}`.

**Truth:** `null`, `false`, `0`, the empty text, and empty lists/maps are false; everything
else is true (so the text `"0"` is true). **Printing:** `true` prints `1`, `false` and
`null` print nothing, floats print with `.` whatever the Windows locale. **Comparison:**
two numbers compare as numbers, and so does a number against numeric text (`n == '10'`);
two texts compare as texts (`'10' != '010'`); a boolean on either side of `==`/`!=`
compares by truth.

### Loops

`@foreach(todos as todo)` runs the body once per item with `todo` set. Inside, `loop` has
`index` (from 1), `index0`, `count`, `first`, `last`; nested loops each have their own
`loop`, and the outer one is back after the inner ends. The loop variable and `loop` do
not exist outside the loop. Lists iterate their items, maps their values.

## Data (`TGlassValue`)

A tree you build for each render. Maps and lists **own** what you put in them.

| Build | |
|-------|--|
| `TGlassValue.Create(gkMap)` / `gkList` | root map, list |
| `SetStr`, `SetInt`, `SetBool`, `SetFloat`, `SetObject` | named scalars in a map |
| `NewMap(name)`, `NewList(name)` | nested map/list; returns it |
| `AddStr`, `AddInt`, `AddObject`, `AddMap` | append to a list |
| `Put(name, value)`, `Add(value)` | any `TGlassValue` (e.g. `CreateScalar(Variant)`); takes ownership |

**Objects** (`SetObject`, `AddObject`) are referenced, not owned: you free them, after the
render. Their **published** properties are readable from a template (`p.name`, `p.boss.name`):
integers, floats, strings, enumerations, booleans, variants and object properties. Classes
need `{$M+}` (or descend from `TPersistent`) for published properties to exist. A
`TStrings` or `TObjectList` object can be looped over.

## Errors

A template that does not parse raises `EGlassError` from `Create`/`FromFile`/
`GlassRender`, with `TemplateName`, `Line` and a message such as
`todos.html (line 12): Missing @endif for the @if`. Checked at parse time: unterminated
`{{`, `{!!`, `{{--`, strings and parentheses; unknown filters or wrong argument counts; a
stray or missing `@endif`/`@endforeach`/`@else`/`@empty`; malformed `@foreach`. Rendering
itself does not raise for missing data.

## Strings

Templates are `TCString` (UTF-8 on D7). `FromFile` reads UTF-8, with or without a BOM.
Escaping works on the UTF-8 bytes, so accented text and symbols pass through untouched.

## Tests

`tests/TestGlassBead.pas`.
