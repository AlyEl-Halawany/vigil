# 3. Alerts are two rows and delivery is off the ingest path

## Context

An alert has a life: it starts firing, and later it resolves. Something has to be
delivered to a human or a pager, and delivery is the slowest, least reliable
thing in the system.

## Decision

Firing inserts a row with `state: "firing"` and `fired_at`. Resolving inserts
another row with `state: "resolved"` and `resolved_at`. Both are broadcast on the
`alerts` PubSub topic. Notification is a task under `Vigil.Alerts.TaskSupervisor`
that calls every configured notifier; a notifier that raises is logged and the
next one still runs.

## Consequences

- The incident history is the rows in order, not a mutable flag whose meaning
  depends on when you looked.
- Two rows per incident instead of one, and queries have to pair them. That is the
  price of keeping the history.
- A slow pager cannot stall ingest, because the stream never waits for delivery.
- A failed notification is logged, not retried. Retrying into a queue that grows
  while nobody watches is worse than a log line and a dashboard that still shows
  the alert firing.
- Notifiers are a behaviour, so swapping the log implementation for a real one is
  a config change.
- Breach state lives in the stream process, so a crashed stream loses it: a device
  still in breach after a restart produces a second firing row for one incident.
  Keeping that state in the database instead would mean a write on every sample.
