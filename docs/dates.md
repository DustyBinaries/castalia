# Dates and times (`CastaliaDates`)

One small unit for the date and time conversions the framework needs, so no unit carries its
own copy. Everything is **UTC**: a `TDateTime` named `...Utc`, or Unix seconds, is UTC. Delphi's
`Now` (local time) is only for display.

```pascal
uses CastaliaDates;

Now := UtcNow;                              // TDateTime, UTC, with milliseconds
Secs := UnixNow;                            // Int64 Unix seconds
Res.SetHeader('Expires', HttpDate(UtcNow + 1));        // 'Fri, 04 Dec 2026 14:18:18 GMT'
Stamp := FormatIso8601Utc(UtcNow);          // '2026-12-03T14:18:18Z'
if TryParseIso8601('2026-12-03T14:18:18+02:00', D) then ...   // D is 12:18:18 UTC
```

| Function | Does |
|----------|------|
| `UtcNow`, `UnixNow` | current UTC time as `TDateTime` / Unix seconds |
| `DateTimeToUnix`, `UnixToDateTime`, `UnixEpoch` | conversions (`UnixEpoch` = 25569) |
| `HttpDate(Utc)` | RFC 7231 date for `Last-Modified`, `Expires`, `Date` |
| `TryParseHttpDate(text, Utc)` | parses that format only; the obsolete RFC 850 and asctime forms are refused, as are wrong months, days, times and any extra text |
| `FormatIso8601Utc(Utc)` | `yyyy-mm-ddThh:nn:ssZ`, fractions cut |
| `TryParseIso8601(text, Utc)` | `yyyy-mm-dd`, or date plus `T` or space and `hh:nn[:ss[.fff]]`, then optional `Z` or `+hh:nn`, `-hh:nn`, `+hhnn`, `+hh`; converted to UTC; no zone means UTC |

The parsers return `False` (and set the result to 0) instead of raising.

Limits: dates before 1899-12-30 are not supported (a negative `TDateTime` stores its time of day
with the opposite sign, so `Date + Time` breaks), and there are no leap seconds (`:60` is
refused). `Validation`'s `date` rule (`yyyy-mm-dd`) keeps its own check.

Used by `CastaliaLog` (timestamps), `CastaliaQueue` (job times) and `CastaliaStatic`
(`Last-Modified`, `If-Modified-Since`). Tests: `TestCastaliaDates`.
