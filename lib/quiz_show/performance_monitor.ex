defmodule QuizShow.PerformanceMonitor do
  @moduledoc """
  Performance monitoring and optimization module for handling 500+ concurrent users.
  Monitors system metrics, connection health, and provids load balancing.
  """

  use GenServer
  require Logger

  # 5 seconds
  @monitor_interval 5000
  # 30 seconds
  @connection_timeout 30000
  @max_concurrent_users 500
  # 80% memory usage
  @memory_warning_threshold 0.8
  # 80% CPU usage
  @cpu_warning_threshold 0.8

  defstruct [
    :active_connections,
    :connection_stats,
    :system_metrics,
    :performance_alerts,
    :load_balancing_enabled,
    :throttling_enabled,
    :last_cleanup
  ]

  ## Client API

  @doc """
  Start the performance monitor.
  """
  def start_link(_opts) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  @doc """
  Register a new connection.
  """
  def register_connection(connection_id, user_type, game_id) do
    GenServer.cast(__MODULE__, {:register_connection, connection_id, user_type, game_id})
  end

  @doc """
  Unregister a connection.
  """
  def unregister_connection(connection_id) do
    GenServer.cast(__MODULE__, {:unregister_connection, connection_id})
  end

  @doc """
  Update connection activity.
  """
  def update_connection_activity(connection_id, activity_type, metadata \\ %{}) do
    GenServer.cast(__MODULE__, {:update_activity, connection_id, activity_type, metadata})
  end

  @doc """
  Get current system metrics.
  """
  def get_system_metrics do
    GenServer.call(__MODULE__, :get_system_metrics)
  end

  @doc """
  Get connection statistics.
  """
  def get_connection_stats do
    GenServer.call(__MODULE__, :get_connection_stats)
  end

  @doc """
  Check if system can handle new connections.
  """
  def can_accept_connection? do
    GenServer.call(__MODULE__, :can_accept_connection)
  end

  @doc """
  Get performance alerts.
  """
  def get_performance_alerts do
    GenServer.call(__MODULE__, :get_performance_alerts)
  end

  @doc """
  Enable or disable load balancing.
  """
  def set_load_balancing(enabled) do
    GenServer.cast(__MODULE__, {:set_load_balancing, enabled})
  end

  @doc """
  Enable or disable connection throttling.
  """
  def set_throttling(enabled) do
    GenServer.cast(__MODULE__, {:set_throttling, enabled})
  end

  ## GenServer Callbacks

  @impl true
  def init(_) do
    # Logger.info("Starting performance monitor")

    state = %__MODULE__{
      active_connections: %{},
      connection_stats: initialize_connection_stats(),
      system_metrics: %{},
      performance_alerts: [],
      load_balancing_enabled: true,
      throttling_enabled: false,
      last_cleanup: DateTime.utc_now()
    }

    # Start monitoring
    schedule_monitoring()
    schedule_cleanup()

    {:ok, state}
  end

  @impl true
  def handle_call(:get_system_metrics, _from, state) do
    {:reply, {:ok, state.system_metrics}, state}
  end

  @impl true
  def handle_call(:get_connection_stats, _from, state) do
    {:reply, {:ok, state.connection_stats}, state}
  end

  @impl true
  def handle_call(:can_accept_connection, _from, state) do
    total_connections = map_size(state.active_connections)

    can_accept =
      cond do
        total_connections >= @max_concurrent_users ->
          false

        state.throttling_enabled and high_system_load?(state.system_metrics) ->
          false

        true ->
          true
      end

    {:reply, can_accept, state}
  end

  @impl true
  def handle_call(:get_performance_alerts, _from, state) do
    {:reply, {:ok, state.performance_alerts}, state}
  end

  @impl true
  def handle_cast({:register_connection, connection_id, user_type, game_id}, state) do
    connection_info = %{
      connection_id: connection_id,
      user_type: user_type,
      game_id: game_id,
      connected_at: DateTime.utc_now(),
      last_activity: DateTime.utc_now(),
      message_count: 0,
      bytes_sent: 0,
      bytes_received: 0
    }

    new_connections = Map.put(state.active_connections, connection_id, connection_info)
    new_stats = update_connection_stats(state.connection_stats, :connection_added, user_type)

    Logger.debug("Registered connection #{connection_id} (#{user_type}) for game #{game_id}")

    {:noreply, %{state | active_connections: new_connections, connection_stats: new_stats}}
  end

  @impl true
  def handle_cast({:unregister_connection, connection_id}, state) do
    case Map.get(state.active_connections, connection_id) do
      nil ->
        {:noreply, state}

      connection_info ->
        new_connections = Map.delete(state.active_connections, connection_id)

        new_stats =
          update_connection_stats(
            state.connection_stats,
            :connection_removed,
            connection_info.user_type
          )

        # Calculate connection duration for stats
        duration = DateTime.diff(DateTime.utc_now(), connection_info.connected_at, :second)
        updated_stats = update_connection_duration_stats(new_stats, duration)

        Logger.debug("Unregistered connection #{connection_id}")

        {:noreply,
         %{state | active_connections: new_connections, connection_stats: updated_stats}}
    end
  end

  @impl true
  def handle_cast({:update_activity, connection_id, activity_type, metadata}, state) do
    case Map.get(state.active_connections, connection_id) do
      nil ->
        {:noreply, state}

      connection_info ->
        updated_info = update_connection_activity_func(connection_info, activity_type, metadata)
        new_connections = Map.put(state.active_connections, connection_id, updated_info)

        {:noreply, %{state | active_connections: new_connections}}
    end
  end

  @impl true
  def handle_cast({:set_load_balancing, enabled}, state) do
    # Logger.info("Load balancing #{if enabled, do: "enabled", else: "disabled"}")
    {:noreply, %{state | load_balancing_enabled: enabled}}
  end

  @impl true
  def handle_cast({:set_throttling, enabled}, state) do
    # Logger.info("Connection throttling #{if enabled, do: "enabled", else: "disabled"}")
    {:noreply, %{state | throttling_enabled: enabled}}
  end

  @impl true
  def handle_info(:monitor_system, state) do
    # Collect system metrics
    new_metrics = collect_system_metrics()

    # Check for performance issues
    new_alerts = check_performance_alerts(new_metrics, state.active_connections)

    # Update connection statistics
    updated_stats =
      update_realtime_connection_stats(state.connection_stats, state.active_connections)

    new_state = %{
      state
      | system_metrics: new_metrics,
        performance_alerts: new_alerts,
        connection_stats: updated_stats
    }

    # Broadcast metrics if there are subscribers
    broadcast_metrics_update(new_metrics, updated_stats, new_alerts)

    # Handle automatic throttling if needed
    new_state = handle_automatic_throttling(new_state)

    schedule_monitoring()
    {:noreply, new_state}
  end

  @impl true
  def handle_info(:cleanup_connections, state) do
    # Clean up stale connections
    cutoff_time = DateTime.add(DateTime.utc_now(), -@connection_timeout, :millisecond)

    {active_connections, removed_count} =
      state.active_connections
      |> Enum.reduce({%{}, 0}, fn {conn_id, conn_info}, {acc, count} ->
        if DateTime.compare(conn_info.last_activity, cutoff_time) == :gt do
          {Map.put(acc, conn_id, conn_info), count}
        else
          Logger.debug("Cleaning up stale connection: #{conn_id}")
          {acc, count + 1}
        end
      end)

    if removed_count > 0 do
      # Logger.info("Cleaned up #{removed_count} stale connections")
    end

    schedule_cleanup()

    {:noreply,
     %{state | active_connections: active_connections, last_cleanup: DateTime.utc_now()}}
  end

  ## Private Functions

  defp initialize_connection_stats do
    %{
      total_connections: 0,
      active_connections: 0,
      connections_by_type: %{
        host: 0,
        player: 0,
        audience: 0
      },
      connections_by_game: %{},
      average_connection_duration: 0,
      total_messages_sent: 0,
      total_bytes_transferred: 0,
      peak_concurrent_connections: 0,
      connection_rate_per_minute: 0
    }
  end

  defp collect_system_metrics do
    # Get memory usage
    memory_info = :erlang.memory()
    total_memory = memory_info[:total]
    system_memory = get_system_memory()

    # Get process count
    process_count = :erlang.system_info(:process_count)
    process_limit = :erlang.system_info(:process_limit)

    # Get scheduler utilization
    scheduler_usage = get_scheduler_utilization()

    %{
      memory: %{
        erlang_total: total_memory,
        erlang_processes: memory_info[:processes],
        erlang_system: memory_info[:system],
        system_total: system_memory.total,
        system_used: system_memory.used,
        memory_usage_percentage: system_memory.used / system_memory.total
      },
      processes: %{
        count: process_count,
        limit: process_limit,
        usage_percentage: process_count / process_limit
      },
      scheduler: %{
        utilization: scheduler_usage,
        cpu_usage_percentage: scheduler_usage / 100
      },
      timestamp: DateTime.utc_now()
    }
  end

  defp get_system_memory do
    # This is a simplified version - in production you'd use :memsup or similar
    # 8GB total, 4GB used
    %{total: 8_000_000_000, used: 4_000_000_000}
  end

  defp get_scheduler_utilization do
    # Get average scheduler utilization
    case :scheduler.utilization(1) do
      {:ok, utilization} ->
        utilization
        |> Enum.map(fn {_scheduler, usage, _} -> usage end)
        |> Enum.sum()
        |> Kernel./(length(utilization))

      _ ->
        0.0
    end
  rescue
    _ -> 0.0
  end

  defp check_performance_alerts(metrics, connections) do
    alerts = []

    # Memory alerts
    alerts =
      if metrics.memory.memory_usage_percentage > @memory_warning_threshold do
        [create_alert(:high_memory_usage, metrics.memory.memory_usage_percentage) | alerts]
      else
        alerts
      end

    # CPU alerts
    alerts =
      if metrics.scheduler.cpu_usage_percentage > @cpu_warning_threshold do
        [create_alert(:high_cpu_usage, metrics.scheduler.cpu_usage_percentage) | alerts]
      else
        alerts
      end

    # Connection alerts
    connection_count = map_size(connections)

    alerts =
      if connection_count > @max_concurrent_users * 0.9 do
        [create_alert(:high_connection_count, connection_count) | alerts]
      else
        alerts
      end

    # Process limit alerts
    alerts =
      if metrics.processes.usage_percentage > 0.8 do
        [create_alert(:high_process_usage, metrics.processes.usage_percentage) | alerts]
      else
        alerts
      end

    alerts
  end

  defp create_alert(type, value) do
    %{
      type: type,
      value: value,
      severity: determine_alert_severity(type, value),
      timestamp: DateTime.utc_now(),
      message: format_alert_message(type, value)
    }
  end

  defp determine_alert_severity(type, value) do
    case type do
      :high_memory_usage when value > 0.95 -> :critical
      :high_memory_usage when value > 0.85 -> :warning
      :high_cpu_usage when value > 0.95 -> :critical
      :high_cpu_usage when value > 0.85 -> :warning
      :high_connection_count when value > @max_concurrent_users -> :critical
      :high_connection_count -> :warning
      _ -> :info
    end
  end

  defp format_alert_message(:high_memory_usage, value) do
    "High memory usage: #{Float.round(value * 100, 1)}%"
  end

  defp format_alert_message(:high_cpu_usage, value) do
    "High CPU usage: #{Float.round(value * 100, 1)}%"
  end

  defp format_alert_message(:high_connection_count, value) do
    "High connection count: #{value} connections"
  end

  defp format_alert_message(:high_process_usage, value) do
    "High process usage: #{Float.round(value * 100, 1)}%"
  end

  defp format_alert_message(type, value) do
    "Alert #{type}: #{value}"
  end

  defp update_connection_stats(stats, :connection_added, user_type) do
    %{
      stats
      | total_connections: stats.total_connections + 1,
        active_connections: stats.active_connections + 1,
        connections_by_type: Map.update!(stats.connections_by_type, user_type, &(&1 + 1)),
        peak_concurrent_connections:
          max(stats.peak_concurrent_connections, stats.active_connections + 1)
    }
  end

  defp update_connection_stats(stats, :connection_removed, user_type) do
    %{
      stats
      | active_connections: max(0, stats.active_connections - 1),
        connections_by_type: Map.update!(stats.connections_by_type, user_type, &max(0, &1 - 1))
    }
  end

  defp update_connection_duration_stats(stats, duration) do
    # Simple moving average for connection duration
    current_avg = stats.average_connection_duration
    new_avg = (current_avg + duration) / 2

    %{stats | average_connection_duration: new_avg}
  end

  defp update_connection_activity_func(connection_info, activity_type, metadata) do
    base_update = %{connection_info | last_activity: DateTime.utc_now()}

    case activity_type do
      :message_sent ->
        bytes = Map.get(metadata, :bytes, 0)

        %{
          base_update
          | message_count: connection_info.message_count + 1,
            bytes_sent: connection_info.bytes_sent + bytes
        }

      :message_received ->
        bytes = Map.get(metadata, :bytes, 0)
        %{base_update | bytes_received: connection_info.bytes_received + bytes}

      _ ->
        base_update
    end
  end

  defp update_realtime_connection_stats(stats, connections) do
    # Update real-time statistics based on current connections
    active_count = map_size(connections)

    connections_by_game =
      connections
      |> Enum.group_by(fn {_id, conn} -> conn.game_id end)
      |> Enum.map(fn {game_id, conns} -> {game_id, length(conns)} end)
      |> Enum.into(%{})

    total_messages =
      connections
      |> Enum.reduce(0, fn {_id, conn}, acc -> acc + conn.message_count end)

    total_bytes =
      connections
      |> Enum.reduce(0, fn {_id, conn}, acc ->
        acc + conn.bytes_sent + conn.bytes_received
      end)

    %{
      stats
      | active_connections: active_count,
        connections_by_game: connections_by_game,
        total_messages_sent: total_messages,
        total_bytes_transferred: total_bytes
    }
  end

  defp high_system_load?(metrics) do
    metrics.memory.memory_usage_percentage > @memory_warning_threshold or
      metrics.scheduler.cpu_usage_percentage > @cpu_warning_threshold
  end

  defp handle_automatic_throttling(state) do
    should_throttle =
      state.load_balancing_enabled and
        (high_system_load?(state.system_metrics) or
           map_size(state.active_connections) > @max_concurrent_users * 0.85)

    if should_throttle and not state.throttling_enabled do
      Logger.warning("Enabling automatic connection throttling due to high load")
      %{state | throttling_enabled: true}
    else
      if not should_throttle and state.throttling_enabled do
        # Logger.info("Disabling automatic connection throttling - load normalized")
        %{state | throttling_enabled: false}
      else
        state
      end
    end
  end

  defp broadcast_metrics_update(metrics, connection_stats, alerts) do
    update_data = %{
      system_metrics: metrics,
      connection_stats: connection_stats,
      alerts: alerts,
      timestamp: DateTime.utc_now()
    }

    Phoenix.PubSub.broadcast(QuizShow.PubSub, "performance_updates", {
      :performance_metrics_updated,
      update_data
    })
  end

  defp schedule_monitoring do
    Process.send_after(self(), :monitor_system, @monitor_interval)
  end

  defp schedule_cleanup do
    # Every minute
    Process.send_after(self(), :cleanup_connections, 60_000)
  end
end
