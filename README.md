# Vigil

Real-time telemetry ingest and alerting for fleets of devices. Devices push
samples over HTTP; each `(device_id, metric)` stream gets its own process that
keeps a recent window, evaluates alert rules against it, and fires or resolves
alerts. A LiveView dashboard shows what is streaming and what is on fire.

![The dashboard with eight live streams, firing and resolved alerts, and the rule table](docs/dashboard.png)

The screenshot is the real dashboard in a browser against the dev server: nine
streams across four devices (temperature and pressure everywhere, battery on
one), three alerts firing and one that fired and resolved when its reading came
back inside the threshold, and the rule table the page edits.

## What is here

```
lib/vigil/ingest.ex              entry point: find or start a stream, push a sample
lib/vigil/ingest/stream.ex       one process per (device, metric)
lib/vigil/alerts.ex              fire and resolve, broadcast, dispatch notifications
lib/vigil/alerts/rule.ex         rule schema and its allowed comparators and severities
lib/vigil/alerts/rule_cache.ex   rules in ETS, loaded at boot, reloaded on change
lib/vigil/alerts/notifier.ex     the notification seam, plus a log notifier
lib/vigil_web/live/              the dashboard
lib/vigil_web/controllers/       the ingest API
```

## Running it

PostgreSQL is the only dependency.

```sh
mix deps.get
mix ecto.create && mix ecto.migrate
mix assets.build
mix phx.server
```

`config/dev.exs` points at PostgreSQL on port 5433, which is the instance this
was developed against. Override with `DATABASE_URL` or edit the port.

Push a sample and watch the dashboard:

```sh
curl -X POST localhost:4000/api/ingest \
  -H 'content-type: application/json' \
  -d '{"device_id":"pump-01","metric":"temperature","value":31.4}'
```

### The API

`POST /api/ingest` takes one sample:

```json
{"device_id": "pump-01", "metric": "temperature", "value": 31.4, "at": "2026-12-11T10:00:00Z"}
```

`at` is optional and defaults to now. Answers:

| Status | Meaning |
| --- | --- |
| 202 | the stream took the sample |
| 429 | that stream is over its queue limit and is shedding load; retry after the `retry-after` header |
| 422 | the body is missing a field or `value` is not a number |
| 500 | the sample could not be handed to the stream |

`GET /api/streams` lists the streams currently running with their counters.

### Rules

A rule is a metric, a comparator (`gt`, `gte`, `lt`, `lte`), a threshold, a
`for_seconds` window, a severity (`info`, `warning`, `critical`) and an enabled
flag. Rules are rows in PostgreSQL, edited on the dashboard. A rule with
`for_seconds: 0` fires on the first sample that breaks it; any other value fires
only after the breach has held that long, and resolves when a sample comes back
inside the threshold.

## Why it is built this way

This section is the argument, because the process design is the work. A version
of this service that kept streams in a table and guarded them with a lock would
pass the same tests and be a different, worse program.

### One process per stream

The unit that has to be ordered is one device's series for one metric. Two
samples from the same device must not be reordered; samples from two devices
have nothing to do with each other. Putting each stream in its own process makes
that exactly true by construction: a process handles its mailbox one message at
a time, so ordering within a stream needs no code, and there is no shared state
between streams to coordinate.

Everything about a stream lives in that process: the window of the last 120
samples, the running count, the last value and time, and the breach timers for
each rule. That state is not in a table and not in ETS, which is what makes a
crash cheap. If a stream dies, its supervisor starts a new one with a clean
window, and the only thing the fleet notices is that one series lost a minute of
history it would have discarded anyway.

Raw samples are deliberately in memory. They are high volume and worthless after
a minute; what has to survive a restart is the rules and the alerts, and those
are in PostgreSQL. Keeping the window in a process is what makes ingest cost no
database writes at all on the hot path.

### Back-pressure that is real

A stream has a mailbox limit, default 500. `Vigil.Ingest.ingest/4` reads that
limit from the registry value and checks the process's queue length before
pushing. If the stream is behind, the caller gets `{:error, :overloaded}` and the
API answers 429 for that device.

The limit travels in the registry value rather than being asked of the process
for a specific reason: a call to read the limit is a second message, so every
push would be two round trips and the mailbox could never fill. The check would
be dead code that looks correct. Carrying the limit with the process handle is
what makes the 429 reachable, and there is a test that suspends a stream, fills
its mailbox, and proves both the 429 and that a second device is unaffected.

The alternative, a shared queue in front of the streams, turns one slow device
into an outage for every device, because the queue is the only thing callers
touch. Per-stream limits make the blast radius one device.

### Supervision

The tree is `rest_for_one`:

```
Vigil.Supervisor (rest_for_one)
├── VigilWeb.Telemetry
├── Vigil.Repo
├── DNSCluster
├── Phoenix.PubSub
├── Vigil.Ingest.Registry          unique keys, the stream's address
├── Vigil.Alerts.RuleCache         rules in ETS, loaded before any stream exists
├── Vigil.Ingest.StreamSupervisor  DynamicSupervisor, one child per stream
├── Vigil.Alerts.TaskSupervisor    notification work
└── VigilWeb.Endpoint
```

Order is load-bearing. The registry starts before the cache, the cache before the
streams, because a stream that evaluates a sample against an empty rule set
silently drops alerts. Under `rest_for_one`, a crashed cache takes the streams
down with it and restarts them in order, so the streams never run without rules.
A crashed stream takes only itself down, because the streams sit under a
`one_for_one` dynamic supervisor.

Streams are `restart: :transient`: they restart on a crash and are not restarted
after a normal shutdown, so a drained stream stays drained.

Notification work runs under its own `Task.Supervisor`. A notifier that is slow,
down or raising cannot hold up the stream that detected the breach, and one
notifier raising does not stop the next one. That is the whole reason delivery
is a separate task instead of a call inside `Alerts.emit/3`.

### Alerts are two rows, not a flag

Firing writes a row with `state: "firing"` and `fired_at`; resolving writes
another with `state: "resolved"` and `resolved_at`. The history of an incident is
therefore the rows themselves, in order, rather than a boolean that someone has
to have been watching to interpret. Both are broadcast on the `alerts` PubSub
topic, so the dashboard updates without polling.

### Why not Go with a mutex

You can write this in Go: a map of stream structs behind a `sync.Mutex`, a
goroutine per stream with a channel, a supervisor that restarts goroutines. The
reason this is Elixir is not the language, it is what the runtime already gives
you and what you would have to write yourself in Go:

- A process per stream with its own mailbox is a language primitive. In Go, a
  bounded queue per stream plus a non-blocking send is code you write and test.
- Isolation on crash is a supervisor strategy, and the restart order relative to
  the rule cache is declared, not encoded in `main`.
- The registry is a runtime service with unique keys. In Go, a `map` plus a lock
  plus removal on death plus the race where a dead stream's entry is still there.
- Broadcast to the UI is `Phoenix.PubSub`; in Go it is a hub goroutine with its
  own slow-consumer problem.

None of that is impossible in Go. It is a few hundred lines of concurrency
plumbing whose bugs are the ones that only appear under load, and this service is
exactly the kind of thing where those bugs are the product. Choosing the runtime
that has the primitives is the design decision, and the rest of this document is
what that decision bought.

## Tests

```sh
mix test
```

27 tests. They cover the ingest path (accepted, per-device 429 with a suspended
stream and a second device unaffected, 422 for a non-number), stream behaviour
(windowing, counters, breach timing including a zero-second window), rule cache
(loads at boot, reloads on change, survives being killed, and keeps its rules
when a reload's query fails), alerts (fire, resolve,
state transitions), notification delivery (every notifier sees it, a raising one
does not stop the next), and the dashboard (empty page, adding a rule, toggling
one, a broadcast alert appearing).

The suite needs a PostgreSQL database; `config/test.exs` uses port 5433 in this
environment for the same reason as dev.

## Not verified here

Stated plainly rather than implied:

- `docker-compose.yml` and the `Dockerfile` are authored but **were not run** in
  the environment this was built in. The compose file starts PostgreSQL and the
  app; the Dockerfile builds a release. Treat both as a starting point that has
  not been exercised.
- There is no authentication on the API or the dashboard. This is a single-tenant
  internal service as written.
- One node. Streams are in-memory processes, so a second node would need sticky
  routing per device or a shared stream assignment; nothing here does that.
- No retention policy on `alerts`; the table grows. A real deployment would
  partition or prune it.

## Limits that are design decisions, not gaps

- **Rules are per metric, not per device.** `temperature gt 30` applies to every
  device reporting temperature. Per-device rules would need a device column on
  the rule and a second index on the cache; that is a small change and it is not
  in, because a fleet-wide threshold is what the service was asked to do.
- **A stream restart resets breach state.** A device that is still in breach when
  its stream crashes fires a new alert row when the new stream sees the next
  sample. Two rows for one incident is the cost of keeping the window in the
  process rather than in the database, and it is the right trade: the alternative
  is a write on every sample.

## Licence

MIT.
