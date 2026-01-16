#!/usr/bin/env elixir

Mix.install([
  {:finch, "~> 0.16"},
  {:jason, "~> 1.4"}
])

defmodule SimpleConnectivityTest do
  @moduledoc """
  Simple connectivity test to verify the server is responding properly
  before running large-scale load tests.
  """

  def main(args \\ []) do
    {options, _argv, _errors} = OptionParser.parse(args,
      switches: [host: :string, game_code: :string],
      aliases: [h: :host, g: :game_code]
    )

    host = Keyword.get(options, :host, "https://quiz-show.fly.dev")
    game_code = Keyword.get(options, :game_code)

    IO.puts """
    🔍 Simple Connectivity Test
    ============================
    Host: #{host}
    Game Code: #{game_code || "Will test general endpoints"}
    ============================
    """

    # Start Finch with minimal configuration
    {:ok, _} = Finch.start_link(name: TestFinch)

    run_connectivity_tests(host, game_code)

    Supervisor.stop(TestFinch)
  end

  defp run_connectivity_tests(host, game_code) do
    # Test 1: Basic connectivity
    test_endpoint(host, "/", "Home page")

    # Test 2: Play page
    test_endpoint(host, "/play", "Play page")

    # Test 3: Watch page
    test_endpoint(host, "/watch", "Watch page")

    # Test 4: Audience page
    test_endpoint(host, "/audience", "Audience page")

    # Test 5: Host page
    test_endpoint(host, "/host", "Host page")

    # Test 6: Specific game page (if game code provided)
    if game_code do
      test_endpoint(host, "/play/#{game_code}", "Game #{game_code} page")
    end

    IO.puts "\n✅ Connectivity test completed!"
  end

  defp test_endpoint(host, path, description) do
    url = "#{host}#{path}"

    IO.write "Testing #{description}... "

    start_time = System.monotonic_time(:millisecond)

    request = Finch.build(:get, url, [
      {"user-agent", "QuizShow-ConnectivityTest/1.0"},
      {"accept", "text/html,application/xhtml+xml"}
    ])

    case Finch.request(request, TestFinch, receive_timeout: 15_000) do
      {:ok, %Finch.Response{status: status, headers: headers}} when status in 200..299 ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        content_type = get_header_value(headers, "content-type")
        IO.puts "✅ #{status} (#{response_time}ms) [#{content_type}]"

      {:ok, %Finch.Response{status: status, headers: headers}} when status in 300..399 ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time

        location = get_header_value(headers, "location")
        IO.puts "🔄 #{status} redirect to #{location} (#{response_time}ms)"

      {:ok, %Finch.Response{status: status}} ->
        end_time = System.monotonic_time(:millisecond)
        response_time = end_time - start_time
        IO.puts "⚠️  #{status} (#{response_time}ms)"

      {:error, reason} ->
        IO.puts "❌ Error: #{inspect(reason)}"
    end
  end

  defp get_header_value(headers, header_name) do
    case Enum.find(headers, fn {key, _} -> String.downcase(key) == String.downcase(header_name) end) do
      {_, value} -> String.slice(value, 0, 50) <> if String.length(value) > 50, do: "...", else: ""
      nil -> "not found"
    end
  end
end

# Run the test
SimpleConnectivityTest.main(System.argv())