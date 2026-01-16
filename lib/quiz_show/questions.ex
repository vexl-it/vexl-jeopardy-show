defmodule QuizShow.Questions do
  @moduledoc """
  The Questions context - handles question management, answer validation, and scoring.
  """

  alias QuizShow.Database
  alias QuizShow.Games.{Question, Category}
  alias QuizShow.Players
  require Logger

  @difficulty_levels ~w(easy moderate medium tough hard)a

  @doc """
  Creates a new category for a game.
  """
  def create_category(game_id, category_params) do
    category_id = UUID.uuid4()

    category = %Category{
      id: category_id,
      game_id: game_id,
      name: category_params["name"] || category_params[:name],
      description: category_params["description"] || category_params[:description] || "",
      position: category_params["position"] || category_params[:position] || 0,
      is_active: category_params["is_active"] != false,
      created_at: DateTime.utc_now()
    }

    case Database.transaction(fn ->
           Database.dirty_write(
             {:categories, category_id, game_id, category.name, category.description,
              category.position, category.is_active, category.created_at}
           )
         end) do
      {:ok, _} ->
        # Logger.info("Created category '#{category.name}' for game #{game_id}")
        broadcast_category_created(game_id, category)
        {:ok, category}

      {:error, reason} ->
        Logger.error("Failed to create category: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Creates a new question for a category.
  """
  def create_question(category_id, question_params) do
    question_id = UUID.uuid4()

    question = %Question{
      id: question_id,
      category_id: category_id,
      text: question_params["text"] || question_params[:text],
      answer: question_params["answer"] || question_params[:answer],
      choices: parse_choices(question_params["choices"] || question_params[:choices]),
      value:
        question_params["value"] || question_params[:value] ||
          calculate_value_by_difficulty(
            question_params["difficulty"] || question_params[:difficulty]
          ),
      difficulty:
        validate_difficulty(question_params["difficulty"] || question_params[:difficulty]),
      is_final_jeopardy:
        question_params["is_final_jeopardy"] || question_params[:is_final_jeopardy] || false,
      is_active: question_params["is_active"] != false,
      usage_count: 0,
      rating: 0.0,
      rating_count: 0,
      answered: false,
      revealed: false,
      correct_answers: 0,
      incorrect_answers: 0,
      created_at: DateTime.utc_now(),
      updated_at: DateTime.utc_now()
    }

    case Database.transaction(fn ->
           Database.dirty_write(
             {:questions, question_id, category_id, question.text, question.answer,
              question.choices, question.value, question.difficulty, question.is_final_jeopardy,
              question.is_active, question.usage_count, question.rating, question.rating_count,
              question.answered, question.revealed, question.created_at, question.updated_at}
           )
         end) do
      {:ok, _} ->
        # Logger.info("Created question for category #{category_id}")
        broadcast_question_created(question)
        {:ok, question}

      {:error, reason} ->
        Logger.error("Failed to create question: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a question by its ID.
  """
  def get_question(question_id) do
    case Database.dirty_read(:questions, question_id) do
      {:questions, ^question_id, category_id, text, answer, choices, value, difficulty,
       is_final_jeopardy, is_active, usage_count, rating, rating_count, answered, revealed,
       created_at, updated_at} ->
        question = %Question{
          id: question_id,
          category_id: category_id,
          text: text,
          answer: answer,
          choices: choices,
          value: value,
          difficulty: difficulty,
          is_final_jeopardy: is_final_jeopardy,
          is_active: is_active,
          usage_count: usage_count,
          rating: rating,
          rating_count: rating_count,
          answered: answered,
          revealed: revealed,
          created_at: created_at,
          updated_at: updated_at
        }

        # Load answer statistics
        question = load_answer_statistics(question)
        {:ok, question}

      nil ->
        {:error, :not_found}

      error ->
        Logger.error("Error getting question #{question_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Lists all categories for a game.
  """
  def list_game_categories(game_id) do
    try do
      categories =
        Database.dirty_match_object({:categories, :_, game_id, :_, :_, :_, :_, :_})
        |> Enum.map(fn {:categories, id, game_id, name, description, position, is_active,
                        created_at} ->
          %Category{
            id: id,
            game_id: game_id,
            name: name,
            description: description,
            position: position,
            is_active: is_active,
            created_at: created_at
          }
        end)
        |> Enum.sort_by(& &1.position)

      {:ok, categories}
    rescue
      error ->
        Logger.error("Error listing categories for game #{game_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Lists all questions for a category.
  """
  def list_category_questions(category_id) do
    try do
      questions =
        Database.dirty_match_object(
          {:questions, :_, category_id, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_}
        )
        |> Enum.map(fn {:questions, id, category_id, text, answer, choices, value, difficulty,
                        is_final_jeopardy, is_active, usage_count, rating, rating_count, answered,
                        revealed, created_at, updated_at} ->
          question = %Question{
            id: id,
            category_id: category_id,
            text: text,
            answer: answer,
            choices: choices,
            value: value,
            difficulty: difficulty,
            is_final_jeopardy: is_final_jeopardy,
            is_active: is_active,
            usage_count: usage_count,
            rating: rating,
            rating_count: rating_count,
            answered: answered,
            revealed: revealed,
            created_at: created_at,
            updated_at: updated_at
          }

          load_answer_statistics(question)
        end)
        |> Enum.sort_by(& &1.value)

      {:ok, questions}
    rescue
      error ->
        Logger.error("Error listing questions for category #{category_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Reveals a question to players.
  """
  def reveal_question(question_id) do
    case get_question(question_id) do
      {:ok, question} ->
        case Database.transaction(fn ->
               Database.dirty_write(
                 {:questions, question_id, question.category_id, question.text, question.answer,
                  question.choices, question.value, question.difficulty,
                  question.is_final_jeopardy, question.is_active, question.usage_count,
                  question.rating, question.rating_count, question.answered, true,
                  question.created_at, DateTime.utc_now()}
               )
             end) do
          {:ok, _} ->
            updated_question = %{question | revealed: true, updated_at: DateTime.utc_now()}
            # Logger.info("Revealed question #{question_id}")
            broadcast_question_revealed(question_id, updated_question)
            {:ok, updated_question}

          {:error, reason} ->
            Logger.error("Failed to reveal question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Validates a player's answer and calculates score.
  """
  def validate_answer(
        question_id,
        player_id,
        submitted_answer,
        response_time \\ nil,
        round \\ 1,
        game \\ nil
      ) do
    require Logger

    # Logger.info(
    #   "🔥 Questions: validate_answer called - question_id: #{inspect(question_id)}, player_id: #{inspect(player_id)}"
    # )

    with {:ok, question} <-
           (
             result = get_question(question_id)
             # Logger.info("🔥 Questions: get_question result: #{inspect(result)}")
             result
           ),
         {:ok, player} <-
           (
             result = Players.get_player(player_id)
             # Logger.info("🔥 Questions: Players.get_player result: #{inspect(result)}")
             result
           ) do
      # Logger.info("🔥 Questions: Both question and player found successfully")
      is_correct = check_answer_correctness(question, submitted_answer)
      score_change = calculate_score(question, is_correct, response_time, round, game)

      # Record the answer
      case Players.record_answer(
             player_id,
             question_id,
             submitted_answer,
             response_time,
             is_correct
           ) do
        {:ok, answer_record} ->
          # Update answer statistics
          update_answer_statistics(question_id, is_correct)

          # Update player score for both correct and incorrect answers (since incorrect can have negative scores)
          if score_change != 0 do
            # Don't allow negative scores
            new_score = max(0, player.score + score_change)
            Players.update_score(player_id, new_score)
          end

          result = %{
            answer_record: answer_record,
            is_correct: is_correct,
            score_change: score_change,
            correct_answer: if(is_correct, do: nil, else: question.answer)
          }

          # Logger.info(
          #   "Validated answer for player #{player.name}: #{if is_correct, do: "correct", else: "incorrect"}"
          # )

          broadcast_answer_submitted(question.category_id, player_id, result)
          {:ok, result}

        {:error, reason} ->
          Logger.error("Failed to record answer: #{inspect(reason)}")
          {:error, reason}
      end
    else
      {:error, :not_found} = error ->
        Logger.error(
          "🔥 Questions: Question or Player not found - question_id: #{inspect(question_id)}, player_id: #{inspect(player_id)}"
        )

        error

      error ->
        Logger.error("🔥 Questions: Other error in validate_answer: #{inspect(error)}")
        error
    end
  end

  @doc """
  Gets answer statistics for a question.
  """
  def get_answer_statistics(question_id) do
    case Players.get_question_answers(question_id) do
      {:ok, answers} ->
        total_answers = length(answers)
        correct_answers = Enum.count(answers, &(&1.is_correct == true))
        incorrect_answers = total_answers - correct_answers

        statistics = %{
          total_answers: total_answers,
          correct_answers: correct_answers,
          incorrect_answers: incorrect_answers,
          correct_percentage:
            if(total_answers > 0,
              do: (correct_answers / total_answers * 100) |> Float.round(1),
              else: 0
            ),
          average_response_time: calculate_average_response_time(answers)
        }

        {:ok, statistics}

      error ->
        error
    end
  end

  @doc """
  Marks a question as answered (no more submissions allowed).
  """
  def close_question(question_id) do
    case get_question(question_id) do
      {:ok, question} ->
        case Database.transaction(fn ->
               Database.dirty_write(
                 {:questions, question_id, question.category_id, question.text, question.answer,
                  question.choices, question.value, question.difficulty,
                  question.is_final_jeopardy, question.is_active, question.usage_count,
                  question.rating, question.rating_count, true, question.revealed,
                  question.created_at, DateTime.utc_now()}
               )
             end) do
          {:ok, _} ->
            updated_question = %{question | answered: true, updated_at: DateTime.utc_now()}
            # Logger.info("Closed question #{question_id}")
            broadcast_question_closed(question_id, updated_question)
            # Also broadcast to all games for grid updates
            broadcast_question_answered(question.category_id, question_id, updated_question)
            {:ok, updated_question}

          {:error, reason} ->
            Logger.error("Failed to close question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Lists all categories across all games (for admin purposes).
  """
  def list_all_categories do
    try do
      categories =
        Database.dirty_all_keys(:categories)
        |> Enum.map(fn category_id ->
          case Database.dirty_read(:categories, category_id) do
            {:categories, id, game_id, name, description, position, is_active, created_at} ->
              %Category{
                id: id,
                game_id: game_id,
                name: name,
                description: description,
                position: position,
                is_active: is_active,
                created_at: created_at
              }

            _ ->
              nil
          end
        end)
        |> Enum.reject(&is_nil/1)
        |> Enum.sort_by(&{&1.position, &1.name})

      {:ok, categories}
    rescue
      error ->
        Logger.error("Failed to list all categories: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Lists all questions across all categories (for admin purposes).
  """
  def list_all_questions do
    try do
      questions =
        Database.dirty_all_keys(:questions)
        |> Enum.map(fn question_id ->
          case Database.dirty_read(:questions, question_id) do
            {:questions, id, category_id, text, answer, choices, value, difficulty,
             is_final_jeopardy, is_active, usage_count, rating, rating_count, answered, revealed,
             created_at, updated_at} ->
              %Question{
                id: id,
                category_id: category_id,
                text: text,
                answer: answer,
                choices: choices,
                value: value,
                difficulty: difficulty,
                is_final_jeopardy: is_final_jeopardy,
                is_active: is_active,
                usage_count: usage_count,
                rating: rating,
                rating_count: rating_count,
                answered: answered,
                revealed: revealed,
                created_at: created_at,
                updated_at: updated_at
              }

            _ ->
              nil
          end
        end)
        |> Enum.reject(&is_nil/1)
        |> Enum.sort_by(&{&1.category_id, &1.text})

      {:ok, questions}
    rescue
      error ->
        Logger.error("Failed to list all questions: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Updates a question.
  """
  def update_question(question_id, question_params) do
    case get_question(question_id) do
      {:ok, question} ->
        updated_question = %Question{
          question
          | text: question_params["text"] || question_params[:text] || question.text,
            answer: question_params["answer"] || question_params[:answer] || question.answer,
            choices:
              case question_params["choices"] || question_params[:choices] do
                nil -> question.choices
                choices -> parse_choices(choices)
              end,
            value: question_params["value"] || question_params[:value] || question.value,
            difficulty:
              case question_params["difficulty"] || question_params[:difficulty] do
                nil -> question.difficulty
                difficulty -> validate_difficulty(difficulty)
              end,
            is_final_jeopardy:
              if(
                Map.has_key?(question_params, "is_final_jeopardy") or
                  Map.has_key?(question_params, :is_final_jeopardy),
                do: question_params["is_final_jeopardy"] || question_params[:is_final_jeopardy],
                else: question.is_final_jeopardy
              ),
            is_active:
              if(
                Map.has_key?(question_params, "is_active") or
                  Map.has_key?(question_params, :is_active),
                do: question_params["is_active"] || question_params[:is_active],
                else: question.is_active
              ),
            category_id:
              question_params["category_id"] || question_params[:category_id] ||
                question.category_id,
            updated_at: DateTime.utc_now()
        }

        case Database.transaction(fn ->
               Database.dirty_write(
                 {:questions, question_id, updated_question.category_id, updated_question.text,
                  updated_question.answer, updated_question.choices, updated_question.value,
                  updated_question.difficulty, updated_question.is_final_jeopardy,
                  updated_question.is_active, updated_question.usage_count,
                  updated_question.rating, updated_question.rating_count,
                  updated_question.answered, updated_question.revealed,
                  updated_question.created_at, updated_question.updated_at}
               )
             end) do
          {:ok, _} ->
            # Logger.info("Updated question #{question_id}")
            broadcast_question_updated(updated_question.category_id, updated_question)
            broadcast_admin_question_updated(updated_question)
            {:ok, updated_question}

          {:error, reason} ->
            Logger.error("Failed to update question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Deletes a question.
  """
  def delete_question(question_id) do
    case get_question(question_id) do
      {:ok, question} ->
        case Database.transaction(fn ->
               Database.dirty_delete(:questions, question_id)
             end) do
          {:ok, _} ->
            # Logger.info("Deleted question #{question_id}")
            broadcast_question_deleted(question.category_id, question)
            broadcast_admin_question_deleted(question)
            {:ok, question}

          {:error, reason} ->
            Logger.error("Failed to delete question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Rates a question (thumbs up/down).
  """
  def rate_question(question_id, rating_value) do
    case get_question(question_id) do
      {:ok, question} ->
        new_rating_count = question.rating_count + 1
        new_rating = (question.rating * question.rating_count + rating_value) / new_rating_count

        updated_question = %{
          question
          | rating: new_rating,
            rating_count: new_rating_count,
            updated_at: DateTime.utc_now()
        }

        case Database.transaction(fn ->
               Database.dirty_write(
                 {:questions, question_id, updated_question.category_id, updated_question.text,
                  updated_question.answer, updated_question.choices, updated_question.value,
                  updated_question.difficulty, updated_question.is_final_jeopardy,
                  updated_question.is_active, updated_question.usage_count,
                  updated_question.rating, updated_question.rating_count,
                  updated_question.answered, updated_question.revealed,
                  updated_question.created_at, updated_question.updated_at}
               )
             end) do
          {:ok, _} ->
            # Logger.info("Rated question #{question_id} with #{rating_value}")
            {:ok, updated_question}

          {:error, reason} ->
            Logger.error("Failed to rate question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Gets active questions only.
  """
  def list_active_questions do
    try do
      questions =
        Database.dirty_match_object(
          {:questions, :_, :_, :_, :_, :_, :_, :_, :_, true, :_, :_, :_, :_, :_, :_, :_}
        )
        |> Enum.map(fn {:questions, id, category_id, text, answer, choices, value, difficulty,
                        is_final_jeopardy, is_active, usage_count, rating, rating_count, answered,
                        revealed, created_at, updated_at} ->
          question = %Question{
            id: id,
            category_id: category_id,
            text: text,
            answer: answer,
            choices: choices,
            value: value,
            difficulty: difficulty,
            is_final_jeopardy: is_final_jeopardy,
            is_active: is_active,
            usage_count: usage_count,
            rating: rating,
            rating_count: rating_count,
            answered: answered,
            revealed: revealed,
            created_at: created_at,
            updated_at: updated_at
          }

          load_answer_statistics(question)
        end)
        |> Enum.sort_by(& &1.created_at, {:desc, DateTime})

      {:ok, questions}
    rescue
      error ->
        Logger.error("Error listing active questions: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Gets final jeopardy questions only.
  """
  def list_final_jeopardy_questions do
    try do
      questions =
        Database.dirty_match_object(
          {:questions, :_, :_, :_, :_, :_, :_, :_, true, :_, :_, :_, :_, :_, :_, :_, :_}
        )
        |> Enum.map(fn {:questions, id, category_id, text, answer, choices, value, difficulty,
                        is_final_jeopardy, is_active, usage_count, rating, rating_count, answered,
                        revealed, created_at, updated_at} ->
          question = %Question{
            id: id,
            category_id: category_id,
            text: text,
            answer: answer,
            choices: choices,
            value: value,
            difficulty: difficulty,
            is_final_jeopardy: is_final_jeopardy,
            is_active: is_active,
            usage_count: usage_count,
            rating: rating,
            rating_count: rating_count,
            answered: answered,
            revealed: revealed,
            created_at: created_at,
            updated_at: updated_at
          }

          load_answer_statistics(question)
        end)
        |> Enum.sort_by(& &1.created_at, {:desc, DateTime})

      {:ok, questions}
    rescue
      error ->
        Logger.error("Error listing final jeopardy questions: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Gets a category by its ID.
  """
  def get_category(category_id) do
    case Database.dirty_read(:categories, category_id) do
      {:categories, ^category_id, game_id, name, description, position, is_active, created_at} ->
        category = %Category{
          id: category_id,
          game_id: game_id,
          name: name,
          description: description,
          position: position,
          is_active: is_active,
          created_at: created_at
        }

        {:ok, category}

      nil ->
        {:error, :not_found}

      error ->
        Logger.error("Error getting category #{category_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Updates a category.
  """
  def update_category(category_id, category_params) do
    case get_category(category_id) do
      {:ok, category} ->
        updated_category = %Category{
          category
          | name: category_params["name"] || category_params[:name] || category.name,
            description:
              category_params["description"] || category_params[:description] ||
                category.description,
            position:
              category_params["position"] || category_params[:position] || category.position,
            is_active:
              if(
                Map.has_key?(category_params, "is_active") or
                  Map.has_key?(category_params, :is_active),
                do: category_params["is_active"] || category_params[:is_active],
                else: category.is_active
              )
        }

        case Database.transaction(fn ->
               Database.dirty_write(
                 {:categories, category_id, updated_category.game_id, updated_category.name,
                  updated_category.description, updated_category.position,
                  updated_category.is_active, updated_category.created_at}
               )
             end) do
          {:ok, _} ->
            # Logger.info("Updated category '#{updated_category.name}' (#{category_id})")
            broadcast_category_updated(updated_category.game_id, updated_category)
            {:ok, updated_category}

          {:error, reason} ->
            Logger.error("Failed to update category: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Deletes a category and all its questions.
  """
  def delete_category(category_id) do
    case get_category(category_id) do
      {:ok, category} ->
        case Database.transaction(fn ->
               # Delete all questions in this category first
               questions =
                 Database.dirty_match_object(
                   {:questions, :_, category_id, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_,
                    :_, :_}
                 )

               Enum.each(questions, fn {:questions, question_id, _, _, _, _, _, _, _, _, _, _, _,
                                        _, _, _, _} ->
                 Database.dirty_delete(:questions, question_id)
               end)

               # Delete the category
               Database.dirty_delete(:categories, category_id)
             end) do
          {:ok, _} ->
            # Logger.info(
            #   "Deleted category '#{category.name}' (#{category_id}) and all its questions"
            # )

            broadcast_category_deleted(category.game_id, category)
            {:ok, category}

          {:error, reason} ->
            Logger.error("Failed to delete category: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Counts total number of categories.
  """
  def count_categories do
    try do
      Database.dirty_match_object({:categories, :_, :_, :_, :_, :_, :_, :_})
      |> length()
    rescue
      _ -> 0
    end
  end

  @doc """
  Counts total number of questions.
  """
  def count_questions do
    try do
      Database.dirty_match_object(
        {:questions, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_}
      )
      |> length()
    rescue
      _ -> 0
    end
  end

  @doc """
  Gets question count for a specific category.
  """
  def get_category_question_count(category_id) do
    try do
      Database.dirty_match_object(
        {:questions, :_, category_id, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_}
      )
      |> length()
    rescue
      _ -> 0
    end
  end

  @doc """
  Gets difficulty distribution for a specific category.
  Returns %{easy: count, easy_medium: count, medium: count, medium_hard: count, hard: count}
  """
  def get_category_difficulty_distribution(category_id) do
    try do
      questions =
        Database.dirty_match_object(
          {:questions, :_, category_id, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_}
        )

      difficulty_counts =
        questions
        |> Enum.reduce(
          %{easy: 0, easy_medium: 0, medium: 0, medium_hard: 0, hard: 0},
          fn {:questions, _, _, _, _, _, _, difficulty, _, _, _, _, _, _, _, _, _}, acc ->
            case difficulty do
              :easy -> Map.update!(acc, :easy, &(&1 + 1))
              "easy" -> Map.update!(acc, :easy, &(&1 + 1))
              :moderate -> Map.update!(acc, :easy_medium, &(&1 + 1))
              "moderate" -> Map.update!(acc, :easy_medium, &(&1 + 1))
              :medium -> Map.update!(acc, :medium, &(&1 + 1))
              "medium" -> Map.update!(acc, :medium, &(&1 + 1))
              :tough -> Map.update!(acc, :medium_hard, &(&1 + 1))
              "tough" -> Map.update!(acc, :medium_hard, &(&1 + 1))
              :hard -> Map.update!(acc, :hard, &(&1 + 1))
              "hard" -> Map.update!(acc, :hard, &(&1 + 1))
              _ -> acc
            end
          end
        )

      difficulty_counts
    rescue
      _ -> %{easy: 0, easy_medium: 0, medium: 0, medium_hard: 0, hard: 0}
    end
  end

  @doc """
  Checks if a category is game ready (has enough questions for a game).
  A category is game ready if it has at least:
  - 1 easy question (for ₿100)
  - 1 moderate question (for ₿200)
  - 1 medium question (for ₿300)
  - 1 tough question (for ₿400)
  - 1 hard question (for ₿500)
  """
  def is_category_game_ready?(category_id) do
    %{
      easy: easy_count,
      easy_medium: easy_medium_count,
      medium: medium_count,
      medium_hard: medium_hard_count,
      hard: hard_count
    } =
      get_category_difficulty_distribution(category_id)

    easy_count >= 1 && easy_medium_count >= 1 && medium_count >= 1 && medium_hard_count >= 1 &&
      hard_count >= 1
  end

  @doc """
  Gets enhanced categories with statistics (question counts, difficulty distribution, game readiness).
  """
  def list_categories_with_stats do
    case list_all_categories() do
      {:ok, categories} ->
        enhanced_categories =
          Enum.map(categories, fn category ->
            question_count = get_category_question_count(category.id)
            difficulty_distribution = get_category_difficulty_distribution(category.id)
            game_ready = is_category_game_ready?(category.id)

            category
            |> Map.put(:question_count, question_count)
            |> Map.put(:difficulty_distribution, difficulty_distribution)
            |> Map.put(:game_ready, game_ready)
          end)

        {:ok, enhanced_categories}

      error ->
        error
    end
  end

  # Private helper functions

  defp parse_choices(nil), do: []
  defp parse_choices(choices) when is_list(choices), do: choices

  defp parse_choices(choices) when is_map(choices) do
    # Handle form parameters that come as a map with integer keys
    choices
    |> Enum.sort_by(fn {key, _value} -> String.to_integer(key) end)
    |> Enum.map(fn {_key, value} -> value end)
    |> Enum.filter(fn value -> value != "" end)
  rescue
    _ -> []
  end

  defp parse_choices(choices) when is_binary(choices) do
    # Try to parse JSON string
    case Jason.decode(choices) do
      {:ok, parsed} when is_list(parsed) -> parsed
      _ -> []
    end
  rescue
    _ -> []
  end

  defp parse_choices(_), do: []

  defp validate_difficulty(difficulty) when difficulty in @difficulty_levels, do: difficulty

  defp validate_difficulty(difficulty) when is_binary(difficulty) do
    case difficulty do
      "easy" -> :easy
      "moderate" -> :moderate
      "medium" -> :medium
      "tough" -> :tough
      "hard" -> :hard
      _ -> :medium
    end
  end

  defp validate_difficulty(_), do: :medium

  defp calculate_value_by_difficulty(difficulty) do
    case difficulty do
      :easy -> 100
      "easy" -> 100
      :moderate -> 200
      "moderate" -> 200
      :medium -> 300
      "medium" -> 300
      :tough -> 400
      "tough" -> 400
      :hard -> 500
      "hard" -> 500
      _ -> 100
    end
  end

  defp load_answer_statistics(question) do
    case get_answer_statistics(question.id) do
      {:ok, stats} ->
        %{
          question
          | correct_answers: stats.correct_answers,
            incorrect_answers: stats.incorrect_answers
        }

      _ ->
        question
    end
  end

  defp check_answer_correctness(question, submitted_answer) do
    correct_answer = String.trim(String.downcase(question.answer))
    submitted = String.trim(String.downcase(to_string(submitted_answer)))

    case question.choices do
      [] ->
        # Open-ended question - exact match or close match
        correct_answer == submitted or similar_answer?(correct_answer, submitted)

      choices when is_list(choices) ->
        # Multiple choice - exact match with correct answer
        correct_answer == submitted
    end
  end

  defp similar_answer?(correct, submitted) do
    # Simple similarity check - could be enhanced with fuzzy matching
    String.jaro_distance(correct, submitted) >= 0.8
  end

  defp calculate_score(question, is_correct, response_time, round, game) do
    base_score = calculate_grid_value(question, round, game)

    cond do
      not is_correct -> 0
      is_nil(response_time) -> base_score
      # Full points for answers within 5 seconds
      response_time <= 5000 -> base_score
      # 80% for answers within 15 seconds
      response_time <= 15000 -> round(base_score * 0.8)
      # 60% for answers within 30 seconds
      response_time <= 30000 -> round(base_score * 0.6)
      # 40% for slower answers
      true -> round(base_score * 0.4)
    end
  end

  defp calculate_grid_value(question, round, game) do
    # Use the new game grid if available, otherwise fall back to old calculation
    case game do
      %{game_grid: %QuizShow.GameGrid{} = game_grid} ->
        # Use pre-calculated grid score for accurate scoring
        QuizShow.GameGrid.get_question_score(game_grid, question.id, round)

      _ ->
        # Fallback to old grid calculation method for backward compatibility
        # In Jeopardy, the scoring is based on grid position, not stored question value
        # Round 1: 100, 200, 300, 400, 500 (based on position)
        # Round 2: 200, 400, 600, 800, 1000 (based on position)

        # Get the grid position based on the question difficulty (more reliable)
        grid_position =
          case question.difficulty do
            # First row
            "easy" -> 0
            # Second row
            "moderate" -> 1
            # Third row
            "medium" -> 2
            # Fourth row
            "tough" -> 3
            # Fifth row
            "hard" -> 4
            # Default to first row if unexpected difficulty
            _ -> 0
          end

        case round do
          2 ->
            # Double Jeopardy - values are [200, 400, 600, 800, 1000]
            [200, 400, 600, 800, 1000]
            # Default to 200 if index out of bounds
            |> Enum.at(grid_position, 200)

          _ ->
            # Regular Jeopardy - values are [100, 200, 300, 400, 500]
            [100, 200, 300, 400, 500]
            # Default to 100 if index out of bounds
            |> Enum.at(grid_position, 100)
        end
    end
  end

  defp update_answer_statistics(_question_id, _is_correct) do
    # This would typically update cached statistics
    # For now, we calculate them on demand in get_answer_statistics
    :ok
  end

  defp calculate_average_response_time(answers) do
    response_times = Enum.filter(answers, &(!is_nil(&1.response_time)))

    if length(response_times) > 0 do
      total_time = Enum.sum(Enum.map(response_times, & &1.response_time))
      (total_time / length(response_times)) |> Float.round(0)
    else
      nil
    end
  end

  defp broadcast_category_created(game_id, category) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:category_created, category}
    )
  end

  defp broadcast_category_updated(game_id, category) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:category_updated, category}
    )
  end

  defp broadcast_category_deleted(game_id, category) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:category_deleted, category}
    )
  end

  defp broadcast_question_revealed(question_id, question) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "question_updates:#{question_id}",
      {:question_revealed, question}
    )
  end

  defp broadcast_answer_submitted(category_id, player_id, result) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "category_updates:#{category_id}",
      {:answer_submitted, player_id, result}
    )
  end

  defp broadcast_question_closed(question_id, question) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "question_updates:#{question_id}",
      {:question_closed, question}
    )
  end

  defp broadcast_question_updated(category_id, question) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "category_updates:#{category_id}",
      {:question_updated, question}
    )
  end

  defp broadcast_question_answered(category_id, question_id, question) do
    # Get the game_id from the category to broadcast to the game channel
    case get_category(category_id) do
      {:ok, category} ->
        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{category.game_id}",
          {:question_answered, question_id}
        )

        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{category.game_id}",
          {:question_updated, question}
        )

      _ ->
        Logger.warning(
          "Could not broadcast question_answered for unknown category #{category_id}"
        )
    end
  end

  defp broadcast_question_deleted(category_id, question) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "category_updates:#{category_id}",
      {:question_deleted, question}
    )
  end

  defp broadcast_question_created(question) do
    QuizShowWeb.Endpoint.broadcast("admin:questions", "question_created", %{
      question: serialize_question(question)
    })
  end

  defp broadcast_admin_question_updated(question) do
    QuizShowWeb.Endpoint.broadcast("admin:questions", "question_updated", %{
      question: serialize_question(question)
    })
  end

  defp broadcast_admin_question_deleted(question) do
    QuizShowWeb.Endpoint.broadcast("admin:questions", "question_deleted", %{
      question: serialize_question(question)
    })
  end

  defp serialize_question(question) do
    %{
      id: question.id,
      text: question.text,
      answer: question.answer,
      category_id: question.category_id,
      difficulty: question.difficulty,
      value: question.value,
      is_final_jeopardy: question.is_final_jeopardy,
      is_active: question.is_active,
      usage_count: question.usage_count,
      rating: question.rating,
      rating_count: question.rating_count,
      choices: question.choices,
      created_at: question.created_at,
      updated_at: question.updated_at
    }
  end
end
