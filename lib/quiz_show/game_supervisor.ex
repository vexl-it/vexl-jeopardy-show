defmodule QuizShow.GameSupervisor do
  @moduledoc """
  DynamicSupervisor for managing GameServer processes.
  Each game runs as a separate supervised process.
  """

  use DynamicSupervisor
  require Logger

  alias QuizShow.GameServer

  def start_link(init_arg) do
    DynamicSupervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @impl true
  def init(_init_arg) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  @doc """
  Starts a game server for the given game ID.
  """
  def start_game_server(game_id) do
    child_spec = {GameServer, game_id}

    case DynamicSupervisor.start_child(__MODULE__, child_spec) do
      {:ok, pid} ->
        # Logger.info("Started game server for game #{game_id}")
        {:ok, pid}

      {:error, {:already_started, pid}} ->
        # Logger.info("Game server for game #{game_id} already running")
        {:ok, pid}

      {:error, reason} ->
        Logger.error("Failed to start game server for game #{game_id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Stops a game server for the given game ID.
  """
  def stop_game_server(game_id) do
    case GameServer.game_running?(game_id) do
      true ->
        case Registry.lookup(QuizShow.GameRegistry, game_id) do
          [{pid, _}] ->
            DynamicSupervisor.terminate_child(__MODULE__, pid)
            # Logger.info("Stopped game server for game #{game_id}")
            :ok

          [] ->
            {:error, :not_found}
        end

      false ->
        {:error, :not_running}
    end
  end

  @doc """
  Lists all running game servers.
  """
  def list_running_games do
    DynamicSupervisor.which_children(__MODULE__)
    |> Enum.map(fn {_, pid, _, _} ->
      case Registry.keys(QuizShow.GameRegistry, pid) do
        [game_id] -> game_id
        _ -> nil
      end
    end)
    |> Enum.filter(& &1)
  end

  @doc """
  Gets the count of running game servers.
  """
  def running_games_count do
    DynamicSupervisor.count_children(__MODULE__).active
  end
end
