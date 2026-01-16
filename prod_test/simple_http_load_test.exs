#!/usr/bin/env elixir

Mix.install([
  {:httpoison, "~> 2.0"},
  {:jason, "~> 1.4"}
])

defmodule SimpleHttpLoadTest do
  @moduledoc """
  Simple HTTP load test that definitely hits the production server.

  This makes real HTTP requests to test server capacity under load.
  You will see these requests in your production logs.
  """

  def main(args \\ []) do
    {options, _argv, _errors} = OptionParser.parse(args,
      switches: [host: :string, requests: :integer, concurrent: :integer],
      aliases: [h: :host, r: :requests, c: :concurrent]
    )

    host = Keyword.get(options, :host, "https://quiz-show.fly.dev")
    total_requests = Keyword.get(options, :requests, 500)
    concurrent_users = Keyword.get(options, :concurrent, 50)

    IO.puts """
    🔥 Simple HTTP Load Test
    ========================
    Target: #{host}
    Total Requests: #{total_requests}
    Concurrent Users: #{concurrent_users}
    ========================
    """

    run_http_load_test(host, total_requests, concurrent_users)
  end

  def run_http_load_test(host, total_requests, concurrent_users) do
    IO.puts "🚀 Starting HTTP load test - you should see these requests in your server logs!"

    start_time = System.monotonic_time(:millisecond)

    # Create batches of requests
    requests_per_user = div(total_requests, concurrent_users)

    tasks = Enum.map(1..concurrent_users, fn user_id ->
      Task.async(fn ->
        run_user_requests(host, user_id, requests_per_user)
      end)
    end)

    # Wait for all requests to complete
    results = Task.await_many(tasks, 300_000)  # 5 minute timeout

    end_time = System.monotonic_time(:millisecond)
    duration_ms = end_time - start_time

    # Collect results
    total_successful = results |> Enum.map(& &1.successful) |> Enum.sum()
    total_failed = results |> Enum.map(& &1.failed) |> Enum.sum()
    all_response_times = results |> Enum.flat_map(& &1.response_times)

    avg_response_time = if length(all_response_times) > 0 do
      Enum.sum(all_response_times) / length(all_response_times)
    else
      0
    end

    requests_per_second = (total_successful / (duration_ms / 1000))

    IO.puts """

    📊 HTTP LOAD TEST RESULTS
    =========================
    Duration: #{Float.round(duration_ms / 1000, 1)} seconds

    Requests:
    - Total Attempted: #{total_requests}
    - Successful: #{total_successful}
    - Failed: #{total_failed}
    - Success Rate: #{Float.round(total_successful / total_requests * 100, 1)}%

    Performance:
    - Requests per second: #{Float.round(requests_per_second, 1)}
    - Average response time: #{Float.round(avg_response_time, 1)}ms
    - Concurrent users: #{concurrent_users}

    🔍 Check your production server logs to see all #{total_successful} HTTP requests!
    """
  end

  defp run_user_requests(host, user_id, request_count) do
    IO.puts "👤 User #{user_id} starting #{request_count} requests..."

    results = Enum.map(1..request_count, fn req_num ->
      # Simulate different user behaviors
      path = case rem(req_num, 4) do
        0 -> "/"                    # Home page
        1 -> "/play"               # Join game page
        2 -> "/watch"              # Watch page
        3 -> "/audience"           # Audience page
      end

      url = "#{host}#{path}"

      # Add realistic delays between requests
      :timer.sleep(:rand.uniform(1000) + 500)  # 0.5-1.5 second delay

      start_time = System.monotonic_time(:millisecond)

      case HTTPoison.get(url, [], timeout: 15_000, recv_timeout: 15_000) do
        {:ok, %HTTPoison.Response{status_code: status}} when status in 200..399 ->
          end_time = System.monotonic_time(:millisecond)
          response_time = end_time - start_time

          if rem(req_num, 10) == 0 do
            IO.puts "✅ User #{user_id}: #{req_num}/#{request_count} completed (#{response_time}ms)"
          end

          {:success, response_time}

        {:ok, %HTTPoison.Response{status_code: status}} ->
          IO.puts "⚠️  User #{user_id}: HTTP #{status} for #{url}"
          {:error, status}

        {:error, reason} ->
          IO.puts "❌ User #{user_id}: Request failed - #{inspect(reason)}"
          {:error, reason}
      end
    end)

    successful = Enum.count(results, fn {status, _} -> status == :success end)
    failed = Enum.count(results, fn {status, _} -> status == :error end)
    response_times = results
    |> Enum.filter(fn {status, _} -> status == :success end)
    |> Enum.map(fn {_, time} -> time end)

    IO.puts "✅ User #{user_id} completed: #{successful} successful, #{failed} failed"

    %{
      user_id: user_id,
      successful: successful,
      failed: failed,
      response_times: response_times
    }
  end
end

# Run the test
SimpleHttpLoadTest.main(System.argv())