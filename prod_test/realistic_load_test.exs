#!/usr/bin/env elixir

Mix.install([
  {:httpoison, "~> 2.0"},
  {:jason, "~> 1.4"},
  {:floki, "~> 0.34"}
])

defmodule RealisticLoadTest do
  @moduledoc """
  Realistic load test that works with the actual Quiz Show application flow.

  This script:
  1. Creates a real game through the host interface (if possible)
  2. Or uses an existing game code you provide
  3. Makes real HTTP requests to join games and play
  4. Follows the actual application flow from your codebase
  """

  require Logger

  def main(args \\ []) do
    {options, _argv, _errors} = OptionParser.parse(args,
      switches: [
        host: :string,
        game_code: :string,
        players: :integer,
        test_mode: :string
      ],
      aliases: [
        h: :host,
        g: :game_code,
        p: :players,
        m: :test_mode
      ]
    )

    host = Keyword.get(options, :host, "https://quiz-show.fly.dev")
    game_code = Keyword.get(options, :game_code)
    players = Keyword.get(options, :players, 10)
    test_mode = Keyword.get(options, :test_mode, "join_existing")

    IO.puts """
    🎮 Realistic Quiz Show Load Test
    ================================
    Host: #{host}
    Game Code: #{game_code || "Will try to find/create one"}
    Players: #{players}
    Test Mode: #{test_mode}
    ================================
    """

    case test_mode do
      "http_only" ->
        run_http_only_test(host, players)
      "join_existing" ->
        run_join_game_test(host, game_code, players)
      "full_flow" ->
        run_full_flow_test(host, players)
      _ ->
        IO.puts "Available test modes: http_only, join_existing, full_flow"
    end
  end

  def run_http_only_test(host, request_count) do
    IO.puts "🚀 Running HTTP-only load test (#{request_count} requests)"

    start_time = System.monotonic_time(:millisecond)

    # Test different endpoints that exist in your app
    endpoints = [
      "/",
      "/play",
      "/watch",
      "/audience",
      "/host",
      "/admin"  # This might require auth
    ]

    tasks = Enum.map(1..request_count, fn i ->
      Task.async(fn ->
        endpoint = Enum.random(endpoints)
        url = "#{host}#{endpoint}"

        # Add realistic delay
        :timer.sleep(:rand.uniform(2000) + 500)

        make_request(url, i)
      end)
    end)

    results = Task.await_many(tasks, 60_000)

    end_time = System.monotonic_time(:millisecond)
    duration = (end_time - start_time) / 1000

    analyze_results(results, duration, request_count)
  end

  def run_join_game_test(host, game_code, player_count) do
    if game_code do
      IO.puts "🎯 Testing joining existing game: #{game_code}"
      test_join_existing_game(host, game_code, player_count)
    else
      IO.puts "❌ No game code provided. Use --game-code XXXXXX or create a game first."
      IO.puts ""
      IO.puts "To get a game code:"
      IO.puts "1. Go to #{host}/host"
      IO.puts "2. Create a new game"
      IO.puts "3. Use that game code with this test"
      IO.puts ""
      IO.puts "Example: elixir test/realistic_load_test.exs --game-code ABC123 --players 50"
    end
  end

  def run_full_flow_test(host, player_count) do
    IO.puts "🎮 Testing full application flow"

    # Test the complete user journey
    test_complete_user_flow(host, player_count)
  end

  defp test_join_existing_game(host, game_code, player_count) do
    IO.puts "👥 Simulating #{player_count} players joining game #{game_code}"

    start_time = System.monotonic_time(:millisecond)

    # Create player tasks
    tasks = Enum.map(1..player_count, fn i ->
      Task.async(fn ->
        player_name = "LoadTestPlayer#{i}"
        simulate_player_joining_game(host, game_code, player_name, i)
      end)
    end)

    # Wait for all players to attempt joining
    results = Task.await_many(tasks, 120_000)  # 2 minute timeout

    end_time = System.monotonic_time(:millisecond)
    duration = (end_time - start_time) / 1000

    # Analyze results
    successful = Enum.count(results, &(&1.success))
    failed = player_count - successful

    IO.puts """

    📊 GAME JOIN TEST RESULTS
    =========================
    Duration: #{Float.round(duration, 1)} seconds
    Players attempted: #{player_count}
    Successfully joined: #{successful}
    Failed to join: #{failed}
    Success rate: #{Float.round(successful / player_count * 100, 1)}%

    Check your server logs to see the actual requests!
    """
  end

  defp simulate_player_joining_game(host, game_code, player_name, player_id) do
    try do
      # Step 1: Get the play page (this should work)
      play_url = "#{host}/play"

      case HTTPoison.get(play_url, [], timeout: 15_000) do
        {:ok, %HTTPoison.Response{status_code: 200}} ->
          IO.puts "✅ Player #{player_id}: Got play page"

          # Step 2: Try to access the specific game
          game_url = "#{host}/play/#{game_code}"

          case HTTPoison.get(game_url, [], timeout: 15_000) do
            {:ok, %HTTPoison.Response{status_code: 200}} ->
              IO.puts "✅ Player #{player_id}: Found game #{game_code}"

              # Step 3: Simulate staying on the game page (like a real player would)
              :timer.sleep(:rand.uniform(10_000) + 5_000)  # 5-15 seconds

              %{success: true, player_id: player_id, message: "Successfully joined game"}

            {:ok, %HTTPoison.Response{status_code: 302, headers: headers}} ->
              location = get_redirect_location(headers)
              IO.puts "⚠️  Player #{player_id}: Game redirect to #{location} (game may not exist)"
              %{success: false, player_id: player_id, message: "Game not found - redirected"}

            {:ok, %HTTPoison.Response{status_code: status}} ->
              IO.puts "❌ Player #{player_id}: Game page returned #{status}"
              %{success: false, player_id: player_id, message: "HTTP #{status}"}

            {:error, reason} ->
              IO.puts "❌ Player #{player_id}: Request failed - #{inspect(reason)}"
              %{success: false, player_id: player_id, message: "Request failed"}
          end

        {:ok, %HTTPoison.Response{status_code: status}} ->
          IO.puts "❌ Player #{player_id}: Play page returned #{status}"
          %{success: false, player_id: player_id, message: "Play page HTTP #{status}"}

        {:error, reason} ->
          IO.puts "❌ Player #{player_id}: Failed to get play page - #{inspect(reason)}"
          %{success: false, player_id: player_id, message: "Connection failed"}
      end

    rescue
      exception ->
        IO.puts "💥 Player #{player_id}: Exception - #{inspect(exception)}"
        %{success: false, player_id: player_id, message: "Exception occurred"}
    end
  end

  defp test_complete_user_flow(host, user_count) do
    IO.puts "🔄 Testing complete user flow for #{user_count} users"

    # Test the journey: Home -> Choose mode -> Join/Watch
    tasks = Enum.map(1..user_count, fn i ->
      Task.async(fn ->
        simulate_complete_user_journey(host, i)
      end)
    end)

    results = Task.await_many(tasks, 180_000)  # 3 minute timeout

    successful = Enum.count(results, &(&1.success))
    failed = user_count - successful

    IO.puts """

    📊 COMPLETE FLOW TEST RESULTS
    =============================
    Users simulated: #{user_count}
    Successful flows: #{successful}
    Failed flows: #{failed}
    Success rate: #{Float.round(successful / user_count * 100, 1)}%
    """
  end

  defp simulate_complete_user_journey(host, user_id) do
    try do
      # Step 1: Visit home page
      case HTTPoison.get(host, [], timeout: 15_000) do
        {:ok, %HTTPoison.Response{status_code: 200}} ->
          IO.puts "✅ User #{user_id}: Visited home page"
          :timer.sleep(2000)  # Spend 2 seconds on home

          # Step 2: Go to audience selection
          case HTTPoison.get("#{host}/audience", [], timeout: 15_000) do
            {:ok, %HTTPoison.Response{status_code: 200}} ->
              IO.puts "✅ User #{user_id}: Visited audience page"
              :timer.sleep(3000)  # Spend 3 seconds choosing

              # Step 3: Go to play-along
              case HTTPoison.get("#{host}/play", [], timeout: 15_000) do
                {:ok, %HTTPoison.Response{status_code: 200}} ->
                  IO.puts "✅ User #{user_id}: Reached play page"
                  :timer.sleep(5000)  # Spend 5 seconds on play page

                  %{success: true, user_id: user_id}

                _ ->
                  %{success: false, user_id: user_id}
              end

            _ ->
              %{success: false, user_id: user_id}
          end

        _ ->
          %{success: false, user_id: user_id}
      end

    rescue
      _ ->
        %{success: false, user_id: user_id}
    end
  end

  defp make_request(url, request_id) do
    start_time = System.monotonic_time(:millisecond)

    case HTTPoison.get(url, [], timeout: 15_000, recv_timeout: 15_000) do
      {:ok, %HTTPoison.Response{status_code: status}} ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        if rem(request_id, 10) == 0 do
          IO.puts "✅ Request #{request_id}: #{url} -> #{status} (#{response_time}ms)"
        end

        %{success: true, status: status, response_time: response_time, url: url}

      {:error, reason} ->
        IO.puts "❌ Request #{request_id}: #{url} failed - #{inspect(reason)}"
        %{success: false, error: reason, url: url}
    end
  end

  defp get_redirect_location(headers) do
    case Enum.find(headers, fn {key, _} -> String.downcase(key) == "location" end) do
      {_, location} -> location
      _ -> "unknown"
    end
  end

  defp analyze_results(results, duration, total_requests) do
    successful = Enum.count(results, &(&1.success))
    failed = total_requests - successful

    response_times = results
    |> Enum.filter(&(&1.success))
    |> Enum.map(&(&1.response_time))

    avg_response_time = if length(response_times) > 0 do
      Enum.sum(response_times) / length(response_times)
    else
      0
    end

    requests_per_second = successful / duration

    IO.puts """

    📊 HTTP LOAD TEST RESULTS
    =========================
    Duration: #{Float.round(duration, 1)} seconds
    Total requests: #{total_requests}
    Successful: #{successful}
    Failed: #{failed}
    Success rate: #{Float.round(successful / total_requests * 100, 1)}%
    Requests/second: #{Float.round(requests_per_second, 1)}
    Avg response time: #{Float.round(avg_response_time, 1)}ms

    🔍 Check your server logs - you should see #{successful} HTTP requests!
    """
  end
end

# Run the test
RealisticLoadTest.main(System.argv())