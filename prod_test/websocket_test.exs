#!/usr/bin/env elixir

Mix.install([
  {:websocket_client, "~> 1.5"},
  {:jason, "~> 1.4"},
  {:hackney, "~> 1.18"},
  {:uuid, "~> 1.1"}
])

defmodule WebSocketTester do
  @moduledoc """
  Comprehensive WebSocket connection testing for Quiz Show.

  Tests:
  - Connection establishment
  - Message sending/receiving
  - Connection stability under load
  - Reconnection handling
  - Performance metrics
  """

  require Logger
  alias :websocket_client, as: WebSocketClient

  defstruct [
    :test_id,
    :host_url,
    :connection_count,
    :connections,
    :metrics,
    :test_duration,
    :start_time
  ]

  @connection_timeout 10_000
  @test_duration 300_000  # 5 minutes
  @ping_interval 30_000   # 30 seconds

  def run_websocket_test(host_url, connection_count \\ 100) do
    IO.puts """
    🔌 WebSocket Connection Test
    ============================
    Host: #{host_url}
    Connections: #{connection_count}
    Duration: #{@test_duration / 1000} seconds
    ============================
    """

    test_state = %__MODULE__{
      test_id: UUID.uuid4(),
      host_url: host_url,
      connection_count: connection_count,
      connections: %{},
      metrics: init_metrics(),
      test_duration: @test_duration,
      start_time: DateTime.utc_now()
    }

    # Run the test phases
    test_state
    |> establish_connections()
    |> run_connection_stability_test()
    |> test_message_throughput()
    |> test_reconnection_handling()
    |> collect_final_metrics()
    |> cleanup_connections()
  end

  defp init_metrics do
    %{
      connections_attempted: 0,
      connections_established: 0,
      connections_failed: 0,
      messages_sent: 0,
      messages_received: 0,
      reconnections: 0,
      errors: [],
      latencies: [],
      throughput_samples: []
    }
  end

  defp establish_connections(state) do
    IO.puts "📡 Establishing #{state.connection_count} WebSocket connections..."

    # Connect in batches to avoid overwhelming the server
    batch_size = 25
    batches = 1..state.connection_count |> Enum.chunk_every(batch_size)

    {connections, metrics} = Enum.reduce(batches, {%{}, state.metrics}, fn batch, {conn_acc, metrics_acc} ->
      batch_connections = Enum.reduce(batch, conn_acc, fn i, acc ->
        connection_id = "ws_test_#{i}"

        case establish_websocket_connection(state.host_url, connection_id) do
          {:ok, ws_pid, connected_at} ->
            Map.put(acc, connection_id, %{
              ws_pid: ws_pid,
              connected_at: connected_at,
              status: :connected,
              messages_sent: 0,
              messages_received: 0,
              last_ping: nil,
              reconnection_count: 0
            })

          {:error, reason} ->
            Logger.error("Failed to establish connection #{connection_id}: #{inspect(reason)}")
            acc
        end
      end)

      # Update metrics
      batch_established = map_size(batch_connections) - map_size(conn_acc)
      batch_failed = length(batch) - batch_established

      updated_metrics = %{
        metrics_acc |
        connections_attempted: metrics_acc.connections_attempted + length(batch),
        connections_established: metrics_acc.connections_established + batch_established,
        connections_failed: metrics_acc.connections_failed + batch_failed
      }

      IO.puts "✅ Batch completed: #{batch_established}/#{length(batch)} connections established"
      :timer.sleep(2_000) # Pause between batches

      {batch_connections, updated_metrics}
    end)

    success_rate = safe_round((metrics.connections_established / state.connection_count) * 100, 2)
    IO.puts "🎯 Connection phase completed: #{metrics.connections_established}/#{state.connection_count} (#{success_rate}%)"

    %{state | connections: connections, metrics: metrics}
  end

  defp establish_websocket_connection(host_url, connection_id) do
    ws_url = host_url
    |> String.replace("https://", "wss://")
    |> String.replace("http://", "ws://")
    |> Kernel.<>("/live/websocket")

    start_time = System.monotonic_time(:millisecond)

    case WebSocketClient.start_link(ws_url, __MODULE__, %{connection_id: connection_id}, timeout: @connection_timeout) do
      {:ok, ws_pid} ->
        connected_at = System.monotonic_time(:millisecond)
        latency = connected_at - start_time
        {:ok, ws_pid, connected_at}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp run_connection_stability_test(state) do
    IO.puts "⏳ Running connection stability test for #{@test_duration / 1000} seconds..."

    # Start ping/pong monitoring for all connections
    ping_processes = Enum.map(state.connections, fn {conn_id, conn_data} ->
      spawn_link(fn -> ping_loop(conn_id, conn_data.ws_pid, self()) end)
    end)

    # Monitor connections for the test duration
    start_monitoring_time = System.monotonic_time(:millisecond)
    end_time = start_monitoring_time + @test_duration

    final_state = monitor_connections(state, end_time)

    # Stop ping processes
    Enum.each(ping_processes, &Process.exit(&1, :normal))

    IO.puts "✅ Stability test completed"
    final_state
  end

  defp ping_loop(connection_id, ws_pid, parent_pid) do
    if Process.alive?(ws_pid) do
      # Send ping
      case WebSocketClient.send_frame(ws_pid, {:ping, "ping_#{System.monotonic_time()}"}) do
        :ok ->
          send(parent_pid, {:ping_sent, connection_id, System.monotonic_time(:millisecond)})

        {:error, reason} ->
          send(parent_pid, {:ping_failed, connection_id, reason})
      end

      :timer.sleep(@ping_interval)
      ping_loop(connection_id, ws_pid, parent_pid)
    end
  end

  defp monitor_connections(state, end_time) do
    if System.monotonic_time(:millisecond) < end_time do
      receive do
        {:ping_sent, connection_id, timestamp} ->
          updated_connections = update_connection(state.connections, connection_id, :last_ping, timestamp)
          updated_metrics = %{state.metrics | messages_sent: state.metrics.messages_sent + 1}
          monitor_connections(%{state | connections: updated_connections, metrics: updated_metrics}, end_time)

        {:ping_failed, connection_id, reason} ->
          Logger.warn("Ping failed for #{connection_id}: #{inspect(reason)}")
          updated_metrics = %{state.metrics | errors: [reason | state.metrics.errors]}
          monitor_connections(%{state | metrics: updated_metrics}, end_time)

        {:pong_received, connection_id, latency} ->
          updated_metrics = %{
            state.metrics |
            messages_received: state.metrics.messages_received + 1,
            latencies: [latency | state.metrics.latencies]
          }
          monitor_connections(%{state | metrics: updated_metrics}, end_time)

      after
        5_000 ->
          # Check connection health every 5 seconds
          alive_connections = count_alive_connections(state.connections)
          IO.puts "💓 Health check: #{alive_connections}/#{map_size(state.connections)} connections alive"
          monitor_connections(state, end_time)
      end
    else
      state
    end
  end

  defp test_message_throughput(state) do
    IO.puts "🚀 Testing message throughput..."

    # Send burst of messages to test throughput
    message_count = 100
    test_message = Jason.encode!(%{
      event: "test_message",
      payload: %{
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
        data: String.duplicate("x", 1000)  # 1KB message
      }
    })

    start_time = System.monotonic_time(:millisecond)

    sent_count = Enum.reduce(state.connections, 0, fn {_conn_id, conn_data}, acc ->
      case WebSocketClient.send_frame(conn_data.ws_pid, {:text, test_message}) do
        :ok -> acc + 1
        {:error, _reason} -> acc
      end
    end)

    end_time = System.monotonic_time(:millisecond)
    duration_ms = end_time - start_time

    throughput = safe_round((sent_count / duration_ms) * 1000, 2)  # messages per second
    IO.puts "📊 Throughput test: #{sent_count} messages sent in #{duration_ms}ms (#{throughput} msg/sec)"

    updated_metrics = %{
      state.metrics |
      messages_sent: state.metrics.messages_sent + sent_count,
      throughput_samples: [throughput | state.metrics.throughput_samples]
    }

    %{state | metrics: updated_metrics}
  end

  defp test_reconnection_handling(state) do
    IO.puts "🔄 Testing reconnection handling..."

    # Simulate connection failures by closing random connections
    test_connections = state.connections |> Enum.take(10)  # Test with 10 connections

    Enum.each(test_connections, fn {conn_id, conn_data} ->
      IO.puts "🔌 Simulating disconnect for #{conn_id}"
      WebSocketClient.close(conn_data.ws_pid)

      # Attempt reconnection
      :timer.sleep(1_000)

      case establish_websocket_connection(state.host_url, "#{conn_id}_reconnect") do
        {:ok, new_ws_pid, _connected_at} ->
          IO.puts "✅ Reconnection successful for #{conn_id}"

        {:error, reason} ->
          IO.puts "❌ Reconnection failed for #{conn_id}: #{inspect(reason)}"
      end
    end)

    updated_metrics = %{state.metrics | reconnections: length(test_connections)}
    %{state | metrics: updated_metrics}
  end

  defp collect_final_metrics(state) do
    test_duration = DateTime.diff(DateTime.utc_now(), state.start_time, :second)
    alive_connections = count_alive_connections(state.connections)

    avg_latency = if length(state.metrics.latencies) > 0 do
      safe_round(Enum.sum(state.metrics.latencies) / length(state.metrics.latencies), 2)
    else
      0
    end

    avg_throughput = if length(state.metrics.throughput_samples) > 0 do
      safe_round(Enum.sum(state.metrics.throughput_samples) / length(state.metrics.throughput_samples), 2)
    else
      0
    end

    IO.puts """

    📊 WEBSOCKET TEST RESULTS
    =========================
    Test Duration: #{test_duration} seconds

    Connection Metrics:
    - Total Attempted: #{state.metrics.connections_attempted}
    - Successfully Established: #{state.metrics.connections_established}
    - Failed: #{state.metrics.connections_failed}
    - Success Rate: #{safe_round((state.metrics.connections_established / state.metrics.connections_attempted) * 100, 2)}%
    - Still Alive: #{alive_connections}/#{map_size(state.connections)}

    Message Metrics:
    - Messages Sent: #{state.metrics.messages_sent}
    - Messages Received: #{state.metrics.messages_received}
    - Average Latency: #{avg_latency}ms
    - Average Throughput: #{avg_throughput} msg/sec

    Reliability:
    - Reconnection Tests: #{state.metrics.reconnections}
    - Total Errors: #{length(state.metrics.errors)}
    """

    state
  end

  defp cleanup_connections(state) do
    IO.puts "🧹 Cleaning up WebSocket connections..."

    cleanup_count = Enum.reduce(state.connections, 0, fn {_conn_id, conn_data}, acc ->
      case WebSocketClient.close(conn_data.ws_pid) do
        :ok -> acc + 1
        _ -> acc
      end
    end)

    IO.puts "✅ Cleaned up #{cleanup_count} connections"
    state
  end

  # Helper functions
  defp safe_round(value, precision) when is_float(value) do
    Float.round(value, precision)
  end

  defp safe_round(value, _precision) when is_integer(value) do
    value
  end

  defp safe_round(value, precision) do
    # Convert to float and round
    value
    |> to_float()
    |> Float.round(precision)
  end

  defp to_float(value) when is_integer(value), do: value * 1.0
  defp to_float(value) when is_float(value), do: value
  defp to_float(_), do: 0.0

  defp update_connection(connections, connection_id, key, value) do
    case Map.get(connections, connection_id) do
      nil -> connections
      conn_data -> Map.put(connections, connection_id, Map.put(conn_data, key, value))
    end
  end

  defp count_alive_connections(connections) do
    Enum.count(connections, fn {_id, conn_data} ->
      Process.alive?(conn_data.ws_pid)
    end)
  end

  # WebSocket client callbacks
  def init(state) do
    {:ok, state}
  end

  def onconnect(_ws_req, state) do
    {:ok, state}
  end

  def ondisconnect({:remote, :closed}, state) do
    {:ok, state}
  end

  def websocket_handle({:pong, data}, _conn_state, state) do
    # Calculate latency from pong response
    case Integer.parse(String.replace(data, "ping_", "")) do
      {ping_time, ""} ->
        latency = System.monotonic_time(:millisecond) - ping_time
        send(self(), {:pong_received, state.connection_id, latency})

      _ ->
        :ok
    end

    {:ok, state}
  end

  def websocket_handle({:text, _message}, _conn_state, state) do
    send(self(), {:message_received, state.connection_id})
    {:ok, state}
  end

  def websocket_handle(_frame, _conn_state, state) do
    {:ok, state}
  end

  def websocket_info(_info, _conn_state, state) do
    {:ok, state}
  end

  def websocket_terminate(_reason, _conn_state, _state) do
    :ok
  end
end

# Run WebSocket test
[host_url | rest] = System.argv()
host_url = host_url || "https://quiz-show.fly.dev"

connection_count = case rest do
  [count_str | _] ->
    case Integer.parse(count_str) do
      {count, ""} -> count
      _ -> 100
    end
  [] ->
    100
end

WebSocketTester.run_websocket_test(host_url, connection_count)