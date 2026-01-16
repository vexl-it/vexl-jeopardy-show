defmodule QuizShowWeb.GameChannel do
  use QuizShowWeb, :channel
  require Logger

  alias QuizShow.Games
  alias QuizShow.GameServer
  alias QuizShow.Questions

  @max_reconnect_attempts 3

  @impl true
  def join("game:" <> game_id, payload, socket) do
    # Logger.info("User joining game channel: #{game_id}")

    if authorized?(payload) do
      # Extract user info from payload
      user_type = Map.get(payload, "user_type", "audience")
      user_id = Map.get(payload, "user_id")
      user_name = Map.get(payload, "user_name", "Anonymous")

      socket =
        socket
        |> assign(:game_id, game_id)
        |> assign(:user_type, user_type)
        |> assign(:user_id, user_id)
        |> assign(:user_name, user_name)
        |> assign(:joined_at, DateTime.utc_now())
        |> assign(:reconnect_attempts, 0)

      # Subscribe to game-specific channels
      Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game_id}")
      Phoenix.PubSub.subscribe(QuizShow.PubSub, "question_updates:#{game_id}")
      Phoenix.PubSub.subscribe(QuizShow.PubSub, "statistics_updates:#{game_id}")

      send(self(), :after_join)
      {:ok, socket}
    else
      Logger.warning("Unauthorized join attempt for game: #{game_id}")
      {:error, %{reason: "unauthorized"}}
    end
  end

  # Handle player joining the game
  @impl true
  def handle_in("player_join", %{"player" => player_params}, socket) do
    game_id = socket.assigns.game_id

    case Games.add_player(game_id, player_params) do
      {:ok, player} ->
        # Broadcast to all clients in this game
        broadcast!(socket, "player_joined", %{player: player})
        {:reply, {:ok, %{player: player}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end

  # Handle player leaving the game
  @impl true
  def handle_in("player_leave", %{"player_id" => player_id}, socket) do
    game_id = socket.assigns.game_id

    case Games.remove_player(game_id, player_id) do
      :ok ->
        broadcast!(socket, "player_left", %{player_id: player_id})
        {:reply, :ok, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end

  # Handle question reveal
  @impl true
  def handle_in("reveal_question", %{"question_id" => question_id}, socket) do
    game_id = socket.assigns.game_id

    case Games.reveal_question(game_id, question_id) do
      {:ok, question} ->
        broadcast!(socket, "question_revealed", %{question: question})
        {:reply, {:ok, %{question: question}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end

  # Handle answer submission
  @impl true
  def handle_in("submit_answer", %{"answer" => answer}, socket) do
    game_id = socket.assigns.game_id
    user_id = socket.assigns.user_id

    case GameServer.submit_answer(game_id, user_id, answer) do
      {:ok, result} ->
        # Broadcast real-time answer statistics
        broadcast_answer_statistics_update(socket, result)
        {:reply, {:ok, result}, socket}

      {:error, reason} ->
        Logger.warning("Answer submission failed for user #{user_id}: #{inspect(reason)}")
        {:reply, {:error, %{reason: reason, code: "ANSWER_SUBMISSION_ERROR"}}, socket}
    end
  end

  # Handle connection recovery requests
  @impl true
  def handle_in("recover_connection", %{"last_known_state" => last_state}, socket) do
    game_id = socket.assigns.game_id

    case Games.get_game_state(game_id) do
      {:ok, current_state} ->
        # Compare states and send updates if needed
        updates = calculate_state_diff(last_state, current_state)

        if Enum.any?(updates) do
          Logger.info("State recovery successful", %{
            updates: updates,
            user_id: socket.assigns.user_id
          })
        end

        {:reply, {:ok, %{recovered: true, updates_count: length(updates)}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason, code: "RECOVERY_FAILED"}}, socket}
    end
  end

  # Handle heartbeat for connection monitoring
  @impl true
  def handle_in("heartbeat", _payload, socket) do
    {:reply, {:ok, %{timestamp: DateTime.utc_now()}}, socket}
  end

  # Handle reconnection attempts
  @impl true
  def handle_in("reconnect", %{"attempt" => attempt}, socket) do
    if attempt <= @max_reconnect_attempts do
      socket = assign(socket, :reconnect_attempts, attempt)

      # Resend current game state
      send(self(), :after_join)

      {:reply, {:ok, %{attempt: attempt, max_attempts: @max_reconnect_attempts}}, socket}
    else
      {:reply, {:error, %{reason: "max_reconnect_attempts_exceeded"}}, socket}
    end
  end

  # Handle game state changes from PubSub
  @impl true
  def handle_info(:after_join, socket) do
    game_id = socket.assigns.game_id
    user_type = socket.assigns.user_type

    # Logger.info("User #{socket.assigns.user_name} (#{user_type}) joined game #{game_id}")

    # Send current game state to the newly connected client
    case Games.get_game_state(game_id) do
      {:ok, game_state} ->
        # Send comprehensive game state based on user type
        # game_data = build_game_data_for_user(game_state, user_type)
        # push(socket, "game_state", game_data)
        Logger.info("Game state sent to user", %{
          user: socket.assigns.user_name,
          user_type: user_type,
          game_id: game_id
        })

        # Send user-specific initial data
        send_initial_data_for_user(socket, game_state, user_type)

        # Track connection for monitoring
        track_connection(socket)

      {:error, reason} ->
        Logger.error("Failed to load game state for #{game_id}: #{inspect(reason)}")

        push(socket, "error", %{
          message: "Failed to load game state",
          code: "GAME_STATE_ERROR",
          retry: true
        })
    end

    {:noreply, socket}
  end

  @impl true
  def handle_info({:game_state_changed, _game_state}, socket) do
    # user_specific_data = build_game_data_for_user(game_state, socket.assigns.user_type)
    # push(socket, "game_state_updated", user_specific_data)
    Logger.info("Game state updated", %{user: socket.assigns.user_name})

    {:noreply, socket}
  end

  # Handle player updates from PubSub
  @impl true
  def handle_info({:player_updated, player}, socket) do
    Logger.info("Player updated", %{player: player})
    {:noreply, socket}
  end

  # Handle question updates from PubSub
  @impl true
  def handle_info({:question_revealed, question, _deadline}, socket) do
    # question_data = build_question_data_for_user(question, socket.assigns.user_type, deadline)
    # push(socket, "question_revealed", question_data)
    Logger.info("Question revealed", %{question_id: question.id, user: socket.assigns.user_name})

    {:noreply, socket}
  end

  def handle_info({:question_closed, question_id}, socket) do
    # Send question results based on user type
    case Questions.get_answer_statistics(question_id) do
      {:ok, _results} ->
        # user_results = build_results_data_for_user(results, socket.assigns.user_type)
        # push(socket, "question_closed", user_results)
        Logger.info("Question closed", %{question_id: question_id, user: socket.assigns.user_name})

      _ ->
        # push(socket, "question_closed", %{question_id: question_id})
        Logger.warning("Failed to load question results", %{question_id: question_id})
    end

    {:noreply, socket}
  end

  # Handle real-time statistics updates
  @impl true
  def handle_info({:statistics_updated, stats}, socket) do
    if socket.assigns.user_type in ["host", "audience"] do
      Logger.info("Statistics updated", %{stats: stats, user_type: socket.assigns.user_type})
    end

    {:noreply, socket}
  end

  # Handle answer submission broadcasts
  @impl true
  def handle_info({:answer_submitted, player_id, result}, socket) do
    # Send appropriate data based on user type
    case socket.assigns.user_type do
      "host" ->
        Logger.info("Answer received from player", %{player_id: player_id, result: result})

      "audience" ->
        Logger.info("Answer count updated", %{count: result.total_answers})

      _ ->
        :ok
    end

    {:noreply, socket}
  end

  # Handle leaderboard updates
  @impl true
  def handle_info({:leaderboard_updated, leaderboard}, socket) do
    if socket.assigns.user_type in ["host", "audience", "player"] do
      Logger.info("Leaderboard updated", %{
        leaderboard: leaderboard,
        user_type: socket.assigns.user_type
      })
    end

    {:noreply, socket}
  end

  # Handle connection monitoring
  @impl true
  def handle_info(:connection_timeout, socket) do
    Logger.warning("Connection timeout for user #{socket.assigns.user_name}")

    push(socket, "connection_warning", %{
      message: "Connection unstable, please check your internet connection",
      reconnect_suggested: true
    })

    {:noreply, socket}
  end

  # Add authorization logic here if needed
  defp authorized?(_payload) do
    # For now, allow all connections
    # In production, you might want to verify player tokens or game access
    true
  end

  # Helper functions for building user-specific data - currently unused
  # defp build_game_data_for_user(game_state, user_type) do
  #   base_data = %{
  #     game_id: game_state.id,
  #     status: game_state.status,
  #     current_question_id: game_state.current_question_id,
  #     round: game_state.round
  #   }

  #   case user_type do
  #     "host" ->
  #       Map.merge(base_data, %{
  #         players: game_state.players,
  #         categories: game_state.categories,
  #         statistics: game_state.statistics
  #       })

  #     "player" ->
  #       Map.merge(base_data, %{
  #         player_count: length(game_state.players),
  #         leaderboard: build_limited_leaderboard(game_state.players)
  #       })

  #     "audience" ->
  #       Map.merge(base_data, %{
  #         player_count: length(game_state.players),
  #         leaderboard: build_public_leaderboard(game_state.players),
  #         statistics: game_state.public_statistics
  #       })

  #     _ ->
  #       base_data
  #   end
  # end

  # defp build_question_data_for_user(question, user_type, deadline) do
  #   base_data = %{
  #     id: question.id,
  #     text: question.text,
  #     category: question.category,
  #     deadline: deadline
  #   }

  #   case user_type do
  #     "host" ->
  #       Map.merge(base_data, %{
  #         correct_answer: question.correct_answer,
  #         all_options: question.options,
  #         points: question.points
  #       })

  #     "player" ->
  #       Map.merge(base_data, %{
  #         options: question.options,
  #         points: question.points
  #       })

  #     "audience" ->
  #       Map.merge(base_data, %{
  #         options: question.options,
  #         can_participate: question.audience_participation_enabled
  #       })

  #     _ ->
  #       base_data
  #   end
  # end

  # defp build_results_data_for_user(results, user_type) do
  #   base_data = %{
  #     question_id: results.question_id,
  #     correct_answer: results.correct_answer
  #   }

  #   case user_type do
  #     "host" ->
  #       Map.merge(base_data, %{
  #         detailed_statistics: results.detailed_stats,
  #         player_answers: results.player_answers,
  #         response_times: results.response_times
  #       })

  #     "audience" ->
  #       Map.merge(base_data, %{
  #         answer_distribution: results.answer_distribution,
  #         total_responses: results.total_responses,
  #         average_response_time: results.average_response_time
  #       })

  #     "player" ->
  #       Map.merge(base_data, %{
  #         your_answer: results.your_answer,
  #         was_correct: results.was_correct,
  #         points_earned: results.points_earned
  #       })

  #     _ ->
  #       base_data
  #   end
  # end

  defp send_initial_data_for_user(socket, game_state, user_type) do
    case user_type do
      "host" ->
        # Send comprehensive host data
        Logger.info("Host data prepared", %{
          game_settings: game_state.settings,
          user_id: socket.assigns.user_id
        })

      "player" ->
        # Send player-specific data
        Logger.info("Player data prepared", %{
          your_score: get_player_score(game_state, socket.assigns.user_id),
          user_id: socket.assigns.user_id
        })

      "audience" ->
        # Send audience view data
        Logger.info("Audience data prepared", %{
          viewing_mode: "live",
          user_id: socket.assigns.user_id
        })

      _ ->
        :ok
    end
  end

  defp track_connection(_socket) do
    # Start connection monitoring
    Process.send_after(self(), :connection_timeout, 30_000)

    # Log connection metrics
    # Logger.info("Connection established", %{
    #   game_id: socket.assigns.game_id,
    #   user_type: socket.assigns.user_type,
    #   user_id: socket.assigns.user_id,
    #   timestamp: DateTime.utc_now()
    # })
  end

  defp broadcast_answer_statistics_update(socket, result) do
    game_id = socket.assigns.game_id

    # Broadcast to statistics channel for real-time updates
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "statistics_updates:#{game_id}", {
      :answer_statistics_updated,
      %{
        question_id: result.question_id,
        total_answers: result.total_answers,
        answer_distribution: result.answer_distribution,
        timestamp: DateTime.utc_now()
      }
    })
  end

  defp calculate_state_diff(last_state, current_state) when is_map(last_state) do
    # Compare states and return list of changes
    changes = []

    changes =
      if Map.get(last_state, "status") != current_state.status do
        [%{type: "status_change", new_value: current_state.status} | changes]
      else
        changes
      end

    current_question_id =
      Map.get(current_state, :current_question) && Map.get(current_state.current_question, :id)

    changes =
      if Map.get(last_state, "current_question_id") != current_question_id do
        [%{type: "question_change", new_value: current_question_id} | changes]
      else
        changes
      end

    changes =
      if Map.get(last_state, "round") != current_state.round do
        [%{type: "round_change", new_value: current_state.round} | changes]
      else
        changes
      end

    changes
  end

  defp calculate_state_diff(_last_state, _current_state), do: []

  # defp build_limited_leaderboard(players) do
  #   players
  #   |> Enum.filter(&(&1.role == :player))
  #   |> Enum.sort_by(& &1.score, :desc)
  #   |> Enum.take(5)
  #   |> Enum.map(&%{name: &1.name, score: &1.score})
  # end

  # defp build_public_leaderboard(players) do
  #   players
  #   |> Enum.filter(&(&1.role == :player))
  #   |> Enum.sort_by(& &1.score, :desc)
  #   |> Enum.take(10)
  #   |> Enum.map(&%{name: &1.name, score: &1.score, rank: &1.rank})
  # end

  defp get_player_score(game_state, user_id) do
    case Enum.find(game_state.players, &(&1.id == user_id)) do
      nil -> 0
      player -> player.score
    end
  end
end
