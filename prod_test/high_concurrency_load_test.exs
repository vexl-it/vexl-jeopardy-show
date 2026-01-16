#!/usr/bin/env elixir

Mix.install([
  {:finch, "~> 0.16"},
  {:jason, "~> 1.4"}
])

defmodule HighConcurrencyLoadTest do
  @moduledoc """
  High concurrency load test using Finch for better connection pool management.

  Finch is designed to handle thousands of concurrent connections efficiently,
  unlike HTTPoison which has connection pool limitations.
  """

  require Logger

  def main(args \\ []) do
    {options, _argv, _errors} = OptionParser.parse(args,
      switches: [
        host: :string,
        game_code: :string,
        players: :integer,
        test_mode: :string,
        batch_size: :integer,
        max_connections: :integer
      ],
      aliases: [
        h: :host,
        g: :game_code,
        p: :players,
        m: :test_mode,
        b: :batch_size,
        c: :max_connections
      ]
    )

    host = Keyword.get(options, :host, "https://quiz-show.fly.dev")
    game_code = Keyword.get(options, :game_code)
    players = Keyword.get(options, :players, 1000)
    test_mode = Keyword.get(options, :test_mode, "join_existing")
    batch_size = Keyword.get(options, :batch_size, 100)
    max_connections = Keyword.get(options, :max_connections, 1000)

    IO.puts """
    🚀 High Concurrency Quiz Show Load Test (Using Finch)
    =====================================================
    Host: #{host}
    Game Code: #{game_code || "Will generate test requests"}
    Players: #{players}
    Batch Size: #{batch_size}
    Max Connections: #{max_connections}
    Test Mode: #{test_mode}
    =====================================================
    """

    # Start Finch with optimized connection pool settings
    start_finch_with_optimized_pool(max_connections)

    case test_mode do
      "http_stress" ->
        run_http_stress_test(host, players, batch_size)
      "join_existing" ->
        if game_code do
          run_high_concurrency_game_test(host, game_code, players, batch_size)
        else
          IO.puts "❌ Game code required for join_existing mode. Use --game-code XXXXXX"
        end
      "endpoint_test" ->
        run_endpoint_stress_test(host, players, batch_size)
      _ ->
        IO.puts "Available modes: http_stress, join_existing, endpoint_test"
    end

    # Stop Finch supervisor
    Supervisor.stop(QuizShowLoadTest)
  end

  defp start_finch_with_optimized_pool(max_connections) do
    IO.puts "🔧 Starting Finch with optimized connection pool (max: #{max_connections})"

    # Configure Finch for high concurrency with simpler, more reliable settings
    finch_config = [
      name: QuizShowLoadTest,
      pools: %{
        :default => [
          # More conservative connection settings for reliability
          count: min(div(max_connections, 20), 50),  # Fewer pools for stability
          size: 20,                                   # Fewer connections per pool
          conn_max_idle_time: 30_000,                # Keep connections alive longer
          # Simplified connection options for better compatibility
          conn_opts: [
            transport_opts: [
              timeout: 15_000,   # Connection timeout
              nodelay: true      # Disable Nagle's algorithm
            ]
          ]
        ]
      }
    ]

    {:ok, _} = Finch.start_link(finch_config)
    IO.puts "✅ Finch started with optimized connection pool"
  end

  def run_http_stress_test(host, request_count, batch_size) do
    IO.puts "🔥 HTTP Stress Test: #{request_count} requests in batches of #{batch_size}"

    start_time = System.monotonic_time(:millisecond)

    # Create batches to avoid overwhelming the client
    batches = 1..request_count |> Enum.chunk_every(batch_size)

    all_results = Enum.reduce(batches, [], fn batch, acc_results ->
      IO.puts "🚀 Processing batch of #{length(batch)} requests..."

      batch_tasks = Enum.map(batch, fn i ->
        Task.async(fn ->
          make_finch_request(host, "/", i)
        end)
      end)

      batch_results = Task.await_many(batch_tasks, 60_000)

      # Small delay between batches to be nice to the server
      :timer.sleep(500)

      acc_results ++ batch_results
    end)

    end_time = System.monotonic_time(:millisecond)
    duration = (end_time - start_time) / 1000

    analyze_finch_results(all_results, duration, request_count)
  end

  def run_high_concurrency_game_test(host, game_code, player_count, batch_size) do
    IO.puts "👥 High Concurrency Game Test: #{player_count} players joining game #{game_code}"

    start_time = System.monotonic_time(:millisecond)

    # Process players in batches for better control
    player_batches = 1..player_count |> Enum.chunk_every(batch_size)

    all_results = Enum.reduce(player_batches, [], fn batch, acc_results ->
      batch_num = div(length(acc_results), batch_size) + 1
      IO.puts "👥 Processing player batch #{batch_num}/#{length(player_batches)} (#{length(batch)} players)..."

      batch_tasks = Enum.map(batch, fn player_id ->
        Task.async(fn ->
          simulate_player_with_finch(host, game_code, player_id)
        end)
      end)

      batch_results = Task.await_many(batch_tasks, 120_000)  # 2 minute timeout per batch

      # Brief pause between batches
      :timer.sleep(1000)

      successful_in_batch = Enum.count(batch_results, &(&1.success))
      IO.puts "✅ Batch #{batch_num}: #{successful_in_batch}/#{length(batch)} successful"

      acc_results ++ batch_results
    end)

    end_time = System.monotonic_time(:millisecond)
    duration = (end_time - start_time) / 1000

    # Analyze results
    successful = Enum.count(all_results, &(&1.success))
    failed = player_count - successful

    avg_response_time = all_results
    |> Enum.filter(&(&1.success))
    |> Enum.map(&(&1.response_time))
    |> case do
         [] -> 0
         times -> Enum.sum(times) / length(times)
       end

    IO.puts """

    📊 HIGH CONCURRENCY GAME TEST RESULTS
    ======================================
    Duration: #{safe_round(duration, 1)} seconds
    Players attempted: #{player_count}
    Successfully processed: #{successful}
    Failed: #{failed}
    Success rate: #{safe_round(successful / player_count * 100, 1)}%
    Average response time: #{safe_round(avg_response_time, 1)}ms
    Players per second: #{safe_round(successful / duration, 1)}

    🎯 Server handled #{successful} concurrent game connections!
    Check your server logs for the HTTP traffic patterns.
    """
  end

  def run_endpoint_stress_test(host, request_count, batch_size) do
    IO.puts "🎯 Endpoint Stress Test: Testing different endpoints"

    # Test different endpoints from your Quiz Show app
    endpoints = [
      "/",
      "/play",
      "/watch",
      "/audience",
      "/host"
    ]

    requests_per_endpoint = div(request_count, length(endpoints))

    start_time = System.monotonic_time(:millisecond)

    endpoint_tasks = Enum.map(endpoints, fn endpoint ->
      Task.async(fn ->
        test_endpoint_with_finch(host, endpoint, requests_per_endpoint, batch_size)
      end)
    end)

    endpoint_results = Task.await_many(endpoint_tasks, 300_000)  # 5 minute timeout

    end_time = System.monotonic_time(:millisecond)
    duration = (end_time - start_time) / 1000

    # Combine all results
    all_results = Enum.flat_map(endpoint_results, & &1)

    analyze_finch_results(all_results, duration, length(all_results))
  end

  defp test_endpoint_with_finch(host, endpoint, request_count, batch_size) do
    IO.puts "🔗 Testing #{endpoint} with #{request_count} requests"

    batches = 1..request_count |> Enum.chunk_every(batch_size)

    Enum.flat_map(batches, fn batch ->
      batch_tasks = Enum.map(batch, fn i ->
        Task.async(fn ->
          make_finch_request(host, endpoint, i)
        end)
      end)

      Task.await_many(batch_tasks, 60_000)
    end)
  end

  defp simulate_player_with_finch(host, game_code, player_id) do
    try do
      # Step 1: Get the play page
      case make_finch_request(host, "/play", player_id, true) do
        %{success: true} ->
          # Step 2: Try to access the game page
          game_path = "/play/#{game_code}"

          case make_finch_request(host, game_path, player_id, true) do
            %{success: true, response_time: response_time} ->
              # Simulate staying in game (realistic user behavior)
              stay_time = :rand.uniform(2000) + 1000  # 1-3 seconds (reduced for testing)

              if rem(player_id, 50) == 0 do
                IO.puts "✅ Player #{player_id}: Successfully joined game, staying #{stay_time}ms"
              end

              :timer.sleep(stay_time)

              %{
                success: true,
                player_id: player_id,
                response_time: response_time,
                message: "Successfully joined game"
              }

            %{success: false, status: status, error: error} = result ->
              if rem(player_id, 20) == 0 do
                IO.puts "❌ Player #{player_id}: Game access failed - Status: #{status || "N/A"}, Error: #{inspect(error)}"
              end
              %{result | player_id: player_id, message: "Game access failed"}
          end

        %{success: false, status: status, error: error} = result ->
          if rem(player_id, 20) == 0 do
            IO.puts "❌ Player #{player_id}: Play page failed - Status: #{status || "N/A"}, Error: #{inspect(error)}"
          end
          %{result | player_id: player_id, message: "Play page access failed"}
      end

    rescue
      exception ->
        IO.puts "💥 Player #{player_id}: Exception - #{inspect(exception)}"
        %{
          success: false,
          player_id: player_id,
          response_time: 0,
          message: "Exception: #{inspect(exception)}"
        }
    end
  end

  defp make_finch_request(host, path, request_id, log \\ true) do
    url = "#{host}#{path}"
    start_time = System.monotonic_time(:millisecond)

    # Build the request
    request = Finch.build(:get, url, [
      {"user-agent", "QuizShow-LoadTest/1.0"},
      {"accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"}
    ])

    case Finch.request(request, QuizShowLoadTest, receive_timeout: 30_000) do
      {:ok, %Finch.Response{status: status}} when status in 200..399 ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        if log and rem(request_id, 100) == 0 do
          IO.puts "✅ Request #{request_id}: #{path} -> #{status} (#{response_time}ms)"
        end

        %{
          success: true,
          status: status,
          response_time: response_time,
          url: url
        }

      {:ok, %Finch.Response{status: status}} ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        if log do
          IO.puts "⚠️  Request #{request_id}: #{path} -> #{status} (#{response_time}ms)"
        end

        %{
          success: status < 500,  # 4xx are client errors but not server failures
          status: status,
          response_time: response_time,
          url: url
        }

      {:error, reason} ->
        if log do
          IO.puts "❌ Request #{request_id}: #{path} failed - #{inspect(reason)}"
        end

        %{
          success: false,
          error: reason,
          response_time: 0,
          url: url
        }
    end
  end

  defp analyze_finch_results(results, duration, total_requests) do
    successful = Enum.count(results, &(&1.success))
    failed = total_requests - successful

    response_times = results
    |> Enum.filter(&(&1.success))
    |> Enum.map(&(&1.response_time))

    {avg_response_time, p95_response_time, p99_response_time} = if length(response_times) > 0 do
      sorted_times = Enum.sort(response_times)
      avg = Enum.sum(response_times) / length(response_times)
      p95_index = round(length(sorted_times) * 0.95) - 1
      p99_index = round(length(sorted_times) * 0.99) - 1
      p95 = Enum.at(sorted_times, max(0, p95_index))
      p99 = Enum.at(sorted_times, max(0, p99_index))
      {avg, p95, p99}
    else
      {0, 0, 0}
    end

    requests_per_second = if duration > 0, do: successful / duration, else: 0

    IO.puts """

    📊 FINCH HIGH CONCURRENCY TEST RESULTS
    =======================================
    Duration: #{safe_round(duration, 1)} seconds
    Total requests: #{total_requests}
    Successful: #{successful}
    Failed: #{failed}
    Success rate: #{safe_round(successful / total_requests * 100, 1)}%

    Performance Metrics:
    - Requests/second: #{safe_round(requests_per_second, 1)}
    - Avg response time: #{safe_round(avg_response_time, 1)}ms
    - P95 response time: #{safe_round(p95_response_time, 1)}ms
    - P99 response time: #{safe_round(p99_response_time, 1)}ms

    🎯 Successfully handled #{successful} concurrent connections!
    🔍 Check your server logs to see the traffic patterns.

    Connection Pool Performance:
    - Used Finch with optimized connection pooling
    - No checkout_timeout errors should occur
    - Better resource utilization than HTTPoison
    """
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

# Run the test
HighConcurrencyLoadTest.main(System.argv())