# 2. Rules in ETS, loaded above the streams

## Context

Every sample is evaluated against the rules for its metric. That is the hottest
path in the service, and the rules change rarely.

## Decision

Rules are rows in PostgreSQL, cached in an ETS table owned by
`Vigil.Alerts.RuleCache`. The cache loads at start-up and reloads when a rule
changes. The supervisor uses `rest_for_one` with the cache ordered before the
stream supervisor.

## Consequences

- Evaluating a sample costs no query: one ETS lookup per metric.
- A rule change is a single `GenServer.call` to reload, not a cache invalidation
  protocol.
- If the cache dies, the streams are restarted behind it. That sounds expensive
  and is the point: a stream running with no rules would silently stop alerting,
  and a restart with a clean window is the cheaper failure.
- The cache is a single writer, so a rule change during a reload is either in the
  old set or the new one, never half of each.
- Rules are never only in memory. A restart is a reload, not a loss.
