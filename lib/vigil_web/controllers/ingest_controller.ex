defmodule VigilWeb.IngestController do
  @moduledoc """
  The telemetry ingest endpoint.

  A sample is one JSON object. The endpoint answers 202 when the stream took it
  and 429 when that stream is shedding load, which is a per-device answer: one
  device falling behind does not stop another device's samples, because they are
  different processes.
  """

  use VigilWeb, :controller

  require Logger

  alias Vigil.Ingest

  def create(conn, params) do
    with {:ok, device_id, metric, value, at} <- validate(params) do
      case Ingest.ingest(device_id, metric, value, at) do
        :ok ->
          conn
          |> put_status(:accepted)
          |> json(%{status: "accepted"})

        {:error, :overloaded} ->
          conn
          |> put_resp_header("retry-after", "1")
          |> put_status(:too_many_requests)
          |> json(%{
            error: "overloaded",
            message: "This stream is behind. Retry with backoff; other devices are unaffected."
          })

        {:error, reason} ->
          Logger.error("ingest failed: #{inspect(reason)}")

          conn
          |> put_status(:internal_server_error)
          |> json(%{error: "internal"})
      end
    else
      {:error, field, message} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "invalid_request", field: field, message: message})
    end
  end

  def streams(conn, _params) do
    streams =
      Ingest.streams()
      |> Enum.map(fn {device_id, metric} ->
        case Ingest.stats(device_id, metric) do
          :error ->
            %{device_id: device_id, metric: metric, running: false}

          stats ->
            %{
              device_id: device_id,
              metric: metric,
              running: true,
              count: stats.count,
              dropped: stats.dropped,
              last_value: stats.last_value,
              last_seen_at: stats.last_seen_at
            }
        end
      end)

    json(conn, %{streams: streams})
  end

  defp validate(params) do
    with {:ok, device_id} <- string_param(params, "device_id"),
         {:ok, metric} <- string_param(params, "metric"),
         {:ok, value} <- number_param(params, "value"),
         {:ok, at} <- timestamp_param(params, "at") do
      {:ok, device_id, metric, value, at}
    end
  end

  defp string_param(params, key) do
    case Map.get(params, key) do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, key, "#{key} is required"}
    end
  end

  defp number_param(params, key) do
    case Map.get(params, key) do
      value when is_number(value) ->
        {:ok, value}

      value when is_binary(value) ->
        case Float.parse(value) do
          {parsed, ""} -> {:ok, parsed}
          _ -> {:error, key, "#{key} must be a number"}
        end

      _ ->
        {:error, key, "#{key} is required"}
    end
  end

  # `at` is optional: a device that has a clock sends it, one that does not gets
  # the server's arrival time.
  defp timestamp_param(params, key) do
    case Map.get(params, key) do
      nil ->
        {:ok, DateTime.utc_now()}

      value when is_binary(value) ->
        case DateTime.from_iso8601(value) do
          {:ok, parsed, _offset} -> {:ok, parsed}
          _ -> {:error, key, "#{key} must be an ISO 8601 timestamp"}
        end

      _ ->
        {:error, key, "#{key} must be an ISO 8601 timestamp"}
    end
  end
end
