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
- A reload reads the new set before it clears the old one, so a database failure
  during a reload leaves the previous rules in place. Stale rules are better than
  none: a stream with no rules stops alerting without saying so. The swap itself
  is a clear and refill rather than an atomic exchange, so a reader can observe an
  empty set for the length of one ETS insert loop. That is a microsecond window on
  a path that only runs when a rule changes, and it is written down here rather
  than described as atomic because it is not.
- Rules are never only in memory. A restart is a reload, not a loss.
