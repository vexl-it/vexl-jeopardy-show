defmodule QuizShowWeb.AdminLive do
  use QuizShowWeb, :live_view

  alias QuizShow.Games
  alias QuizShow.Questions
  alias QuizShow.MasterData

  @admin_password "P2Pnokyc"

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Admin Panel")
      |> assign(:authenticated, false)
      |> assign(:password, "")
      |> assign(:current_tab, "categories")
      |> assign(:games, [])
      |> assign(:categories, [])
      |> assign(:questions, [])
      |> assign(:stats, %{})
      |> assign(:modal_open, false)
      |> assign(:editing_question, nil)
      |> assign(:question_form, %{})
      |> assign(:delete_question_id, nil)
      |> assign(:voted_questions, %{})
      |> assign(:game_modal_open, false)
      |> assign(:editing_game, nil)
      |> assign(:game_form, %{})
      |> assign(:selected_game, nil)
      |> assign(:delete_game_id, nil)
      |> assign(:category_sort_by, "name")
      |> assign(:category_sort_desc, false)
      |> assign(:expanded_category_id, nil)
      |> assign(:category_questions, %{})
      |> assign(:game_settings, QuizShow.GameSettings.get_settings())
      |> assign(:available_json_files, list_json_files())
      |> assign(:selected_json_file, "")

    {:ok, socket}
  end

  # JSON File Management Functions (moved here to be available during mount)

  defp list_json_files do
    data_dir = Path.join(["priv", "data"])

    try do
      case File.ls(data_dir) do
        {:ok, files} ->
          files
          |> Enum.filter(&String.ends_with?(&1, ".json"))
          |> Enum.sort()

        {:error, _reason} ->
          []
      end
    rescue
      _error ->
        []
    end
  end

  @impl true
  def handle_event("authenticate", %{"password" => password}, socket) do
    if password == @admin_password do
      socket =
        socket
        |> assign(:authenticated, true)
        |> assign(:password, "")

      {:noreply, socket}
    else
      socket =
        socket
        |> assign(:password, "")
        |> put_flash(:error, "Incorrect password")

      {:noreply, socket}
    end
  end

  def handle_event("change_tab", %{"tab" => tab}, socket) do
    socket =
      socket
      |> assign(:current_tab, tab)
      |> then(fn socket ->
        # Refresh JSON files when switching to settings tab
        if tab == "settings" do
          assign(socket, :available_json_files, list_json_files())
        else
          socket
        end
      end)

    {:noreply, socket}
  end

  def handle_event("create_category", %{"category" => category_params}, socket) do
    case MasterData.create_master_category(category_params) do
      {:ok, _category} ->
        # Refresh categories list
        socket =
          case MasterData.list_master_categories() do
            {:ok, categories} ->
              enhanced_categories = add_category_stats(categories)
              assign(socket, :categories, enhanced_categories)

            _ ->
              socket
          end

        socket = put_flash(socket, :info, "Master category created successfully!")
        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to create master category: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event(
        "update_category",
        %{"category_id" => category_id, "category" => category_params},
        socket
      ) do
    case MasterData.update_master_category(category_id, category_params) do
      {:ok, _category} ->
        # Refresh categories list
        socket =
          case MasterData.list_master_categories() do
            {:ok, categories} ->
              enhanced_categories = add_category_stats(categories)
              assign(socket, :categories, enhanced_categories)

            _ ->
              socket
          end

        socket = put_flash(socket, :info, "Master category updated successfully!")
        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to update master category: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("delete_category", %{"category_id" => category_id}, socket) do
    case MasterData.delete_master_category(category_id) do
      {:ok, category} ->
        # Refresh categories list
        socket =
          case MasterData.list_master_categories() do
            {:ok, categories} ->
              enhanced_categories = add_category_stats(categories)
              assign(socket, :categories, enhanced_categories)

            _ ->
              socket
          end

        socket =
          put_flash(socket, :info, "Master category '#{category.name}' deleted successfully!")

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to delete master category: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("load_data", _params, socket) do
    # Load admin data when switching tabs
    socket =
      case socket.assigns.current_tab do
        "games" ->
          # Load all games with enhanced data
          case Games.list_active_games() do
            {:ok, games} ->
              enhanced_games =
                Enum.map(games, fn game ->
                  player_count = count_players_for_game(game.id)
                  Map.put(game, :player_count, player_count)
                end)

              assign(socket, :games, enhanced_games)

            _ ->
              assign(socket, :games, [])
          end

        "categories" ->
          # Load all master categories with stats
          case MasterData.list_master_categories() do
            {:ok, categories} ->
              enhanced_categories = add_category_stats(categories)
              assign(socket, :categories, enhanced_categories)

            _ ->
              assign(socket, :categories, [])
          end

        "questions" ->
          # Load all master questions
          socket = load_master_questions_data(socket)
          socket

        "stats" ->
          # Load comprehensive statistics
          socket = load_comprehensive_stats(socket)
          socket

        "settings" ->
          # Load settings and master categories for the settings tab
          socket =
            case MasterData.list_master_categories() do
              {:ok, categories} -> assign(socket, :categories, categories)
              _ -> assign(socket, :categories, [])
            end

          # Load available JSON files
          socket = assign(socket, :available_json_files, list_json_files())
          socket

        _ ->
          socket
      end

    {:noreply, socket}
  end

  # Category management event handlers
  def handle_event("toggle_category_active", %{"category_id" => category_id}, socket) do
    case MasterData.get_master_category(category_id) do
      {:ok, category} ->
        new_is_active = !(category.is_active != false)

        case MasterData.update_master_category(category_id, %{"is_active" => new_is_active}) do
          {:ok, _} ->
            socket =
              case MasterData.list_master_categories() do
                {:ok, categories} ->
                  enhanced_categories = add_category_stats(categories)
                  assign(socket, :categories, enhanced_categories)

                _ ->
                  socket
              end

            {:noreply, socket}

          {:error, _} ->
            socket = put_flash(socket, :error, "Failed to toggle master category status")
            {:noreply, socket}
        end

      {:error, _} ->
        socket = put_flash(socket, :error, "Master category not found")
        {:noreply, socket}
    end
  end

  def handle_event("sort_categories", %{"column" => column}, socket) do
    current_column = socket.assigns.category_sort_by
    new_desc = if current_column == column, do: !socket.assigns.category_sort_desc, else: false

    socket =
      socket
      |> assign(:category_sort_by, column)
      |> assign(:category_sort_desc, new_desc)

    {:noreply, socket}
  end

  def handle_event("expand_category", %{"category_id" => category_id}, socket) do
    if socket.assigns.expanded_category_id == category_id do
      socket = assign(socket, :expanded_category_id, nil)
      {:noreply, socket}
    else
      socket = assign(socket, :expanded_category_id, category_id)

      # Load master questions for this category if not already loaded
      if !Map.has_key?(socket.assigns.category_questions, category_id) do
        case MasterData.list_master_category_questions(category_id) do
          {:ok, questions} ->
            socket = update(socket, :category_questions, &Map.put(&1, category_id, questions))
            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
      else
        {:noreply, socket}
      end
    end
  end

  # Question Management Event Handlers
  def handle_event("open_add_question_modal", _params, socket) do
    socket =
      socket
      |> assign(:modal_open, true)
      |> assign(:editing_question, nil)
      |> assign(:question_form, %{
        "text" => "",
        "answer" => "",
        "category_id" => "",
        "difficulty" => "easy",
        "choices" => [],
        "is_final_jeopardy" => false,
        "is_active" => true
      })

    {:noreply, socket}
  end

  def handle_event("open_edit_question_modal", %{"question_id" => question_id}, socket) do
    case MasterData.get_master_question(question_id) do
      {:ok, question} ->
        socket =
          socket
          |> assign(:modal_open, true)
          |> assign(:editing_question, question)
          |> assign(:question_form, %{
            "text" => question.text,
            "answer" => question.answer,
            "category_id" => question.category_id,
            "difficulty" => to_string(question.difficulty),
            "choices" => question.choices || [],
            "is_final_jeopardy" => question.is_final_jeopardy || false,
            "is_active" => question.is_active != false
          })

        {:noreply, socket}

      {:error, _} ->
        socket = put_flash(socket, :error, "Master question not found")
        {:noreply, socket}
    end
  end

  def handle_event("close_modal", _params, socket) do
    socket =
      socket
      |> assign(:modal_open, false)
      |> assign(:editing_question, nil)
      |> assign(:question_form, %{})

    {:noreply, socket}
  end

  def handle_event("save_question", %{"question" => question_params}, socket) do
    case socket.assigns.editing_question do
      nil ->
        # Create new master question
        category_id = question_params["category_id"]

        if category_id != "" do
          case MasterData.create_master_question(category_id, question_params) do
            {:ok, _question} ->
              socket =
                socket
                |> assign(:modal_open, false)
                |> assign(:question_form, %{})
                |> load_master_questions_data()

              socket = put_flash(socket, :info, "Master question created successfully!")
              {:noreply, socket}

            {:error, reason} ->
              socket =
                put_flash(socket, :error, "Failed to create master question: #{inspect(reason)}")

              {:noreply, socket}
          end
        else
          socket = put_flash(socket, :error, "Please select a master category")
          {:noreply, socket}
        end

      question ->
        # Update existing master question
        case MasterData.update_master_question(question.id, question_params) do
          {:ok, _question} ->
            socket =
              socket
              |> assign(:modal_open, false)
              |> assign(:editing_question, nil)
              |> assign(:question_form, %{})
              |> load_master_questions_data()

            socket = put_flash(socket, :info, "Master question updated successfully!")
            {:noreply, socket}

          {:error, reason} ->
            socket =
              put_flash(socket, :error, "Failed to update master question: #{inspect(reason)}")

            {:noreply, socket}
        end
    end
  end

  def handle_event("confirm_delete_question", %{"question_id" => question_id}, socket) do
    socket = assign(socket, :delete_question_id, question_id)
    {:noreply, socket}
  end

  def handle_event("delete_question", %{"question_id" => question_id}, socket) do
    case MasterData.delete_master_question(question_id) do
      {:ok, _question} ->
        socket =
          socket
          |> assign(:delete_question_id, nil)
          |> load_master_questions_data()

        socket = put_flash(socket, :info, "Master question deleted successfully!")
        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to delete master question: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("cancel_delete", _params, socket) do
    socket = assign(socket, :delete_question_id, nil)
    {:noreply, socket}
  end

  def handle_event("rate_question", %{"question_id" => question_id, "rating" => rating}, socket) do
    unless Map.get(socket.assigns.voted_questions, question_id) do
      rating_value = if rating == "up", do: 1, else: -1

      case Questions.rate_question(question_id, rating_value) do
        {:ok, _question} ->
          socket =
            socket
            |> update(:voted_questions, &Map.put(&1, question_id, true))
            |> load_master_questions_data()

          {:noreply, socket}

        {:error, _reason} ->
          socket = put_flash(socket, :error, "Failed to rate question")
          {:noreply, socket}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event(
        "update_question_category",
        %{"question_id" => question_id, "category_id" => category_id},
        socket
      ) do
    case MasterData.update_master_question(question_id, %{"category_id" => category_id}) do
      {:ok, _question} ->
        socket = load_master_questions_data(socket)
        {:noreply, socket}

      {:error, _reason} ->
        socket = put_flash(socket, :error, "Failed to update master question category")
        {:noreply, socket}
    end
  end

  # Game Management Event Handlers
  def handle_event("create_game", %{"game" => game_params}, socket) do
    host_id = "admin"
    host_password = game_params["host_password"] || "admin123"

    # Use current game_settings from admin panel
    game_settings = socket.assigns.game_settings

    case Games.create_game(host_id, host_password, game_settings) do
      {:ok, _game} ->
        socket =
          socket
          |> load_games_data()

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to create game: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("start_game", %{"game_id" => game_id}, socket) do
    case Games.start_game(game_id) do
      :ok ->
        socket =
          socket
          |> load_games_data()

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to start game: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("pause_game", %{"game_id" => game_id}, socket) do
    case Games.pause_game(game_id) do
      :ok ->
        socket =
          socket
          |> load_games_data()

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to pause game: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("resume_game", %{"game_id" => game_id}, socket) do
    case Games.resume_game(game_id) do
      :ok ->
        socket =
          socket
          |> load_games_data()

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to resume game: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("end_game", %{"game_id" => game_id}, socket) do
    case Games.end_game(game_id) do
      :ok ->
        socket =
          socket
          |> load_games_data()

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to end game: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("view_game_details", %{"game_id" => game_id}, socket) do
    case Games.get_game_state(game_id) do
      {:ok, game} ->
        socket = assign(socket, :selected_game, game)
        {:noreply, socket}

      {:error, _reason} ->
        socket = put_flash(socket, :error, "Failed to load game details")
        {:noreply, socket}
    end
  end

  def handle_event("close_game_details", _params, socket) do
    socket = assign(socket, :selected_game, nil)
    {:noreply, socket}
  end

  def handle_event("confirm_delete_game", %{"game_id" => game_id}, socket) do
    socket = assign(socket, :delete_game_id, game_id)
    {:noreply, socket}
  end

  def handle_event("delete_game", %{"game_id" => _game_id}, socket) do
    # Note: You may want to implement a proper delete_game function in Games context
    socket =
      socket
      |> assign(:delete_game_id, nil)

    {:noreply, socket}
  end

  def handle_event("cancel_delete_game", _params, socket) do
    socket = assign(socket, :delete_game_id, nil)
    {:noreply, socket}
  end

  # Form Change Event Handlers
  def handle_event("question_form_change", %{"question" => question_params}, socket) do
    # Preserve existing choices if they're not in the params (to avoid conflicts with choice-specific handlers)
    current_form = socket.assigns.question_form

    # Normalize choices if they exist in the params
    normalized_params =
      if Map.has_key?(question_params, "choices") do
        choices = question_params["choices"]

        normalized_choices =
          if is_map(choices) do
            choices
            |> Enum.filter(fn {key, _value} -> not String.starts_with?(key, "_unused_") end)
            |> Enum.sort_by(fn {key, _value} -> String.to_integer(key) end)
            |> Enum.map(fn {_key, value} -> value end)
          else
            choices
          end

        Map.put(question_params, "choices", normalized_choices)
      else
        question_params
      end

    updated_form =
      if Map.has_key?(normalized_params, "choices") do
        Map.merge(current_form, normalized_params)
      else
        Map.merge(current_form, Map.drop(normalized_params, ["choices"]))
      end

    socket = assign(socket, :question_form, updated_form)
    {:noreply, socket}
  end

  # Choice Management Event Handlers
  def handle_event("add_choice", _params, socket) do
    current_choices = Map.get(socket.assigns.question_form, "choices", [])
    new_choices = current_choices ++ [""]

    socket = update(socket, :question_form, &Map.put(&1, "choices", new_choices))
    {:noreply, socket}
  end

  def handle_event("remove_choice", %{"index" => index_str}, socket) do
    index = String.to_integer(index_str)
    current_choices = Map.get(socket.assigns.question_form, "choices", [])

    if length(current_choices) > 1 do
      new_choices = List.delete_at(current_choices, index)
      socket = update(socket, :question_form, &Map.put(&1, "choices", new_choices))
      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  def handle_event("update_choice", params, socket) do
    index = String.to_integer(params["index"])
    # Extract value from the input element
    value = params["value"] || ""
    current_choices = Map.get(socket.assigns.question_form, "choices", [])

    # Ensure we have enough choices in the list
    choices_length = length(current_choices)

    new_choices =
      if index < choices_length do
        List.replace_at(current_choices, index, value)
      else
        (current_choices ++ List.duplicate("", index - choices_length + 1))
        |> List.replace_at(index, value)
      end

    socket = update(socket, :question_form, &Map.put(&1, "choices", new_choices))
    {:noreply, socket}
  end

  # Settings Event Handlers
  def handle_event("save_settings", %{"settings" => settings_params}, socket) do
    parsed_settings = parse_settings(settings_params)

    # Update global game settings
    QuizShow.GameSettings.update_settings(parsed_settings)

    socket =
      socket
      |> assign(:game_settings, parsed_settings)
      |> put_flash(:info, "Settings saved successfully!")

    {:noreply, socket}
  end

  def handle_event("reset_settings", _params, socket) do
    # Reset global game settings to defaults
    QuizShow.GameSettings.reset_to_defaults()
    default_settings = QuizShow.GameSettings.get_settings()

    socket =
      socket
      |> assign(:game_settings, default_settings)
      |> put_flash(:info, "Settings reset to defaults!")

    {:noreply, socket}
  end

  def handle_event("seed_database", _params, socket) do
    case QuizShow.Seed.run() do
      {:ok, _} ->
        socket =
          socket
          |> put_flash(:info, "Master data reseeded successfully!")
          |> load_master_questions_data()

        # Also refresh categories if we're on that tab
        socket =
          if socket.assigns.current_tab == "categories" do
            case MasterData.list_master_categories() do
              {:ok, categories} ->
                enhanced_categories = add_category_stats(categories)
                assign(socket, :categories, enhanced_categories)

              _ ->
                socket
            end
          else
            socket
          end

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to reseed master data: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("clear_master_data", _params, socket) do
    case MasterData.clear_all_master_data() do
      :ok ->
        socket =
          socket
          |> put_flash(:info, "All master data cleared successfully!")
          |> load_master_questions_data()

        # Also refresh categories if we're on that tab
        socket =
          if socket.assigns.current_tab == "categories" do
            case MasterData.list_master_categories() do
              {:ok, categories} ->
                enhanced_categories = add_category_stats(categories)
                assign(socket, :categories, enhanced_categories)

              _ ->
                socket
            end
          else
            socket
          end

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to clear master data: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("clear_and_reseed", _params, socket) do
    # First clear all master data, then reseed
    case MasterData.clear_all_master_data() do
      :ok ->
        case QuizShow.Seed.run() do
          {:ok, _} ->
            socket =
              socket
              |> put_flash(:info, "Master data cleared and reseeded successfully!")
              |> load_master_questions_data()

            # Also refresh categories if we're on that tab
            socket =
              if socket.assigns.current_tab == "categories" do
                case MasterData.list_master_categories() do
                  {:ok, categories} ->
                    enhanced_categories = add_category_stats(categories)
                    assign(socket, :categories, enhanced_categories)

                  _ ->
                    socket
                end
              else
                socket
              end

            {:noreply, socket}

          {:error, reason} ->
            socket =
              put_flash(socket, :error, "Failed to reseed after clearing: #{inspect(reason)}")

            {:noreply, socket}
        end

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to clear master data: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("clear_all_games", _params, socket) do
    try do
      # Clear all games from Mnesia
      :mnesia.clear_table(:games)
      :mnesia.clear_table(:players)
      # Also clear game-specific categories and questions to prevent duplication
      :mnesia.clear_table(:categories)
      :mnesia.clear_table(:questions)

      socket =
        socket
        |> put_flash(:info, "All games cleared successfully!")
        |> load_games_data()

      {:noreply, socket}
    rescue
      error ->
        socket = put_flash(socket, :error, "Failed to clear games: #{inspect(error)}")
        {:noreply, socket}
    end
  end

  def handle_event("export_statistics", _params, socket) do
    # For now, just show a message. You could implement actual export functionality
    socket = put_flash(socket, :info, "Statistics export feature coming soon!")
    {:noreply, socket}
  end

  def handle_event("select_json_file", %{"file" => filename}, socket) do
    # Clean up the filename (remove any whitespace)
    clean_filename = String.trim(filename)

    flash_message = if clean_filename != "", do: "Selected: #{clean_filename}", else: "No file selected"

    socket =
      socket
      |> assign(:selected_json_file, clean_filename)
      |> put_flash(:info, flash_message)

    {:noreply, socket}
  end

  def handle_event("load_selected_json", _params, socket) do
    filename = socket.assigns.selected_json_file

    if filename != "" do
      case load_json_as_seed(filename) do
        {:ok, _} ->
          socket =
            socket
            |> put_flash(:info, "Successfully loaded data from #{filename}!")
            |> load_master_questions_data()

          # Also refresh categories if we're on that tab
          socket =
            if socket.assigns.current_tab == "categories" do
              case MasterData.list_master_categories() do
                {:ok, categories} ->
                  enhanced_categories = add_category_stats(categories)
                  assign(socket, :categories, enhanced_categories)

                _ ->
                  socket
              end
            else
              socket
            end

          {:noreply, socket}

        {:error, reason} ->
          socket = put_flash(socket, :error, "Failed to load #{filename}: #{inspect(reason)}")
          {:noreply, socket}
      end
    else
      socket = put_flash(socket, :error, "Please select a JSON file first")
      {:noreply, socket}
    end
  end

  def handle_event("save_current_database", _params, socket) do
    case backup_and_export_database() do
      {:ok, _backup_file} ->
        socket =
          put_flash(socket, :info, "Database backed up successfully!")

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to backup database: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  # Database Backup and Export Functions
  defp backup_and_export_database do
    try do
      current_timestamp = DateTime.utc_now() |> DateTime.to_unix()

      # Step 1: Backup existing JSON file
      case backup_existing_json(current_timestamp) do
        {:error, reason} ->
          {:error, reason}

        :ok ->
          # Step 2: Export current database to JSON
          case export_database_to_json() do
            {:ok, json_data} ->
              # Step 3: Write to the original file
              case write_json_to_file(json_data) do
                :ok ->
                  case write_json_to_backup(json_data) do
                    :ok ->
                      {:ok, "bitcoin_quiz_questions.json"}

                    {:error, reason} ->
                      {:error, reason}
                  end

                {:error, reason} ->
                  {:error, reason}
              end

            {:error, reason} ->
              {:error, reason}
          end
      end
    rescue
      error ->
        {:error, "Backup failed: #{inspect(error)}"}
    end
  end

  defp backup_existing_json(timestamp) do
    original_file = Path.join(["priv", "data", "bitcoin_quiz_questions.json"])
    backup_filename = "bitcoin_quiz_questions_#{timestamp}.json"

    # Check if we're in production (Fly.io) by checking if /data directory exists
    if File.dir?("/data") do
      # Production: copy to /data/ directory
      backup_file = Path.join(["/data", backup_filename])

      case File.read(original_file) do
        {:ok, content} ->
          case File.write(backup_file, content) do
            :ok -> :ok
            {:error, reason} -> {:error, "Failed to backup to production path: #{reason}"}
          end

        {:error, :enoent} ->
          # Original file doesn't exist, that's ok
          :ok

        {:error, reason} ->
          {:error, "Failed to read original file: #{reason}"}
      end
    else
      # Development: copy to priv/data with timestamp
      backup_file = Path.join(["priv", "data", backup_filename])

      case File.read(original_file) do
        {:ok, content} ->
          case File.write(backup_file, content) do
            :ok -> :ok
            {:error, reason} -> {:error, "Failed to backup to development path: #{reason}"}
          end

        {:error, :enoent} ->
          # Original file doesn't exist, that's ok
          :ok

        {:error, reason} ->
          {:error, "Failed to read original file: #{reason}"}
      end
    end
  end

  defp export_database_to_json do
    try do
      # Get all master categories and questions
      case MasterData.list_master_categories() do
        {:ok, categories} ->
          # Build list of questions with category names
          questions_list =
            categories
            |> Enum.flat_map(fn category ->
              case MasterData.list_master_category_questions(category.id) do
                {:ok, questions} ->
                  Enum.map(questions, fn question ->
                    %{
                      "category" => category.name,
                      "text" => question.text,
                      "choices" => question.choices,
                      "answer" => question.answer,
                      "difficulty" => question.difficulty
                    }
                  end)

                _ ->
                  []
              end
            end)

          case Jason.encode(questions_list, pretty: true) do
            {:ok, json_data} ->
              {:ok, json_data}

            {:error, reason} ->
              {:error, "Failed to encode JSON: #{reason}"}
          end

        {:error, reason} ->
          {:error, "Failed to get categories: #{reason}"}
      end
    rescue
      error ->
        {:error, "Export failed: #{inspect(error)}"}
    end
  end

  defp write_json_to_file(json_data) do
    file_path = Path.join(["priv", "data", "bitcoin_quiz_questions.json"])

    case File.write(file_path, json_data) do
      :ok -> :ok
      {:error, reason} -> {:error, "Failed to write JSON file: #{reason}"}
    end
  end

  defp write_json_to_backup(json_data) do
    if File.dir?("/data") do
      backup_current_file_path = Path.join(["/data", "bitcoin_quiz_questions.json"])

      case File.write(backup_current_file_path, json_data) do
        :ok -> :ok
        {:error, reason} -> {:error, "Failed to write JSON file: #{reason}"}
      end
    else
      :ok
    end
  end

  # Helper Functions
  defp load_master_questions_data(socket) do
    questions =
      case MasterData.list_all_master_questions() do
        {:ok, questions} -> questions
        _ -> []
      end

    categories =
      case MasterData.list_master_categories() do
        {:ok, categories} -> categories
        _ -> []
      end

    socket
    |> assign(:questions, questions)
    |> assign(:categories, categories)
  end

  defp load_games_data(socket) do
    case Games.list_active_games() do
      {:ok, games} ->
        enhanced_games =
          Enum.map(games, fn game ->
            player_count = count_players_for_game(game.id)
            Map.put(game, :player_count, player_count)
          end)

        assign(socket, :games, enhanced_games)

      _ ->
        assign(socket, :games, [])
    end
  end

  defp load_comprehensive_stats(socket) do
    case Games.list_active_games() do
      {:ok, games} ->
        active_games = Enum.filter(games, &(&1.status != :finished))
        finished_games = Enum.filter(games, &(&1.status == :finished))

        total_players =
          Enum.reduce(games, 0, fn game, acc ->
            acc + count_players_for_game(game.id)
          end)

        stats = %{
          total_games: length(games),
          active_games: length(active_games),
          finished_games: length(finished_games),
          total_players: total_players,
          total_categories: count_master_categories(),
          total_questions: count_master_questions()
        }

        assign(socket, :stats, stats)

      _ ->
        stats = %{
          total_games: 0,
          active_games: 0,
          finished_games: 0,
          total_players: 0,
          total_categories: count_master_categories(),
          total_questions: count_master_questions()
        }

        assign(socket, :stats, stats)
    end
  end

  defp count_players_for_game(game_id) do
    # This is a simple implementation - you might want to optimize this
    try do
      QuizShow.Database.dirty_match_object({:players, :_, game_id, :_, :_, :_, :_, :_})
      |> length()
    rescue
      _ -> 0
    end
  end

  defp get_dollar_value_by_difficulty(difficulty) do
    case difficulty do
      :easy -> "₿100"
      "easy" -> "₿100"
      :medium -> "₿300"
      "medium" -> "₿300"
      :hard -> "₿500"
      "hard" -> "₿500"
      _ -> "₿100"
    end
  end

  defp sort_categories(categories, sort_by, sort_desc) do
    sorted =
      Enum.sort_by(categories, fn category ->
        case sort_by do
          "name" ->
            String.downcase(category.name)

          "status" ->
            if category.is_active != false, do: "Active", else: "Inactive"

          "game_ready" ->
            if Map.get(category, :game_ready, false), do: 1, else: 0

          "questions" ->
            Map.get(category, :question_count, 0)

          "difficulty" ->
            diff = Map.get(category, :difficulty_distribution, %{easy: 0, medium: 0, hard: 0})
            diff.easy + diff.medium * 10 + diff.hard * 100

          _ ->
            String.downcase(category.name)
        end
      end)

    if sort_desc, do: Enum.reverse(sorted), else: sorted
  end

  defp get_sort_icon(current_sort, column, desc) do
    if current_sort == column do
      if desc, do: "▼", else: "▲"
    else
      ""
    end
  end

  # Settings Helper Functions

  defp parse_settings(settings_params) do
    %{
      categories_per_round: parse_integer(settings_params["categories_per_round"], 4),
      questions_per_category: parse_integer(settings_params["questions_per_category"], 5),
      answer_time: parse_integer(settings_params["answer_time"], 30),
      final_jeopardy_time: parse_integer(settings_params["final_jeopardy_time"], 60),
      use_random_final_jeopardy: parse_boolean(settings_params["use_random_final_jeopardy"]),
      show_audience_leaderboard: parse_boolean(settings_params["show_audience_leaderboard"]),
      allow_audience_participation:
        parse_boolean(settings_params["allow_audience_participation"]),
      final_jeopardy_category: settings_params["final_jeopardy_category"]
    }
  end

  defp parse_integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {int, _} -> int
      :error -> default
    end
  end

  defp parse_integer(value, _default) when is_integer(value), do: value
  defp parse_integer(_, default), do: default

  defp parse_boolean("true"), do: true
  defp parse_boolean(true), do: true
  defp parse_boolean(_), do: false

  # Master Data Helper Functions

  defp add_category_stats(categories) do
    Enum.map(categories, fn category ->
      question_count = get_master_category_question_count(category.id)
      difficulty_distribution = get_master_category_difficulty_distribution(category.id)
      game_ready = is_master_category_game_ready?(category.id)

      category
      |> Map.put(:question_count, question_count)
      |> Map.put(:difficulty_distribution, difficulty_distribution)
      |> Map.put(:game_ready, game_ready)
    end)
  end

  defp get_master_category_question_count(category_id) do
    case MasterData.list_master_category_questions(category_id) do
      {:ok, questions} -> length(questions)
      _ -> 0
    end
  end

  defp get_master_category_difficulty_distribution(category_id) do
    case MasterData.list_master_category_questions(category_id) do
      {:ok, questions} ->
        Enum.reduce(
          questions,
          %{easy: 0, easy_medium: 0, medium: 0, medium_hard: 0, hard: 0},
          fn question, acc ->
            case question.difficulty do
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

      _ ->
        %{easy: 0, easy_medium: 0, medium: 0, medium_hard: 0, hard: 0}
    end
  end

  defp is_master_category_game_ready?(category_id) do
    %{
      easy: easy_count,
      easy_medium: easy_medium_count,
      medium: medium_count,
      medium_hard: medium_hard_count,
      hard: hard_count
    } = get_master_category_difficulty_distribution(category_id)

    easy_count >= 1 && easy_medium_count >= 1 && medium_count >= 1 && medium_hard_count >= 1 &&
      hard_count >= 1
  end

  defp count_master_categories do
    case MasterData.list_master_categories() do
      {:ok, categories} -> length(categories)
      _ -> 0
    end
  end

  defp count_master_questions do
    case MasterData.list_all_master_questions() do
      {:ok, questions} -> length(questions)
      _ -> 0
    end
  end

  # Additional JSON File Management Functions

  defp load_json_as_seed(filename) do
    file_path = Path.join(["priv", "data", filename])

    try do
      # First clear all master data (same as clear_and_reseed)
      case MasterData.clear_all_master_data() do
        :ok ->
          # Load and parse the selected JSON file
          case File.read(file_path) do
            {:ok, content} ->
              case Jason.decode(content) do
                {:ok, questions_data} ->
                  # Load the questions using the same logic as the seed module
                  load_questions_from_data(questions_data)

                {:error, reason} ->
                  {:error, "Failed to parse JSON: #{reason}"}
              end

            {:error, reason} ->
              {:error, "Failed to read file: #{reason}"}
          end

        {:error, reason} ->
          {:error, "Failed to clear existing data: #{reason}"}
      end
    rescue
      error ->
        {:error, "Exception occurred: #{inspect(error)}"}
    end
  end

  defp load_questions_from_data(questions_data) when is_list(questions_data) do
    try do
      # Group questions by category
      questions_by_category = Enum.group_by(questions_data, & &1["category"])

      # Create categories and load questions
      results =
        for {category_name, category_questions} <- questions_by_category do
          # Create or get the category
          case MasterData.create_master_category(%{"name" => category_name, "is_active" => true}) do
            {:ok, category} ->
              # Load questions for this category
              question_results =
                for question_data <- category_questions do
                  question_params = %{
                    "text" => question_data["text"],
                    "answer" => question_data["answer"],
                    "choices" => question_data["choices"] || [],
                    "difficulty" => question_data["difficulty"] || "medium",
                    "is_active" => true,
                    "is_final_jeopardy" => category_name == "Final_Jeopardy"
                  }

                  MasterData.create_master_question(category.id, question_params)
                end

              {:category, category, question_results}

            {:error, reason} ->
              {:error, "Failed to create category #{category_name}: #{reason}"}
          end
        end

      # Check if all operations were successful
      failed_operations = Enum.filter(results, &match?({:error, _}, &1))

      if length(failed_operations) > 0 do
        {:error, "Some operations failed: #{inspect(failed_operations)}"}
      else
        total_questions =
          Enum.reduce(results, 0, fn {_, _, questions}, acc ->
            successful_questions = Enum.count(questions, &match?({:ok, _}, &1))
            acc + successful_questions
          end)

        {:ok,
         "Loaded #{map_size(questions_by_category)} categories with #{total_questions} questions"}
      end
    rescue
      error ->
        {:error, "Exception during data loading: #{inspect(error)}"}
    end
  end

  defp load_questions_from_data(_),
    do: {:error, "Invalid data format - expected list of questions"}
end
