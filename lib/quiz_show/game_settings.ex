defmodule QuizShow.GameSettings do
  @moduledoc """
  Manages global game settings that can be used by both admin and host interfaces.
  """

  use GenServer
  require Logger

  @default_settings %{
    categories_per_round: 4,
    questions_per_category: 5,
    answer_time: 30,
    final_jeopardy_time: 60,
    use_random_final_jeopardy: true,
    show_audience_leaderboard: true,
    allow_audience_participation: true,
    final_jeopardy_category: nil
  }

  ## Client API

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, @default_settings, name: __MODULE__)
  end

  @doc """
  Gets the current game settings.
  """
  def get_settings do
    GenServer.call(__MODULE__, :get_settings)
  end

  @doc """
  Updates the game settings.
  """
  def update_settings(new_settings) do
    GenServer.call(__MODULE__, {:update_settings, new_settings})
  end

  @doc """
  Resets game settings to defaults.
  """
  def reset_to_defaults do
    GenServer.call(__MODULE__, :reset_to_defaults)
  end

  ## GenServer Callbacks

  @impl true
  def init(settings) do
    # Logger.info("GameSettings server started with settings: #{inspect(settings)}")
    {:ok, settings}
  end

  @impl true
  def handle_call(:get_settings, _from, settings) do
    {:reply, settings, settings}
  end

  @impl true
  def handle_call({:update_settings, new_settings}, _from, _current_settings) do
    # Logger.info("Game settings updated: #{inspect(new_settings)}")
    {:reply, :ok, new_settings}
  end

  @impl true
  def handle_call(:reset_to_defaults, _from, _current_settings) do
    # Logger.info("Game settings reset to defaults")
    {:reply, :ok, @default_settings}
  end
end
