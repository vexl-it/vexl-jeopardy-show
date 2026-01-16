defmodule QuizShow.MasterData do
  @moduledoc """
  The MasterData context - handles global categories and questions that can be used across games.
  These are the seed data that should be managed separately from game-specific data.
  """

  alias QuizShow.Database
  alias QuizShow.Games.{Question, Category}
  require Logger

  # Master Categories Functions

  @doc """
  Creates a new master category.
  """
  def create_master_category(category_params) do
    # Parse position as integer and validate uniqueness
    position = parse_position(category_params["position"] || category_params[:position])

    case validate_position_uniqueness(position) do
      :ok ->
        category_id = UUID.uuid4()

        category = %Category{
          id: category_id,
          # Master categories are not tied to specific games
          game_id: nil,
          name: category_params["name"] || category_params[:name],
          description: category_params["description"] || category_params[:description] || "",
          position: position,
          is_active: category_params["is_active"] != false,
          created_at: DateTime.utc_now()
        }

        case Database.transaction(fn ->
               Database.dirty_write(
                 {:master_categories, category_id, category.name, category.description,
                  category.position, category.is_active, category.created_at}
               )
             end) do
          {:ok, _} ->
            # Logger.info("Created master category '#{category.name}'")
            {:ok, category}

          {:error, reason} ->
            Logger.error("Failed to create master category: #{inspect(reason)}")
            {:error, reason}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Gets a master category by ID.
  """
  def get_master_category(category_id) do
    case Database.dirty_read(:master_categories, category_id) do
      {:master_categories, ^category_id, name, description, position, is_active, created_at} ->
        category = %Category{
          id: category_id,
          game_id: nil,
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
        Logger.error("Error getting master category #{category_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Lists all master categories.
  """
  def list_master_categories do
    try do
      categories =
        Database.dirty_all_keys(:master_categories)
        |> Enum.map(fn category_id ->
          case Database.dirty_read(:master_categories, category_id) do
            {:master_categories, id, name, description, position, is_active, created_at} ->
              %Category{
                id: id,
                game_id: nil,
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
        |> Enum.filter(& &1)
        |> Enum.sort_by(& &1.position)

      {:ok, categories}
    rescue
      error ->
        Logger.error("Error listing master categories: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Finds a master category by name.
  """
  def find_master_category_by_name(category_name) do
    Database.dirty_all_keys(:master_categories)
    |> Enum.find_value(fn category_id ->
      case Database.dirty_read(:master_categories, category_id) do
        nil ->
          nil

        {:master_categories, id, ^category_name, description, position, is_active, created_at} ->
          %Category{
            id: id,
            game_id: nil,
            name: category_name,
            description: description,
            position: position,
            is_active: is_active,
            created_at: created_at
          }

        _ ->
          nil
      end
    end)
  end

  # Master Questions Functions

  @doc """
  Creates a new master question.
  """
  def create_master_question(category_id, question_params) do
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
      created_at: DateTime.utc_now(),
      updated_at: DateTime.utc_now()
    }

    case Database.transaction(fn ->
           Database.dirty_write(
             {:master_questions, question_id, category_id, question.text, question.answer,
              question.choices, question.value, question.difficulty, question.is_final_jeopardy,
              question.is_active, question.usage_count, question.rating, question.rating_count,
              question.created_at, question.updated_at}
           )
         end) do
      {:ok, _} ->
        # Logger.info("Created master question for category #{category_id}")
        {:ok, question}

      {:error, reason} ->
        Logger.error("Failed to create master question: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a master question by ID.
  """
  def get_master_question(question_id) do
    case Database.dirty_read(:master_questions, question_id) do
      {:master_questions, ^question_id, category_id, text, answer, choices, value, difficulty,
       is_final_jeopardy, is_active, usage_count, rating, rating_count, created_at, updated_at} ->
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
          # Master questions don't have game state
          answered: false,
          revealed: false,
          created_at: created_at,
          updated_at: updated_at
        }

        {:ok, question}

      nil ->
        {:error, :not_found}

      error ->
        Logger.error("Error getting master question #{question_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Lists all master questions for a category.
  """
  def list_master_category_questions(category_id) do
    try do
      questions =
        Database.dirty_all_keys(:master_questions)
        |> Enum.filter(fn question_id ->
          case Database.dirty_read(:master_questions, question_id) do
            {:master_questions, _, ^category_id, _, _, _, _, _, _, _, _, _, _, _, _} -> true
            _ -> false
          end
        end)
        |> Enum.map(fn question_id ->
          case Database.dirty_read(:master_questions, question_id) do
            {:master_questions, id, category_id, text, answer, choices, value, difficulty,
             is_final_jeopardy, is_active, usage_count, rating, rating_count, created_at,
             updated_at} ->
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
                answered: false,
                revealed: false,
                created_at: created_at,
                updated_at: updated_at
              }

            _ ->
              nil
          end
        end)
        |> Enum.filter(& &1)
        |> Enum.sort_by(& &1.value)

      {:ok, questions}
    rescue
      error ->
        Logger.error(
          "Error listing master questions for category #{category_id}: #{inspect(error)}"
        )

        {:error, :database_error}
    end
  end

  @doc """
  Lists all master questions.
  """
  def list_all_master_questions do
    try do
      questions =
        Database.dirty_all_keys(:master_questions)
        |> Enum.map(fn question_id ->
          case Database.dirty_read(:master_questions, question_id) do
            {:master_questions, id, category_id, text, answer, choices, value, difficulty,
             is_final_jeopardy, is_active, usage_count, rating, rating_count, created_at,
             updated_at} ->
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
                answered: false,
                revealed: false,
                created_at: created_at,
                updated_at: updated_at
              }

            _ ->
              nil
          end
        end)
        |> Enum.filter(& &1)
        |> Enum.sort_by(& &1.created_at, {:desc, DateTime})

      {:ok, questions}
    rescue
      error ->
        Logger.error("Error listing all master questions: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Finds a master question by text to avoid duplicates.
  """
  def find_master_question_by_text(text) do
    Database.dirty_all_keys(:master_questions)
    |> Enum.find_value(fn question_id ->
      case Database.dirty_read(:master_questions, question_id) do
        nil ->
          nil

        {:master_questions, id, category_id, ^text, answer, choices, value, difficulty,
         is_final_jeopardy, is_active, usage_count, rating, rating_count, created_at,
         updated_at} ->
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
            answered: false,
            revealed: false,
            created_at: created_at,
            updated_at: updated_at
          }

        _ ->
          nil
      end
    end)
  end

  # Utility functions (copied from Questions module)

  defp parse_choices(nil), do: []
  defp parse_choices(choices) when is_list(choices), do: choices

  defp parse_choices(choices) when is_map(choices) do
    choices
    |> Map.values()
    |> Enum.filter(&(&1 != nil && &1 != ""))
  end

  defp parse_choices(choices) when is_binary(choices) do
    case Jason.decode(choices) do
      {:ok, parsed} when is_list(parsed) -> parsed
      _ -> String.split(choices, ",") |> Enum.map(&String.trim/1)
    end
  end

  defp calculate_value_by_difficulty(difficulty) do
    case difficulty do
      "easy" -> 100
      "moderate" -> 200
      "medium" -> 300
      "tough" -> 400
      "hard" -> 500
      _ -> 100
    end
  end

  defp validate_difficulty(nil), do: "medium"

  defp validate_difficulty(difficulty)
       when difficulty in ["easy", "moderate", "medium", "tough", "hard"],
       do: difficulty

  defp validate_difficulty(_), do: "medium"

  @doc """
  Updates a master category.
  """
  def update_master_category(category_id, category_params) do
    case get_master_category(category_id) do
      {:ok, category} ->
        # Parse and validate position if it's being changed
        new_position = parse_position(category_params["position"] || category_params[:position])

        if new_position == category.position do
          # Position unchanged, proceed without validation
          update_category_without_position_check(category_id, category, category_params)
        else
          # Position changed, validate uniqueness (excluding current category)
          case validate_position_uniqueness_for_update(new_position, category_id) do
            :ok ->
              update_category_without_position_check(category_id, category, category_params)

            {:error, reason} ->
              {:error, reason}
          end
        end

      error ->
        error
    end
  end

  @doc """
  Deletes a master category and all its questions.
  """
  def delete_master_category(category_id) do
    case get_master_category(category_id) do
      {:ok, category} ->
        case Database.transaction(fn ->
               # Delete all master questions in this category first
               case list_master_category_questions(category_id) do
                 {:ok, questions} ->
                   Enum.each(questions, fn question ->
                     Database.dirty_delete(:master_questions, question.id)
                   end)

                 _ ->
                   :ok
               end

               # Delete the master category
               Database.dirty_delete(:master_categories, category_id)
             end) do
          {:ok, _} ->
            # Logger.info(
            #   "Deleted master category '#{category.name}' (#{category_id}) and all its questions"
            # )

            {:ok, category}

          {:error, reason} ->
            Logger.error("Failed to delete master category: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Updates a master question.
  """
  def update_master_question(question_id, question_params) do
    case get_master_question(question_id) do
      {:ok, question} ->
        updated_question = %Question{
          question
          | text: question_params["text"] || question_params[:text] || question.text,
            answer: question_params["answer"] || question_params[:answer] || question.answer,
            choices:
              parse_choices(question_params["choices"] || question_params[:choices]) ||
                question.choices,
            value:
              question_params["value"] || question_params[:value] ||
                calculate_value_by_difficulty(
                  question_params["difficulty"] || question_params[:difficulty]
                ) || question.value,
            difficulty:
              validate_difficulty(question_params["difficulty"] || question_params[:difficulty]) ||
                question.difficulty,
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
                 {:master_questions, question_id, updated_question.category_id,
                  updated_question.text, updated_question.answer, updated_question.choices,
                  updated_question.value, updated_question.difficulty,
                  updated_question.is_final_jeopardy, updated_question.is_active,
                  updated_question.usage_count, updated_question.rating,
                  updated_question.rating_count, updated_question.created_at,
                  updated_question.updated_at}
               )
             end) do
          {:ok, _} ->
            # Logger.info("Updated master question #{question_id}")
            {:ok, updated_question}

          {:error, reason} ->
            Logger.error("Failed to update master question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Deletes a master question.
  """
  def delete_master_question(question_id) do
    case get_master_question(question_id) do
      {:ok, question} ->
        case Database.transaction(fn ->
               Database.dirty_delete(:master_questions, question_id)
             end) do
          {:ok, _} ->
            # Logger.info("Deleted master question #{question_id}")
            {:ok, question}

          {:error, reason} ->
            Logger.error("Failed to delete master question: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Clears all master data.
  """
  def clear_all_master_data do
    Logger.warning("Clearing all master data from database...")

    Enum.each(
      [:master_categories, :master_questions],
      fn table ->
        keys = Database.dirty_all_keys(table)

        Enum.each(keys, fn key ->
          Database.dirty_delete(table, key)
        end)

        # Logger.info("Cleared table: #{table} (#{length(keys)} records)")
      end
    )

    # Logger.info("All master data cleared successfully!")
    :ok
  end

  # Helper functions for position validation
  defp parse_position(nil), do: 0
  defp parse_position(position) when is_integer(position), do: position

  defp parse_position(position) when is_binary(position) do
    case Integer.parse(position) do
      {int_position, ""} -> int_position
      _ -> 0
    end
  end

  defp parse_position(_), do: 0

  defp validate_position_uniqueness(position) do
    case list_master_categories() do
      {:ok, categories} ->
        existing_positions = Enum.map(categories, & &1.position)

        if position in existing_positions do
          {:error, "Position #{position} is already taken"}
        else
          :ok
        end

      {:error, _} ->
        # If we can't list categories, allow the creation (fail open)
        :ok
    end
  end

  defp validate_position_uniqueness_for_update(position, current_category_id) do
    case list_master_categories() do
      {:ok, categories} ->
        existing_positions =
          categories
          |> Enum.reject(&(&1.id == current_category_id))
          |> Enum.map(& &1.position)

        if position in existing_positions do
          {:error, "Position #{position} is already taken"}
        else
          :ok
        end

      {:error, _} ->
        # If we can't list categories, allow the update (fail open)
        :ok
    end
  end

  defp update_category_without_position_check(category_id, category, category_params) do
    updated_category = %Category{
      category
      | name: category_params["name"] || category_params[:name] || category.name,
        description:
          category_params["description"] || category_params[:description] ||
            category.description,
        position:
          parse_position(category_params["position"] || category_params[:position]) ||
            category.position,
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
             {:master_categories, category_id, updated_category.name,
              updated_category.description, updated_category.position, updated_category.is_active,
              updated_category.created_at}
           )
         end) do
      {:ok, _} ->
        # Logger.info("Updated master category '#{updated_category.name}' (#{category_id})")
        {:ok, updated_category}

      {:error, reason} ->
        Logger.error("Failed to update master category: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a random question from the Final_Jeopardy category.
  """
  def get_random_final_jeopardy_question do
    case find_master_category_by_name("Final_Jeopardy") do
      nil ->
        {:error, :final_jeopardy_category_not_found}

      category ->
        case list_master_category_questions(category.id) do
          {:ok, []} ->
            {:error, :no_final_jeopardy_questions}

          {:ok, questions} ->
            # Get a random question from the list
            random_question = Enum.random(questions)
            {:ok, random_question}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end
end
