defmodule QuizShow.Leaderboard do
  @moduledoc """
  Real-time leaderboard management system for quiz show games.
  Handles live score updates, rankings, and leaderboard broadcasting.
  """

  use GenServer
  require Logger
  alias QuizShow.{Players, Statistics}

  # 2 seconds
  @leaderboard_update_interval 2000
  @max_leaderboard_size 50

  defstruct [:game_id, :leaderboard, :last_update, :subscribers]

  ## Client API

  @doc """
  Start the leaderboard server for a game.
  """
  def start_link(game_id) do
    GenServer.start_link(__MODULE__, game_id, name: via_tuple(game_id))
  end

  @doc """
  Get the current leaderboard for a game.
  """
  def get_leaderboard(game_id) do
    GenServer.call(via_tuple(game_id), :get_leaderboard)
  end

  @doc """
  Update player score and recalculate leaderboard.
  """
  def update_player_score(game_id, player_id, points_change, question_id) do
    GenServer.cast(via_tuple(game_id), {:update_score, player_id, points_change, question_id})
  end

  @doc """
  Subscribe to leaderboard updates.
  """
  def subscribe_to_updates(game_id) do
    GenServer.cast(via_tuple(game_id), {:subscribe, self()})
  end

  @doc """
  Unsubscribe from leaderboard updates.
  """
  def unsubscribe_from_updates(game_id) do
    GenServer.cast(via_tuple(game_id), {:unsubscribe, self()})
  end

  @doc """
  Get leaderboard position for a specific player.
  """
  def get_player_position(game_id, player_id) do
    GenServer.call(via_tuple(game_id), {:get_position, player_id})
  end

  @doc """
  Get top N players from leaderboard.
  """
  def get_top_players(game_id, n \\ 10) do
    GenServer.call(via_tuple(game_id), {:get_top_players, n})
  end

  @doc """
  Force refresh the leaderboard from database.
  """
  def refresh_leaderboard(game_id) do
    GenServer.cast(via_tuple(game_id), :refresh)
  end

  ## GenServer Callbacks

  @impl true
  def init(game_id) do
    # Logger.info("Starting leaderboard server for game #{game_id}")

    # Subscribe to game events
    Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game_id}")
    Phoenix.PubSub.subscribe(QuizShow.PubSub, "player_updates:#{game_id}")

    # Initial leaderboard load
    {:ok, initial_leaderboard} = load_initial_leaderboard(game_id)

    state = %__MODULE__{
      game_id: game_id,
      leaderboard: initial_leaderboard,
      last_update: DateTime.utc_now(),
      subscribers: MapSet.new()
    }

    # Schedule periodic updates
    schedule_update()

    {:ok, state}
  end

  @impl true
  def handle_call(:get_leaderboard, _from, state) do
    leaderboard_data = %{
      leaderboard: state.leaderboard,
      last_update: state.last_update,
      total_players: length(state.leaderboard)
    }

    {:reply, {:ok, leaderboard_data}, state}
  end

  @impl true
  def handle_call({:get_position, player_id}, _from, state) do
    position =
      state.leaderboard
      |> Enum.find_index(&(&1.player_id == player_id))
      |> case do
        nil -> nil
        index -> index + 1
      end

    {:reply, {:ok, position}, state}
  end

  @impl true
  def handle_call({:get_top_players, n}, _from, state) do
    top_players = Enum.take(state.leaderboard, n)
    {:reply, {:ok, top_players}, state}
  end

  @impl true
  def handle_cast({:update_score, player_id, points_change, question_id}, state) do
    Logger.debug("Updating score for player #{player_id}: #{points_change} points")

    # Get current player score and calculate new total
    case Players.get_player(player_id) do
      {:ok, player} ->
        new_score = player.score + points_change

        # Update player score in database with new total
        case Players.update_score(player_id, new_score) do
          {:ok, updated_player} ->
            # Update leaderboard
            new_leaderboard = update_leaderboard_entry(state.leaderboard, updated_player)

            # Sort and rank
            sorted_leaderboard = sort_and_rank_leaderboard(new_leaderboard)

            new_state = %{
              state
              | leaderboard: sorted_leaderboard,
                last_update: DateTime.utc_now()
            }

            # Broadcast update immediately for score changes
            broadcast_leaderboard_update(new_state, :score_update, %{
              player_id: player_id,
              points_change: points_change,
              question_id: question_id
            })

            {:noreply, new_state}

          {:error, reason} ->
            Logger.error("Failed to update player score: #{inspect(reason)}")
            {:noreply, state}
        end

      {:error, reason} ->
        Logger.error("Failed to get player #{player_id}: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  @impl true
  def handle_cast({:subscribe, pid}, state) do
    new_subscribers = MapSet.put(state.subscribers, pid)

    # Send current leaderboard to new subscriber
    send(pid, {:leaderboard_update, state.leaderboard, state.last_update})

    {:noreply, %{state | subscribers: new_subscribers}}
  end

  @impl true
  def handle_cast({:unsubscribe, pid}, state) do
    new_subscribers = MapSet.delete(state.subscribers, pid)
    {:noreply, %{state | subscribers: new_subscribers}}
  end

  @impl true
  def handle_cast(:refresh, state) do
    case load_current_leaderboard(state.game_id) do
      {:ok, new_leaderboard} ->
        new_state = %{state | leaderboard: new_leaderboard, last_update: DateTime.utc_now()}

        broadcast_leaderboard_update(new_state, :refresh, %{})
        {:noreply, new_state}

      {:error, reason} ->
        Logger.error("Failed to refresh leaderboard: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  @impl true
  def handle_info(:periodic_update, state) do
    # Check if we need to update from database
    time_since_update = DateTime.diff(DateTime.utc_now(), state.last_update, :second)

    # Refresh from DB every 30 seconds
    new_state =
      if time_since_update >= 30 do
        case load_current_leaderboard(state.game_id) do
          {:ok, new_leaderboard} ->
            updated_state = %{
              state
              | leaderboard: new_leaderboard,
                last_update: DateTime.utc_now()
            }

            # Only broadcast if leaderboard actually changed
            if leaderboard_changed?(state.leaderboard, new_leaderboard) do
              broadcast_leaderboard_update(updated_state, :periodic_update, %{})
            end

            updated_state

          _ ->
            state
        end
      else
        state
      end

    # Schedule next update
    schedule_update()

    {:noreply, new_state}
  end

  @impl true
  def handle_info({:player_joined, player}, state) do
    # Add new player to leaderboard
    new_entry = create_leaderboard_entry(player)
    new_leaderboard = add_leaderboard_entry(state.leaderboard, new_entry)

    new_state = %{state | leaderboard: new_leaderboard, last_update: DateTime.utc_now()}

    broadcast_leaderboard_update(new_state, :player_joined, %{player: player})

    {:noreply, new_state}
  end

  @impl true
  def handle_info({:player_left, player_id}, state) do
    # Remove player from leaderboard
    new_leaderboard = remove_leaderboard_entry(state.leaderboard, player_id)

    new_state = %{state | leaderboard: new_leaderboard, last_update: DateTime.utc_now()}

    broadcast_leaderboard_update(new_state, :player_left, %{player_id: player_id})

    {:noreply, new_state}
  end

  @impl true
  def handle_info(_msg, state) do
    {:noreply, state}
  end

  ## Private Functions

  defp via_tuple(game_id) do
    {:via, Registry, {QuizShow.LeaderboardRegistry, game_id}}
  end

  defp load_initial_leaderboard(game_id) do
    case Players.list_game_players(game_id) do
      {:ok, players} ->
        leaderboard =
          players
          |> Enum.filter(&(&1.role == :player))
          |> Enum.map(&create_leaderboard_entry/1)
          |> sort_and_rank_leaderboard()

        {:ok, leaderboard}

      error ->
        Logger.error("Failed to load initial leaderboard: #{inspect(error)}")
        {:ok, []}
    end
  end

  defp load_current_leaderboard(game_id) do
    with {:ok, players} <- Players.list_game_players(game_id),
         {:ok, game_stats} <- Statistics.get_game_statistics(game_id) do
      leaderboard =
        players
        |> Enum.filter(&(&1.role == :player))
        |> Enum.map(fn player ->
          create_enhanced_leaderboard_entry(player, game_stats)
        end)
        |> sort_and_rank_leaderboard()

      {:ok, leaderboard}
    else
      error ->
        Logger.error("Failed to load current leaderboard: #{inspect(error)}")
        error
    end
  end

  defp create_leaderboard_entry(player) do
    %{
      player_id: player.id,
      name: player.name,
      score: player.score || 0,
      # Will be calculated during sorting
      rank: 0,
      answers_submitted: 0,
      correct_answers: 0,
      average_response_time: 0,
      accuracy_percentage: 0.0,
      last_answer_time: nil,
      streak: 0,
      joined_at: player.inserted_at || DateTime.utc_now()
    }
  end

  defp create_enhanced_leaderboard_entry(player, game_stats) do
    player_stats = get_player_statistics(player.id, game_stats)

    %{
      player_id: player.id,
      name: player.name,
      score: player.score || 0,
      # Will be calculated during sorting
      rank: 0,
      answers_submitted: player_stats.answers_submitted,
      correct_answers: player_stats.correct_answers,
      average_response_time: player_stats.average_response_time,
      accuracy_percentage: calculate_accuracy_percentage(player_stats),
      last_answer_time: player_stats.last_answer_time,
      streak: player_stats.current_streak,
      joined_at: player.inserted_at || DateTime.utc_now()
    }
  end

  defp get_player_statistics(_player_id, _game_stats) do
    # This would integrate with the Statistics module
    # For now, return default values
    %{
      answers_submitted: 0,
      correct_answers: 0,
      average_response_time: 0,
      last_answer_time: nil,
      current_streak: 0
    }
  end

  defp calculate_accuracy_percentage(%{answers_submitted: 0}), do: 0.0

  defp calculate_accuracy_percentage(%{answers_submitted: submitted, correct_answers: correct}) do
    Float.round(correct / submitted * 100, 1)
  end

  defp sort_and_rank_leaderboard(leaderboard) do
    leaderboard
    |> Enum.sort_by(fn entry ->
      # Primary sort: score (descending)
      # Secondary sort: accuracy (descending)
      # Tertiary sort: average response time (ascending)
      {-entry.score, -entry.accuracy_percentage, entry.average_response_time}
    end)
    |> Enum.with_index(1)
    |> Enum.map(fn {entry, rank} -> Map.put(entry, :rank, rank) end)
    |> Enum.take(@max_leaderboard_size)
  end

  defp update_leaderboard_entry(leaderboard, updated_player) do
    Enum.map(leaderboard, fn entry ->
      if entry.player_id == updated_player.id do
        Map.put(entry, :score, updated_player.score)
      else
        entry
      end
    end)
  end

  defp add_leaderboard_entry(leaderboard, new_entry) do
    [new_entry | leaderboard]
    |> sort_and_rank_leaderboard()
  end

  defp remove_leaderboard_entry(leaderboard, player_id) do
    leaderboard
    |> Enum.reject(&(&1.player_id == player_id))
    |> sort_and_rank_leaderboard()
  end

  defp leaderboard_changed?(old_leaderboard, new_leaderboard) do
    # Compare top 10 positions and scores for changes
    old_top10 = Enum.take(old_leaderboard, 10)
    new_top10 = Enum.take(new_leaderboard, 10)

    old_summary = Enum.map(old_top10, &{&1.player_id, &1.score, &1.rank})
    new_summary = Enum.map(new_top10, &{&1.player_id, &1.score, &1.rank})

    old_summary != new_summary
  end

  defp broadcast_leaderboard_update(state, update_type, metadata) do
    update_data = %{
      leaderboard: state.leaderboard,
      update_type: update_type,
      metadata: metadata,
      timestamp: state.last_update
    }

    # Broadcast via PubSub
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "game_updates:#{state.game_id}", {
      :leaderboard_updated,
      update_data
    })

    # Notify direct subscribers
    Enum.each(state.subscribers, fn pid ->
      send(pid, {:leaderboard_update, state.leaderboard, state.last_update})
    end)

    Logger.debug("Broadcasted leaderboard update for game #{state.game_id}: #{update_type}")
  end

  defp schedule_update do
    Process.send_after(self(), :periodic_update, @leaderboard_update_interval)
  end
end
