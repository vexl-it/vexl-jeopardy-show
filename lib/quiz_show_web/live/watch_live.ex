defmodule QuizShowWeb.WatchLive do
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
      |> assign(:page_title, "Watch Game")
      |> assign(:current_game, nil)
      |> assign(:game_code, "")
      |> assign(:game_status, :waiting)
      |> assign(:current_question, nil)
      |> assign(:leaderboard, [])
      |> assign(:audience_leaderboard, [])
      |> assign(:categories, [])
      |> assign(:question_stats, %{})
      |> assign(:show_question_results, false)
      |> assign(:broadcast_mode, false)
      |> assign(:joining_game, false)
      |> assign(:errors, [])
      # Timer assigns
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)
      # Game summary assigns
      |> assign(:game_summary, nil)
      |> assign(:show_game_summary, false)

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"game_code" => game_code}, _uri, socket) do
    case Games.get_game_by_code(game_code) do
      {:ok, game} ->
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
          |> assign(:game_code, game_code)
          |> assign(:game_status, game.status)
          |> assign(:leaderboard, leaderboard)
          |> assign(:audience_leaderboard, audience_leaderboard)
          |> assign(:categories, categories)
          |> assign(:page_title, "Watching Game #{game.code}")

        {:noreply, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> put_flash(:error, "Game not found")
          |> push_navigate(to: ~p"/watch")

        {:noreply, socket}
    end
  end

  def handle_params(_params, uri, socket) do
    # Check for URL parameters
    uri_params = get_url_params(uri)
    game_code = Map.get(uri_params, "code", "")

    socket =
      socket
      |> assign(:game_code, String.upcase(game_code))

    {:noreply, socket}
  end

  @impl true
  def handle_event("join_game", %{"game_code" => game_code}, socket) do
    case Games.get_game_by_code(game_code) do
      {:ok, game} ->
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
          |> assign(:page_title, "Watching Game #{game.code}")
          |> assign(:game_status, game.status)
          |> assign(:leaderboard, leaderboard)
          |> assign(:audience_leaderboard, audience_leaderboard)
          |> assign(:categories, categories)

        {:noreply, socket}

      {:error, :not_found} ->
        socket = put_flash(socket, :error, "Game not found")
        {:noreply, socket}
    end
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

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:show_question_results, false)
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

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:show_question_results, false)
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

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:show_question_results, false)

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
    # Update question statistics when answers are submitted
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

        {:noreply, socket}
    end
  end

  def handle_info({:player_score_updated, updated_player}, socket) do
    Logger.info(
      "🔥 WatchLive: Received player_score_updated for player: #{updated_player.name} - #{updated_player.score}"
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
      "🔥 WatchLive: Received score_updated for player: #{updated_player.name} - #{updated_player.score}"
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

    Logger.info("🔥 WatchLive: Resetting audience view for game #{socket.assigns.current_game.id}")

    # Cancel any existing timer since we're resetting the view
    if socket.assigns.question_timer_ref do
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    socket =
      socket
      |> assign(:current_question, nil)
      |> assign(:show_question_results, false)
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)

    {:noreply, socket}
  end

  def handle_info({:final_jeopardy_started, _final_jeopardy}, socket) do
    # Refresh game state when Final Jeopardy starts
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

  def handle_info({:final_jeopardy_question_revealed}, socket) do
    # Refresh game state when Final Jeopardy question is revealed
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

  def handle_info({:final_jeopardy_answer_revealed}, socket) do
    # Refresh game state when Final Jeopardy answer is revealed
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

  def handle_info({:game_finished}, socket) do
    # When game is finished, show the game summary
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            # Generate game summary for audience view - include ALL players (stage + audience)
            all_players = updated_game.players || []
            game_summary = generate_game_summary(updated_game, all_players)

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:game_summary, game_summary)
              |> assign(:show_game_summary, true)

            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:final_jeopardy_timer_updated, time_remaining}, socket) do
    # Update Final Jeopardy timer countdown
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case game.final_jeopardy do
          nil ->
            {:noreply, socket}

          final_jeopardy ->
            updated_final_jeopardy = %{final_jeopardy | time_remaining: time_remaining}
            updated_game = %{game | final_jeopardy: updated_final_jeopardy}
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}
        end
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

  # Helper function to get the base URL for QR codes
  defp get_base_url do
    # In production, this should be the actual domain
    # For now, using a placeholder that can be updated
    case Application.get_env(:quiz_show, :base_url) do
      nil -> "http://localhost:4000"
      url -> url
    end
  end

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

  # Grid synchronization helper functions (matching host_live.ex)
  defp get_game_grid_data(game, round) do
    case game.game_grid do
      nil ->
        # Fallback to old dynamic system if no grid
        %{
          categories: get_active_categories(game.categories || [], round, game.settings || %{}),
          values: get_round_values(round, game.settings || %{}),
          positions: nil
        }

      game_grid ->
        QuizShow.GameGrid.get_render_data(game_grid, round)
    end
  end

  defp get_grid_question(game, round, row, col) do
    case game.game_grid do
      nil ->
        # Fallback to old system
        categories = get_active_categories(game.categories || [], round, game.settings || %{})
        category = Enum.at(categories, col)

        if category do
          questions = get_questions_for_category(category, round, game.settings || %{})
          Enum.at(questions, row)
        else
          nil
        end

      game_grid ->
        round_grid = if round == 2, do: game_grid.round_2, else: game_grid.round_1

        case Enum.at(round_grid.positions, row) do
          nil ->
            nil

          row_positions ->
            case Enum.at(row_positions, col) do
              nil -> nil
              position -> position.question
            end
        end
    end
  end

  defp get_active_categories(categories, round, game_settings) do
    # Get active categories for the current round using game settings
    active = Enum.filter(categories, &(&1.is_active != false))
    categories_per_round = Map.get(game_settings, :categories_per_round, 4)

    start_index = if round == 2, do: categories_per_round, else: 0

    # Return the actual categories without padding placeholders
    # This allows for dynamic grid sizing based on game settings
    remaining_categories = Enum.slice(active, start_index, categories_per_round)

    # If no categories available for this round, fall back to first categories_per_round categories
    if Enum.empty?(remaining_categories) and round == 2 do
      Enum.take(active, categories_per_round)
    else
      remaining_categories
    end
    |> Enum.map(&{&1.id, &1.name})
  end

  defp get_round_values(round, game_settings) do
    questions_per_category = Map.get(game_settings, :questions_per_category, 5)

    base_value = if round == 2, do: 200, else: 100

    Enum.map(0..(questions_per_category - 1), fn i ->
      base_value + i * base_value
    end)
  end

  defp get_questions_for_category(category, round, game_settings) do
    questions = category.questions || []
    questions_per_category = Map.get(game_settings, :questions_per_category, 5)

    case round do
      1 ->
        Enum.slice(questions, 0, questions_per_category)

      2 ->
        double_jeopardy = Enum.slice(questions, questions_per_category, questions_per_category)

        if length(double_jeopardy) == questions_per_category,
          do: double_jeopardy,
          else: Enum.slice(questions, 0, questions_per_category)

      _ ->
        Enum.slice(questions, 0, questions_per_category)
    end
  end

  defp generate_game_summary(game, players) do
    # Sort players by final score (highest first)
    sorted_players = Enum.sort_by(players, & &1.score, :desc)

    # Determine winner
    winner = List.first(sorted_players)

    # Calculate total questions (approximate based on game grid)
    total_questions =
      if game.game_grid do
        # Use actual game grid data
        round_1_questions =
          length(game.game_grid.round_1.positions) * length(game.game_grid.categories)

        round_2_questions =
          length(game.game_grid.round_2.positions) * length(game.game_grid.categories)

        # +1 for Final Jeopardy
        round_1_questions + round_2_questions + 1
      else
        # Fallback calculation
        # categories * questions_per_category * rounds + Final Jeopardy
        length(game.categories) * 5 * 2 + 1
      end

    %{
      game_code: game.code,
      total_players: length(players),
      total_questions: total_questions,
      final_scores: sorted_players,
      winner: winner,
      completed_at: DateTime.utc_now()
    }
  end
end
