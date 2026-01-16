defmodule QuizShow.GameServer do
  @moduledoc """
  GenServer for managing individual game processes and state machines.
  Each game runs as a separate process to handle real-time game logic.
  """

  use GenServer
  require Logger

  alias QuizShow.{Games, Players, Questions}

  defstruct [
    :game_id,
    :state,
    :current_question_id,
    :current_player_id,
    :round,
    :round_type,
    :question_start_time,
    :question_timer_ref,
    :settings,
    :players_ready,
    :answer_deadline,
    :statistics,
    :broadcast_batch,
    :batch_timer_ref
  ]

  ## Client API

  @doc """
  Starts a game server process.
  """
  def start_link(game_id) do
    GenServer.start_link(__MODULE__, game_id, name: via_tuple(game_id))
  end

  @doc """
  Starts the game (transition from waiting to in_progress).
  """
  def start_game(game_id) do
    GenServer.call(via_tuple(game_id), :start_game)
  end

  @doc """
  Pauses the current game.
  """
  def pause_game(game_id) do
    GenServer.call(via_tuple(game_id), :pause_game)
  end

  @doc """
  Resumes a paused game.
  """
  def resume_game(game_id) do
    GenServer.call(via_tuple(game_id), :resume_game)
  end

  @doc """
  Ends the game.
  """
  def end_game(game_id) do
    GenServer.call(via_tuple(game_id), :end_game)
  end

  @doc """
  Reveals the next question.
  """
  def reveal_question(game_id, question_id) do
    GenServer.call(via_tuple(game_id), {:reveal_question, question_id})
  end

  @doc """
  Submits a player's answer.
  """
  def submit_answer(game_id, player_id, answer) do
    GenServer.call(via_tuple(game_id), {:submit_answer, player_id, answer})
  end

  @doc """
  Closes the current question and moves to next.
  """
  def close_question(game_id) do
    GenServer.call(via_tuple(game_id), :close_question)
  end

  @doc """
  Mark a stage player as ready/answered for early question closure.
  """
  def mark_player_ready(game_id, player_id) do
    GenServer.call(via_tuple(game_id), {:mark_player_ready, player_id})
  end

  @doc """
  Gets the current game state.
  """
  def get_state(game_id) do
    GenServer.call(via_tuple(game_id), :get_state)
  end

  @doc """
  Checks if a game server is running.
  """
  def game_running?(game_id) do
    case GenServer.whereis(via_tuple(game_id)) do
      nil -> false
      _pid -> true
    end
  end

  ## GenServer Callbacks

  @impl true
  def init(game_id) do
    # Logger.info("Starting game server for game #{game_id}")

    case Games.get_game_state(game_id) do
      {:ok, game} ->
        state = %__MODULE__{
          game_id: game_id,
          state: game.status || :waiting,
          current_question_id: nil,
          current_player_id: nil,
          round: game.round || 1,
          round_type: :jeopardy,
          question_start_time: nil,
          question_timer_ref: nil,
          settings: game.settings || default_settings(),
          players_ready: MapSet.new(),
          answer_deadline: nil,
          statistics: %{
            questions_answered: 0,
            total_questions: 0,
            average_response_time: 0
          },
          broadcast_batch: %{
            score_updates: [],
            leaderboard_needs_update: false
          },
          batch_timer_ref: nil
        }

        # Subscribe to game updates
        Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game_id}")

        {:ok, state}

      {:error, reason} ->
        Logger.error("Failed to initialize game server for #{game_id}: #{inspect(reason)}")
        {:stop, reason}
    end
  end

  @impl true
  def handle_call(:start_game, _from, %{state: :waiting} = state) do
    # Logger.info("Starting game #{state.game_id}")

    # Update database first, then broadcast
    case Games.update_game_status(state.game_id, :in_progress) do
      :ok ->
        new_state = %{state | state: :in_progress}
        broadcast_state_change(state.game_id, :in_progress)
        {:reply, :ok, new_state}

      error ->
        Logger.error("Failed to start game #{state.game_id}: #{inspect(error)}")
        {:reply, error, state}
    end
  end

  def handle_call(:start_game, _from, state) do
    {:reply, {:error, :invalid_state}, state}
  end

  @impl true
  def handle_call(:pause_game, _from, %{state: :in_progress} = state) do
    # Logger.info("Pausing game #{state.game_id}")

    # Cancel any active timers
    if state.question_timer_ref do
      Process.cancel_timer(state.question_timer_ref)
    end

    new_state = %{state | state: :paused, question_timer_ref: nil}

    broadcast_state_change(state.game_id, :paused)
    {:reply, :ok, new_state}
  end

  def handle_call(:pause_game, _from, state) do
    {:reply, {:error, :invalid_state}, state}
  end

  @impl true
  def handle_call(:resume_game, _from, %{state: :paused} = state) do
    # Logger.info("Resuming game #{state.game_id}")

    new_state = %{state | state: :in_progress}

    # Restart question timer if there's an active question
    new_state =
      if state.current_question_id do
        restart_question_timer(new_state)
      else
        new_state
      end

    broadcast_state_change(state.game_id, :in_progress)
    {:reply, :ok, new_state}
  end

  def handle_call(:resume_game, _from, state) do
    {:reply, {:error, :invalid_state}, state}
  end

  @impl true
  def handle_call(:end_game, _from, state) do
    # Logger.info("Ending game #{state.game_id}")

    # Cancel any active timers
    if state.question_timer_ref do
      Process.cancel_timer(state.question_timer_ref)
    end

    # Calculate final statistics
    final_stats = calculate_final_statistics(state.game_id)

    new_state = %{state | state: :finished, question_timer_ref: nil, statistics: final_stats}

    broadcast_game_ended(state.game_id, final_stats)
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:reveal_question, question_id}, _from, %{state: :in_progress} = state) do
    # Logger.info("Revealing question #{question_id} in game #{state.game_id}")

    case Questions.reveal_question(question_id) do
      {:ok, question} ->
        # Start question timer
        answer_time =
          Map.get(state.settings, :audience_answer_time) ||
            Map.get(state.settings, :answer_time, 30)

        timer_ref = start_question_timer(answer_time)

        answer_deadline =
          DateTime.add(DateTime.utc_now(), answer_time, :second)

        new_state = %{
          state
          | current_question_id: question_id,
            question_start_time: DateTime.utc_now(),
            question_timer_ref: timer_ref,
            answer_deadline: answer_deadline,
            players_ready: MapSet.new()
        }

        broadcast_question_revealed(state.game_id, question, answer_deadline)
        {:reply, {:ok, question}, new_state}

      error ->
        {:reply, error, state}
    end
  end

  def handle_call({:reveal_question, _question_id}, _from, state) do
    {:reply, {:error, :invalid_state}, state}
  end

  @impl true
  def handle_call({:submit_answer, player_id, answer}, _from, state) do
    cond do
      state.state != :in_progress ->
        {:reply, {:error, :game_not_active}, state}

      is_nil(state.current_question_id) ->
        {:reply, {:error, :no_active_question}, state}

      DateTime.compare(DateTime.utc_now(), state.answer_deadline) == :gt ->
        {:reply, {:error, :answer_deadline_passed}, state}

      true ->
        response_time = calculate_response_time(state.question_start_time)
        require Logger

        # Logger.info(
        #   "🔥 GameServer: Validating answer for question_id: #{inspect(state.current_question_id)}, player_id: #{inspect(player_id)}"
        # )

        # Get the game context for accurate scoring with game grid
        game =
          case Games.get_game_state(state.game_id) do
            {:ok, game} -> game
            _ -> nil
          end

        case Questions.validate_answer(
               state.current_question_id,
               player_id,
               answer,
               response_time,
               state.round,
               game
             ) do
          {:ok, result} ->
            # Logger.info("🔥 GameServer: Answer validation successful: #{inspect(result)}")

            # Only mark competing players as ready (not audience players)
            new_state =
              if is_competing_player?(state.game_id, player_id) do
                # Logger.info("🔥 GameServer: Marking competing player #{player_id} as ready")
                %{state | players_ready: MapSet.put(state.players_ready, player_id)}
              else
                # Logger.info("🔥 GameServer: Player #{player_id} is audience - not counting for early closure")
                state
              end

            broadcast_answer_received(state.game_id, player_id, result)

            # Keep countdown running even if all players have answered
            # The question will only close when the original timer expires
            {:reply, {:ok, result}, new_state}

          error ->
            Logger.error("🔥 GameServer: Answer validation failed: #{inspect(error)}")
            {:reply, error, state}
        end
    end
  end

  @impl true
  def handle_call(:close_question, _from, state) do
    if state.current_question_id do
      # Logger.info("Closing question #{state.current_question_id} in game #{state.game_id}")

      # Cancel timer
      if state.question_timer_ref do
        Process.cancel_timer(state.question_timer_ref)
      end

      # Close the question
      Questions.close_question(state.current_question_id)

      # Update statistics
      new_stats = update_statistics(state.statistics, state.current_question_id)

      new_state = %{
        state
        | current_question_id: nil,
          question_start_time: nil,
          question_timer_ref: nil,
          answer_deadline: nil,
          players_ready: MapSet.new(),
          statistics: new_stats
      }

      broadcast_question_closed(state.game_id, state.current_question_id)
      {:reply, :ok, new_state}
    else
      {:reply, {:error, :no_active_question}, state}
    end
  end

  @impl true
  def handle_call({:mark_player_ready, player_id}, _from, state) do
    # Logger.info("🔥 GameServer: Manually marking stage player #{player_id} as ready")

    # Only mark competing players as ready
    new_state =
      if is_competing_player?(state.game_id, player_id) do
        # Logger.info("🔥 GameServer: Adding stage player #{player_id} to ready set")
        # Keep countdown running even if all players are ready - let the timer expire naturally
        %{state | players_ready: MapSet.put(state.players_ready, player_id)}
      else
        # Logger.info("🔥 GameServer: Player #{player_id} is not competing - not marking as ready")
        state
      end

    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    game_state = %{
      game_id: state.game_id,
      state: state.state,
      current_question_id: state.current_question_id,
      round: state.round,
      round_type: state.round_type,
      answer_deadline: state.answer_deadline,
      players_ready_count: MapSet.size(state.players_ready),
      statistics: state.statistics
    }

    {:reply, game_state, state}
  end

  @impl true
  def handle_info(:question_timeout, state) do
    # Logger.info("Question timeout reached for game #{state.game_id}")

    if state.current_question_id do
      # Auto-close the question
      Questions.close_question(state.current_question_id)

      # Broadcast both timeout and closed so audience sees the answer
      broadcast_question_timeout(state.game_id)
      broadcast_question_closed(state.game_id, state.current_question_id)

      new_state = %{
        state
        | current_question_id: nil,
          question_start_time: nil,
          question_timer_ref: nil,
          answer_deadline: nil,
          players_ready: MapSet.new()
      }

      {:noreply, new_state}
    else
      {:noreply, state}
    end
  end

  @impl true
  def handle_info({:player_joined, player}, state) do
    Logger.info("Player #{player.name} joined game #{state.game_id}")
    {:noreply, state}
  end

  @impl true
  def handle_info({:player_left, player_id}, state) do
    # Logger.info("Player #{player_id} left game #{state.game_id}")

    # Remove from ready set if present
    new_state = %{state | players_ready: MapSet.delete(state.players_ready, player_id)}

    {:noreply, new_state}
  end

  @impl true
  def handle_info(:flush_leaderboard_batch, state) do
    # Cancel any existing batch timer
    if state.batch_timer_ref do
      Process.cancel_timer(state.batch_timer_ref)
    end

    # Set new timer for 2 seconds (debounce period)
    batch_timer_ref = Process.send_after(self(), :execute_leaderboard_update, 2000)

    new_state = %{
      state
      | broadcast_batch: %{state.broadcast_batch | leaderboard_needs_update: true},
        batch_timer_ref: batch_timer_ref
    }

    {:noreply, new_state}
  end

  @impl true
  def handle_info(:execute_leaderboard_update, state) do
    # Execute the batched leaderboard update
    if state.broadcast_batch.leaderboard_needs_update do
      broadcast_leaderboard_update(state.game_id)
    end

    # Reset batch state
    new_state = %{
      state
      | broadcast_batch: %{score_updates: [], leaderboard_needs_update: false},
        batch_timer_ref: nil
    }

    {:noreply, new_state}
  end

  @impl true
  def handle_info(_msg, state) do
    {:noreply, state}
  end

  ## Private Functions

  defp via_tuple(game_id) do
    {:via, Registry, {QuizShow.GameRegistry, game_id}}
  end

  defp default_settings do
    %{
      categories_per_round: 4,
      questions_per_category: 5,
      answer_time: 30,
      final_jeopardy_time: 60,
      use_random_final_jeopardy: true,
      show_audience_leaderboard: true,
      allow_audience_participation: true,
      final_jeopardy_category: nil,
      auto_advance_questions: false
    }
  end

  defp start_question_timer(timeout_seconds) do
    Process.send_after(self(), :question_timeout, timeout_seconds * 1000)
  end

  defp restart_question_timer(state) do
    if state.answer_deadline do
      remaining_time = DateTime.diff(state.answer_deadline, DateTime.utc_now(), :millisecond)

      if remaining_time > 0 do
        timer_ref = Process.send_after(self(), :question_timeout, remaining_time)
        %{state | question_timer_ref: timer_ref}
      else
        # Deadline already passed
        send(self(), :question_timeout)
        state
      end
    else
      state
    end
  end

  defp calculate_response_time(start_time) do
    DateTime.diff(DateTime.utc_now(), start_time, :millisecond)
  end

  defp update_statistics(stats, question_id) do
    case Questions.get_answer_statistics(question_id) do
      {:ok, question_stats} ->
        %{
          stats
          | questions_answered: stats.questions_answered + 1,
            average_response_time: calculate_new_average_response_time(stats, question_stats)
        }

      _ ->
        %{stats | questions_answered: stats.questions_answered + 1}
    end
  end

  defp calculate_new_average_response_time(stats, question_stats) do
    if question_stats.average_response_time do
      current_total = stats.average_response_time * stats.questions_answered
      new_total = current_total + question_stats.average_response_time
      new_total / (stats.questions_answered + 1)
    else
      stats.average_response_time
    end
  end

  defp calculate_final_statistics(game_id) do
    case Players.list_game_players(game_id) do
      {:ok, players} ->
        %{
          total_players: length(players),
          final_scores: Enum.map(players, &{&1.name, &1.score}),
          winner: determine_winner(players)
        }

      _ ->
        %{total_players: 0, final_scores: [], winner: nil}
    end
  end

  defp determine_winner(players) do
    case Enum.max_by(players, & &1.score, fn -> nil end) do
      nil -> nil
      winner -> %{name: winner.name, score: winner.score}
    end
  end

  # Enhanced broadcast functions with real-time statistics

  defp broadcast_state_change(game_id, new_state) do
    require Logger

    # Logger.info("🔥 GameServer: Broadcasting state change to #{new_state} for game #{game_id}")

    # Get full game state for broadcasting
    case Games.get_game_state(game_id) do
      {:ok, game_state} ->
        # Logger.info("🔥 GameServer: Game state from DB: #{inspect(game_state.status)}")

        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game_id}",
          {:game_state_changed, game_state}
        )

        # Also broadcast to statistics channel for real-time monitoring
        Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
          :state_statistics_updated,
          %{
            state: new_state,
            timestamp: DateTime.utc_now(),
            active_players: count_active_players(game_id)
          }
        })

      _ ->
        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game_id}",
          {:state_changed, new_state}
        )
    end
  end

  defp broadcast_question_revealed(game_id, question, deadline) do
    require Logger

    # Logger.info(
    #   "🔥 GameServer: Broadcasting question_revealed to game_updates:#{game_id} and question_updates:#{game_id}"
    # )

    # Logger.info("🔥 GameServer: Question text: #{inspect(question.text)}")

    # Broadcast to main game channel
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:question_revealed, question, deadline}
    )

    # Broadcast to question-specific channel for real-time answer tracking
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "question_updates:#{game_id}", {
      :question_revealed,
      %{
        question: question,
        deadline: deadline,
        answer_stats: %{total_answers: 0, answer_distribution: %{}},
        timestamp: DateTime.utc_now()
      }
    })
  end

  defp broadcast_answer_received(game_id, player_id, result) do
    # OPTIMIZATION: Only broadcast compact answer notification
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:answer_submitted, player_id, result}
    )

    # Update and broadcast real-time statistics with reduced frequency
    question_id = result.answer_record.question_id

    case calculate_live_answer_statistics(question_id) do
      {:ok, live_stats} ->
        # OPTIMIZATION: Only broadcast statistics updates every 2 seconds
        # This is handled by the debounced batch broadcast
        Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
          :answer_statistics_updated,
          %{
            question_id: question_id,
            total_answers: live_stats.total_answers,
            # OPTIMIZATION: Remove detailed distributions for most broadcasts
            timestamp: DateTime.utc_now()
          }
        })

        # OPTIMIZATION: Debounce leaderboard updates to reduce broadcast frequency
        # Only broadcast leaderboard once every 2-3 seconds during active answer periods
        if result.score_change > 0 do
          schedule_debounced_leaderboard_update(game_id)
        end

      _ ->
        :ok
    end
  end

  # OPTIMIZATION: Debounce leaderboard updates to reduce broadcast storms
  defp schedule_debounced_leaderboard_update(_game_id) do
    # Send message to self to batch leaderboard updates
    send(self(), :flush_leaderboard_batch)
  end

  defp broadcast_question_closed(game_id, question_id) do
    # Get final question results
    case Questions.get_answer_statistics(question_id) do
      {:ok, results} ->
        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game_id}",
          {:question_closed, question_id}
        )

        # Broadcast final statistics
        Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
          :question_results_final,
          %{
            question_id: question_id,
            final_statistics: results,
            timestamp: DateTime.utc_now()
          }
        })

        # Update leaderboard with final scores
        broadcast_leaderboard_update(game_id)

      _ ->
        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game_id}",
          {:question_closed, question_id}
        )
    end
  end

  defp broadcast_question_timeout(game_id) do
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "game_updates:#{game_id}", {:question_timeout})

    # Broadcast timeout statistics
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
      :question_timeout,
      %{
        timestamp: DateTime.utc_now(),
        reason: "timeout"
      }
    })
  end

  defp broadcast_game_ended(game_id, final_stats) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:game_ended, final_stats}
    )

    # Broadcast comprehensive final statistics
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
      :game_ended_final_stats,
      %{
        final_statistics: final_stats,
        game_duration: calculate_game_duration(game_id),
        total_questions: final_stats.total_questions || 0,
        total_participants: final_stats.total_players || 0,
        timestamp: DateTime.utc_now()
      }
    })
  end

  defp broadcast_leaderboard_update(game_id) do
    # Use existing Players functions
    case Players.list_game_players(game_id) do
      {:ok, players} ->
        # Create a simple leaderboard from regular players
        # OPTIMIZATION: Only send top 10 to reduce bandwidth
        leaderboard =
          players
          |> Enum.filter(&(&1.role == :player))
          |> Enum.sort_by(& &1.score, :desc)
          |> Enum.take(10)
          |> Enum.with_index(1)
          |> Enum.map(fn {player, position} ->
            %{
              position: position,
              name: player.name,
              score: player.score,
              id: player.id
            }
          end)

        # Create audience leaderboard from audience players
        # OPTIMIZATION: Only send top 10 to reduce bandwidth
        audience_leaderboard =
          players
          |> Enum.filter(&(&1.role == :audience && &1.participation_type == :play_along))
          |> Enum.sort_by(& &1.score, :desc)
          |> Enum.take(10)
          |> Enum.with_index(1)
          |> Enum.map(fn {player, position} ->
            %{
              position: position,
              name: player.name,
              score: player.score,
              id: player.id
            }
          end)

        # OPTIMIZATION: Send compact data structure
        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game_id}",
          {:leaderboard_updated, %{regular: leaderboard, audience: audience_leaderboard}}
        )

        # Also broadcast to statistics for monitoring
        Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
          :leaderboard_updated,
          %{
            regular_leaderboard: leaderboard,
            audience_leaderboard: audience_leaderboard,
            timestamp: DateTime.utc_now()
          }
        })

      _ ->
        :ok
    end
  end

  # Helper functions for enhanced broadcasting
  defp count_active_players(game_id) do
    case Players.list_game_players(game_id) do
      {:ok, players} ->
        players
        |> Enum.filter(&(&1.role == :player))
        |> length()

      _ ->
        0
    end
  end

  defp calculate_live_answer_statistics(question_id) do
    case Questions.get_answer_statistics(question_id) do
      {:ok, stats} ->
        # Since answer_distribution is not provided by Questions.get_answer_statistics,
        # we'll provide empty distributions for now
        # TODO: Implement proper answer distribution tracking if needed
        answer_distribution = %{}
        percentage_distribution = %{}

        updated_stats =
          stats
          |> Map.put(:answer_distribution, answer_distribution)
          |> Map.put(:percentage_distribution, percentage_distribution)

        {:ok, updated_stats}

      error ->
        error
    end
  end

  defp calculate_game_duration(game_id) do
    # Use existing Games functions to get game state and calculate duration
    case Games.get_game_state(game_id) do
      {:ok, game} ->
        cond do
          game.started_at && game.ended_at ->
            DateTime.diff(game.ended_at, game.started_at, :second)

          game.started_at ->
            DateTime.diff(DateTime.utc_now(), game.started_at, :second)

          true ->
            0
        end

      _ ->
        0
    end
  end

  # Check if a player is competing (stage player, not audience)
  defp is_competing_player?(_game_id, player_id) do
    case Players.get_player(player_id) do
      {:ok, player} ->
        # Logger.info("🔥 GameServer: Player #{player_id} - role: #{inspect(player.role)}, participation_type: #{inspect(player.participation_type)}")

        is_competing =
          player.role == :player &&
            (player.participation_type == :competing || is_nil(player.participation_type))

        # Logger.info("🔥 GameServer: Player #{player_id} is_competing: #{is_competing}")
        is_competing

      {:error, reason} ->
        Logger.error("🔥 GameServer: Failed to get player #{player_id}: #{inspect(reason)}")
        false
    end
  end

  # Check if all competing players have answered the current question
  # defp all_competing_players_answered?(game_id, players_ready) do
  #   case Players.list_game_players(game_id) do
  #     {:ok, players} ->
  #       # Logger.info("🔥 GameServer: All players in game: #{inspect(Enum.map(players, fn p -> {p.id, p.role, p.participation_type} end))}")

  #       # Get competing players (stage players, not audience)
  #       competing_players =
  #         players
  #         |> Enum.filter(fn player ->
  #           player.role == :player &&
  #             (player.participation_type == :competing || is_nil(player.participation_type))
  #         end)

  #       competing_count = length(competing_players)
  #       ready_count = MapSet.size(players_ready)

  #       # Logger.info("🔥 GameServer: Competing players: #{competing_count} (#{inspect(Enum.map(competing_players, & &1.id))})")
  #       # Logger.info("🔥 GameServer: Ready players: #{ready_count} (#{inspect(MapSet.to_list(players_ready))})")

  #       should_close = competing_count > 0 && ready_count >= competing_count
  #       # Logger.info("🔥 GameServer: Should close early? #{should_close}")

  #       should_close

  #     {:error, reason} ->
  #       Logger.error("🔥 GameServer: Failed to list players: #{inspect(reason)}")
  #       false
  #   end
  # end
end
