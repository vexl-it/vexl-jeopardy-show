#!/usr/bin/env elixir

Mix.install([
  {:websocket_client, "~> 1.5"},
  {:jason, "~> 1.4"},
  {:hackney, "~> 1.18"},
  {:uuid, "~> 1.1"}
])

defmodule GameHostSimulator do
  @moduledoc """
  Simulates a game host for Quiz Show load testing.

  This script:
  1. Creates a new game
  2. Manages game flow (start, reveal questions, end)
  3. Controls timing and progression
  4. Monitors player responses
  """

  require Logger

  defstruct [
    :host_url,
    :game_code,
    :host_password,
    :ws_pid,
    :game_state,
    :questions,
    :current_question_index,
    :start_time
  ]

  @question_reveal_time 30_000  # 30 seconds per question
  @time_between_questions 5_000 # 5 seconds between questions

  def start_simulation(host_url, questions_count \\ 10) do
    IO.puts "🎯 Starting Game Host Simulation"
    IO.puts "Host URL: #{host_url}"
    IO.puts "Questions to simulate: #{questions_count}"

    state = %__MODULE__{
      host_url: host_url,
      game_code: nil,
      host_password: "host123",  # Default test password
      ws_pid: nil,
      game_state: :initializing,
      questions: generate_test_questions(questions_count),
      current_question_index: 0,
      start_time: DateTime.utc_now()
    }

    # Step 1: Create game
    case create_game(state) do
      {:ok, game_code} ->
        state = %{state | game_code: game_code, game_state: :waiting}
        IO.puts "✅ Game created with code: #{game_code}"

        # Step 2: Start game loop
        run_game_session(state)

      {:error, reason} ->
        IO.puts "❌ Failed to create game: #{inspect(reason)}"
        {:error, reason}
    end
  end

  defp create_game(state) do
    # For simulation, we'll generate a game code
    # In real scenario, this would call the admin API
    game_code = generate_game_code()
    {:ok, game_code}
  end

  defp run_game_session(state) do
    IO.puts "🎮 Starting game session with code: #{state.game_code}"

    # Wait for players to join
    IO.puts "⏳ Waiting 30 seconds for players to join..."
    :timer.sleep(30_000)

    # Start the game
    state = %{state | game_state: :in_progress}
    IO.puts "🚀 Starting game with #{length(state.questions)} questions"

    # Run through all questions
    run_questions(state)
  end

  defp run_questions(state) do
    Enum.reduce(state.questions, state, fn question, acc_state ->
      question_num = acc_state.current_question_index + 1

      IO.puts "❓ Question #{question_num}/#{length(state.questions)}: #{String.slice(question.text, 0, 50)}..."

      # Reveal question
      reveal_question(acc_state, question)

      # Wait for answers
      IO.puts "⏱️  Waiting #{@question_reveal_time / 1000} seconds for answers..."
      :timer.sleep(@question_reveal_time)

      # Close question
      close_question(acc_state, question)

      # Brief pause between questions
      if question_num < length(state.questions) do
        IO.puts "⏸️  Pausing #{@time_between_questions / 1000} seconds before next question..."
        :timer.sleep(@time_between_questions)
      end

      %{acc_state | current_question_index: question_num}
    end)
    |> finish_game()
  end

  defp reveal_question(state, question) do
    # Simulate revealing question to all players
    broadcast_question = %{
      event: "question_revealed",
      payload: %{
        question: question,
        deadline: DateTime.add(DateTime.utc_now(), @question_reveal_time, :millisecond)
      }
    }

    # In a real implementation, this would broadcast via PubSub
    Logger.info("Broadcasting question: #{question.text}")
  end

  defp close_question(state, question) do
    # Simulate closing question and showing results
    broadcast_close = %{
      event: "question_closed",
      payload: %{
        question: question,
        correct_answer: question.answer,
        statistics: generate_mock_statistics()
      }
    }

    Logger.info("Closing question and showing results")
  end

  defp finish_game(state) do
    IO.puts "🏁 Game finished!"

    # Calculate game duration
    duration = DateTime.diff(DateTime.utc_now(), state.start_time, :second)
    IO.puts "⏱️  Total game duration: #{duration} seconds"

    # Broadcast game end
    broadcast_game_end = %{
      event: "game_finished",
      payload: %{
        final_leaderboard: generate_mock_leaderboard()
      }
    }

    IO.puts "✅ Game simulation completed"
    {:ok, state}
  end

  defp generate_test_questions(count) do
    Enum.map(1..count, fn i ->
      %{
        id: UUID.uuid4(),
        text: "Question #{i}: What is the answer to this test question?",
        choices: ["Option A", "Option B", "Option C", "Option D"],
        answer: "A",
        value: 100 * i,
        category: "Test Category #{rem(i, 3) + 1}",
        difficulty: Enum.random([:easy, :medium, :hard])
      }
    end)
  end

  defp generate_mock_statistics do
    %{
      total_responses: :rand.uniform(500) + 50,
      answer_distribution: %{
        "A" => :rand.uniform(40) + 10,
        "B" => :rand.uniform(30) + 5,
        "C" => :rand.uniform(20) + 5,
        "D" => :rand.uniform(10) + 5
      }
    }
  end

  defp generate_mock_leaderboard do
    Enum.map(1..10, fn i ->
      %{
        rank: i,
        name: "Player#{i}",
        score: :rand.uniform(5000) + 1000
      }
    end)
    |> Enum.sort_by(& &1.score, :desc)
    |> Enum.with_index(1)
    |> Enum.map(fn {player, rank} -> %{player | rank: rank} end)
  end

  defp generate_game_code do
    :rand.uniform(999999)
    |> Integer.to_string()
    |> String.pad_leading(6, "0")
  end
end

# Stage Player Simulator
defmodule StagePlayerSimulator do
  @moduledoc """
  Simulates competitive stage players for Quiz Show load testing.
  """

  require Logger

  defstruct [
    :player_id,
    :player_name,
    :game_code,
    :host_url,
    :ws_pid,
    :score,
    :connected_at,
    :answers_submitted,
    :performance_profile
  ]

  def start_player(host_url, game_code, player_name, performance_profile \\ :average) do
    state = %__MODULE__{
      player_id: UUID.uuid4(),
      player_name: player_name,
      game_code: game_code,
      host_url: host_url,
      ws_pid: nil,
      score: 0,
      connected_at: DateTime.utc_now(),
      answers_submitted: 0,
      performance_profile: performance_profile
    }

    # Connect to the game
    case connect_to_game(state) do
      {:ok, updated_state} ->
        IO.puts "✅ Stage player #{player_name} connected to game #{game_code}"
        player_loop(updated_state)

      {:error, reason} ->
        IO.puts "❌ Failed to connect stage player #{player_name}: #{inspect(reason)}"
        {:error, reason}
    end
  end

  defp connect_to_game(state) do
    # Simulate connecting to the game as a stage player
    IO.puts "🔌 Connecting stage player #{state.player_name}..."

    # In real implementation, establish WebSocket connection
    # and send join_game message with role: "player", participation_type: "competing"

    {:ok, state}
  end

  defp player_loop(state) do
    receive do
      {:question_revealed, question} ->
        # Simulate answering based on performance profile
        answer_delay = calculate_answer_delay(state.performance_profile)

        spawn(fn ->
          :timer.sleep(answer_delay)
          answer = generate_answer(question, state.performance_profile)
          send(self(), {:submit_answer, answer})
        end)

        player_loop(state)

      {:submit_answer, answer} ->
        # Submit answer
        Logger.info("#{state.player_name} submitting answer: #{answer}")
        updated_state = %{state | answers_submitted: state.answers_submitted + 1}
        player_loop(updated_state)

      {:game_finished} ->
        IO.puts "🏁 Stage player #{state.player_name} finished game with #{state.answers_submitted} answers"
        :ok

      {:stop} ->
        :ok

    after
      300_000 -> # 5 minute timeout
        IO.puts "⏱️  Stage player #{state.player_name} timed out"
        :ok
    end
  end

  defp calculate_answer_delay(:fast), do: :rand.uniform(3_000) + 1_000      # 1-4 seconds
  defp calculate_answer_delay(:average), do: :rand.uniform(10_000) + 5_000  # 5-15 seconds
  defp calculate_answer_delay(:slow), do: :rand.uniform(15_000) + 15_000    # 15-30 seconds

  defp generate_answer(question, performance_profile) do
    # Simulate different answer accuracy based on performance
    correct_probability = case performance_profile do
      :fast -> 0.85      # 85% accuracy
      :average -> 0.70   # 70% accuracy
      :slow -> 0.55      # 55% accuracy
    end

    if :rand.uniform() < correct_probability do
      question.answer
    else
      # Generate random wrong answer
      wrong_choices = question.choices -- [question.answer]
      Enum.random(wrong_choices)
    end
  end
end

# Run simulation
[host_url | _] = System.argv()
host_url = host_url || "https://quiz-show.fly.dev"

IO.puts "Starting Game Host and Stage Player Simulation"

# Start host simulation
Task.async(fn ->
  GameHostSimulator.start_simulation(host_url, 10)
end)

# Wait a moment for game creation
:timer.sleep(5_000)

# Start stage players
game_code = "123456" # Would get this from host simulation

stage_players = [
  {"CompetitivePlayer1", :fast},
  {"CompetitivePlayer2", :average},
  {"CompetitivePlayer3", :slow}
]

Enum.each(stage_players, fn {name, profile} ->
  Task.async(fn ->
    StagePlayerSimulator.start_player(host_url, game_code, name, profile)
  end)
  :timer.sleep(1_000)
end)

# Keep simulation running
:timer.sleep(600_000) # Run for 10 minutes