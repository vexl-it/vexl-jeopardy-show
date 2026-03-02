defmodule QuizShow.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # Initialize Mnesia database
    QuizShow.Database.init()

    # Seed database if empty (only run once)
    seed_database_if_empty()

    children = [
      QuizShowWeb.Telemetry,
      {DNSCluster, query: Application.get_env(:quiz_show, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: QuizShow.PubSub},
      # Start the Finch HTTP client for sending emails
      {Finch, name: QuizShow.Finch},
      # Registry for managing game processes
      {Registry, keys: :unique, name: QuizShow.GameRegistry},
      # Registry for managing leaderboard processes
      {Registry, keys: :unique, name: QuizShow.LeaderboardRegistry},
      # Performance monitor for handling 500+ concurrent users
      QuizShow.PerformanceMonitor,
      # Global game settings manager
      QuizShow.GameSettings,
      # Game Supervisor for managing game server processes
      QuizShow.GameSupervisor,
      # Start to serve requests, typically the last entry
      QuizShowWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: QuizShow.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    QuizShowWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp seed_database_if_empty do
    require Logger

    # Check if database is empty by looking for master categories
    case QuizShow.Database.dirty_all_keys(:master_categories) do
      [] ->
        Logger.info("Database is empty, seeding with initial data...")

        case QuizShow.Seed.run() do
          {:ok, _result} ->
            Logger.info("Database seeded successfully!")

          {:partial, _result} ->
            Logger.warning("Database partially seeded (some files may have failed)")

          {:error, reason} ->
            Logger.error("Failed to seed database: #{inspect(reason)}")
        end

      _existing_keys ->
        Logger.info("Database already contains data, skipping seeding")
    end
  end
end
