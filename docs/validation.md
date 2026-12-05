# Validation (`CastaliaValidation`)

Rule strings in the style `required|email|max:100`, checked against the flat
`Name=Value` input a controller gets from the JSON body. Delphi 7 has no regular
expressions, so rules are a fixed set of named checks.

## In a controller

```pascal
procedure TSignupController.Store;
begin
  if not Validate('name=required|max:50;email=required|email;age=integer|between:13,120') then
    Exit;                                   // 422 already written
  ...
end;
```

`Validate` answers `422` with `{"error":"Validation failed","fields":{"email":"..."}}`
(the same shape as `Invalid`) and returns `False`. Fields are separated by `;`, so a
rule argument cannot contain `;`. Validate **before** `Bind`: the rules see the raw text.

## With a validator object

```pascal
V := TCastaliaValidator.Create;
try
  V.Rule('title', 'required|max:200').Rule('done', 'boolean');
  V.Message('title', 'required', 'please give a title');   // custom text
  if not V.Validate(Input) then ...                        // V.Errors: Field=message lines
finally
  V.Free;
end;
```

`Validate(V)` in a controller takes such an object and writes the 422 for you. Outside
a controller, `ValidateFields(Source, 'a=required;b=email', Errors)` is the one-call form
(it appends to `Errors`).

## Semantics

- A field is **blank** when absent or only whitespace. A blank field fails `required`
  and skips every other rule, so an optional field is just one without `required`.
- Rules run left to right and **stop at the first failure**: one message per field.
- `min`, `max` and `between` compare the **number** if the field also has `integer` or
  `numeric` (anywhere in its rules), otherwise the **length in characters**. Characters,
  not bytes: `café` is 4 on Delphi 7 too.
- Messages do not repeat the field name (`is required`, `must be at least 3 characters`).
  `Message('', 'required', ...)` overrides a rule for every field; a field-specific
  message wins.
- A malformed rule (unknown name, bad argument, empty segment) raises `EValidationError`
  when it is added, so mistakes show up at startup. A rule that fails to parse leaves the
  validator unchanged.

## Rules

| Rule | Passes when |
|------|-------------|
| `required` | present and not blank |
| `integer` | optional `-` and up to 18 digits |
| `numeric` | optional `-`, digits and optional `.digits` |
| `boolean` | `true/false/1/0/yes/no/on/off`, any case |
| `email` | plain ASCII `local@domain.tld` (no quoted local parts, no IDN) |
| `url` | `http://` or `https://`, a valid host and optional port |
| `date` | `yyyy-mm-dd`, a real calendar date (leap years included) |
| `alpha`, `alnum`, `slug`, `uuid`, `hex` | same checks as the [route constraints](router.md#route-constraints) |
| `min:n`, `max:n`, `between:a,b` | number or length, see above |
| `digits:n` | exactly `n` digits |
| `in:a,b,c` / `not_in:a,b,c` | one of / none of the values (exact, case-sensitive) |
| `same:field` / `different:field` | equal to / different from another input field |

`IsEmailAddress`, `IsHttpUrl`, `IsIsoDate` and `CharLength` are public if you need them
on their own.
