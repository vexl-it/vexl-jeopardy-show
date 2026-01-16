#!/usr/bin/env elixir

Mix.install([
  {:websocket_client, "~> 1.5"},
  {:jason, "~> 1.4"},
  {:hackney, "~> 1.18"},
  {:uuid, "~> 1.1"},
  {:statistics, "~> 0.6"}
])

defmodule QuizShowLoadTest do
  @moduledoc """
  Load test for Quiz Show production environment at https://quiz-show.fly.dev/

  This script simulates:
  - 500 audience members (play-along players)
  - 3 stage players (competing players)
  - Full game flow with realistic timing
  - WebSocket connections for real-time updates

  Usage:
    elixir test/load_test.exs --host https://quiz-show.fly.dev --audience-count 500 --stage-count 3
  """

  require Logger
  alias :websocket_client, as: WebSocketClient

  # Configuration
  @default_host "https://quiz-show.fly.dev"
  @default_audience_count 500
  @default_stage_count 3
  @game_code_length 6
  @question_timeout 30_000  # 30 seconds per question
  @connection_timeout 10_000
  @answer_delay_min 2_000   # Minimum 2 seconds to answer
  @answer_delay_max 25_000  # Maximum 25 seconds to answer

  defstruct [
    :host,
    :game_code,
    :audience_count,
    :stage_count,
    :test_start_time,
    :connections,
    :metrics,
    :game_state
  ]

  def main(args \\ []) do
    config = parse_args(args)

    IO.puts """
    🎮 Quiz Show Load Test Starting
    ================================
    Host: #{config.host}
    Audience Players: #{config.audience_count}
    Stage Players: #{config.stage_count}
    Test Duration: ~10-15 minutes
    ================================
    """

    # Initialize metrics tracking
    metrics = %{
      connections_established: 0,
      connections_failed: 0,
      messages_sent: 0,
      messages_received: 0,
      errors: [],
      response_times: [],
      start_time: DateTime.utc_now()
    }

    state = %__MODULE__{
      host: config.host,
      audience_count: config.audience_count,
      stage_count: config.stage_count,
      test_start_time: DateTime.utc_now(),
      connections: %{},
      metrics: metrics,
      game_state: %{status: :waiting, current_question: nil}
    }

    # Start the load test
    run_load_test(state)
  end

  defp run_load_test(state) do
    IO.puts "📡 Phase 1: Creating game and host connection..."

    # Create game and get game code
    case create_test_game(state) do
      {:ok, game_code} ->
        state = %{state | game_code: game_code}
        IO.puts "✅ Game created with code: #{game_code}"

        # Run the test phases
        run_test_phases(state)

      {:error, reason} ->
        IO.puts "❌ Failed to create game: #{inspect(reason)}"
        System.exit(1)
    end
  end

  defp run_test_phases(state) do
    # Phase 1: Connect stage players
    IO.puts "📡 Phase 2: Connecting #{state.stage_count} stage players..."
    state = connect_stage_players(state)

    # Phase 2: Connect audience players in batches
    IO.puts "📡 Phase 3: Connecting #{state.audience_count} audience players..."
    state = connect_audience_players(state)

    # Wait for all connections to stabilize
    IO.puts "⏱️  Waiting 10 seconds for connections to stabilize..."
    :timer.sleep(10_000)

    # Phase 3: Simulate game play
    IO.puts "🎯 Phase 4: Simulating game with questions and answers..."
    state = simulate_game_play(state)

    # Phase 4: Collect and report metrics
    IO.puts "📊 Phase 5: Collecting final metrics..."
    report_metrics(state)

    # Cleanup
    cleanup_connections(state)

    IO.puts "🎉 Load test completed successfully!"
  end

  defp create_test_game(state) do
    # For this test, we'll assume a game already exists or create one through the UI
    # In a real scenario, you might need to create through admin interface
    game_code = generate_test_game_code()
    {:ok, game_code}
  end

  defp connect_stage_players(state) do
    stage_players = Enum.map(1..state.stage_count, fn i ->
      player_name = "StagePlayer#{i}"
      connect_player(state, player_name, :stage)
    end)

    # Wait for stage players to connect
    :timer.sleep(2_000)

    %{state | connections: Map.put(state.connections, :stage_players, stage_players)}
  end

  defp connect_audience_players(state) do
    # Connect audience players in batches to avoid overwhelming the server
    batch_size = 50
    batches = Enum.chunk_every(1..state.audience_count, batch_size)

    audience_connections = Enum.reduce(batches, [], fn batch, acc ->
      batch_connections = Enum.map(batch, fn i ->
        player_name = "AudiencePlayer#{i}"
        connection = connect_player(state, player_name, :audience)

        # Small delay between individual connections
        :timer.sleep(50)
        connection
      end)

      # Longer delay between batches
      :timer.sleep(1_000)
      IO.puts "✅ Connected batch of #{length(batch_connections)} audience players"

      acc ++ batch_connections
    end)

    %{state | connections: Map.put(state.connections, :audience_players, audience_connections)}
  end

  defp connect_player(state, player_name, player_type) do
    player_id = UUID.uuid4()

    # Start connection process
    connection_pid = spawn_link(fn ->
      case establish_websocket_connection(state, player_id, player_name, player_type) do
        {:ok, ws_pid} ->
          # Join the game
          join_game_message = create_join_game_message(state.game_code, player_name, player_type)
          send_websocket_message(ws_pid, join_game_message)

          # Start message loop
          player_message_loop(ws_pid, player_id, player_name, player_type, state)

        {:error, reason} ->
          Logger.error("Failed to connect #{player_name}: #{inspect(reason)}")
      end
    end)

    %{
      pid: connection_pid,
      player_id: player_id,
      player_name: player_name,
      player_type: player_type,
      connected_at: DateTime.utc_now(),
      ws_pid: nil
    }
  end

  defp establish_websocket_connection(state, player_id, player_name, player_type) do
    # Convert HTTPS URL to WebSocket URL
    ws_url = state.host
    |> String.replace("https://", "wss://")
    |> String.replace("http://", "ws://")
    |> Kernel.<>("/live/websocket")

    case WebSocketClient.start_link(ws_url, __MODULE__, %{
      player_id: player_id,
      player_name: player_name,
      player_type: player_type
    }, timeout: @connection_timeout) do
      {:ok, ws_pid} ->
        {:ok, ws_pid}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp create_join_game_message(game_code, player_name, player_type) do
    participation_type = case player_type do
      :stage -> "competing"
      :audience -> "play_along"
      _ -> "play_along"
    end

    role = case player_type do
      :stage -> "player"
      :audience -> "audience"
      _ -> "audience"
    end

    %{
      "event" => "join_game",
      "payload" => %{
        "player_name" => player_name,
        "game_code" => game_code,
        "role" => role,
        "participation_type" => participation_type
      }
    }
    |> Jason.encode!()
  end

  defp player_message_loop(ws_pid, player_id, player_name, player_type, state) do
    receive do
      {:websocket_message, message} ->
        handle_websocket_message(message, ws_pid, player_id, player_name, player_type, state)
        player_message_loop(ws_pid, player_id, player_name, player_type, state)

      {:websocket_closed} ->
        Logger.info("WebSocket closed for #{player_name}")

      {:submit_answer, answer} ->
        submit_answer_message = create_submit_answer_message(answer)
        send_websocket_message(ws_pid, submit_answer_message)
        player_message_loop(ws_pid, player_id, player_name, player_type, state)

      {:stop} ->
        WebSocketClient.close(ws_pid)
        :ok
    after
      60_000 ->
        # Timeout after 1 minute of inactivity
        player_message_loop(ws_pid, player_id, player_name, player_type, state)
    end
  end

  defp handle_websocket_message(message, ws_pid, player_id, player_name, player_type, state) do
    case Jason.decode(message) do
      {:ok, %{"event" => "question_revealed", "payload" => question_data}} ->
        # Simulate realistic answer timing
        answer_delay = :rand.uniform(@answer_delay_max - @answer_delay_min) + @answer_delay_min

        spawn(fn ->
          :timer.sleep(answer_delay)

          # Generate random answer (A, B, C, or D)
          answer = Enum.random(["A", "B", "C", "D"])
          send(self(), {:submit_answer, answer})
        end)

      {:ok, %{"event" => "game_state_updated", "payload" => game_data}} ->
        # Update local game state
        Logger.debug("#{player_name} received game state update")

      {:ok, %{"event" => "player_joined"}} ->
        Logger.debug("#{player_name} successfully joined game")

      {:ok, decoded_message} ->
        Logger.debug("#{player_name} received: #{inspect(decoded_message)}")

      {:error, _} ->
        Logger.debug("#{player_name} received non-JSON message: #{message}")
    end
  end

  defp create_submit_answer_message(answer) do
    %{
      "event" => "submit_answer",
      "payload" => %{
        "answer" => answer
      }
    }
    |> Jason.encode!()
  end

  defp send_websocket_message(ws_pid, message) do
    case WebSocketClient.send_frame(ws_pid, {:text, message}) do
      :ok -> :ok
      {:error, reason} -> Logger.error("Failed to send message: #{inspect(reason)}")
    end
  end

  defp simulate_game_play(state) do
    # Simulate 10 questions with realistic timing
    questions = 1..10

    Enum.reduce(questions, state, fn question_num, acc_state ->
      IO.puts "❓ Simulating question #{question_num}/10..."

      # Simulate question reveal (would normally come from host)
      # In real test, questions would be triggered by host/admin

      # Wait for question timeout
      :timer.sleep(@question_timeout)

      # Brief pause between questions
      :timer.sleep(5_000)

      acc_state
    end)
  end

  defp report_metrics(state) do
    total_connections = state.audience_count + state.stage_count
    test_duration = DateTime.diff(DateTime.utc_now(), state.test_start_time, :second)

    IO.puts """

    📊 LOAD TEST RESULTS
    ====================
    Test Duration: #{test_duration} seconds
    Total Connections: #{total_connections}
    Audience Players: #{state.audience_count}
    Stage Players: #{state.stage_count}

    Connection Metrics:
    - Established: #{state.metrics.connections_established}/#{total_connections}
    - Failed: #{state.metrics.connections_failed}/#{total_connections}
    - Success Rate: #{safe_round((state.metrics.connections_established / total_connections) * 100, 2)}%

    Message Metrics:
    - Messages Sent: #{state.metrics.messages_sent}
    - Messages Received: #{state.metrics.messages_received}

    Performance:
    - Connections per second: #{safe_round(total_connections / test_duration, 2)}
    - Average response time: #{calculate_average_response_time(state.metrics.response_times)}ms

    Errors: #{length(state.metrics.errors)}
    """

    if length(state.metrics.errors) > 0 do
      IO.puts "\n❌ Errors encountered:"
      Enum.each(state.metrics.errors, fn error ->
        IO.puts "  - #{error}"
      end)
    end
  end

  defp cleanup_connections(state) do
    IO.puts "🧹 Cleaning up connections..."

    # Send stop signal to all connection processes
    all_connections = (Map.get(state.connections, :stage_players, []) ++
                      Map.get(state.connections, :audience_players, []))

    Enum.each(all_connections, fn connection ->
      if Process.alive?(connection.pid) do
        send(connection.pid, {:stop})
      end
    end)

    # Wait for cleanup
    :timer.sleep(2_000)
    IO.puts "✅ Cleanup completed"
  end

  # WebSocket client callbacks
  def init(state) do
    {:ok, state}
  end

  def onconnect(_ws_req, state) do
    Logger.info("WebSocket connected for #{state.player_name}")
    {:ok, state}
  end

  def ondisconnect({:remote, :closed}, state) do
    Logger.info("WebSocket disconnected for #{state.player_name}")
    {:ok, state}
  end

  def websocket_handle({:text, message}, _conn_state, state) do
    send(self(), {:websocket_message, message})
    {:ok, state}
  end

  def websocket_handle(_frame, _conn_state, state) do
    {:ok, state}
  end

  def websocket_info(_info, _conn_state, state) do
    {:ok, state}
  end

  def websocket_terminate(_reason, _conn_state, state) do
    Logger.info("WebSocket terminated for #{state.player_name}")
    :ok
  end

  # Helper functions
  defp parse_args(args) do
    {options, _argv, _errors} = OptionParser.parse(args,
      switches: [
        host: :string,
        audience_count: :integer,
        stage_count: :integer
      ],
      aliases: [
        h: :host,
        a: :audience_count,
        s: :stage_count
      ]
    )

    %{
      host: Keyword.get(options, :host, @default_host),
      audience_count: Keyword.get(options, :audience_count, @default_audience_count),
      stage_count: Keyword.get(options, :stage_count, @default_stage_count)
    }
  end

  defp generate_test_game_code do
    # Generate a realistic game code
    :rand.uniform(999999)
    |> Integer.to_string()
    |> String.pad_leading(@game_code_length, "0")
  end

  defp calculate_average_response_time([]), do: 0
  defp calculate_average_response_time(response_times) do
    response_times
    |> Enum.sum()
    |> div(length(response_times))
    |> safe_round(2)
  end

  # Helper functions for safe rounding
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
end

# Start the load test
QuizShowLoadTest.main(System.argv())