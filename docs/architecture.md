# Architecture

## The tree

```
Vigil.Supervisor  rest_for_one
│
├── VigilWeb.Telemetry
├── Vigil.Repo
├── DNSCluster
├── Phoenix.PubSub
│
├── Vigil.Ingest.Registry              unique keys: {device_id, metric} -> pid
├── Vigil.Alerts.RuleCache             ETS table :vigil_alert_rules, owned here
├── Vigil.Ingest.StreamSupervisor      DynamicSupervisor, one_for_one
│   ├── Vigil.Ingest.Stream  {pump-01, temperature}
│   ├── Vigil.Ingest.Stream  {pump-01, pressure}
│   └── ...
├── Vigil.Alerts.TaskSupervisor        notifier calls
└── VigilWeb.Endpoint
```

`rest_for_one` is chosen over `one_for_one` because the children have a start
dependency: the registry before the cache, the cache before the streams. If the
cache dies, everything after it is restarted in order and the streams come back
with rules loaded. Under `one_for_one` the streams would survive with a dead
cache behind them, which is the one failure that silently loses alerts.

## A sample's path

1. `POST /api/ingest` validates the body: `device_id` and `metric` non-empty
   strings, `value` a number, `at` optional.
2. `Vigil.Ingest.ingest/4` looks the stream up in the registry. If it is absent,
   a `DynamicSupervisor` child is started; a race to start the same stream twice
   resolves through the registry's unique key, and the loser gets the winner's
   pid.
3. The queue limit comes back with the pid, as the registry value.
4. `Stream.push/3` checks the process's message queue length against the limit
   and either sends the sample or returns `{:error, :overloaded}`.
5. Inside the stream: append to the window (120 samples), bump the counters,
   record last value and time, evaluate every cached rule for that metric.
6. A rule that is broken and was not broken arms a timer for `for_seconds`; at
   zero seconds it fires immediately. A rule that is no longer broken disarms its
   timer and resolves.
7. `Vigil.Alerts.emit/3` inserts the alert row, broadcasts on `alerts`, and
   starts a task under `TaskSupervisor` for notification. `resolve/2` does the
   same for the resolved row.

The dashboard is a LiveView. It polls the streams once a second, because their
counters live in their own processes and there is nothing to subscribe to, and it
subscribes to `alerts` for the alert table, so a firing alert appears as it
happens rather than on the next tick.

## Failure modes

| What dies | What happens | What is lost |
| --- | --- | --- |
| A stream | DynamicSupervisor starts a new one, clean window | That stream's in-memory window and timers |
| The rule cache | `rest_for_one` restarts cache and all streams | All in-memory windows; rules reload from PostgreSQL |
| The registry | Cache and streams restart | All in-memory windows |
| A notifier task | Task dies, logged | That one notification |
| PostgreSQL | Alerts cannot be written; the stream logs and continues measuring | Alert rows until the database returns |

The last row is a deliberate choice: ingest keeps working when the database does
not, and the failure shows up in the log rather than as back-pressure on devices.

## Configuration

| Key | Default | Meaning |
| --- | --- | --- |
| `config :vigil, Vigil.Alerts, :notifiers` | `[Vigil.Alerts.Notifier.Log]` | Called for every alert, in a task |
| `Vigil.Ingest.Stream` window | 120 samples | Compiled in; the window is not configurable at runtime |
| `Vigil.Ingest.Stream` queue limit | 500 | Per-stream; a stream started with a different limit carries it in the registry |
