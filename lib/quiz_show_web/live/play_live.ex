defmodule QuizShowWeb.PlayLive do
  use QuizShowWeb, :live_view

  alias QuizShow.Games
  alias QuizShow.Questions

  require Logger

  @impl true
  def mount(_params, _session, socket) do
    # Generate a unique audience member ID for this session
    audience_id = UUID.uuid4()

    socket =
      socket
      |> assign(:audience_id, audience_id)
      |> assign(:page_title, "Play Along")
      |> assign(:current_game, nil)
      |> assign(:game_code, "")
      |> assign(:player_name, "")
      |> assign(:answer_submitted, false)
      |> assign(:game_status, :waiting)
      |> assign(:current_question, nil)
      |> assign(:leaderboard, [])
      |> assign(:audience_leaderboard, [])
      |> assign(:categories, [])
      |> assign(:question_stats, %{})
      |> assign(:player_stats, %{})
      |> assign(:show_question_results, false)
      |> assign(:player_id, nil)
      |> assign(:selected_answer, nil)
      |> assign(:answer_submitted, false)
      |> assign(:can_answer, false)
      |> assign(:joining_game, false)
      |> assign(:errors, [])
      # Session persistence assigns
      |> assign(:session_restored, false)
      |> assign(:connection_lost, false)
      |> assign(:reconnecting, false)
      # Timer assigns
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)
      # Final Jeopardy assigns
      |> assign(:final_jeopardy_wager, "")
      |> assign(:final_jeopardy_answer, "")
      |> assign(:wager_submitted, false)
      |> assign(:fj_answer_submitted, false)
      |> assign(:final_jeopardy_timer_ref, nil)
      |> assign(:final_jeopardy_time_remaining, nil)

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"game_code" => game_code}, uri, socket) do
    Logger.info("Loading game with code: #{game_code} uri: #{uri}")

    case Games.get_game_by_code(game_code) do
      {:ok, game} ->
        # Check for URL parameters for auto-join functionality
        uri_params = get_url_params(uri)
        player_name = Map.get(uri_params, "name", Map.get(uri_params, "player", ""))
        player_id = Map.get(uri_params, "player_id", "")
        auto_join = Map.get(uri_params, "auto_join", "false") == "true"

        # If we have all the parameters needed for auto-join and it's requested
        socket =
          if auto_join and player_name != "" and player_id != "" do
            case Enum.find(game.players, &(&1.id == player_id)) do
              nil ->
                # Player not found, clear auto-join attempt
                Logger.warning(
                  "Auto-join failed: Player ID #{player_id} not found in game #{game.code}"
                )

                socket
                |> put_flash(:warning, "Could not restore session. Please join manually.")

              _player ->
                # Auto-restore session
                if connected?(socket) do
                  Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game.id}")
                  Phoenix.PubSub.subscribe(QuizShow.PubSub, "question_updates:#{game.id}")
                end

                {:ok, categories} = Questions.list_game_categories(game.id)
                leaderboard = build_leaderboard(game.players)
                audience_leaderboard = build_audience_leaderboard(game.players)

                socket
                |> assign(:current_game, game)
                |> assign(:player_id, player_id)
                |> assign(:player_name, player_name)
                |> assign(:game_code, game_code)
                |> assign(:page_title, "Playing Game #{game.code}")
                |> assign(:game_status, game.status)
                |> assign(:leaderboard, leaderboard)
                |> assign(:audience_leaderboard, audience_leaderboard)
                |> assign(:categories, categories)
                |> assign(:session_restored, true)
                |> put_flash(:info, "Welcome back, #{player_name}!")
            end
          else
            # No auto-join, proceed with normal game loading
            Logger.info(
              "No auto-join detected. Loading game #{game.code} for play-along audience member"
            )

            if connected?(socket) do
              Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game.id}")
              Phoenix.PubSub.subscribe(QuizShow.PubSub, "question_updates:#{game.id}")
            end

            {:ok, categories} = Questions.list_game_categories(game.id)

            leaderboard = build_leaderboard(game.players)
            audience_leaderboard = build_audience_leaderboard(game.players)

            socket
            |> assign(:current_game, game)
            |> assign(:game_code, game_code)
            # Pre-fill form if provided
            |> assign(:player_name, player_name)
            |> assign(:game_status, game.status)
            |> assign(:leaderboard, leaderboard)
            |> assign(:audience_leaderboard, audience_leaderboard)
            |> assign(:categories, categories)
            |> assign(:page_title, "Playing Game #{game.code}")
          end

        {:noreply, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> put_flash(:error, "Game not found")
          |> push_navigate(to: ~p"/play")

        {:noreply, socket}
    end
  end

  def handle_params(_params, uri, socket) do
    # Check for URL parameters - support multiple formats for easier sharing
    uri_params = get_url_params(uri)
    game_code = Map.get(uri_params, "code", Map.get(uri_params, "game", ""))
    player_name = Map.get(uri_params, "name", Map.get(uri_params, "player", ""))

    socket =
      socket
      |> assign(:game_code, String.upcase(game_code))
      |> assign(:player_name, player_name)

    {:noreply, socket}
  end

  @impl true
  def handle_event(
        "join_game",
        %{"player_name" => name, "game_code" => game_code},
        socket
      ) do
    socket = assign(socket, :joining_game, true)

    case Games.get_game_by_code(game_code) do
      {:ok, game} ->
        new_player_params = %{
          "name" => name,
          "role" => "audience",
          "avatar" => "default-avatar.png",
          "participation_type" => "play_along"
        }

        case Games.add_player(game.id, new_player_params) do
          {:ok, player} ->
            # Subscribe to game updates for real-time communication
            if connected?(socket) do
              Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game.id}")
              Phoenix.PubSub.subscribe(QuizShow.PubSub, "question_updates:#{game.id}")
            end

            # Load game categories and leaderboards
            {:ok, categories} = Questions.list_game_categories(game.id)

            leaderboard = build_leaderboard(game.players)
            audience_leaderboard = build_audience_leaderboard(game.players)

            # Pre-load all questions for this game to reduce per-question bandwidth
            all_questions = preload_all_game_questions(game.id, categories)

            # Save session data to browser storage
            session_data = %{
              game_code: game.code,
              player_id: player.id,
              player_name: name,
              joined_at: DateTime.utc_now() |> DateTime.to_iso8601()
            }

            socket =
              socket
              |> assign(:joining_game, false)
              |> assign(:current_game, game)
              |> assign(:player_id, player.id)
              |> assign(:player_name, name)
              |> assign(:page_title, "Playing Game #{game.code}")
              |> assign(:game_status, game.status)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)
              |> assign(:categories, categories)
              |> assign(:all_questions, all_questions)
              |> load_player_statistics()
              |> push_event("save_session", session_data)
              |> push_event("cache_questions", %{questions: all_questions})

            {:noreply, socket}

          {:error, :duplicate_name} ->
            socket =
              socket
              |> assign(:joining_game, false)
              |> put_flash(
                :error,
                "A player with the name '#{name}' already exists in this game. Please choose a different name."
              )

            {:noreply, socket}

          {:error, reason} ->
            socket =
              socket
              |> assign(:joining_game, false)
              |> put_flash(:error, "Failed to join game: #{inspect(reason)}")

            {:noreply, socket}
        end

      {:error, :not_found} ->
        socket =
          socket
          |> assign(:joining_game, false)
          |> put_flash(:error, "Game not found")

        {:noreply, socket}
    end
  end

  def handle_event("submit_answer", params, socket) do
    answer = params["answer"]

    case {socket.assigns.current_game, socket.assigns.player_id, socket.assigns.current_question} do
      {nil, _, _} ->
        Logger.error("🔥 PlayLive: No game selected")
        {:noreply, put_flash(socket, :error, "No game selected")}

      {_, nil, _} ->
        Logger.error("🔥 PlayLive: Not joined to game")
        {:noreply, put_flash(socket, :error, "Not joined to game")}

      {_, _, nil} ->
        Logger.error("🔥 PlayLive: No active question")
        {:noreply, put_flash(socket, :error, "No active question")}

      {game, player_id, _question} ->
        case Games.submit_answer(game.id, player_id, answer) do
          {:ok, _result} ->
            socket =
              socket
              |> assign(:answer_submitted, true)
              |> assign(:selected_answer, answer)
              |> load_player_statistics()

            {:noreply, socket}

          {:error, :no_active_question} ->
            # Question was closed before audience member could answer - this is normal
            socket =
              put_flash(socket, :info, "Question was already answered by all stage players")

            {:noreply, socket}

          {:error, :answer_deadline_passed} ->
            socket = put_flash(socket, :info, "Time's up! The answer deadline has passed")
            {:noreply, socket}

          {:error, reason} ->
            Logger.error("🔥 PlayLive: Failed to submit answer: #{inspect(reason)}")
            socket = put_flash(socket, :error, "Failed to submit answer: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event("select_answer", %{"answer" => answer}, socket) do
    socket = assign(socket, :selected_answer, answer)
    {:noreply, socket}
  end

  # Final Jeopardy event handlers
  def handle_event("update_final_jeopardy_wager", %{"wager" => wager}, socket) do
    socket = assign(socket, :final_jeopardy_wager, wager)
    {:noreply, socket}
  end

  def handle_event("submit_final_jeopardy_wager", _params, socket) do
    case {socket.assigns.current_game, socket.assigns.player_id,
          socket.assigns.final_jeopardy_wager} do
      {nil, _, _} ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      {_, nil, _} ->
        {:noreply, put_flash(socket, :error, "Player not found")}

      {game, player_id, wager_str} when is_binary(wager_str) ->
        case Integer.parse(wager_str) do
          {wager_amount, ""} when wager_amount >= 0 ->
            case Games.submit_final_jeopardy_wager(game.id, player_id, wager_amount) do
              {:ok, _updated_final_jeopardy} ->
                socket =
                  socket
                  |> assign(:wager_submitted, true)
                  |> put_flash(:info, "Wager submitted: ₿#{wager_amount}")

                {:noreply, socket}

              {:error, reason} ->
                {:noreply,
                 put_flash(socket, :error, "Failed to submit wager: #{inspect(reason)}")}
            end

          _ ->
            {:noreply, put_flash(socket, :error, "Please enter a valid wager amount")}
        end
    end
  end

  def handle_event("update_final_jeopardy_answer", %{"answer" => answer}, socket) do
    socket = assign(socket, :final_jeopardy_answer, answer)
    {:noreply, socket}
  end

  def handle_event("select_final_jeopardy_answer", %{"answer" => answer}, socket) do
    socket = assign(socket, :final_jeopardy_answer, answer)
    {:noreply, socket}
  end

  def handle_event("submit_final_jeopardy_answer", _params, socket) do
    case {socket.assigns.current_game, socket.assigns.player_id,
          socket.assigns.final_jeopardy_answer} do
      {nil, _, _} ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      {_, nil, _} ->
        {:noreply, put_flash(socket, :error, "Player not found")}

      {game, player_id, answer} when is_binary(answer) and byte_size(answer) > 0 ->
        case Games.submit_final_jeopardy_answer(game.id, player_id, answer) do
          {:ok, _updated_final_jeopardy} ->
            socket =
              socket
              |> assign(:fj_answer_submitted, true)
              |> put_flash(:info, "Answer submitted!")

            {:noreply, socket}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to submit answer: #{inspect(reason)}")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Please enter an answer")}
    end
  end

  # Session persistence and reconnection handlers
  def handle_event("restore_session", params, socket) do
    case params do
      %{"game_code" => game_code, "player_id" => player_id, "player_name" => player_name} ->
        case Games.get_game_by_code(game_code) do
          {:ok, game} ->
            # Verify player still exists in game
            case Enum.find(game.players, &(&1.id == player_id)) do
              nil ->
                # Player no longer in game, clear session
                socket =
                  socket
                  |> put_flash(:error, "Your session has expired. Please join the game again.")
                  |> push_event("clear_session", %{})

                {:noreply, socket}

              _player ->
                # Restore session successfully
                if connected?(socket) do
                  Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game.id}")
                  Phoenix.PubSub.subscribe(QuizShow.PubSub, "question_updates:#{game.id}")
                end

                {:ok, categories} = Questions.list_game_categories(game.id)
                leaderboard = build_leaderboard(game.players)
                audience_leaderboard = build_audience_leaderboard(game.players)

                socket =
                  socket
                  |> assign(:current_game, game)
                  |> assign(:player_id, player_id)
                  |> assign(:player_name, player_name)
                  |> assign(:game_code, game_code)
                  |> assign(:page_title, "Playing Game #{game.code}")
                  |> assign(:game_status, game.status)
                  |> assign(:leaderboard, leaderboard)
                  |> assign(:audience_leaderboard, audience_leaderboard)
                  |> assign(:categories, categories)
                  |> assign(:session_restored, true)
                  |> assign(:connection_lost, false)
                  |> assign(:reconnecting, false)
                  |> load_player_statistics()
                  |> put_flash(:info, "Welcome back! Your session has been restored.")

                {:noreply, socket}
            end

          {:error, :not_found} ->
            socket =
              socket
              |> put_flash(:error, "Game no longer exists.")
              |> push_event("clear_session", %{})

            {:noreply, socket}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("connection_lost", _params, socket) do
    socket = assign(socket, :connection_lost, true)
    {:noreply, socket}
  end

  def handle_event("reconnecting", _params, socket) do
    socket =
      socket
      |> assign(:reconnecting, true)
      |> assign(:connection_lost, false)

    {:noreply, socket}
  end

  def handle_event("save_session", _params, socket) do
    case {socket.assigns.current_game, socket.assigns.player_id, socket.assigns.player_name} do
      {%{code: game_code}, player_id, player_name}
      when not is_nil(player_id) and not is_nil(player_name) ->
        # Push session data to client storage
        session_data = %{
          game_code: game_code,
          player_id: player_id,
          player_name: player_name,
          joined_at: DateTime.utc_now() |> DateTime.to_iso8601()
        }

        socket = push_event(socket, "save_session", session_data)
        {:noreply, socket}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("clear_session", _params, socket) do
    socket =
      socket
      |> assign(:current_game, nil)
      |> assign(:player_id, nil)
      |> assign(:player_name, "")
      |> assign(:game_code, "")
      |> assign(:session_restored, false)
      |> assign(:connection_lost, false)
      |> assign(:reconnecting, false)
      |> push_event("clear_session", %{})

    {:noreply, socket}
  end

  def handle_event("clear_session_notification", _params, socket) do
    socket = assign(socket, :session_restored, false)
    {:noreply, socket}
  end

  # Handle real-time updates
  @impl true
  def handle_info({:question_revealed, %{question: question, deadline: deadline} = _data}, socket) do
    # Handle the question_updates channel format from GameServer

    # Always cancel any existing timer first
    if socket.assigns.question_timer_ref do
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    # Always start a new timer
    timer_ref = Process.send_after(self(), :update_timer_display, 1000)

    # Check if this player can answer (play-along audience members)
    can_answer = socket.assigns.player_id != nil

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:show_question_results, false)
      |> assign(:answer_submitted, false)
      |> assign(:selected_answer, nil)
      |> assign(:can_answer, can_answer)
      |> assign(:question_deadline, deadline)
      |> assign(:question_timer_ref, timer_ref)
      |> calculate_time_remaining()

    # Load question statistics
    socket =
      case Questions.get_answer_statistics(question.id) do
        {:ok, stats} ->
          assign(socket, :question_stats, stats)

        _ ->
          assign(socket, :question_stats, %{})
      end

    {:noreply, socket}
  end

  def handle_info({:question_revealed, question, deadline}, socket) do
    # Handle the 3-argument version from GameServer (game_updates channel)

    # Always cancel any existing timer first
    if socket.assigns.question_timer_ref do
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    # Always start a new timer
    timer_ref = Process.send_after(self(), :update_timer_display, 1000)

    # Check if this player can answer (play-along audience members)
    can_answer = socket.assigns.player_id != nil

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:show_question_results, false)
      |> assign(:answer_submitted, false)
      |> assign(:selected_answer, nil)
      |> assign(:can_answer, can_answer)
      |> assign(:question_deadline, deadline)
      |> assign(:question_timer_ref, timer_ref)
      |> calculate_time_remaining()

    # Load question statistics
    socket =
      case Questions.get_answer_statistics(question.id) do
        {:ok, stats} ->
          assign(socket, :question_stats, stats)

        _ ->
          assign(socket, :question_stats, %{})
      end

    {:noreply, socket}
  end

  def handle_info({:question_revealed, question}, socket) do
    # Handle the 2-argument version (fallback)

    # Check if this player can answer (play-along audience members)
    can_answer = socket.assigns.player_id != nil

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:show_question_results, false)
      |> assign(:answer_submitted, false)
      |> assign(:selected_answer, nil)
      |> assign(:can_answer, can_answer)

    # Load question statistics
    socket =
      case Questions.get_answer_statistics(question.id) do
        {:ok, stats} ->
          assign(socket, :question_stats, stats)

        _ ->
          assign(socket, :question_stats, %{})
      end

    {:noreply, socket}
  end

  def handle_info({:question_closed, question_data}, socket) do
    # Handle both question struct and question_id formats
    case question_data do
      %{id: _} = question ->
        # It's a question struct
        # Cancel any existing timer since question is closed
        if socket.assigns.question_timer_ref do
          Process.cancel_timer(socket.assigns.question_timer_ref)
        end

        socket =
          socket
          |> assign(:current_question, question)
          |> assign(:show_question_results, true)
          |> assign(:question_timer_ref, nil)
          |> assign(:time_remaining, 0)
          |> assign(:question_deadline, nil)

        # Load updated question statistics
        socket =
          case Questions.get_answer_statistics(question.id) do
            {:ok, stats} ->
              assign(socket, :question_stats, stats)

            _ ->
              socket
          end

        {:noreply, socket}

      question_id when is_binary(question_id) ->
        # It's a question_id string, fetch the question
        case Questions.get_question(question_id) do
          {:ok, question} ->
            # Cancel any existing timer since question is closed
            if socket.assigns.question_timer_ref do
              Process.cancel_timer(socket.assigns.question_timer_ref)
            end

            socket =
              socket
              |> assign(:current_question, question)
              |> assign(:show_question_results, true)
              |> assign(:question_timer_ref, nil)
              |> assign(:time_remaining, 0)
              |> assign(:question_deadline, nil)

            # Load updated question statistics
            socket =
              case Questions.get_answer_statistics(question.id) do
                {:ok, stats} ->
                  assign(socket, :question_stats, stats)

                _ ->
                  socket
              end

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info({:game_state_changed, game_state}, socket) do
    leaderboard = build_leaderboard(game_state.players)
    audience_leaderboard = build_audience_leaderboard(game_state.players)

    socket =
      socket
      |> assign(:current_game, game_state)
      |> assign(:game_status, game_state.status)
      |> assign(:current_question, game_state.current_question)
      |> assign(:leaderboard, leaderboard)
      |> assign(:audience_leaderboard, audience_leaderboard)

    {:noreply, socket}
  end

  def handle_info({:game_state_updated, game_state}, socket) do
    leaderboard = build_leaderboard(game_state.players)
    audience_leaderboard = build_audience_leaderboard(game_state.players)

    socket =
      socket
      |> assign(:current_game, game_state)
      |> assign(:game_status, game_state.status)
      |> assign(:current_question, game_state.current_question)
      |> assign(:leaderboard, leaderboard)
      |> assign(:audience_leaderboard, audience_leaderboard)

    {:noreply, socket}
  end

  def handle_info({:player_joined, _player}, socket) do
    # Refresh leaderboard when players join
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            leaderboard = build_leaderboard(updated_game.players)
            audience_leaderboard = build_audience_leaderboard(updated_game.players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:player_left, _player_id}, socket) do
    # Refresh leaderboard when players leave
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            leaderboard = build_leaderboard(updated_game.players)
            audience_leaderboard = build_audience_leaderboard(updated_game.players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:answer_submitted, _player_id, _result}, socket) do
    # Update question statistics and player statistics when answers are submitted
    case socket.assigns.current_question do
      nil ->
        {:noreply, socket}

      question ->
        socket =
          case Questions.get_answer_statistics(question.id) do
            {:ok, stats} ->
              assign(socket, :question_stats, stats)

            _ ->
              socket
          end

        # Also update player statistics
        socket = load_player_statistics(socket)
        {:noreply, socket}
    end
  end

  def handle_info({:player_score_updated, updated_player}, socket) do
    Logger.info(
      "🔥 PlayLive: Received player_score_updated for player: #{updated_player.name} - #{updated_player.score}"
    )

    # Update leaderboards with the updated player score
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            leaderboard = build_leaderboard(updated_game.players)
            audience_leaderboard = build_audience_leaderboard(updated_game.players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:score_updated, updated_player}, socket) do
    Logger.info(
      "🔥 PlayLive: Received score_updated for player: #{updated_player.name} - #{updated_player.score}"
    )

    # Update leaderboards with the updated player score
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            leaderboard = build_leaderboard(updated_game.players)
            audience_leaderboard = build_audience_leaderboard(updated_game.players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:category_updated, updated_category}, socket) do
    # Update categories list
    updated_categories =
      socket.assigns.categories
      |> Enum.map(fn category ->
        if category.id == updated_category.id do
          updated_category
        else
          category
        end
      end)

    socket = assign(socket, :categories, updated_categories)
    {:noreply, socket}
  end

  def handle_info({:question_answered, question_id}, socket) do
    # Update the question as answered in the categories grid
    updated_categories =
      socket.assigns.categories
      |> Enum.map(fn category ->
        updated_questions =
          (category.questions || [])
          |> Enum.map(fn question ->
            if question.id == question_id do
              %{question | answered: true}
            else
              question
            end
          end)

        %{category | questions: updated_questions}
      end)

    socket = assign(socket, :categories, updated_categories)
    {:noreply, socket}
  end

  def handle_info({:question_updated, updated_question}, socket) do
    # Update the specific question in the categories grid
    updated_categories =
      socket.assigns.categories
      |> Enum.map(fn category ->
        updated_questions =
          (category.questions || [])
          |> Enum.map(fn question ->
            if question.id == updated_question.id do
              updated_question
            else
              question
            end
          end)

        %{category | questions: updated_questions}
      end)

    socket = assign(socket, :categories, updated_categories)
    {:noreply, socket}
  end

  def handle_info(
        {:leaderboard_updated, %{regular: _regular_leaderboard, audience: _audience_leaderboard}},
        socket
      ) do
    # Refresh all player data including audience players
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            leaderboard = build_leaderboard(updated_game.players)
            audience_leaderboard = build_audience_leaderboard(updated_game.players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:leaderboard_updated, _leaderboard}, socket) do
    # Refresh all player data including audience players (legacy format support)
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            leaderboard = build_leaderboard(updated_game.players)
            audience_leaderboard = build_audience_leaderboard(updated_game.players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:leaderboard, leaderboard)
              |> assign(:audience_leaderboard, audience_leaderboard)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info(:update_timer_display, socket) do
    case socket.assigns.question_deadline do
      nil ->
        socket =
          socket
          |> assign(:time_remaining, 0)
          |> assign(:question_timer_ref, nil)

        {:noreply, socket}

      deadline ->
        remaining = max(0, DateTime.diff(deadline, DateTime.utc_now(), :second))

        if remaining > 0 do
          # Continue timer
          timer_ref = Process.send_after(self(), :update_timer_display, 1000)

          socket =
            socket
            |> assign(:time_remaining, remaining)
            |> assign(:question_timer_ref, timer_ref)

          {:noreply, socket}
        else
          # Timer expired
          socket =
            socket
            |> assign(:time_remaining, 0)
            |> assign(:question_timer_ref, nil)

          {:noreply, socket}
        end
    end
  end

  def handle_info({:question_timeout, _question_id}, socket) do
    socket =
      socket
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, 0)
      |> assign(:question_deadline, nil)

    {:noreply, socket}
  end

  def handle_info({:reset_audience_view}, socket) do
    # Reset audience view to normal scoring/leaderboard after host closes modal

    Logger.info("🔥 PlayLive: Resetting audience view for game #{socket.assigns.current_game.id}")

    # Cancel any existing timer since we're resetting the view
    if socket.assigns.question_timer_ref do
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    socket =
      socket
      |> assign(:current_question, nil)
      |> assign(:show_question_results, false)
      |> assign(:selected_answer, nil)
      |> assign(:answer_submitted, false)
      |> assign(:can_answer, false)
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)

    {:noreply, socket}
  end

  # Final Jeopardy real-time updates
  def handle_info({:final_jeopardy_started, final_jeopardy}, socket) do
    # Update game state and reset Final Jeopardy assigns
    updated_game = %{
      socket.assigns.current_game
      | final_jeopardy: final_jeopardy,
        status: :final_jeopardy
    }

    socket =
      socket
      |> assign(:current_game, updated_game)
      |> assign(:game_status, :final_jeopardy)
      |> assign(:final_jeopardy_wager, "")
      |> assign(:final_jeopardy_answer, "")
      |> assign(:wager_submitted, false)
      |> assign(:fj_answer_submitted, false)

    {:noreply, socket}
  end

  def handle_info({:wager_submitted, player_id, _amount}, socket) do
    # Update UI to reflect wager submission for this player
    if socket.assigns.player_id == player_id do
      socket = assign(socket, :wager_submitted, true)
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:final_jeopardy_answer_submitted, player_id, _answer}, socket) do
    # Update UI to reflect answer submission for this player
    if socket.assigns.player_id == player_id do
      socket = assign(socket, :fj_answer_submitted, true)
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:final_jeopardy_question_revealed}, socket) do
    # Refresh game state and start timer for Final Jeopardy
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        # Force a fresh load of the game state to ensure we have the latest final_jeopardy data
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            # Ensure we have final jeopardy data and it's marked as revealed
            if updated_game.final_jeopardy && updated_game.final_jeopardy.is_revealed do
              # Start the timer if time_remaining is set
              if updated_game.final_jeopardy.time_remaining &&
                   updated_game.final_jeopardy.time_remaining > 0 do
                timer_ref = Process.send_after(self(), :update_final_jeopardy_timer, 1000)

                socket =
                  socket
                  |> assign(:current_game, updated_game)
                  |> assign(:final_jeopardy_timer_ref, timer_ref)
                  |> assign(
                    :final_jeopardy_time_remaining,
                    updated_game.final_jeopardy.time_remaining
                  )

                {:noreply, socket}
              else
                socket = assign(socket, :current_game, updated_game)
                {:noreply, socket}
              end
            else
              # If for some reason final jeopardy isn't revealed yet, just update the game state
              socket = assign(socket, :current_game, updated_game)
              {:noreply, socket}
            end

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:final_jeopardy_answer_revealed}, socket) do
    # Stop Final Jeopardy timer when answer is revealed
    if socket.assigns.final_jeopardy_timer_ref do
      Process.cancel_timer(socket.assigns.final_jeopardy_timer_ref)
    end

    socket =
      socket
      |> assign(:final_jeopardy_timer_ref, nil)
      |> assign(:final_jeopardy_time_remaining, 0)

    {:noreply, socket}
  end

  def handle_info({:final_jeopardy_timer_updated, time_remaining}, socket) do
    socket = assign(socket, :final_jeopardy_time_remaining, time_remaining)
    {:noreply, socket}
  end

  def handle_info({:final_jeopardy_answer_scored, _player_id, _is_correct, _new_score}, socket) do
    # Refresh game state when Final Jeopardy answers are scored
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info(:update_final_jeopardy_timer, socket) do
    case socket.assigns.final_jeopardy_time_remaining do
      nil ->
        {:noreply, socket}

      time when time > 0 ->
        # Continue timer
        timer_ref = Process.send_after(self(), :update_final_jeopardy_timer, 1000)

        socket =
          socket
          |> assign(:final_jeopardy_timer_ref, timer_ref)
          |> assign(:final_jeopardy_time_remaining, time - 1)

        {:noreply, socket}

      _ ->
        # Timer expired
        socket =
          socket
          |> assign(:final_jeopardy_timer_ref, nil)
          |> assign(:final_jeopardy_time_remaining, 0)

        {:noreply, socket}
    end
  end

  def handle_info(_msg, socket) do
    {:noreply, socket}
  end

  # Helper functions
  defp build_leaderboard(players) when is_list(players) do
    # On-stage players (competing players)
    players
    |> get_on_stage_players()
    |> Enum.sort_by(& &1.score, :desc)
    |> Enum.take(10)
  end

  defp build_leaderboard(_), do: []

  defp build_audience_leaderboard(players) when is_list(players) do
    # Play-along audience players
    players
    |> get_audience_players()
    |> Enum.sort_by(& &1.score, :desc)
    |> Enum.take(10)
  end

  defp build_audience_leaderboard(_), do: []

  defp get_on_stage_players(players) when is_list(players) do
    players
    |> Enum.filter(fn player ->
      player.role == :player &&
        (player.participation_type == :competing || is_nil(player.participation_type))
    end)
  end

  defp get_audience_players(players) when is_list(players) do
    players
    |> Enum.filter(fn player ->
      player.role == :audience &&
        (player.participation_type == :play_along || is_nil(player.participation_type))
    end)
  end

  defp format_game_status(:waiting), do: "Waiting to Start"
  defp format_game_status(:in_progress), do: "Live"
  defp format_game_status(:final_jeopardy), do: "Final Jeopardy"
  defp format_game_status(:paused), do: "Paused"
  defp format_game_status(:finished), do: "Game Finished"
  defp format_game_status(status), do: status |> to_string() |> String.capitalize()

  defp format_score(score) when is_integer(score), do: Number.Delimit.number_to_delimited(score)
  defp format_score(_), do: "0"

  defp get_url_params(uri) do
    case URI.parse(uri) do
      %URI{query: query} when is_binary(query) ->
        URI.decode_query(query)

      _ ->
        %{}
    end
  end

  defp get_player_score(players, player_id) when is_list(players) do
    case Enum.find(players, fn player -> player.id == player_id end) do
      %{score: score} -> score
      _ -> 0
    end
  end

  defp get_player_score(_, _), do: 0

  defp get_audience_rank(audience_leaderboard, player_id) when is_list(audience_leaderboard) do
    case Enum.find_index(audience_leaderboard, fn player -> player.id == player_id end) do
      nil -> nil
      index -> index + 1
    end
  end

  defp get_audience_rank(_, _), do: nil

  # Helper function to get category name from question
  defp get_category_name(question, categories) when is_list(categories) do
    case Enum.find(categories, &(&1.id == question.category_id)) do
      %{name: name} ->
        name

      _ ->
        "Unknown Category"
    end
  end

  defp get_category_name(_question, _categories), do: "Unknown Category"

  # Timer helper functions
  defp calculate_time_remaining(socket) do
    case socket.assigns.question_deadline do
      nil ->
        assign(socket, :time_remaining, nil)

      deadline ->
        remaining = max(0, DateTime.diff(deadline, DateTime.utc_now(), :second))
        assign(socket, :time_remaining, remaining)
    end
  end

  # Helper function to load player statistics
  defp load_player_statistics(socket) do
    case socket.assigns.player_id do
      nil ->
        assign(socket, :player_stats, %{})

      player_id ->
        case QuizShow.Players.get_player_answer_statistics(player_id) do
          {:ok, stats} ->
            assign(socket, :player_stats, stats)

          _ ->
            assign(socket, :player_stats, %{})
        end
    end
  end

  # Helper function to get the Final Jeopardy question with choices
  defp get_final_jeopardy_question(game) do
    # Find the Final_Jeopardy category
    final_jeopardy_category = Enum.find(game.categories, &(&1.name == "Final_Jeopardy"))

    case final_jeopardy_category do
      nil ->
        nil

      category ->
        # Get the question that matches the current Final Jeopardy text
        case category.questions do
          nil ->
            nil

          questions ->
            Enum.find(questions, fn question ->
              question.text == game.final_jeopardy.question
            end)
        end
    end
  end

  # Pre-load all questions for the game to reduce per-question bandwidth
  # This loads all questions once when joining, then server only sends question IDs
  defp preload_all_game_questions(_game_id, categories) do
    categories
    |> Enum.flat_map(fn category ->
      (category.questions || [])
      |> Enum.map(fn question ->
        %{
          id: question.id,
          text: question.text,
          category_id: question.category_id,
          category_name: category.name,
          points: question.points,
          difficulty: question.difficulty,
          choices: question.choices,
          correct_answer: question.correct_answer,
          answered: question.answered || false
        }
      end)
    end)
    |> Enum.reduce(%{}, fn question, acc ->
      Map.put(acc, question.id, question)
    end)
  end
end
