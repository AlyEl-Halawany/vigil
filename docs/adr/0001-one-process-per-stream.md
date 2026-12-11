# 1. One process per (device, metric) stream

## Context

Telemetry arrives per device per metric. Samples for one series have to stay in
order; samples for different series have nothing to do with each other. The
service also has to keep working when one device floods it or one stream falls
behind.

## Decision

Each `(device_id, metric)` pair gets a `GenServer`, started on demand under a
`DynamicSupervisor` and found through a `Registry` with unique keys. The recent
window, counters and breach timers live inside that process.

## Consequences

- Ordering within a series is free: a process handles one message at a time.
- No lock and no shared row on the ingest path, so one device cannot slow another.
- A crashed stream costs only its own in-memory window, which is data it would
  have dropped within a minute anyway.
- Process count scales with the number of series, not with traffic. Ten thousand
  series is ten thousand processes, which is ordinary for the BEAM and would not
  be for an OS thread per stream.
- Stream state is not shared, so a second node would need per-device routing.
  That is the cost, and it is written down in the README rather than hidden.
