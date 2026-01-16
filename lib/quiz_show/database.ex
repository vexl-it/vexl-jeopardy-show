defmodule QuizShow.Database do
  @moduledoc """
  Mnesia database setup and management for the Quiz Show application.
  Provides real-time data storage with DETS backend for persistence.
  """

  require Logger

  @tables [
    :games,
    :players,
    :categories,
    :questions,
    :master_categories,
    :master_questions,
    :game_states,
    :player_answers,
    :final_jeopardy
  ]

  def start_link do
    Logger.info("Starting Mnesia database...")

    case :mnesia.start() do
      :ok ->
        Logger.info("Mnesia started successfully")
        :ok

      {:error, {:already_started, _}} ->
        Logger.info("Mnesia already started")
        :ok

      {:error, reason} ->
        Logger.error("Failed to start Mnesia: #{inspect(reason)}")
        {:error, reason}
    end
  end

  def initialize do
    Logger.info("Initializing Mnesia database...")

    case :mnesia.create_schema([node()]) do
      :ok ->
        Logger.info("Mnesia schema created successfully")

      {:error, {_, {:already_exists, _}}} ->
        Logger.info("Mnesia schema already exists")

      {:error, reason} ->
        Logger.error("Failed to create Mnesia schema: #{inspect(reason)}")
    end

    create_tables()
    :ok
  end

  def init do
    Logger.info("Initializing Mnesia database...")

    case :mnesia.create_schema([node()]) do
      :ok ->
        Logger.info("Mnesia schema created successfully")

      {:error, {_, {:already_exists, _}}} ->
        Logger.info("Mnesia schema already exists")

      {:error, reason} ->
        Logger.error("Failed to create Mnesia schema: #{inspect(reason)}")
    end

    :ok = :mnesia.start()

    create_tables()
    :ok
  end

  defp create_tables do
    Enum.each(@tables, &create_table/1)
  end

  defp create_table(:games) do
    case :mnesia.create_table(:games,
           attributes: [
             :id,
             :code,
             :status,
             :host_id,
             :settings,
             :round,
             :created_at,
             :updated_at
           ],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} -> Logger.info("Created table :games")
      {:aborted, {:already_exists, :games}} -> Logger.info("Table :games already exists")
      {:aborted, reason} -> Logger.error("Failed to create table :games: #{inspect(reason)}")
    end
  end

  defp create_table(:players) do
    case :mnesia.create_table(:players,
           attributes: [
             :id,
             :game_id,
             :name,
             :score,
             :role,
             :avatar,
             :joined_at,
             :participation_type,
             :npub,
             :nsec
           ],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} -> Logger.info("Created table :players")
      {:aborted, {:already_exists, :players}} -> Logger.info("Table :players already exists")
      {:aborted, reason} -> Logger.error("Failed to create table :players: #{inspect(reason)}")
    end
  end

  defp create_table(:categories) do
    case :mnesia.create_table(:categories,
           attributes: [:id, :game_id, :name, :description, :position, :is_active, :created_at],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} ->
        Logger.info("Created table :categories")

      {:aborted, {:already_exists, :categories}} ->
        Logger.info("Table :categories already exists")

      {:aborted, reason} ->
        Logger.error("Failed to create table :categories: #{inspect(reason)}")
    end
  end

  defp create_table(:questions) do
    case :mnesia.create_table(:questions,
           attributes: [
             :id,
             :category_id,
             :text,
             :answer,
             :choices,
             :value,
             :difficulty,
             :is_final_jeopardy,
             :is_active,
             :usage_count,
             :rating,
             :rating_count,
             :answered,
             :revealed,
             :created_at,
             :updated_at
           ],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} -> Logger.info("Created table :questions")
      {:aborted, {:already_exists, :questions}} -> Logger.info("Table :questions already exists")
      {:aborted, reason} -> Logger.error("Failed to create table :questions: #{inspect(reason)}")
    end
  end

  defp create_table(:game_states) do
    case :mnesia.create_table(:game_states,
           attributes: [:game_id, :current_question, :round, :final_jeopardy, :updated_at],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} ->
        Logger.info("Created table :game_states")

      {:aborted, {:already_exists, :game_states}} ->
        Logger.info("Table :game_states already exists")

      {:aborted, reason} ->
        Logger.error("Failed to create table :game_states: #{inspect(reason)}")
    end
  end

  defp create_table(:player_answers) do
    case :mnesia.create_table(:player_answers,
           attributes: [
             :id,
             :player_id,
             :question_id,
             :answer,
             :is_correct,
             :response_time,
             :answered_at
           ],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} ->
        Logger.info("Created table :player_answers")

      {:aborted, {:already_exists, :player_answers}} ->
        Logger.info("Table :player_answers already exists")

      {:aborted, reason} ->
        Logger.error("Failed to create table :player_answers: #{inspect(reason)}")
    end
  end

  defp create_table(:final_jeopardy) do
    case :mnesia.create_table(:final_jeopardy,
           attributes: [:game_id, :final_jeopardy_data],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} ->
        Logger.info("Created table :final_jeopardy")

      {:aborted, {:already_exists, :final_jeopardy}} ->
        Logger.info("Table :final_jeopardy already exists")

      {:aborted, reason} ->
        Logger.error("Failed to create table :final_jeopardy: #{inspect(reason)}")
    end
  end

  defp create_table(:master_categories) do
    case :mnesia.create_table(:master_categories,
           attributes: [:id, :name, :description, :position, :is_active, :created_at],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} ->
        Logger.info("Created table :master_categories")

      {:aborted, {:already_exists, :master_categories}} ->
        Logger.info("Table :master_categories already exists")

      {:aborted, reason} ->
        Logger.error("Failed to create table :master_categories: #{inspect(reason)}")
    end
  end

  defp create_table(:master_questions) do
    case :mnesia.create_table(:master_questions,
           attributes: [
             :id,
             :category_id,
             :text,
             :answer,
             :choices,
             :value,
             :difficulty,
             :is_final_jeopardy,
             :is_active,
             :usage_count,
             :rating,
             :rating_count,
             :created_at,
             :updated_at
           ],
           ram_copies: [node()],
           type: :set
         ) do
      {:atomic, :ok} ->
        Logger.info("Created table :master_questions")

      {:aborted, {:already_exists, :master_questions}} ->
        Logger.info("Table :master_questions already exists")

      {:aborted, reason} ->
        Logger.error("Failed to create table :master_questions: #{inspect(reason)}")
    end
  end

  def transaction(fun) do
    case :mnesia.transaction(fun) do
      {:atomic, result} -> {:ok, result}
      {:aborted, reason} -> {:error, reason}
    end
  end

  def dirty_read(table, key) do
    case :mnesia.dirty_read(table, key) do
      [] -> nil
      [record] -> record
      records when is_list(records) -> records
    end
  end

  def dirty_write(record) do
    :mnesia.dirty_write(record)
  end

  def dirty_delete(table, key) do
    :mnesia.dirty_delete(table, key)
  end

  def dirty_all_keys(table) do
    :mnesia.dirty_all_keys(table)
  end

  def dirty_match_object(pattern) do
    :mnesia.dirty_match_object(pattern)
  end

  def subscribe_to_table(table) do
    :mnesia.subscribe({:table, table, :simple})
  end

  def unsubscribe_from_table(table) do
    :mnesia.unsubscribe({:table, table, :simple})
  end

  def reset_games_table do
    case :mnesia.delete_table(:games) do
      {:atomic, :ok} ->
        Logger.info("Deleted existing :games table")
        create_table(:games)

      {:aborted, {:no_exists, :games}} ->
        Logger.info("Table :games does not exist, creating new one")
        create_table(:games)

      {:aborted, reason} ->
        Logger.error("Failed to delete table :games: #{inspect(reason)}")
        {:error, reason}
    end
  end

  def reset_players_table do
    case :mnesia.delete_table(:players) do
      {:atomic, :ok} ->
        Logger.info("Deleted existing :players table")
        create_table(:players)

      {:aborted, {:no_exists, :players}} ->
        Logger.info("Table :players does not exist, creating new one")
        create_table(:players)

      {:aborted, reason} ->
        Logger.error("Failed to delete table :players: #{inspect(reason)}")
        {:error, reason}
    end
  end

  def reset_all_tables do
    Logger.info("Resetting all database tables...")
    Enum.each(@tables, &reset_table/1)
    :ok
  end

  defp reset_table(table_name) do
    case :mnesia.delete_table(table_name) do
      {:atomic, :ok} ->
        Logger.info("Deleted existing table :#{table_name}")
        create_table(table_name)

      {:aborted, {:no_exists, ^table_name}} ->
        Logger.info("Table :#{table_name} does not exist, creating new one")
        create_table(table_name)

      {:aborted, reason} ->
        Logger.error("Failed to delete table :#{table_name}: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
