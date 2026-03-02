defmodule QuizShow.Seed do
  @moduledoc """
  Seeds the database with quiz questions from JSON data files.
  """

  alias QuizShow.{Database, Questions, MasterData}
  require Logger

  @question_files [
    "bitcoin_quiz_questions_english.json",
    "bitcoin_quiz_questions_czech.json",
    "bitcoin_quiz_questions_italian.json",
    "bitcoin_quiz_questions_german.json"
  ]

  defp load_questions_file(filename) do
    # Try multiple approaches to load the questions file

    # Method 1: Try using Application.app_dir which is most reliable for releases
    app_priv_path = Path.join([Application.app_dir(:quiz_show, "priv"), "data", filename])
    # Logger.info("Trying Application.app_dir path: #{app_priv_path}")

    case File.read(app_priv_path) do
      {:ok, content} ->
        # Logger.info("Successfully loaded questions from Application.app_dir path")
        {:ok, content}

      {:error, _reason1} ->
        # Method 2: Try the traditional :code.priv_dir approach
        code_priv_path = Path.join([:code.priv_dir(:quiz_show), "data", filename])
        # Logger.info("Trying :code.priv_dir path: #{code_priv_path}")

        case File.read(code_priv_path) do
          {:ok, content} ->
            # Logger.info("Successfully loaded questions from :code.priv_dir path")
            {:ok, content}

          {:error, _reason2} ->
            # Method 3: Try multiple possible locations for production/releases
            possible_paths = [
              Path.join(["/app", "lib", "quiz_show-0.1.0", "priv", "data", filename]),
              Path.join([
                "/app",
                "releases",
                "0.1.0",
                "lib",
                "quiz_show-0.1.0",
                "priv",
                "data",
                filename
              ]),
              Path.join([".", "priv", "data", filename]),
              Path.join(["/app", "priv", "data", filename]),
              Path.join([System.get_env("RELEASE_ROOT", "/app"), "priv", "data", filename])
            ]

            # Logger.info("Trying fallback paths: #{inspect(possible_paths)}")

            case try_multiple_paths(possible_paths) do
              {:ok, content} ->
                {:ok, content}

              {:error, :all_failed} ->
                Logger.error("Failed to read questions file from any location")
                Logger.error("Tried Application.app_dir: #{app_priv_path}")
                Logger.error("Tried :code.priv_dir: #{code_priv_path}")
                Logger.error("Tried fallback paths: #{inspect(possible_paths)}")
                {:error, :file_not_found}
            end
        end
    end
  end

  defp try_multiple_paths([]), do: {:error, :all_failed}

  defp try_multiple_paths([path | rest]) do
    case File.read(path) do
      {:ok, content} ->
        # Logger.info("Successfully loaded questions from: #{path}")
        {:ok, content}

      {:error, _reason} ->
        Logger.debug("Failed to read from: #{path}")
        try_multiple_paths(rest)
    end
  end

  def run do
    # Logger.info("Starting database seeding...")
    Database.init()

    # Load all question files (English, Czech, Italian)
    results =
      Enum.map(@question_files, fn filename ->
        case load_questions_file(filename) do
          {:ok, content} ->
            case Jason.decode(content) do
              {:ok, questions_data} ->
                Logger.info("Importing questions from #{filename}...")
                import_bitcoin_questions_to_master_data(questions_data)

              {:error, reason} ->
                Logger.error("Failed to decode JSON from #{filename}: #{inspect(reason)}")
                {:error, :invalid_json}
            end

          {:error, reason} ->
            Logger.error("Failed to load #{filename}: #{inspect(reason)}")
            {:error, :file_not_found}
        end
      end)

    errors = Enum.filter(results, &match?({:error, _}, &1))

    if errors == [] do
      Logger.info("Successfully imported all question files!")
      {:ok, results}
    else
      Logger.warning("Some question files failed to import: #{inspect(errors)}")
      {:partial, results}
    end
  end

  defp import_bitcoin_questions_to_master_data(questions_data) do
    # Logger.info("Importing #{length(questions_data)} Bitcoin quiz questions to master data...")

    # Group questions by category
    categories_data = Enum.group_by(questions_data, & &1["category"])

    # Create master categories and import questions
    Enum.reduce_while(categories_data, {:ok, []}, fn {category_name, category_questions},
                                                     {:ok, acc} ->
      case create_master_category_with_questions(category_name, category_questions) do
        {:ok, category} ->
          # Logger.info(
          #   "Successfully imported master category: #{category_name} (#{length(category_questions)} questions)"
          # )

          {:cont, {:ok, [category | acc]}}

        {:error, reason} ->
          Logger.error("Failed to import master category #{category_name}: #{inspect(reason)}")
          {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, categories} ->
        # Logger.info("Successfully imported all Bitcoin quiz questions to master data!")

        # Logger.info(
        #   "Created #{length(categories)} master categories with #{length(questions_data)} total master questions"
        # )

        {:ok, %{categories: Enum.reverse(categories)}}

      error ->
        error
    end
  end

  defp create_master_category_with_questions(category_name, questions) do
    # Check if master category already exists
    case MasterData.find_master_category_by_name(category_name) do
      nil ->
        # Create new master category
        # Logger.info("Creating new master category: #{category_name}")

        category_params = %{
          "name" => category_name,
          "description" => "#{category_name} related questions",
          "position" => get_category_position(category_name),
          "is_active" => true
        }

        case MasterData.create_master_category(category_params) do
          {:ok, category} ->
            import_master_questions_for_category(category.id, questions)

          {:error, reason} ->
            {:error, reason}
        end

      existing_category ->
        # Logger.info("Found existing master category: #{category_name} (#{existing_category.id})")
        # Check if we need to import missing questions
        import_master_questions_for_category(existing_category.id, questions)
    end
  end

  defp import_master_questions_for_category(category_id, questions) do
    # Get existing master questions for this category
    case MasterData.list_master_category_questions(category_id) do
      {:ok, existing_questions} ->
        existing_question_texts = MapSet.new(existing_questions, & &1.text)

        # Filter out questions that already exist
        new_questions =
          Enum.reject(questions, fn question_data ->
            MapSet.member?(existing_question_texts, question_data["text"])
          end)

        if length(new_questions) > 0 do
          # Logger.info(
          #   "Importing #{length(new_questions)} new master questions (#{length(questions) - length(new_questions)} already exist)"
          # )

          results =
            Enum.map(new_questions, fn question_data ->
              create_master_question_from_json(category_id, question_data)
            end)

          # Check if all questions were created successfully
          case Enum.find(results, &match?({:error, _}, &1)) do
            nil ->
              successful_questions = Enum.map(results, fn {:ok, question} -> question end)

              # Return category struct with questions
              case MasterData.get_master_category(category_id) do
                {:ok, category} ->
                  category_with_questions = %{
                    category
                    | questions: existing_questions ++ successful_questions
                  }

                  {:ok, category_with_questions}

                {:error, reason} ->
                  {:error, reason}
              end

            {:error, reason} ->
              Logger.error("Failed to create master question in category: #{inspect(reason)}")
              {:error, reason}
          end
        else
          # Logger.info("All #{length(questions)} master questions already exist for this category")

          case MasterData.get_master_category(category_id) do
            {:ok, category} ->
              category_with_questions = %{category | questions: existing_questions}
              {:ok, category_with_questions}

            {:error, reason} ->
              {:error, reason}
          end
        end

      {:error, reason} ->
        Logger.error("Failed to get existing master questions: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp create_master_question_from_json(category_id, question_data) do
    question_params = %{
      "text" => question_data["text"],
      "answer" => question_data["answer"],
      "choices" => question_data["choices"] || [],
      "difficulty" => question_data["difficulty"] || "medium",
      "value" => calculate_question_value(question_data["difficulty"])
    }

    MasterData.create_master_question(category_id, question_params)
  end

  defp create_category_with_questions(game_id, category_name, questions) do
    # Check if category already exists for this game
    case find_existing_category(game_id, category_name) do
      nil ->
        # Create new category
        # Logger.info("Creating new category: #{category_name}")

        category_params = %{
          "name" => category_name,
          "description" => "#{category_name} related questions",
          "position" => get_category_position(category_name),
          "is_active" => true
        }

        case Questions.create_category(game_id, category_params) do
          {:ok, category} ->
            import_questions_for_category(category.id, questions)

          {:error, reason} ->
            {:error, reason}
        end

      existing_category ->
        # Logger.info("Found existing category: #{category_name} (#{existing_category.id})")
        # Check if we need to import missing questions
        import_questions_for_category(existing_category.id, questions)
    end
  end

  defp find_existing_category(game_id, category_name) do
    Database.dirty_all_keys(:categories)
    |> Enum.find_value(fn category_id ->
      case Database.dirty_read(:categories, category_id) do
        nil ->
          nil

        {:categories, id, ^game_id, ^category_name, description, position, is_active, created_at} ->
          %QuizShow.Games.Category{
            id: id,
            game_id: game_id,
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

  defp import_questions_for_category(category_id, questions) do
    # Get existing questions for this category
    existing_questions = get_existing_questions(category_id)
    existing_question_texts = MapSet.new(existing_questions, & &1.text)

    # Filter out questions that already exist
    new_questions =
      Enum.reject(questions, fn question_data ->
        MapSet.member?(existing_question_texts, question_data["text"])
      end)

    if length(new_questions) > 0 do
      # Logger.info(
      #   "Importing #{length(new_questions)} new questions (#{length(questions) - length(new_questions)} already exist)"
      # )

      results =
        Enum.map(new_questions, fn question_data ->
          create_question_from_json(category_id, question_data)
        end)

      # Check if all questions were created successfully
      case Enum.find(results, &match?({:error, _}, &1)) do
        nil ->
          successful_questions = Enum.map(results, fn {:ok, question} -> question end)
          # Return category struct with questions
          case Database.dirty_read(:categories, category_id) do
            {:categories, id, game_id, name, description, position, is_active, created_at} ->
              category = %QuizShow.Games.Category{
                id: id,
                game_id: game_id,
                name: name,
                description: description,
                position: position,
                is_active: is_active,
                created_at: created_at,
                questions: existing_questions ++ successful_questions
              }

              {:ok, category}

            _ ->
              {:error, :category_not_found}
          end

        {:error, reason} ->
          Logger.error("Failed to create question in category: #{inspect(reason)}")
          {:error, reason}
      end
    else
      # Logger.info("All #{length(questions)} questions already exist for this category")

      case Database.dirty_read(:categories, category_id) do
        {:categories, id, game_id, name, description, position, is_active, created_at} ->
          category = %QuizShow.Games.Category{
            id: id,
            game_id: game_id,
            name: name,
            description: description,
            position: position,
            is_active: is_active,
            created_at: created_at,
            questions: existing_questions
          }

          {:ok, category}

        _ ->
          {:error, :category_not_found}
      end
    end
  end

  defp get_existing_questions(category_id) do
    Database.dirty_all_keys(:questions)
    |> Enum.filter(fn question_id ->
      case Database.dirty_read(:questions, question_id) do
        nil -> false
        {:questions, _, ^category_id, _, _, _, _, _, _, _, _, _, _, _, _, _, _} -> true
        _ -> false
      end
    end)
    |> Enum.map(fn question_id ->
      case Database.dirty_read(:questions, question_id) do
        {:questions, id, category_id, text, answer, choices, value, difficulty, is_final_jeopardy,
         is_active, usage_count, rating, rating_count, answered, revealed, created_at,
         updated_at} ->
          %QuizShow.Games.Question{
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
      end
    end)
  end

  defp create_question_from_json(category_id, question_data) do
    question_params = %{
      "text" => question_data["text"],
      "answer" => question_data["answer"],
      "choices" => question_data["choices"] || [],
      "difficulty" => question_data["difficulty"] || "medium",
      "value" => calculate_question_value(question_data["difficulty"])
    }

    Questions.create_question(category_id, question_params)
  end

  defp calculate_question_value(difficulty) do
    case difficulty do
      "easy" -> 100
      "moderate" -> 200
      "medium" -> 300
      "tough" -> 400
      "hard" -> 500
      _ -> 100
    end
  end

  defp get_category_position(category_name) do
    # Define category order for consistent display
    # Priority given to categories with most questions for game grid requirements
    category_order = %{
      # English categories (1-20)
      "History" => 1,
      "General" => 2,
      "BIPs" => 3,
      "Technical" => 4,
      "Cryptography" => 5,
      "Security" => 6,
      "Economics" => 7,
      "Mining" => 8,
      "Lightning" => 9,
      "Ordinals" => 10,
      "Protocol" => 11,
      "Bitcoin Basics" => 12,
      # German categories (21-40)
      "Geschichte" => 21,
      "Allgemein" => 22,
      "Technik" => 24,
      "Kryptographie" => 25,
      "Preis" => 27,
      "Legends" => 33,
      "Sponsors" => 34,
      # Czech categories (41-60)
      "Historie" => 41,
      "Obecné" => 42,
      "BIPy" => 43,
      "Technické" => 44,
      "Kryptografie" => 45,
      "Bezpečnost" => 46,
      "Ekonomie" => 47,
      "Těžba" => 48,
      "Základy Bitcoinu" => 52,
      "Protokol" => 51,
      # Italian categories (61-80)
      "Storia" => 61,
      "Generale" => 62,
      "BIP" => 63,
      "Tecnico" => 64,
      "Crittografia" => 65,
      "Sicurezza" => 66,
      "Economia" => 67,
      "Fondamenti Bitcoin" => 72,
      "Protocollo" => 71
    }

    Map.get(category_order, category_name, 99)
  end

  @doc """
  Seeds specific questions for testing purposes.
  """
  def seed_test_questions(game_id) do
    test_questions = [
      %{
        "category" => "Test Category",
        "text" => "What is 2 + 2?",
        "choices" => ["3", "4", "5", "6"],
        "answer" => "4",
        "difficulty" => "easy"
      },
      %{
        "category" => "Test Category",
        "text" => "What is the capital of France?",
        "choices" => ["London", "Berlin", "Paris", "Madrid"],
        "answer" => "Paris",
        "difficulty" => "medium"
      }
    ]

    create_category_with_questions(game_id, "Test Category", test_questions)
  end

  @doc """
  Clears all quiz data from the database.
  """
  def clear_all_data do
    Logger.warning("Clearing all quiz data from database...")

    Enum.each(
      [
        :games,
        :categories,
        :questions,
        :master_categories,
        :master_questions,
        :players,
        :player_answers,
        :game_states
      ],
      fn table ->
        keys = Database.dirty_all_keys(table)

        Enum.each(keys, fn key ->
          Database.dirty_delete(table, key)
        end)

        # Logger.info("Cleared table: #{table} (#{length(keys)} records)")
      end
    )

    # Logger.info("All quiz data cleared successfully!")
    :ok
  end
end
