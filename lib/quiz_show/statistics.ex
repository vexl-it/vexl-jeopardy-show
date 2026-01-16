defmodule QuizShow.Statistics do
  @moduledoc """
  Module for handling real-time answer statistics and voting percentages.
  Provides live updates for audience participation and game analytics.
  """

  require Logger
  alias QuizShow.{Database, Questions, Players}

  @doc """
  Record an answer submission and update real-time statistics.
  """
  def record_answer_submission(question_id, player_id, answer, response_time) do
    Logger.debug("Recording answer submission for question #{question_id}")

    submission_id =
      "#{question_id}_#{player_id}_#{DateTime.utc_now() |> DateTime.to_unix(:microsecond)}"

    submission = %{
      id: submission_id,
      question_id: question_id,
      player_id: player_id,
      answer: answer,
      response_time: response_time,
      submitted_at: DateTime.utc_now()
    }

    case Database.dirty_write({:answer_submissions, submission.id, submission}) do
      :ok ->
        # Calculate and broadcast updated statistics
        update_live_statistics(question_id)
        {:ok, submission}

      error ->
        {:error, error}
    end
  end

  @doc """
  Get real-time answer statistics for a question.
  """
  def get_live_statistics(question_id) do
    submissions = get_submissions_by_question(question_id)
    calculate_statistics(submissions)
  end

  @doc """
  Get voting percentages for all answer options.
  """
  def get_voting_percentages(question_id) do
    case get_live_statistics(question_id) do
      {:ok, stats} ->
        {:ok, stats.percentage_distribution}

      error ->
        error
    end
  end

  @doc """
  Get leaderboard with real-time score updates.
  """
  def get_live_leaderboard(game_id) do
    case Players.list_game_players(game_id) do
      {:ok, players} ->
        leaderboard =
          players
          |> Enum.filter(&(&1.role == :player))
          |> Enum.sort_by(& &1.score, :desc)
          |> Enum.with_index(1)
          |> Enum.map(fn {player, rank} ->
            %{
              rank: rank,
              player_id: player.id,
              name: player.name,
              score: player.score,
              answers_submitted: count_player_answers(game_id, player.id),
              average_response_time: calculate_player_avg_response_time(game_id, player.id)
            }
          end)

        {:ok, leaderboard}

      error ->
        Logger.error("Failed to get players for leaderboard: #{inspect(error)}")
        error
    end
  end

  @doc """
  Get comprehensive game statistics.
  """
  def get_game_statistics(game_id) do
    with {:ok, players} <- Players.list_game_players(game_id),
         {:ok, questions} <- Questions.list_all_questions() do
      total_players = length(Enum.filter(players, &(&1.role == :player)))
      total_audience = length(Enum.filter(players, &(&1.role == :audience)))
      total_questions = length(questions)

      # Calculate engagement metrics
      engagement_stats = calculate_engagement_statistics(game_id)

      stats = %{
        total_players: total_players,
        total_audience: total_audience,
        total_questions: total_questions,
        active_players: count_active_players(game_id),
        questions_answered: count_answered_questions(game_id),
        average_response_time: calculate_overall_avg_response_time(game_id),
        engagement_rate: engagement_stats.engagement_rate,
        participation_rate: engagement_stats.participation_rate,
        timestamp: DateTime.utc_now()
      }

      {:ok, stats}
    else
      error ->
        Logger.error("Failed to calculate game statistics: #{inspect(error)}")
        error
    end
  end

  @doc """
  Start real-time statistics monitoring for a game.
  """
  def start_monitoring(game_id) do
    # Logger.info("Starting statistics monitoring for game #{game_id}")

    # Subscribe to answer submission events
    Phoenix.PubSub.subscribe(QuizShow.PubSub, "answer_submissions:#{game_id}")

    # Start periodic statistics updates
    schedule_statistics_update(game_id)
  end

  @doc """
  Stop real-time statistics monitoring for a game.
  """
  def stop_monitoring(game_id) do
    # Logger.info("Stopping statistics monitoring for game #{game_id}")
    Phoenix.PubSub.unsubscribe(QuizShow.PubSub, "answer_submissions:#{game_id}")
  end

  ## Private Functions

  defp update_live_statistics(question_id) do
    case get_live_statistics(question_id) do
      {:ok, stats} ->
        # Get game_id for broadcasting - use question to find game
        case Questions.get_question(question_id) do
          {:ok, question} ->
            # Try to get game_id from question or use a default approach
            game_id = question.game_id || "unknown"

            Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
              :live_statistics_updated,
              %{
                question_id: question_id,
                statistics: stats,
                timestamp: DateTime.utc_now()
              }
            })

          _ ->
            :ok
        end

      _ ->
        :ok
    end
  end

  defp calculate_statistics(submissions) do
    total_submissions = length(submissions)

    if total_submissions == 0 do
      {:ok, empty_statistics()}
    else
      # Calculate answer distribution
      answer_distribution =
        submissions
        |> Enum.group_by(& &1.answer)
        |> Enum.map(fn {answer, subs} -> {answer, length(subs)} end)
        |> Enum.into(%{})

      # Calculate percentage distribution
      percentage_distribution =
        answer_distribution
        |> Enum.map(fn {answer, count} ->
          {answer, Float.round(count / total_submissions * 100, 1)}
        end)
        |> Enum.into(%{})

      # Calculate response time statistics
      response_times = Enum.map(submissions, & &1.response_time)
      avg_response_time = Enum.sum(response_times) / length(response_times)
      min_response_time = Enum.min(response_times)
      max_response_time = Enum.max(response_times)

      statistics = %{
        total_answers: total_submissions,
        answer_distribution: answer_distribution,
        percentage_distribution: percentage_distribution,
        average_response_time: Float.round(avg_response_time, 0),
        min_response_time: min_response_time,
        max_response_time: max_response_time,
        response_time_distribution: calculate_response_time_distribution(response_times),
        timestamp: DateTime.utc_now()
      }

      {:ok, statistics}
    end
  end

  defp empty_statistics do
    %{
      total_answers: 0,
      answer_distribution: %{},
      percentage_distribution: %{},
      average_response_time: 0,
      min_response_time: 0,
      max_response_time: 0,
      response_time_distribution: %{},
      timestamp: DateTime.utc_now()
    }
  end

  defp calculate_response_time_distribution(response_times) do
    # Group response times into buckets (0-5s, 5-10s, 10-15s, 15-20s, 20+s)
    buckets = %{
      "0-5s" => 0,
      "5-10s" => 0,
      "10-15s" => 0,
      "15-20s" => 0,
      "20s+" => 0
    }

    response_times
    |> Enum.reduce(buckets, fn time_ms, acc ->
      time_s = time_ms / 1000

      cond do
        time_s <= 5 -> Map.update!(acc, "0-5s", &(&1 + 1))
        time_s <= 10 -> Map.update!(acc, "5-10s", &(&1 + 1))
        time_s <= 15 -> Map.update!(acc, "10-15s", &(&1 + 1))
        time_s <= 20 -> Map.update!(acc, "15-20s", &(&1 + 1))
        true -> Map.update!(acc, "20s+", &(&1 + 1))
      end
    end)
  end

  defp count_player_answers(game_id, player_id) do
    submissions = get_submissions_by_player(game_id, player_id)
    length(submissions)
  end

  defp calculate_player_avg_response_time(game_id, player_id) do
    submissions = get_submissions_by_player(game_id, player_id)

    if submissions != [] do
      response_times = Enum.map(submissions, & &1.response_time)
      Enum.sum(response_times) / length(response_times)
    else
      0
    end
  end

  defp count_active_players(game_id) do
    # Count players who have submitted at least one answer in the last 5 minutes
    cutoff_time = DateTime.add(DateTime.utc_now(), -5, :minute)

    submissions = get_submissions_by_game(game_id)

    submissions
    |> Enum.filter(&(DateTime.compare(&1.submitted_at, cutoff_time) == :gt))
    |> Enum.map(& &1.player_id)
    |> Enum.uniq()
    |> length()
  end

  defp count_answered_questions(game_id) do
    submissions = get_submissions_by_game(game_id)

    submissions
    |> Enum.map(& &1.question_id)
    |> Enum.uniq()
    |> length()
  end

  defp calculate_overall_avg_response_time(game_id) do
    submissions = get_submissions_by_game(game_id)

    if submissions != [] do
      response_times = Enum.map(submissions, & &1.response_time)
      Enum.sum(response_times) / length(response_times)
    else
      0
    end
  end

  defp calculate_engagement_statistics(game_id) do
    with {:ok, players} <- Players.list_game_players(game_id) do
      submissions = get_submissions_by_game(game_id)
      total_players = length(Enum.filter(players, &(&1.role == :player)))

      active_players =
        submissions
        |> Enum.map(& &1.player_id)
        |> Enum.uniq()
        |> length()

      engagement_rate = if total_players > 0, do: active_players / total_players * 100, else: 0

      # Calculate participation rate (answers per question per player)
      total_questions = count_answered_questions(game_id)
      expected_answers = total_players * total_questions
      actual_answers = length(submissions)

      participation_rate =
        if expected_answers > 0, do: actual_answers / expected_answers * 100, else: 0

      %{
        engagement_rate: Float.round(engagement_rate, 1),
        participation_rate: Float.round(participation_rate, 1)
      }
    else
      _ ->
        %{engagement_rate: 0.0, participation_rate: 0.0}
    end
  end

  defp schedule_statistics_update(game_id) do
    # Schedule periodic updates every 5 seconds
    Process.send_after(self(), {:update_statistics, game_id}, 5000)
  end

  # Helper functions for database operations
  defp get_submissions_by_question(question_id) do
    try do
      Database.dirty_match_object({:answer_submissions, :_, %{question_id: question_id}})
      |> Enum.map(fn {:answer_submissions, _id, submission} -> submission end)
    rescue
      _ -> []
    end
  end

  defp get_submissions_by_game(game_id) do
    try do
      Database.dirty_match_object({:answer_submissions, :_, %{game_id: game_id}})
      |> Enum.map(fn {:answer_submissions, _id, submission} -> submission end)
    rescue
      _ -> []
    end
  end

  defp get_submissions_by_player(game_id, player_id) do
    try do
      Database.dirty_match_object(
        {:answer_submissions, :_, %{game_id: game_id, player_id: player_id}}
      )
      |> Enum.map(fn {:answer_submissions, _id, submission} -> submission end)
    rescue
      _ -> []
    end
  end
end
