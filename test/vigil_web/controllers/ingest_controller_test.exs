defmodule VigilWeb.IngestControllerTest do
  use VigilWeb.ConnCase, async: false

  # The back-pressure test fills a suspended process's mailbox on purpose, so the
  # stream logs an unexpected message for each one when it resumes. Expected here.
  @moduletag capture_log: true

  alias Ecto.Adapters.SQL.Sandbox

  setup do
    Sandbox.mode(Vigil.Repo, {:shared, self()})
    :ok
  end

  defp device, do: "device-#{System.unique_integer([:positive])}"

  test "accepts a sample and counts it on the stream", %{conn: conn} do
    id = device()

    conn = post(conn, "/api/ingest", %{device_id: id, metric: "temperature", value: 21.5})
    assert json_response(conn, 202) == %{"status" => "accepted"}

    stats = Vigil.Ingest.stats(id, "temperature")
    assert stats.count == 1
    assert stats.last_value == 21.5
  end

  test "accepts a sample with an explicit timestamp", %{conn: conn} do
    id = device()
    at = DateTime.utc_now() |> DateTime.add(-30, :second) |> DateTime.to_iso8601()

    conn = post(conn, "/api/ingest", %{device_id: id, metric: "pressure", value: 3, at: at})
    assert json_response(conn, 202)

    assert Vigil.Ingest.stats(id, "pressure").last_seen_at ==
             DateTime.from_iso8601(at) |> elem(1) |> DateTime.truncate(:microsecond)
  end

  test "refuses a sample with no device", %{conn: conn} do
    conn = post(conn, "/api/ingest", %{metric: "temperature", value: 21.5})
    body = json_response(conn, 422)
    assert body["error"] == "invalid_request"
    assert body["field"] == "device_id"
  end

  test "refuses a value that is not a number", %{conn: conn} do
    conn = post(conn, "/api/ingest", %{device_id: device(), metric: "temperature", value: "hot"})
    assert json_response(conn, 422)["field"] == "value"
  end

  test "answers 429 for a stream that is shedding load, and other devices are unaffected", %{
    conn: conn
  } do
    busy = device()
    quiet = device()
    key = {busy, "temperature"}

    # A stream with a limit of one, suspended so its mailbox really does fill.
    # Suspending is how a slow consumer is simulated without a sleep race.
    {:ok, pid} =
      DynamicSupervisor.start_child(
        Vigil.Ingest.StreamSupervisor,
        {Vigil.Ingest.Stream, %{key: key, max_queue: 1}}
      )

    :ok = :sys.suspend(pid)

    for value <- 1..10,
        do: Process.send(pid, {:sample, %{value: value, at: DateTime.utc_now()}}, [])

    # The busy device is told to back off.
    busy_conn = post(conn, "/api/ingest", %{device_id: busy, metric: "temperature", value: 1})
    assert json_response(busy_conn, 429)["error"] == "overloaded"
    assert get_resp_header(busy_conn, "retry-after") == ["1"]

    # The quiet device is a different process, so its sample still lands.
    quiet_conn = post(conn, "/api/ingest", %{device_id: quiet, metric: "temperature", value: 1})
    assert json_response(quiet_conn, 202)

    :ok = :sys.resume(pid)
  end

  test "lists the streams that are running", %{conn: conn} do
    id = device()
    post(conn, "/api/ingest", %{device_id: id, metric: "temperature", value: 1})

    conn = get(conn, "/api/streams")
    streams = json_response(conn, 200)["streams"]
    assert Enum.any?(streams, &(&1["device_id"] == id and &1["metric"] == "temperature"))
  end
end
