defmodule QuizShow.Games do
  @moduledoc """
  The Games context - handles game creation, management, and state.
  Based on the React app's game management functionality.
  """

  alias QuizShow.Database
  alias QuizShow.MasterData
  alias QuizShow.GameGrid
  alias QuizShow.Players
  require Logger

  # Game struct matching React app's GameState interface
  defstruct [
    :id,
    :code,
    :status,
    :host_id,
    :host_password,
    :categories,
    :players,
    :current_question,
    :settings,
    :round,
    :final_jeopardy,
    :game_grid,
    :created_at,
    :updated_at
  ]

  # Final Jeopardy struct matching React app's FinalJeopardy interface
  defmodule FinalJeopardy do
    defstruct [
      :category,
      :question,
      :answer,
      # Map of player_id -> %{amount: integer, answer: string, is_correct: boolean}
      :wagers,
      # Boolean - whether question is revealed to players
      :is_revealed,
      # Boolean - whether answer is revealed
      :is_answered,
      # Integer - seconds remaining for answering
      :time_remaining,
      :created_at
    ]
  end

  # Player struct with Nostr key support
  defmodule Player do
    defstruct [
      :id,
      :game_id,
      :name,
      :score,
      # :player (on-stage), :audience (play-along), :host
      :role,
      :avatar,
      :joined_at,
      :last_answer,
      # :competing, :play_along, :watching
      :participation_type,
      # Nostr keys for player identification and reconnection
      :npub,
      :nsec
    ]
  end

  # Category struct matching React app's Category interface
  defmodule Category do
    defstruct [
      :id,
      :game_id,
      :name,
      :description,
      :questions,
      :position,
      :is_active,
      :created_at
    ]
  end

  # Question struct matching React app's Question interface
  defmodule Question do
    defstruct [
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
      :correct_answers,
      :incorrect_answers,
      :created_at,
      :updated_at
    ]
  end

  @doc """
  Creates a new game with a unique code.
  """
  def create_game(host_id, host_password, game_settings \\ nil) do
    game_id = UUID.uuid4()
    game_code = generate_game_code()

    # Use provided game_settings or fetch from global settings
    settings = game_settings || QuizShow.GameSettings.get_settings()

    game = %__MODULE__{
      id: game_id,
      code: game_code,
      status: :waiting,
      host_id: host_id,
      host_password: host_password,
      categories: [],
      players: [],
      current_question: nil,
      settings: settings,
      round: 1,
      final_jeopardy: nil,
      created_at: DateTime.utc_now(),
      updated_at: DateTime.utc_now()
    }

    case Database.transaction(fn ->
           Database.dirty_write(
             {:games, game_id, game.code, game.status, game.host_id, game.settings, game.round,
              game.created_at, game.updated_at}
           )
         end) do
      {:ok, _} ->
        # Logger.info("Created game #{game_code} (#{game_id})")

        # Copy categories from the global seed game to this new game
        copy_categories_to_game(game_id)

        # Create the static game grid for optimized gameplay
        updated_game = create_game_grid_for_game(game)

        broadcast_game_created(updated_game)
        {:ok, updated_game}

      {:error, reason} ->
        Logger.error("Failed to create game: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a game by its unique code.
  """
  def get_game_by_code(code) do
    case Database.dirty_match_object({:games, :_, code, :_, :_, :_, :_, :_, :_}) do
      [{:games, id, ^code, status, host_id, settings, round, created_at, updated_at}] ->
        game = %__MODULE__{
          id: id,
          code: code,
          status: status,
          host_id: host_id,
          settings: settings,
          round: round,
          created_at: created_at,
          updated_at: updated_at
        }

        # Load associated data
        game = load_game_associations(game)
        {:ok, game}

      [] ->
        {:error, :not_found}

      error ->
        Logger.error("Error finding game by code #{code}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Gets current game state for real-time updates.
  """
  def get_game_state(game_id) do
    case Database.dirty_read(:games, game_id) do
      {:games, ^game_id, code, status, host_id, settings, round, created_at, updated_at} ->
        game = %__MODULE__{
          id: game_id,
          code: code,
          status: status,
          host_id: host_id,
          settings: settings,
          round: round,
          created_at: created_at,
          updated_at: updated_at
        }

        game = load_game_associations(game)
        {:ok, game}

      nil ->
        {:error, :not_found}

      error ->
        Logger.error("Error getting game state for #{game_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Adds a player to a game with Nostr key support.
  """
  def add_player(game_id, player_params) do
    player_name = player_params["name"] || player_params[:name]

    # Check if a player with the same name already exists in this game
    case check_duplicate_player_name(game_id, player_name) do
      {:error, :duplicate_name} ->
        {:error, :duplicate_name}

      :ok ->
        # Use the Players module for consistent Nostr integration
        case Players.create_or_reconnect_player(game_id, player_params) do
          {:ok, player} ->
            broadcast_player_joined(game_id, player)
            {:ok, player}

          {:error, reason} ->
            Logger.error("Failed to add player: #{inspect(reason)}")
            {:error, reason}
        end
    end
  end

  @doc """
  Removes a player from a game.
  """
  def remove_player(game_id, player_id) do
    case Database.transaction(fn ->
           Database.dirty_delete(:players, player_id)
         end) do
      {:ok, _} ->
        # Logger.info("Player #{player_id} left game #{game_id}")
        broadcast_player_left(game_id, player_id)
        :ok

      {:error, reason} ->
        Logger.error("Failed to remove player: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Lists all active games.
  """
  def list_active_games do
    try do
      games =
        Database.dirty_match_object({:games, :_, :_, :_, :_, :_, :_, :_, :_})
        |> Enum.map(fn {:games, id, code, status, host_id, _settings, _round, created_at,
                        updated_at} ->
          %{
            id: id,
            code: code,
            status: status,
            host_id: host_id,
            created_at: created_at,
            updated_at: updated_at
          }
        end)
        |> Enum.filter(fn game -> game.status != :finished end)

      {:ok, games}
    rescue
      error ->
        Logger.error("Error listing active games: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Starts a game server process if not already running.
  """
  def ensure_game_server(game_id) do
    QuizShow.GameSupervisor.start_game_server(game_id)
  end

  @doc """
  Starts a game (transitions from waiting to in_progress).
  """
  def start_game(game_id) do
    with {:ok, _pid} <- ensure_game_server(game_id),
         :ok <- QuizShow.GameServer.start_game(game_id) do
      # Update game status in database
      case Database.transaction(fn ->
             case Database.dirty_read(:games, game_id) do
               {:games, ^game_id, code, _status, host_id, settings, round, created_at,
                _updated_at} ->
                 Database.dirty_write(
                   {:games, game_id, code, :in_progress, host_id, settings, round, created_at,
                    DateTime.utc_now()}
                 )

               nil ->
                 {:error, :not_found}
             end
           end) do
        {:ok, _} ->
          # Logger.info("Game #{game_id} started successfully")
          :ok

        error ->
          error
      end
    else
      error -> error
    end
  end

  @doc """
  Reveals a question to players in the game.
  """
  def reveal_question(game_id, question_id) do
    with {:ok, _pid} <- ensure_game_server(game_id) do
      QuizShow.GameServer.reveal_question(game_id, question_id)
    else
      error -> error
    end
  end

  @doc """
  Submits a player's answer to the current question.
  """
  def submit_answer(game_id, player_id, answer) do
    with {:ok, _pid} <- ensure_game_server(game_id) do
      QuizShow.GameServer.submit_answer(game_id, player_id, answer)
    else
      error -> error
    end
  end

  @doc """
  Pauses the current game.
  """
  def pause_game(game_id) do
    with {:ok, _pid} <- ensure_game_server(game_id) do
      QuizShow.GameServer.pause_game(game_id)
    else
      error -> error
    end
  end

  @doc """
  Resumes a paused game.
  """
  def resume_game(game_id) do
    with {:ok, _pid} <- ensure_game_server(game_id) do
      QuizShow.GameServer.resume_game(game_id)
    else
      error -> error
    end
  end

  @doc """
  Ends the current game.
  """
  def end_game(game_id) do
    with {:ok, _pid} <- ensure_game_server(game_id) do
      result = QuizShow.GameServer.end_game(game_id)

      # Update game status in database
      case Database.transaction(fn ->
             case Database.dirty_read(:games, game_id) do
               {:games, ^game_id, code, _status, host_id, settings, round, created_at,
                _updated_at} ->
                 Database.dirty_write(
                   {:games, game_id, code, :finished, host_id, settings, round, created_at,
                    DateTime.utc_now()}
                 )

               nil ->
                 {:error, :not_found}
             end
           end) do
        {:ok, _} ->
          # Logger.info("Game #{game_id} ended successfully")
          result

        error ->
          error
      end
    else
      error -> error
    end
  end

  @doc """
  Closes the current question in the game.
  """
  def close_question(game_id) do
    with {:ok, _pid} <- ensure_game_server(game_id) do
      QuizShow.GameServer.close_question(game_id)
    else
      error -> error
    end
  end

  @doc """
  Gets the current game server state.
  """
  def get_game_server_state(game_id) do
    if QuizShow.GameServer.game_running?(game_id) do
      QuizShow.GameServer.get_state(game_id)
    else
      {:error, :server_not_running}
    end
  end

  # Helper function to copy categories from the seed game to a new game
  defp copy_categories_to_game(game_id) do
    # Logger.info("Copying master categories to game #{game_id}")

    # Get all master categories instead of game-specific ones
    case QuizShow.MasterData.list_master_categories() do
      {:ok, master_categories} ->
        # Logger.info("Found #{length(master_categories)} master categories to copy")

        # Copy each master category to the new game
        Enum.each(master_categories, fn category ->
          # Create a new category for this game based on the master category
          case QuizShow.Questions.create_category(game_id, %{
                 name: category.name,
                 description: category.description,
                 position: category.position
               }) do
            {:ok, new_category} ->
              # Logger.info("Copied master category #{category.name} to game #{game_id}")

              # Copy questions from the master category to the new category
              copy_master_questions_to_category(category.id, new_category.id, game_id)

            {:error, reason} ->
              Logger.error("Failed to copy master category #{category.name}: #{inspect(reason)}")
          end
        end)

      {:error, reason} ->
        Logger.error("Failed to list master categories for copying: #{inspect(reason)}")
    end
  end

  # Helper function to copy master questions to a game-specific category
  defp copy_master_questions_to_category(master_category_id, target_category_id, _game_id) do
    case MasterData.list_master_category_questions(master_category_id) do
      {:ok, master_questions} ->
        # Logger.info(
        #   "Copying #{length(master_questions)} master questions to category #{target_category_id}"
        # )

        Enum.each(master_questions, fn question ->
          # Create a copy of the master question for the new game/category
          case QuizShow.Questions.create_question(target_category_id, %{
                 text: question.text,
                 answer: question.answer,
                 choices: question.choices,
                 value: question.value,
                 difficulty: question.difficulty,
                 is_final_jeopardy: question.is_final_jeopardy
               }) do
            {:ok, _new_question} ->
              # Question copied successfully
              :ok

            {:error, reason} ->
              Logger.error("Failed to copy master question: #{inspect(reason)}")
          end
        end)

      {:error, reason} ->
        Logger.error("Failed to list master questions for copying: #{inspect(reason)}")
    end
  end

  # Helper function to create a game grid for optimized gameplay
  defp create_game_grid_for_game(game) do
    # Get categories for this game with their questions
    case QuizShow.Questions.list_game_categories(game.id) do
      {:ok, categories} ->
        categories_with_questions =
          Enum.map(categories, fn category ->
            case QuizShow.Questions.list_category_questions(category.id) do
              {:ok, questions} -> %{category | questions: questions}
              _ -> %{category | questions: []}
            end
          end)

        case GameGrid.create_game_grid(game.id, categories_with_questions, game.settings) do
          {:ok, game_grid} ->
            %{game | game_grid: game_grid}

          {:error, reason} ->
            Logger.warning(
              "Failed to create game grid: #{inspect(reason)}, continuing without grid"
            )

            game
        end

      {:error, reason} ->
        Logger.warning("Failed to load categories for grid creation: #{inspect(reason)}")
        game
    end
  end

  @doc """
  Updates the game status in the database.
  """
  def update_game_status(game_id, new_status) do
    case Database.transaction(fn ->
           case Database.dirty_read(:games, game_id) do
             {:games, ^game_id, code, _old_status, host_id, settings, round, created_at,
              _updated_at} ->
               updated_at = DateTime.utc_now()

               Database.dirty_write(
                 {:games, game_id, code, new_status, host_id, settings, round, created_at,
                  updated_at}
               )

             nil ->
               {:error, :game_not_found}

             record ->
               # Handle unexpected record format - log it for debugging
               require Logger
               Logger.error("Unexpected game record format: #{inspect(record)}")
               {:error, :unexpected_record_format}
           end
         end) do
      {:ok, :ok} ->
        # Logger.info("Updated game #{game_id} status to #{new_status}")
        :ok

      {:ok, {:error, reason}} ->
        Logger.error("Failed to update game #{game_id} status: #{inspect(reason)}")
        {:error, reason}

      error ->
        Logger.error("Failed to update game #{game_id} status: #{inspect(error)}")
        error
    end
  end

  @doc """
  Updates a player's score in the game.
  """
  def update_player_score(game_id, player_id, new_score) do
    case QuizShow.Players.update_score(player_id, new_score) do
      {:ok, updated_player} ->
        # Broadcast the score update to all game subscribers
        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game_id}",
          {:player_score_updated, updated_player}
        )

        {:ok, updated_player}

      error ->
        Logger.error("Failed to update player score: #{inspect(error)}")
        error
    end
  end

  @doc """
  Updates the current round for a game.
  """
  def update_game_round(game_id, new_round) do
    case Database.transaction(fn ->
           case Database.dirty_read(:games, game_id) do
             {:games, ^game_id, code, status, host_id, settings, _old_round, created_at,
              _updated_at} ->
               Database.dirty_write(
                 {:games, game_id, code, status, host_id, settings, new_round, created_at,
                  DateTime.utc_now()}
               )

             nil ->
               {:error, :not_found}
           end
         end) do
      {:ok, _} ->
        # Logger.info("Game #{game_id} round updated to #{new_round}")
        {:ok, new_round}

      error ->
        Logger.error("Failed to update game round: #{inspect(error)}")
        error
    end
  end

  @doc """
  Starts Final Jeopardy round for a game.
  """
  def start_final_jeopardy(game_id, final_jeopardy_params) do
    final_jeopardy = %FinalJeopardy{
      category: final_jeopardy_params["category"] || final_jeopardy_params[:category],
      question: final_jeopardy_params["question"] || final_jeopardy_params[:question],
      answer: final_jeopardy_params["answer"] || final_jeopardy_params[:answer],
      wagers: %{},
      is_revealed: false,
      is_answered: false,
      time_remaining: 30,
      created_at: DateTime.utc_now()
    }

    case get_game_state(game_id) do
      {:ok, game} ->
        updated_game = %{game | final_jeopardy: final_jeopardy, status: :final_jeopardy}

        # Store final jeopardy data in database
        case Database.transaction(fn ->
               Database.dirty_write({:final_jeopardy, game_id, final_jeopardy})
               # Update game status
               case Database.dirty_read(:games, game_id) do
                 {:games, ^game_id, code, _status, host_id, settings, round, created_at,
                  _updated_at} ->
                   Database.dirty_write(
                     {:games, game_id, code, :final_jeopardy, host_id, settings, round,
                      created_at, DateTime.utc_now()}
                   )

                 nil ->
                   {:error, :not_found}
               end
             end) do
          {:ok, _} ->
            # Logger.info("Final Jeopardy started for game #{game_id}")
            broadcast_final_jeopardy_started(game_id, final_jeopardy)
            {:ok, updated_game}

          error ->
            Logger.error("Failed to start Final Jeopardy: #{inspect(error)}")
            error
        end

      error ->
        error
    end
  end

  @doc """
  Submits a wager for Final Jeopardy.
  """
  def submit_final_jeopardy_wager(game_id, player_id, amount) do
    case Database.dirty_read(:final_jeopardy, game_id) do
      {:final_jeopardy, ^game_id, final_jeopardy} ->
        # Validate wager amount
        case get_player_max_wager(game_id, player_id) do
          {:ok, max_wager} when amount <= max_wager and amount >= 0 ->
            updated_wagers = Map.put(final_jeopardy.wagers, player_id, %{amount: amount})
            updated_final_jeopardy = %{final_jeopardy | wagers: updated_wagers}

            case Database.transaction(fn ->
                   Database.dirty_write({:final_jeopardy, game_id, updated_final_jeopardy})
                 end) do
              {:ok, _} ->
                broadcast_wager_submitted(game_id, player_id, amount)
                {:ok, updated_final_jeopardy}

              error ->
                error
            end

          {:ok, max_wager} ->
            {:error, "Wager amount #{amount} exceeds maximum allowed wager of #{max_wager}"}

          error ->
            error
        end

      nil ->
        {:error, :final_jeopardy_not_started}
    end
  end

  @doc """
  Submits an answer for Final Jeopardy.
  """
  def submit_final_jeopardy_answer(game_id, player_id, answer) do
    case Database.dirty_read(:final_jeopardy, game_id) do
      {:final_jeopardy, ^game_id, final_jeopardy} ->
        case Map.get(final_jeopardy.wagers, player_id) do
          nil ->
            {:error, :no_wager_submitted}

          wager ->
            updated_wager = Map.put(wager, :answer, String.trim(answer))
            updated_wagers = Map.put(final_jeopardy.wagers, player_id, updated_wager)
            updated_final_jeopardy = %{final_jeopardy | wagers: updated_wagers}

            case Database.transaction(fn ->
                   Database.dirty_write({:final_jeopardy, game_id, updated_final_jeopardy})
                 end) do
              {:ok, _} ->
                broadcast_answer_submitted(game_id, player_id, answer)
                {:ok, updated_final_jeopardy}

              error ->
                error
            end
        end

      nil ->
        {:error, :final_jeopardy_not_started}
    end
  end

  @doc """
  Reveals the Final Jeopardy question to players.
  """
  def reveal_final_jeopardy_question(game_id) do
    # Get the final jeopardy time from game settings
    settings = QuizShow.GameSettings.get_settings()
    final_jeopardy_time = Map.get(settings, :final_jeopardy_time, 60)

    case Database.dirty_read(:final_jeopardy, game_id) do
      {:final_jeopardy, ^game_id, final_jeopardy} ->
        updated_final_jeopardy = %{
          final_jeopardy
          | is_revealed: true,
            time_remaining: final_jeopardy_time
        }

        case Database.transaction(fn ->
               Database.dirty_write({:final_jeopardy, game_id, updated_final_jeopardy})
             end) do
          {:ok, _} ->
            broadcast_question_revealed(game_id)
            # Start the timer countdown process
            start_final_jeopardy_timer(game_id, final_jeopardy_time)
            {:ok, updated_final_jeopardy}

          error ->
            error
        end

      nil ->
        {:error, :final_jeopardy_not_started}
    end
  end

  @doc """
  Reveals the Final Jeopardy answer and automatically scores audience players.
  """
  def reveal_final_jeopardy_answer(game_id) do
    case Database.dirty_read(:final_jeopardy, game_id) do
      {:final_jeopardy, ^game_id, final_jeopardy} ->
        updated_final_jeopardy = %{final_jeopardy | is_answered: true}

        case Database.transaction(fn ->
               Database.dirty_write({:final_jeopardy, game_id, updated_final_jeopardy})
             end) do
          {:ok, _} ->
            # Automatically score audience players based on their submitted answers
            auto_score_audience_players(game_id, final_jeopardy)
            broadcast_answer_revealed(game_id)
            {:ok, updated_final_jeopardy}

          error ->
            error
        end

      nil ->
        {:error, :final_jeopardy_not_started}
    end
  end

  @doc """
  Scores a player's Final Jeopardy answer as correct or incorrect.
  """
  def score_final_jeopardy_answer(game_id, player_id, is_correct) do
    with {:ok, final_jeopardy} <- get_final_jeopardy_state(game_id),
         {:ok, wager} <- get_player_wager(final_jeopardy, player_id),
         {:ok, player} <- get_player_by_id(game_id, player_id) do
      # Update wager with scoring result
      updated_wager = Map.put(wager, :is_correct, is_correct)
      updated_wagers = Map.put(final_jeopardy.wagers, player_id, updated_wager)
      updated_final_jeopardy = %{final_jeopardy | wagers: updated_wagers}

      # Calculate score change
      score_change = if is_correct, do: wager.amount, else: -wager.amount
      new_score = max(0, player.score + score_change)

      case Database.transaction(fn ->
             # Update final jeopardy state
             Database.dirty_write({:final_jeopardy, game_id, updated_final_jeopardy})

             # Update player score
             case Database.dirty_read(:players, player_id) do
               {:players, ^player_id, game_id, name, _old_score, role, avatar, joined_at,
                participation_type, npub, nsec} ->
                 Database.dirty_write(
                   {:players, player_id, game_id, name, new_score, role, avatar, joined_at,
                    participation_type, npub, nsec}
                 )

               nil ->
                 {:error, :player_not_found}
             end
           end) do
        {:ok, _} ->
          broadcast_answer_scored(game_id, player_id, is_correct, new_score)
          {:ok, %{final_jeopardy: updated_final_jeopardy, player_score: new_score}}

        error ->
          error
      end
    end
  end

  @doc """
  Completes Final Jeopardy and finishes the game.
  """
  def complete_final_jeopardy(game_id) do
    case Database.transaction(fn ->
           case Database.dirty_read(:games, game_id) do
             {:games, ^game_id, code, _status, host_id, settings, round, created_at, _updated_at} ->
               Database.dirty_write(
                 {:games, game_id, code, :finished, host_id, settings, round, created_at,
                  DateTime.utc_now()}
               )

             nil ->
               {:error, :not_found}
           end
         end) do
      {:ok, _} ->
        # Logger.info("Final Jeopardy completed for game #{game_id}")
        broadcast_game_finished(game_id)
        {:ok, :completed}

      error ->
        Logger.error("Failed to complete Final Jeopardy: #{inspect(error)}")
        error
    end
  end

  @doc """
  Updates the Final Jeopardy timer.
  """
  def update_final_jeopardy_timer(game_id, time_remaining) do
    case Database.dirty_read(:final_jeopardy, game_id) do
      {:final_jeopardy, ^game_id, final_jeopardy} ->
        updated_final_jeopardy = %{final_jeopardy | time_remaining: time_remaining}

        case Database.transaction(fn ->
               Database.dirty_write({:final_jeopardy, game_id, updated_final_jeopardy})
             end) do
          {:ok, _} ->
            broadcast_timer_updated(game_id, time_remaining)
            {:ok, updated_final_jeopardy}

          error ->
            error
        end

      nil ->
        {:error, :final_jeopardy_not_started}
    end
  end

  # Private helper functions

  # Final Jeopardy helper functions

  defp get_final_jeopardy_state(game_id) do
    case Database.dirty_read(:final_jeopardy, game_id) do
      {:final_jeopardy, ^game_id, final_jeopardy} -> {:ok, final_jeopardy}
      nil -> {:error, :final_jeopardy_not_started}
    end
  end

  defp get_player_wager(final_jeopardy, player_id) do
    case Map.get(final_jeopardy.wagers, player_id) do
      nil -> {:error, :no_wager_submitted}
      wager -> {:ok, wager}
    end
  end

  defp get_player_by_id(game_id, player_id) do
    case Database.dirty_read(:players, player_id) do
      {:players, ^player_id, ^game_id, name, score, role, avatar, joined_at, participation_type,
       npub, nsec} ->
        {:ok,
         %Player{
           id: player_id,
           game_id: game_id,
           name: name,
           score: score,
           role: role,
           avatar: avatar,
           joined_at: joined_at,
           participation_type: participation_type,
           npub: npub,
           nsec: nsec
         }}

      nil ->
        {:error, :player_not_found}
    end
  end

  defp get_player_max_wager(game_id, player_id) do
    case get_player_by_id(game_id, player_id) do
      # Minimum wager of 1000, like React app
      {:ok, player} -> {:ok, max(player.score, 1000)}
      error -> error
    end
  end

  # Timer management for Final Jeopardy

  defp start_final_jeopardy_timer(game_id, time_seconds) do
    # Start a process to count down the Final Jeopardy timer
    Task.start(fn ->
      countdown_final_jeopardy_timer(game_id, time_seconds)
    end)
  end

  defp countdown_final_jeopardy_timer(game_id, time_remaining) when time_remaining > 0 do
    # Update the timer in the database
    case update_final_jeopardy_timer(game_id, time_remaining) do
      {:ok, _} ->
        # Wait 1 second then continue countdown
        :timer.sleep(1000)
        countdown_final_jeopardy_timer(game_id, time_remaining - 1)

      _ ->
        # Timer stopped or error occurred
        :ok
    end
  end

  defp countdown_final_jeopardy_timer(_game_id, _time_remaining) do
    # Timer has reached 0, stop counting
    :ok
  end

  # Broadcast functions for Final Jeopardy

  defp broadcast_final_jeopardy_started(game_id, final_jeopardy) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:final_jeopardy_started, final_jeopardy}
    )
  end

  defp broadcast_wager_submitted(game_id, player_id, amount) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:wager_submitted, player_id, amount}
    )
  end

  defp broadcast_answer_submitted(game_id, player_id, answer) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:final_jeopardy_answer_submitted, player_id, answer}
    )
  end

  defp broadcast_question_revealed(game_id) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:final_jeopardy_question_revealed}
    )
  end

  defp broadcast_answer_revealed(game_id) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:final_jeopardy_answer_revealed}
    )
  end

  defp broadcast_answer_scored(game_id, player_id, is_correct, new_score) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:final_jeopardy_answer_scored, player_id, is_correct, new_score}
    )
  end

  defp broadcast_game_finished(game_id) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:game_finished}
    )
  end

  defp broadcast_timer_updated(game_id, time_remaining) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:final_jeopardy_timer_updated, time_remaining}
    )
  end

  # Automatically scores audience players based on their submitted answers when Final Jeopardy answer is revealed
  defp auto_score_audience_players(game_id, final_jeopardy) do
    case get_game_state(game_id) do
      {:ok, game} ->
        # Get audience players with :play_along participation
        audience_players =
          Enum.filter(game.players, fn player ->
            player.role == :audience and player.participation_type == :play_along
          end)

        # Score each audience player based on their submitted answer
        Enum.each(audience_players, fn player ->
          case Map.get(final_jeopardy.wagers, player.id) do
            nil ->
              # No wager submitted, skip
              :ok

            wager when is_map(wager) ->
              case Map.get(wager, :answer) do
                nil ->
                  # No answer submitted, mark as incorrect
                  score_final_jeopardy_answer(game_id, player.id, false)

                submitted_answer when is_binary(submitted_answer) ->
                  # Compare submitted answer with correct answer
                  correct_answer = normalize_answer(final_jeopardy.answer)
                  submitted_answer_clean = normalize_answer(submitted_answer)

                  # Check if answers match (exact or contains)
                  is_correct = answers_match?(correct_answer, submitted_answer_clean)
                  score_final_jeopardy_answer(game_id, player.id, is_correct)

                _ ->
                  # Invalid answer format, mark as incorrect
                  score_final_jeopardy_answer(game_id, player.id, false)
              end

            _ ->
              # Invalid wager format, skip
              :ok
          end
        end)

      _ ->
        # Could not get game state, skip auto-scoring
        :ok
    end
  end

  defp determine_participation_type(role, player_params) do
    case role do
      :player ->
        :competing

      :host ->
        :hosting

      :audience ->
        # Check if this is a "play along" audience member or "just watching"
        case player_params["participation_type"] || player_params[:participation_type] do
          "play_along" -> :play_along
          "just_watch" -> :watching
          # Default for audience
          _ -> :play_along
        end

      _ ->
        :watching
    end
  end

  defp check_duplicate_player_name(game_id, player_name) do
    # Check if a player with the same name already exists in this game
    existing_players =
      Database.dirty_match_object({:players, :_, game_id, :_, :_, :_, :_, :_, :_})

    case Enum.find(existing_players, fn {:players, _id, _game_id, name, _score, _role, _avatar,
                                         _joined_at, _participation_type} ->
           String.downcase(String.trim(name)) == String.downcase(String.trim(player_name))
         end) do
      nil -> :ok
      _ -> {:error, :duplicate_name}
    end
  end

  defp generate_game_code do
    # Generate a 4-character alphanumeric code
    for _ <- 1..4, into: "", do: <<Enum.random(?A..?Z)>>
  end

  defp load_game_associations(game) do
    # Load players - fixed pattern to match current table structure with npub/nsec fields
    players =
      Database.dirty_match_object({:players, :_, game.id, :_, :_, :_, :_, :_, :_, :_, :_})
      |> Enum.map(fn
        {:players, id, game_id, name, score, role, avatar, joined_at, participation_type, npub,
         nsec} ->
          %Player{
            id: id,
            game_id: game_id,
            name: name,
            score: score,
            role: role,
            avatar: avatar,
            joined_at: joined_at,
            participation_type: participation_type,
            npub: npub,
            nsec: nsec
          }

        # Handle legacy records without participation_type, npub, nsec
        {:players, id, game_id, name, score, role, avatar, joined_at} ->
          %Player{
            id: id,
            game_id: game_id,
            name: name,
            score: score,
            role: role,
            avatar: avatar,
            joined_at: joined_at,
            participation_type: determine_participation_type(role, %{}),
            npub: nil,
            nsec: nil
          }
      end)

    # Load game-specific categories with their questions
    categories =
      case QuizShow.Questions.list_game_categories(game.id) do
        {:ok, game_categories} ->
          game_categories
          |> Enum.map(fn category ->
            case QuizShow.Questions.list_category_questions(category.id) do
              {:ok, questions} -> %{category | questions: questions}
              _ -> %{category | questions: []}
            end
          end)
          |> Enum.sort_by(& &1.position)

        _ ->
          []
      end

    # Load final jeopardy data if it exists
    final_jeopardy =
      case Database.dirty_read(:final_jeopardy, game.id) do
        {:final_jeopardy, _game_id, final_jeopardy_data} -> final_jeopardy_data
        nil -> nil
      end

    # Create or load game grid for optimized gameplay using game-specific categories
    game_grid =
      case GameGrid.create_game_grid(game.id, categories, game.settings) do
        {:ok, grid} ->
          grid

        {:error, reason} ->
          Logger.warning("Failed to create game grid when loading game: #{inspect(reason)}")
          nil
      end

    %{
      game
      | players: players,
        categories: categories,
        final_jeopardy: final_jeopardy,
        game_grid: game_grid
    }
  end

  defp broadcast_game_created(game) do
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "lobby", {:game_created, game})
  end

  defp broadcast_player_joined(game_id, player) do
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "game_updates:#{game_id}", {:player_joined, player})
  end

  defp broadcast_player_left(game_id, player_id) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:player_left, player_id}
    )
  end

  @doc """
  Mark a stage player as ready/answered for early question closure.
  Used when host manually scores stage players.
  """
  def mark_player_ready(game_id, player_id) do
    QuizShow.GameServer.mark_player_ready(game_id, player_id)
  end

  # Helper functions for automatic answer comparison
  defp normalize_answer(answer) when is_binary(answer) do
    answer
    |> String.trim()
    |> String.downcase()
    # Remove common punctuation and extra spaces
    |> String.replace(~r/[^\w\s]/u, "")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp normalize_answer(_), do: ""

  defp answers_match?(correct, submitted) when is_binary(correct) and is_binary(submitted) do
    cond do
      # Exact match
      correct == submitted -> true
      # Check if submitted answer contains the correct answer (for partial credit)
      String.contains?(submitted, correct) and String.length(correct) > 2 -> true
      # Check if correct answer contains submitted answer (for short answers)
      String.contains?(correct, submitted) and String.length(submitted) > 2 -> true
      # No match
      true -> false
    end
  end

  defp answers_match?(_, _), do: false
end
