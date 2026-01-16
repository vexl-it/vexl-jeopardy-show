defmodule QuizShowWeb.HostLive do
  use QuizShowWeb, :live_view

  alias QuizShow.Games
  alias QuizShow.Questions

  require Logger

  @impl true
  def mount(_params, _session, socket) do
    # Generate a unique host ID for this session
    host_id = UUID.uuid4()

    socket =
      socket
      |> assign(:host_id, host_id)
      |> assign(:page_title, "Host Dashboard")
      |> assign(:current_game, nil)
      |> assign(:creating_game, false)
      |> assign(:host_password, "")
      |> assign(:game_status, :waiting)
      # Stage players only
      |> assign(:players, [])
      # All players for reference
      |> assign(:all_players, [])
      # Audience players separate
      |> assign(:audience_players, [])
      |> assign(:categories, [])
      |> assign(:current_question, nil)
      |> assign(:game_statistics, %{})
      |> assign(:errors, [])
      # New assigns for React app compatibility
      |> assign(:round, 1)
      |> assign(:modal_open, false)
      |> assign(:modal_question, nil)
      |> assign(:modal_category, nil)
      |> assign(:answer_revealed, false)
      |> assign(:player_name, "")
      |> assign(:adding_player, false)
      |> assign(:show_add_player_form, false)
      |> assign(:scoring, %{})
      |> assign(:code_copied, false)
      |> assign(:game_settings, QuizShow.GameSettings.get_settings())
      # Timer assigns
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)
      # Final Jeopardy assigns
      |> assign(:final_jeopardy_category, "")
      |> assign(:final_jeopardy_question, "")
      |> assign(:final_jeopardy_answer, "")
      |> assign(:final_jeopardy_active, false)
      |> assign(:show_final_jeopardy_form, false)
      # Game summary assigns
      |> assign(:game_summary, nil)
      |> assign(:show_game_summary, false)

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"game_code" => game_code}, _uri, socket) do
    case Games.get_game_by_code(game_code) do
      {:ok, game} ->
        if connected?(socket) do
          Phoenix.PubSub.subscribe(QuizShow.PubSub, "game_updates:#{game.id}")
          Phoenix.PubSub.subscribe(QuizShow.PubSub, "lobby")
        end

        # Load game-specific categories (not master categories)
        categories =
          case Questions.list_game_categories(game.id) do
            {:ok, game_categories} ->
              game_categories
              |> Enum.map(fn category ->
                # Subscribe to category updates for question changes
                if connected?(socket) do
                  Phoenix.PubSub.subscribe(QuizShow.PubSub, "category_updates:#{category.id}")
                end

                case Questions.list_category_questions(category.id) do
                  {:ok, questions} -> %{category | questions: questions}
                  _ -> %{category | questions: []}
                end
              end)
              |> Enum.sort_by(& &1.position)

            _ ->
              []
          end

        # Filter players by role for proper display
        stage_players = get_on_stage_players(game.players)
        audience_players = get_audience_players(game.players)

        # During Final Jeopardy, include both on-stage players and participating audience players
        display_players =
          if game.status == :final_jeopardy do
            get_final_jeopardy_players(game.players)
          else
            stage_players
          end

        socket =
          socket
          |> assign(:current_game, game)
          |> assign(:game_status, game.status)
          # Show appropriate players based on game state
          |> assign(:players, display_players)
          # All players for reference
          |> assign(:all_players, game.players)
          # Audience players separate
          |> assign(:audience_players, audience_players)
          |> assign(:categories, categories)
          |> assign(:page_title, "Hosting Game #{game.code}")
          |> assign(:round, game.round || 1)
          |> assign(:game_settings, game.settings || QuizShow.GameSettings.get_settings())
          |> assign(:final_jeopardy_active, game.status == :final_jeopardy)

        {:noreply, socket}

      {:error, :not_found} ->
        socket =
          socket
          |> put_flash(:error, "Game not found")
          |> push_navigate(to: ~p"/host")

        {:noreply, socket}
    end
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :page_title, "Host Dashboard")}
  end

  @impl true
  def handle_event("create_game", %{"host_password" => password}, socket) do
    socket = assign(socket, :creating_game, true)

    # Use current game settings from admin panel
    game_settings = socket.assigns.game_settings

    case Games.create_game(socket.assigns.host_id, password, game_settings) do
      {:ok, game} ->
        socket =
          socket
          |> assign(:creating_game, false)
          |> assign(:current_game, game)
          |> assign(:host_password, password)
          |> push_navigate(to: ~p"/host/game/#{game.code}")

        {:noreply, socket}

      {:error, reason} ->
        socket =
          socket
          |> assign(:creating_game, false)
          |> put_flash(:error, "Failed to create game: #{inspect(reason)}")

        {:noreply, socket}
    end
  end

  def handle_event("start_game", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.start_game(game.id) do
          :ok ->
            socket =
              socket
              |> assign(:game_status, :in_progress)

            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to start game: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event("pause_game", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.pause_game(game.id) do
          :ok ->
            socket = put_flash(socket, :info, "Game paused")
            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to pause game: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event("resume_game", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.resume_game(game.id) do
          :ok ->
            socket = put_flash(socket, :info, "Game resumed")
            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to resume game: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event("end_game", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.end_game(game.id) do
          :ok ->
            socket =
              socket
              |> assign(:game_status, :finished)

            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to end game: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event("create_category", %{"category" => category_params}, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Questions.create_category(game.id, category_params) do
          {:ok, category} ->
            categories = socket.assigns.categories ++ [category]

            socket =
              socket
              |> assign(:categories, categories)

            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to create category: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event(
        "create_question",
        %{"question" => question_params, "category_id" => category_id},
        socket
      ) do
    case Questions.create_question(category_id, question_params) do
      {:ok, _question} ->
        socket = put_flash(socket, :info, "Question created successfully!")
        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to create question: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("reveal_question", %{"question_id" => question_id}, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.reveal_question(game.id, question_id) do
          :ok ->
            socket = put_flash(socket, :info, "Question revealed to players!")
            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to reveal question: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  def handle_event("close_question", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.close_question(game.id) do
          :ok ->
            socket =
              socket
              |> assign(:modal_open, false)
              |> assign(:modal_question, nil)
              |> assign(:modal_category, nil)
              |> assign(:answer_revealed, false)
              |> assign(:scoring, %{})
              |> assign(:question_timer_ref, nil)
              |> assign(:time_remaining, nil)
              |> assign(:question_deadline, nil)

            {:noreply, socket}

          {:error, reason} ->
            socket = put_flash(socket, :error, "Failed to close question: #{inspect(reason)}")
            {:noreply, socket}
        end
    end
  end

  # New event handlers for React app compatibility

  def handle_event(
        "open_question_modal",
        %{"category_id" => category_id, "question_id" => question_id},
        socket
      ) do
    category = Enum.find(socket.assigns.categories, &(&1.id == category_id))

    case category do
      nil ->
        {:noreply, put_flash(socket, :error, "Category not found")}

      category ->
        case Questions.get_question(question_id) do
          {:ok, question} ->
            # Automatically reveal the question to audience players when selected
            case socket.assigns.current_game do
              nil ->
                socket =
                  socket
                  |> assign(:modal_open, true)
                  |> assign(:modal_question, question)
                  |> assign(:modal_category, category)
                  |> assign(:answer_revealed, question.answered || false)
                  |> assign(:scoring, %{})

                {:noreply, socket}

              game ->
                # Reveal question to all players immediately
                case Games.reveal_question(game.id, question_id) do
                  {:ok, revealed_question} ->
                    socket =
                      socket
                      |> assign(:modal_open, true)
                      |> assign(:modal_question, revealed_question)
                      |> assign(:modal_category, category)
                      |> assign(:answer_revealed, revealed_question.answered || false)
                      |> assign(:scoring, %{})
                      |> assign(:current_question, revealed_question)

                    # Don't start our own timer - GameServer handles this

                    {:noreply, socket}

                  {:error, reason} ->
                    {:noreply,
                     put_flash(socket, :error, "Failed to reveal question: #{inspect(reason)}")}
                end
            end

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to load question: #{inspect(reason)}")}
        end
    end
  end

  # Fallback clause for open_question_modal when question_id is missing
  def handle_event("open_question_modal", %{"category_id" => _category_id}, socket) do
    {:noreply,
     put_flash(socket, :error, "No question selected. Please click on a specific question value.")}
  end

  # Another fallback for any other malformed params
  def handle_event("open_question_modal", params, socket) do
    {:noreply, put_flash(socket, :error, "Invalid question selection: #{inspect(params)}")}
  end

  def handle_event("close_modal", _params, socket) do
    # Broadcast to audience to reset their view

    Logger.info("🔥 HostLive: Close Modal view for game #{socket.assigns.current_game.id}")

    case socket.assigns.current_game do
      nil ->
        Logger.info("🔥 HostLive: NO broadcast because no game is active")

        :ok

      game ->
        Logger.info("🔥 HostLive: Broadcasting reset_audience_view for game #{game.id}")

        Phoenix.PubSub.broadcast(
          QuizShow.PubSub,
          "game_updates:#{game.id}",
          {:reset_audience_view}
        )
    end

    socket =
      socket
      |> assign(:modal_open, false)
      |> assign(:modal_question, nil)
      |> assign(:modal_category, nil)
      |> assign(:answer_revealed, false)
      |> assign(:scoring, %{})
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)

    {:noreply, socket}
  end

  def handle_event("reveal_answer", _params, socket) do
    case socket.assigns.modal_question do
      nil ->
        {:noreply, put_flash(socket, :error, "No question selected")}

      _question ->
        # Reveal the answer to the audience and close the question
        case socket.assigns.current_game do
          nil ->
            socket =
              socket
              |> assign(:answer_revealed, true)

            {:noreply, socket}

          _game ->
            # Close the question directly in the database when revealing the answer
            case socket.assigns.modal_question do
              nil ->
                socket =
                  socket
                  |> assign(:answer_revealed, true)

                {:noreply, socket}

              question ->
                # Check if question is already answered/closed
                if question.answered do
                  # Question is already closed, just reveal the answer
                  socket =
                    socket
                    |> assign(:answer_revealed, true)
                    |> put_flash(:info, "Answer revealed")

                  {:noreply, socket}
                else
                  # Close the question through Games module to properly stop countdown and clean up GameServer state
                  case socket.assigns.current_game do
                    %{id: game_id} ->
                      case Games.close_question(game_id) do
                        :ok ->
                          # The question will be updated via PubSub broadcasts
                          socket =
                            socket
                            |> assign(:answer_revealed, true)
                            |> put_flash(:info, "Answer revealed and question closed")

                          {:noreply, socket}

                        {:error, reason} ->
                          # If closing fails, still reveal the answer locally
                          socket =
                            socket
                            |> assign(:answer_revealed, true)
                            |> put_flash(:error, "Failed to close question: #{inspect(reason)}")

                          {:noreply, socket}
                      end

                    _ ->
                      # Fallback: just reveal answer locally if no game
                      socket =
                        socket
                        |> assign(:answer_revealed, true)

                      {:noreply, socket}
                  end
                end
            end
        end
    end
  end

  def handle_event("score_player", %{"player_id" => player_id, "type" => type}, socket) do
    with %{modal_question: question} when not is_nil(question) <- socket.assigns,
         %{current_game: game} when not is_nil(game) <- socket.assigns,
         player when not is_nil(player) <-
           Enum.find(socket.assigns.players, &(&1.id == player_id)) do
      score_change =
        case type do
          "correct" ->
            # Calculate grid-based score using the same logic as Questions module
            base_score =
              calculate_grid_based_score(
                question,
                socket.assigns.current_game,
                socket.assigns.round
              )

            response_time = calculate_response_time_since_reveal(socket.assigns.question_deadline)
            calculate_time_based_score(base_score, response_time)

          "incorrect" ->
            # Incorrect answers get 0 points (consistent with Questions.calculate_score)
            0

          _ ->
            0
        end

      new_score = player.score + score_change

      # Update player score in the database
      case Games.update_player_score(game.id, player_id, new_score) do
        {:ok, updated_player} ->
          # Mark stage player as ready in GameServer for early question closure
          Games.mark_player_ready(game.id, player_id)

          # Update the players list in socket assigns
          updated_players =
            Enum.map(socket.assigns.players, fn p ->
              if p.id == player_id, do: updated_player, else: p
            end)

          socket =
            socket
            |> assign(:players, updated_players)
            |> assign(:scoring, Map.put(socket.assigns.scoring, player_id, type))

          {:noreply, socket}

        {:error, reason} ->
          {:noreply,
           put_flash(socket, :error, "Failed to update player score: #{inspect(reason)}")}
      end
    else
      _ ->
        {:noreply, put_flash(socket, :error, "Failed to score player")}
    end
  end

  def handle_event("add_player", %{"player_name" => name}, socket) when byte_size(name) > 0 do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game when game.status != :waiting ->
        {:noreply, put_flash(socket, :error, "Cannot add players to a game in progress")}

      game ->
        socket = assign(socket, :adding_player, true)

        player_params = %{
          "name" => String.trim(name),
          "role" => "player",
          "avatar" => "default-avatar.png"
        }

        case Games.add_player(game.id, player_params) do
          {:ok, player} ->
            # Update all players and filter by role
            all_players = (socket.assigns.all_players || []) ++ [player]
            stage_players = get_on_stage_players(all_players)
            audience_players = get_audience_players(all_players)

            # During Final Jeopardy, include both on-stage players and participating audience players
            game_status = socket.assigns.current_game && socket.assigns.current_game.status

            display_players =
              if game_status == :final_jeopardy do
                get_final_jeopardy_players(all_players)
              else
                stage_players
              end

            socket =
              socket
              |> assign(:all_players, all_players)
              # Show appropriate players based on game state
              |> assign(:players, display_players)
              |> assign(:audience_players, audience_players)
              |> assign(:player_name, "")
              |> assign(:adding_player, false)
              |> assign(:show_add_player_form, false)

            {:noreply, socket}

          {:error, :duplicate_name} ->
            socket =
              socket
              |> assign(:adding_player, false)
              |> put_flash(
                :error,
                "A player with the name '#{String.trim(name)}' already exists in this game"
              )

            {:noreply, socket}

          {:error, reason} ->
            socket =
              socket
              |> assign(:adding_player, false)
              |> put_flash(:error, "Failed to add player: #{inspect(reason)}")

            {:noreply, socket}
        end
    end
  end

  def handle_event("add_player", _params, socket) do
    {:noreply, put_flash(socket, :error, "Player name cannot be empty")}
  end

  def handle_event("remove_player", %{"player_id" => player_id}, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.remove_player(game.id, player_id) do
          :ok ->
            # Update all players and filter by role
            all_players = Enum.reject(socket.assigns.all_players || [], &(&1.id == player_id))
            stage_players = get_on_stage_players(all_players)
            audience_players = get_audience_players(all_players)

            # During Final Jeopardy, include both on-stage players and participating audience players
            game_status = socket.assigns.current_game && socket.assigns.current_game.status

            display_players =
              if game_status == :final_jeopardy do
                get_final_jeopardy_players(all_players)
              else
                stage_players
              end

            socket =
              socket
              |> assign(:all_players, all_players)
              # Show appropriate players based on game state
              |> assign(:players, display_players)
              |> assign(:audience_players, audience_players)

            {:noreply, socket}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to remove player: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("toggle_add_player_form", _params, socket) do
    socket = assign(socket, :show_add_player_form, !socket.assigns.show_add_player_form)
    {:noreply, socket}
  end

  def handle_event("update_player_name", %{"player_name" => name}, socket) do
    socket = assign(socket, :player_name, name)
    {:noreply, socket}
  end

  def handle_event("back_to_creation", _params, socket) do
    socket =
      socket
      |> assign(:current_game, nil)
      |> assign(:game_status, :waiting)
      |> assign(:players, [])
      |> assign(:categories, [])
      |> assign(:player_name, "")
      |> push_navigate(to: ~p"/host")

    {:noreply, socket}
  end

  def handle_event("copy_game_code", _params, socket) do
    socket =
      socket
      |> assign(:code_copied, true)
      |> push_event("copy_to_clipboard", %{text: socket.assigns.current_game.code})

    # Reset the "copied" state after 1.5 seconds
    Process.send_after(self(), :reset_code_copied, 1500)

    {:noreply, socket}
  end

  def handle_event("advance_round", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        current_round = game.round || 1
        new_round = min(current_round + 1, 3)

        case QuizShow.Games.update_game_round(game.id, new_round) do
          {:ok, _} ->
            # Update the local game state
            updated_game = %{game | round: new_round}

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:round, new_round)
              |> put_flash(:info, "Advanced to round #{new_round}")

            {:noreply, socket}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to advance round: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("start_final_jeopardy", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        # Automatically get a random Final Jeopardy question
        case QuizShow.MasterData.get_random_final_jeopardy_question() do
          {:ok, question} ->
            final_jeopardy_params = %{
              category: "Final Jeopardy",
              question: question.text,
              answer: question.answer
            }

            case Games.start_final_jeopardy(game.id, final_jeopardy_params) do
              {:ok, updated_game} ->
                socket =
                  socket
                  |> assign(:current_game, updated_game)
                  |> assign(:game_status, :final_jeopardy)
                  |> assign(:final_jeopardy_active, true)
                  |> put_flash(:info, "Final Jeopardy started automatically!")

                {:noreply, socket}

              {:error, reason} ->
                {:noreply,
                 put_flash(socket, :error, "Failed to start Final Jeopardy: #{inspect(reason)}")}
            end

          {:error, :final_jeopardy_category_not_found} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "No Final_Jeopardy category found. Please create one first."
             )}

          {:error, :no_final_jeopardy_questions} ->
            {:noreply,
             put_flash(socket, :error, "No questions found in Final_Jeopardy category.")}

          {:error, reason} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               "Error loading Final Jeopardy question: #{inspect(reason)}"
             )}
        end
    end
  end

  def handle_event("show_final_jeopardy_form", _params, socket) do
    socket = assign(socket, :show_final_jeopardy_form, true)
    {:noreply, socket}
  end

  def handle_event("hide_final_jeopardy_form", _params, socket) do
    socket = assign(socket, :show_final_jeopardy_form, false)
    {:noreply, socket}
  end

  def handle_event("update_final_jeopardy_category", %{"category" => value}, socket) do
    socket = assign(socket, :final_jeopardy_category, value)
    {:noreply, socket}
  end

  def handle_event("update_final_jeopardy_question", %{"question" => value}, socket) do
    socket = assign(socket, :final_jeopardy_question, value)
    {:noreply, socket}
  end

  def handle_event("update_final_jeopardy_answer", %{"answer" => value}, socket) do
    socket = assign(socket, :final_jeopardy_answer, value)
    {:noreply, socket}
  end

  def handle_event("create_final_jeopardy", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        final_jeopardy_params = %{
          category: socket.assigns.final_jeopardy_category,
          question: socket.assigns.final_jeopardy_question,
          answer: socket.assigns.final_jeopardy_answer
        }

        case Games.start_final_jeopardy(game.id, final_jeopardy_params) do
          {:ok, updated_game} ->
            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:game_status, :final_jeopardy)
              |> assign(:final_jeopardy_active, true)
              |> assign(:show_final_jeopardy_form, false)
              |> assign(:final_jeopardy_category, "")
              |> assign(:final_jeopardy_question, "")
              |> assign(:final_jeopardy_answer, "")
              |> put_flash(:info, "Final Jeopardy started!")

            {:noreply, socket}

          {:error, reason} ->
            {:noreply,
             put_flash(socket, :error, "Failed to start Final Jeopardy: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("reveal_final_jeopardy_question", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.reveal_final_jeopardy_question(game.id) do
          {:ok, _updated_final_jeopardy} ->
            # Refresh the game state to show the revealed question
            case Games.get_game_state(game.id) do
              {:ok, updated_game} ->
                socket =
                  socket
                  |> assign(:current_game, updated_game)
                  |> put_flash(:info, "Final Jeopardy question revealed!")

                {:noreply, socket}

              _ ->
                socket = put_flash(socket, :info, "Final Jeopardy question revealed!")
                {:noreply, socket}
            end

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to reveal question: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("reveal_final_jeopardy_answer", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.reveal_final_jeopardy_answer(game.id) do
          {:ok, _updated_final_jeopardy} ->
            # Refresh the game state to show the revealed answer
            case Games.get_game_state(game.id) do
              {:ok, updated_game} ->
                socket =
                  socket
                  |> assign(:current_game, updated_game)
                  |> put_flash(:info, "Final Jeopardy answer revealed!")

                {:noreply, socket}

              _ ->
                socket = put_flash(socket, :info, "Final Jeopardy answer revealed!")
                {:noreply, socket}
            end

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to reveal answer: #{inspect(reason)}")}
        end
    end
  end

  def handle_event(
        "score_final_jeopardy_answer",
        %{"player_id" => player_id, "correct" => correct_str},
        socket
      ) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        is_correct = correct_str == "true"

        case Games.score_final_jeopardy_answer(game.id, player_id, is_correct) do
          {:ok, %{player_score: new_score}} ->
            # Refresh the game state to show updated scoring
            case Games.get_game_state(game.id) do
              {:ok, updated_game} ->
                # Update all players list with the new score
                all_players = socket.assigns.all_players || []

                updated_all_players =
                  Enum.map(all_players, fn player ->
                    if player.id == player_id do
                      %{player | score: new_score}
                    else
                      player
                    end
                  end)

                # Filter players by role
                stage_players = get_on_stage_players(updated_all_players)
                audience_players = get_audience_players(updated_all_players)

                # During Final Jeopardy, include both on-stage players and participating audience players
                game_status = updated_game.status

                display_players =
                  if game_status == :final_jeopardy do
                    get_final_jeopardy_players(updated_all_players)
                  else
                    stage_players
                  end

                socket =
                  socket
                  |> assign(:current_game, updated_game)
                  |> assign(:all_players, updated_all_players)
                  # Show appropriate players based on game state
                  |> assign(:players, display_players)
                  |> assign(:audience_players, audience_players)
                  |> put_flash(:info, "Player answer scored!")

                {:noreply, socket}

              _ ->
                # Fallback - just update the players lists
                all_players = socket.assigns.all_players || []

                updated_all_players =
                  Enum.map(all_players, fn player ->
                    if player.id == player_id do
                      %{player | score: new_score}
                    else
                      player
                    end
                  end)

                updated_players =
                  Enum.map(socket.assigns.players, fn player ->
                    if player.id == player_id do
                      %{player | score: new_score}
                    else
                      player
                    end
                  end)

                socket =
                  socket
                  |> assign(:all_players, updated_all_players)
                  |> assign(:players, updated_players)
                  |> put_flash(:info, "Player answer scored!")

                {:noreply, socket}
            end

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to score answer: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("complete_final_jeopardy", _params, socket) do
    case socket.assigns.current_game do
      nil ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      game ->
        case Games.complete_final_jeopardy(game.id) do
          {:ok, :completed} ->
            # Generate game summary with final results - include ALL players (stage + audience)
            all_players = socket.assigns.all_players || []
            game_summary = generate_game_summary(game, all_players)

            socket =
              socket
              |> assign(:game_status, :finished)
              |> assign(:game_summary, game_summary)
              |> assign(:show_game_summary, true)
              |> put_flash(:info, "Game completed!")

            {:noreply, socket}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Failed to complete game: #{inspect(reason)}")}
        end
    end
  end

  def handle_event("close_game_summary", _params, socket) do
    socket =
      socket
      |> assign(:show_game_summary, false)
      |> assign(:game_summary, nil)

    {:noreply, socket}
  end

  def handle_event(
        "submit_player_wager",
        %{"player_id" => player_id, "wager" => wager_str},
        socket
      ) do
    case {socket.assigns.current_game, wager_str} do
      {nil, _} ->
        {:noreply, put_flash(socket, :error, "No game selected")}

      {game, wager_str} when is_binary(wager_str) ->
        case Integer.parse(wager_str) do
          {wager_amount, ""} when wager_amount >= 0 ->
            case Games.submit_final_jeopardy_wager(game.id, player_id, wager_amount) do
              {:ok, _updated_final_jeopardy} ->
                # Refresh the game state to show the submitted wager
                case Games.get_game_state(game.id) do
                  {:ok, updated_game} ->
                    socket =
                      socket
                      |> assign(:current_game, updated_game)
                      |> put_flash(:info, "Wager submitted for player: ₿#{wager_amount}")

                    {:noreply, socket}

                  _ ->
                    socket =
                      put_flash(socket, :info, "Wager submitted for player: ₿#{wager_amount}")

                    {:noreply, socket}
                end

              {:error, reason} ->
                {:noreply,
                 put_flash(socket, :error, "Failed to submit wager: #{inspect(reason)}")}
            end

          _ ->
            {:noreply, put_flash(socket, :error, "Please enter a valid wager amount")}
        end
    end
  end

  # Handle real-time updates
  @impl true
  def handle_info({:player_joined, player}, socket) do
    # Update all players list and filter by role
    all_players = socket.assigns.all_players || []

    # Check if player is already in the all_players list to avoid duplicates
    existing_player = Enum.find(all_players, &(&1.id == player.id))

    updated_all_players =
      if existing_player do
        all_players
      else
        all_players ++ [player]
      end

    # Filter players by role
    stage_players = get_on_stage_players(updated_all_players)
    audience_players = get_audience_players(updated_all_players)

    # During Final Jeopardy, include both on-stage players and participating audience players
    game_status = socket.assigns.current_game && socket.assigns.current_game.status

    display_players =
      if game_status == :final_jeopardy do
        get_final_jeopardy_players(updated_all_players)
      else
        stage_players
      end

    socket =
      socket
      |> assign(:all_players, updated_all_players)
      # Show appropriate players based on game state
      |> assign(:players, display_players)
      |> assign(:audience_players, audience_players)

    {:noreply, socket}
  end

  def handle_info({:player_left, player_id}, socket) do
    # Update all players list and filter by role
    all_players = socket.assigns.all_players || []
    updated_all_players = Enum.reject(all_players, &(&1.id == player_id))

    # Filter players by role
    stage_players = get_on_stage_players(updated_all_players)
    audience_players = get_audience_players(updated_all_players)

    # During Final Jeopardy, include both on-stage players and participating audience players
    game_status = socket.assigns.current_game && socket.assigns.current_game.status

    display_players =
      if game_status == :final_jeopardy do
        get_final_jeopardy_players(updated_all_players)
      else
        stage_players
      end

    socket =
      socket
      |> assign(:all_players, updated_all_players)
      # Show appropriate players based on game state
      |> assign(:players, display_players)
      |> assign(:audience_players, audience_players)

    {:noreply, socket}
  end

  def handle_info({:category_created, category}, socket) do
    categories = socket.assigns.categories ++ [category]
    socket = assign(socket, :categories, categories)
    {:noreply, socket}
  end

  def handle_info({:game_state_updated, game_state}, socket) do
    socket =
      socket
      |> assign(:game_status, game_state.status)
      |> assign(:current_question, game_state.current_question)

    {:noreply, socket}
  end

  def handle_info({:question_revealed, question, deadline}, socket) do
    # Logger.info("🎯 TIMER: question_revealed - question_id: #{question.id}, deadline: #{inspect(deadline)}")

    # Always cancel any existing timer first
    if socket.assigns.question_timer_ref do
      # Logger.info("🎯 TIMER: Canceling existing timer")
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    # Always start a new timer
    timer_ref = Process.send_after(self(), :update_timer_display, 1000)
    # Logger.info("🎯 TIMER: Started new display timer")

    socket =
      socket
      |> assign(:current_question, question)
      |> assign(:question_deadline, deadline)
      |> assign(:question_timer_ref, timer_ref)
      |> calculate_time_remaining()

    {:noreply, socket}
  end

  def handle_info(:update_timer_display, socket) do
    case socket.assigns.question_deadline do
      nil ->
        # Logger.info("🎯 TIMER: update_timer_display - no deadline, stopping timer")
        # No deadline set, stop timer
        {:noreply, assign(socket, :question_timer_ref, nil)}

      deadline ->
        remaining = max(0, DateTime.diff(deadline, DateTime.utc_now(), :second))
        # Logger.info("🎯 TIMER: update_timer_display - remaining: #{remaining}s")

        if remaining > 0 do
          # Continue timer
          timer_ref = Process.send_after(self(), :update_timer_display, 1000)

          socket =
            socket
            |> assign(:time_remaining, remaining)
            |> assign(:question_timer_ref, timer_ref)

          {:noreply, socket}
        else
          # Timer expired
          # Logger.info("🎯 TIMER: Timer expired!")
          socket =
            socket
            |> assign(:time_remaining, 0)
            |> assign(:question_timer_ref, nil)

          {:noreply, socket}
        end
    end
  end

  def handle_info({:player_score_updated, updated_player}, socket) do
    # Update all players list with the new score
    all_players = socket.assigns.all_players || []

    updated_all_players =
      Enum.map(all_players, fn player ->
        if player.id == updated_player.id, do: updated_player, else: player
      end)

    # Filter players by role
    stage_players = get_on_stage_players(updated_all_players)
    audience_players = get_audience_players(updated_all_players)

    # During Final Jeopardy, include both on-stage players and participating audience players
    game_status = socket.assigns.current_game && socket.assigns.current_game.status

    display_players =
      if game_status == :final_jeopardy do
        get_final_jeopardy_players(updated_all_players)
      else
        stage_players
      end

    socket =
      socket
      |> assign(:all_players, updated_all_players)
      # Show appropriate players based on game state
      |> assign(:players, display_players)
      |> assign(:audience_players, audience_players)

    {:noreply, socket}
  end

  def handle_info({:question_closed, question_id}, socket) do
    # Logger.info("🎯 TIMER: question_closed event - stopping timer for question #{question_id}")

    # Get the full question for updating categories
    updated_question =
      case Questions.get_question(question_id) do
        {:ok, question} -> question
        _ -> nil
      end

    # Update the categories to reflect the question being answered (if we have the question)
    updated_categories =
      if updated_question do
        update_question_in_categories(socket.assigns.categories, updated_question)
      else
        socket.assigns.categories
      end

    # Cancel any active timer
    if socket.assigns.question_timer_ref do
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    socket =
      socket
      |> assign(:categories, updated_categories)
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, nil)
      |> assign(:question_deadline, nil)

    {:noreply, socket}
  end

  def handle_info({:question_timeout}, socket) do
    # Logger.info("🎯 TIMER: question_timeout event received - timer should be at 0")

    # Cancel any active timer
    if socket.assigns.question_timer_ref do
      Process.cancel_timer(socket.assigns.question_timer_ref)
    end

    socket =
      socket
      |> assign(:question_timer_ref, nil)
      |> assign(:time_remaining, 0)
      |> assign(:question_deadline, nil)

    {:noreply, socket}
  end

  def handle_info({:question_updated, updated_question}, socket) do
    # Update the socket categories (game-specific)
    updated_socket_categories =
      update_question_in_categories(socket.assigns.categories, updated_question)

    # Also update the current game's categories and GameGrid if they exist
    # This is critical because get_grid_question() uses either game.categories OR game.game_grid
    updated_game =
      case socket.assigns.current_game do
        nil ->
          nil

        game ->
          # Update categories
          updated_game_categories =
            case game.categories do
              nil -> nil
              game_categories -> update_question_in_categories(game_categories, updated_question)
            end

          # Update GameGrid (this is likely what's actually being used!)
          updated_game_grid =
            case game.game_grid do
              nil -> nil
              game_grid -> QuizShow.GameGrid.update_question_in_grid(game_grid, updated_question)
            end

          %{game | categories: updated_game_categories, game_grid: updated_game_grid}
      end

    socket =
      socket
      |> assign(:categories, updated_socket_categories)
      |> assign(:current_game, updated_game)

    {:noreply, socket}
  end

  def handle_info({:question_answered, question_id}, socket) do
    # When a question is marked as answered, we need to refresh the game data
    # to ensure the grid reflects the updated question state
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        # Get the updated question from the database
        updated_question =
          case Questions.get_question(question_id) do
            {:ok, question} -> question
            _ -> nil
          end

        if updated_question do
          # The key insight: game.categories should be game-specific categories
          # and socket.categories comes from list_game_categories(game.id)
          # AND game.game_grid contains embedded question objects
          # We need to update ALL THREE to ensure consistency

          # First, reload the socket categories (game-specific)
          socket_categories =
            case Questions.list_game_categories(game.id) do
              {:ok, game_categories} ->
                game_categories
                |> Enum.map(fn category ->
                  case Questions.list_category_questions(category.id) do
                    {:ok, questions} -> %{category | questions: questions}
                    _ -> %{category | questions: []}
                  end
                end)
                |> Enum.sort_by(& &1.position)

              _ ->
                socket.assigns.categories
            end

          # Second, reload the game categories (game-specific categories with fresh question data)
          game_categories =
            case Questions.list_game_categories(game.id) do
              {:ok, game_specific_categories} ->
                game_specific_categories
                |> Enum.map(fn category ->
                  case Questions.list_category_questions(category.id) do
                    {:ok, questions} -> %{category | questions: questions}
                    _ -> %{category | questions: []}
                  end
                end)
                |> Enum.sort_by(& &1.position)

              _ ->
                game.categories || []
            end

          # Third, update the GameGrid with the fresh question data (THIS IS KEY!)
          updated_game_grid =
            case game.game_grid do
              nil -> nil
              game_grid -> QuizShow.GameGrid.update_question_in_grid(game_grid, updated_question)
            end

          # Update game with all three datasets
          updated_game = %{game | categories: game_categories, game_grid: updated_game_grid}

          socket =
            socket
            |> assign(:current_game, updated_game)
            |> assign(:categories, socket_categories)

          {:noreply, socket}
        else
          {:noreply, socket}
        end
    end
  end

  def handle_info(:reset_code_copied, socket) do
    socket = assign(socket, :code_copied, false)
    {:noreply, socket}
  end

  # Final Jeopardy real-time updates
  def handle_info({:final_jeopardy_started, final_jeopardy}, socket) do
    updated_game = %{
      socket.assigns.current_game
      | final_jeopardy: final_jeopardy,
        status: :final_jeopardy
    }

    # Update player display to include participating audience players
    all_players = socket.assigns.all_players || []
    display_players = get_final_jeopardy_players(all_players)

    socket =
      socket
      |> assign(:current_game, updated_game)
      |> assign(:game_status, :final_jeopardy)
      |> assign(:final_jeopardy_active, true)
      # Show all participating players during Final Jeopardy
      |> assign(:players, display_players)

    {:noreply, socket}
  end

  def handle_info({:wager_submitted, _player_id, _amount}, socket) do
    # Refresh game state to show updated wager
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:answer_submitted, _player_id, _answer}, socket) do
    # Refresh game state to show updated answer
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:final_jeopardy_question_revealed}, socket) do
    # Refresh game state to show that question was revealed
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:final_jeopardy_answer_revealed}, socket) do
    # Refresh game state to show that answer was revealed
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_info({:final_jeopardy_answer_scored, player_id, _is_correct, new_score}, socket) do
    # Refresh game state to show updated Final Jeopardy scoring
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case Games.get_game_state(game.id) do
          {:ok, updated_game} ->
            # Update all players list with the new score
            all_players = socket.assigns.all_players || []

            updated_all_players =
              Enum.map(all_players, fn player ->
                if player.id == player_id do
                  %{player | score: new_score}
                else
                  player
                end
              end)

            # Filter players by role
            stage_players = get_on_stage_players(updated_all_players)
            audience_players = get_audience_players(updated_all_players)

            # During Final Jeopardy, include both on-stage players and participating audience players
            game_status = updated_game.status

            display_players =
              if game_status == :final_jeopardy do
                get_final_jeopardy_players(updated_all_players)
              else
                stage_players
              end

            socket =
              socket
              |> assign(:current_game, updated_game)
              |> assign(:all_players, updated_all_players)
              # Show appropriate players based on game state
              |> assign(:players, display_players)
              |> assign(:audience_players, audience_players)

            {:noreply, socket}

          _ ->
            # Fallback - just update the players
            updated_players =
              Enum.map(socket.assigns.players, fn player ->
                if player.id == player_id do
                  %{player | score: new_score}
                else
                  player
                end
              end)

            socket = assign(socket, :players, updated_players)
            {:noreply, socket}
        end
    end
  end

  def handle_info({:game_finished}, socket) do
    socket = assign(socket, :game_status, :finished)
    {:noreply, socket}
  end

  def handle_info({:final_jeopardy_timer_updated, time_remaining}, socket) do
    # Update Final Jeopardy timer countdown in the UI
    case socket.assigns.current_game do
      nil ->
        {:noreply, socket}

      game ->
        case game.final_jeopardy do
          nil ->
            {:noreply, socket}

          final_jeopardy ->
            updated_final_jeopardy = %{final_jeopardy | time_remaining: time_remaining}
            updated_game = %{game | final_jeopardy: updated_final_jeopardy}
            socket = assign(socket, :current_game, updated_game)
            {:noreply, socket}
        end
    end
  end

  def handle_info(_msg, socket) do
    {:noreply, socket}
  end

  # Helper functions

  defp get_game_grid_data(game, round) do
    case game.game_grid do
      nil ->
        # Fallback to old dynamic system if no grid
        %{
          categories: get_active_categories(game.categories || [], round, game.settings || %{}),
          values: get_round_values(round, game.settings || %{}),
          positions: nil
        }

      game_grid ->
        QuizShow.GameGrid.get_render_data(game_grid, round)
    end
  end

  defp get_grid_question(game, round, row, col) do
    case game.game_grid do
      nil ->
        # Fallback to old system
        categories = get_active_categories(game.categories || [], round, game.settings || %{})
        category = Enum.at(categories, col)

        if category do
          questions = get_questions_for_category(category, round, game.settings || %{})
          Enum.at(questions, row)
        else
          nil
        end

      game_grid ->
        round_grid = if round == 2, do: game_grid.round_2, else: game_grid.round_1

        case Enum.at(round_grid.positions, row) do
          nil ->
            nil

          row_positions ->
            case Enum.at(row_positions, col) do
              nil -> nil
              position -> position.question
            end
        end
    end
  end

  defp calculate_response_time_since_reveal(question_deadline) when is_nil(question_deadline) do
    # If no deadline is set, return nil (will result in full points)
    nil
  end

  defp calculate_response_time_since_reveal(question_deadline) do
    # Calculate how long ago the question was revealed
    # The deadline is set based on when the question was revealed plus the allowed time
    # So we need to work backwards to find the reveal time
    # Assuming 30 seconds is the standard answer time (same as GameServer)
    answer_time_ms = 30 * 1000
    question_start = DateTime.add(question_deadline, -answer_time_ms, :millisecond)
    DateTime.diff(DateTime.utc_now(), question_start, :millisecond)
  end

  defp calculate_time_based_score(base_score, response_time) do
    # Use the same time-based scoring logic as Questions.calculate_score/3
    cond do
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

  defp calculate_grid_based_score(question, game, round) do
    # Use the simplified game grid scoring if available
    case game.game_grid do
      nil ->
        # Fallback to question value if no grid available
        question.value || 100

      game_grid ->
        # Use pre-calculated grid score
        QuizShow.GameGrid.get_question_score(game_grid, question.id, round)
    end
  end

  defp get_active_categories(categories, round, game_settings) do
    # Get active categories for the current round using game settings
    active = Enum.filter(categories, &(&1.is_active != false))
    categories_per_round = Map.get(game_settings, :categories_per_round, 4)

    start_index = if round == 2, do: categories_per_round, else: 0

    # Return the actual categories without padding placeholders
    # This allows for dynamic grid sizing based on game settings
    remaining_categories = Enum.slice(active, start_index, categories_per_round)

    # If no categories available for this round, fall back to first categories_per_round categories
    if Enum.empty?(remaining_categories) and round == 2 do
      Enum.take(active, categories_per_round)
    else
      remaining_categories
    end
  end

  defp get_round_values(round, game_settings) do
    questions_per_category = Map.get(game_settings, :questions_per_category, 5)

    base_value = if round == 2, do: 200, else: 100

    Enum.map(0..(questions_per_category - 1), fn i ->
      base_value + i * base_value
    end)
  end

  defp get_questions_for_category(category, round, game_settings) do
    questions = category.questions || []
    questions_per_category = Map.get(game_settings, :questions_per_category, 5)

    case round do
      1 ->
        Enum.slice(questions, 0, questions_per_category)

      2 ->
        double_jeopardy = Enum.slice(questions, questions_per_category, questions_per_category)

        if length(double_jeopardy) == questions_per_category,
          do: double_jeopardy,
          else: Enum.slice(questions, 0, questions_per_category)

      _ ->
        Enum.slice(questions, 0, questions_per_category)
    end
  end

  defp update_question_in_categories(categories, updated_question) do
    Enum.map(categories, fn category ->
      if category.id == updated_question.category_id do
        updated_questions =
          Enum.map(category.questions, fn question ->
            if question.id == updated_question.id do
              updated_question
            else
              question
            end
          end)

        %{category | questions: updated_questions}
      else
        category
      end
    end)
  end

  defp format_game_status(:waiting), do: "Waiting to Start"
  defp format_game_status(:in_progress), do: "In Progress"
  defp format_game_status(:final_jeopardy), do: "Final Jeopardy"
  defp format_game_status(:paused), do: "Paused"
  defp format_game_status(:finished), do: "Finished"
  defp format_game_status(status), do: status |> to_string() |> String.capitalize()

  # Helper functions to filter players by role (matching React app)
  defp get_on_stage_players(players) when is_list(players) do
    players
    |> Enum.filter(fn player ->
      # Convert atom to string if needed for role comparison
      role =
        case player.role do
          atom when is_atom(atom) -> to_string(atom)
          string when is_binary(string) -> string
          _ -> "player"
        end

      role == "player"
    end)
  end

  defp get_on_stage_players(_), do: []

  defp get_audience_players(players) when is_list(players) do
    players
    |> Enum.filter(fn player ->
      # Convert atom to string if needed for role comparison
      role =
        case player.role do
          atom when is_atom(atom) -> to_string(atom)
          string when is_binary(string) -> string
          _ -> "player"
        end

      role == "audience"
    end)
  end

  defp get_audience_players(_), do: []

  # Helper function to get players who can be manually scored in Final Jeopardy by the host
  # Only includes on-stage players - audience players are automatically scored by the game engine
  defp get_final_jeopardy_players(players) when is_list(players) do
    get_on_stage_players(players)
  end

  defp get_final_jeopardy_players(_), do: []

  # Timer helper functions

  defp calculate_time_remaining(socket) do
    case socket.assigns.question_deadline do
      nil ->
        assign(socket, :time_remaining, nil)

      deadline ->
        remaining = max(0, DateTime.diff(deadline, DateTime.utc_now(), :second))
        assign(socket, :time_remaining, remaining)
    end
  end

  defp generate_game_summary(game, players) do
    # Sort players by final score (highest first)
    sorted_players = Enum.sort_by(players, & &1.score, :desc)

    # Determine winner
    winner = List.first(sorted_players)

    # Calculate total questions (approximate based on game grid)
    total_questions =
      if game.game_grid do
        # Use actual game grid data
        round_1_questions =
          length(game.game_grid.round_1.positions) * length(game.game_grid.categories)

        round_2_questions =
          length(game.game_grid.round_2.positions) * length(game.game_grid.categories)

        # +1 for Final Jeopardy
        round_1_questions + round_2_questions + 1
      else
        # Fallback calculation
        # categories * questions_per_category * rounds + Final Jeopardy
        length(game.categories) * 5 * 2 + 1
      end

    %{
      game_code: game.code,
      total_players: length(players),
      total_questions: total_questions,
      final_scores: sorted_players,
      winner: winner,
      completed_at: DateTime.utc_now()
    }
  end
end
