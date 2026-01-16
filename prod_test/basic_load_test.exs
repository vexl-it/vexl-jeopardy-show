#!/usr/bin/env elixir

Mix.install([
  {:finch, "~> 0.16"},
  {:jason, "~> 1.4"}
])

defmodule BasicLoadTest do
  @moduledoc """
  Basic load test with minimal Finch configuration to ensure connectivity works.
  """

  def main(args \\ []) do
    {options, _argv, _errors} = OptionParser.parse(args,
      switches: [host: :string, requests: :integer, concurrent: :integer],
      aliases: [h: :host, r: :requests, c: :concurrent]
    )

    host = Keyword.get(options, :host, "https://quiz-show.fly.dev")
    total_requests = Keyword.get(options, :requests, 100)
    concurrent_users = Keyword.get(options, :concurrent, 10)

    IO.puts """
    🔥 Basic Load Test (Minimal Finch Config)
    ==========================================
    Host: #{host}
    Total Requests: #{total_requests}
    Concurrent Users: #{concurrent_users}
    ==========================================
    """

    # Start Finch with default configuration (no custom pools)
    {:ok, _} = Finch.start_link(name: BasicTest)

    # Test single request first
    IO.puts "🔍 Testing single request first..."
    case test_single_request(host) do
      :ok ->
        IO.puts "✅ Single request successful, proceeding with load test..."
        run_basic_load_test(host, total_requests, concurrent_users)
      :error ->
        IO.puts "❌ Single request failed, check connectivity and server status"
    end

    # Clean shutdown
    Supervisor.stop(BasicTest)
  end

  defp test_single_request(host) do
    request = Finch.build(:get, host, [
      {"user-agent", "QuizShow-BasicTest/1.0"},
      {"accept", "text/html"}
    ])

    case Finch.request(request, BasicTest, receive_timeout: 15_000) do
      {:ok, %Finch.Response{status: status}} when status in 200..399 ->
        IO.puts "✅ Single request: HTTP #{status}"
        :ok

      {:ok, %Finch.Response{status: status}} ->
        IO.puts "⚠️  Single request: HTTP #{status}"
        :error

      {:error, reason} ->
        IO.puts "❌ Single request failed: #{inspect(reason)}"
        :error
    end
  end

  defp run_basic_load_test(host, total_requests, concurrent_users) do
    IO.puts "🚀 Starting basic load test..."

    start_time = System.monotonic_time(:millisecond)

    # Create tasks for concurrent users
    requests_per_user = div(total_requests, concurrent_users)

    tasks = Enum.map(1..concurrent_users, fn user_id ->
      Task.async(fn ->
        run_user_requests(host, user_id, requests_per_user)
      end)
    end)

    # Wait for all tasks to complete
    results = Task.await_many(tasks, 300_000)  # 5 minute timeout

    end_time = System.monotonic_time(:millisecond)
    duration = (end_time - start_time) / 1000

    # Analyze results
    total_successful = results |> Enum.map(& &1.successful) |> Enum.sum()
    total_failed = results |> Enum.map(& &1.failed) |> Enum.sum()

    all_response_times = results
    |> Enum.flat_map(& &1.response_times)

    avg_response_time = if length(all_response_times) > 0 do
      Enum.sum(all_response_times) / length(all_response_times)
    else
      0
    end

    success_rate = if total_requests > 0 do
      (total_successful / total_requests) * 100
    else
      0
    end

    requests_per_second = if duration > 0 do
      total_successful / duration
    else
      0
    end

    IO.puts """

    📊 BASIC LOAD TEST RESULTS
    ==========================
    Duration: #{safe_round(duration, 1)} seconds
    Total Requests: #{total_requests}
    Successful: #{total_successful}
    Failed: #{total_failed}
    Success Rate: #{safe_round(success_rate, 1)}%
    Requests/Second: #{safe_round(requests_per_second, 1)}
    Avg Response Time: #{safe_round(avg_response_time, 1)}ms

    🔍 Check your server logs for #{total_successful} HTTP requests!
    """
  end

  defp run_user_requests(host, user_id, request_count) do
    IO.puts "👤 User #{user_id} making #{request_count} requests..."

    # Test different paths
    paths = ["/", "/play", "/watch", "/audience"]

    results = Enum.map(1..request_count, fn req_num ->
      path = Enum.at(paths, rem(req_num - 1, length(paths)))
      url = "#{host}#{path}"

      # Small delay between requests
      :timer.sleep(:rand.uniform(1000) + 200)

      make_basic_request(url, user_id, req_num)
    end)

    successful = Enum.count(results, &(&1.success))
    failed = request_count - successful
    response_times = results
    |> Enum.filter(&(&1.success))
    |> Enum.map(&(&1.response_time))

    IO.puts "✅ User #{user_id} completed: #{successful}/#{request_count} successful"

    %{
      user_id: user_id,
      successful: successful,
      failed: failed,
      response_times: response_times
    }
  end

  defp make_basic_request(url, user_id, req_num) do
    start_time = System.monotonic_time(:millisecond)

    request = Finch.build(:get, url, [
      {"user-agent", "QuizShow-BasicTest/1.0"},
      {"accept", "text/html,application/xhtml+xml"}
    ])

    case Finch.request(request, BasicTest, receive_timeout: 15_000) do
      {:ok, %Finch.Response{status: status}} when status in 200..399 ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        if rem(req_num, 10) == 0 do
          IO.puts "✅ User #{user_id}, Request #{req_num}: #{status} (#{response_time}ms)"
        end

        %{success: true, status: status, response_time: response_time}

      {:ok, %Finch.Response{status: status}} ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        IO.puts "⚠️  User #{user_id}, Request #{req_num}: HTTP #{status} (#{response_time}ms)"
        %{success: false, status: status, response_time: response_time}

      {:error, reason} ->
        IO.puts "❌ User #{user_id}, Request #{req_num}: #{inspect(reason)}"
        %{success: false, error: reason, response_time: 0}
    end
  end

  # Helper function for safe rounding
  defp safe_round(value, precision) when is_float(value) do
    Float.round(value, precision)
  end

  defp safe_round(value, _precision) when is_integer(value) do
    value
  end

  defp safe_round(value, precision) do
    value
    |> to_float()
    |> Float.round(precision)
  end

  defp to_float(value) when is_integer(value), do: value * 1.0
  defp to_float(value) when is_float(value), do: value
  defp to_float(_), do: 0.0
end

# Run the test
BasicLoadTest.main(System.argv())