# Metrics

`CastaliaMetrics` (phase 8): counters, gauges and histograms with labels, rendered in the
Prometheus text format. `TMemoryMetrics` is thread safe.

```pascal
M := TMemoryMetrics.Create;                    // keep it in an IMetrics variable
M.Count('orders_total', ['status', 'paid']);   // +1; a third argument adds more
M.SetGauge('queue_depth', [], 12);
M.Observe('checkout_seconds', [], 0.35);       // buckets 0.005 ... 10 and +Inf
Text := M.Render;
```

Names are letters, digits, `_` and `:` (label names without `:`, and not starting with `__`);
anything else raises `EMetricsError`, as does using a name as two kinds or a negative counter
delta. Label values are escaped in the output.

**Cardinality.** Each distinct label set is a series kept in memory. After `MaxSeries`
(default 1000) new series are dropped and counted in
`castalia_metrics_dropped_series_total`. Never label with paths, ids or user input.

## In the app

Set `App.Metrics` and every request is counted:

- `http_requests_total{method,status}`
- `http_request_duration_seconds{method}` (histogram)
- `http_requests_in_flight`

`method` is `OTHER` for anything but GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS. There is no
path label.

## The Metrics muse

`muses/metrics` sets `App.Metrics`, registers `IMetrics` in the container (for your own
counters) and serves `GET /metrics`. Install it with `magister muse:install
<castalia>\muses\metrics`. Settings:

    metrics.token=secret      requests need  Authorization: Bearer secret
    metrics.public=true       no check (only if the port is not reachable from outside)
    metrics.path=/metrics

With neither token nor public the muse refuses to load. See `docs/muses.md`.
