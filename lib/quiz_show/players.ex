defmodule QuizShow.Players do
  @moduledoc """
  The Players context - handles player registration, authentication, and management.
  """

  alias QuizShow.Database
  alias QuizShow.Games.Player
  alias QuizShow.Nostr
  require Logger

  @player_roles ~w(player audience host)a

  @doc """
  Creates a new player and registers them to a game.
  Supports both traditional UUID and Nostr key-based identification.
  """
  def create_player(game_id, player_params) do
    # Check if Nostr keys are provided
    {player_id, npub, nsec} = determine_player_identification(player_params)

    role = validate_and_get_role(player_params)
    participation_type = determine_participation_type(role, player_params)

    player = %Player{
      id: player_id,
      game_id: game_id,
      name: validate_and_get_name(player_params),
      score: 0,
      role: role,
      avatar: player_params["avatar"] || player_params[:avatar] || generate_avatar(),
      joined_at: DateTime.utc_now(),
      last_answer: nil,
      participation_type: participation_type,
      npub: npub,
      nsec: nsec
    }

    case Database.transaction(fn ->
           Database.dirty_write(
             {:players, player_id, game_id, player.name, player.score, player.role, player.avatar,
              player.joined_at, player.participation_type, npub, nsec}
           )
         end) do
      {:ok, _} ->
        broadcast_player_created(game_id, player)
        {:ok, player}

      {:error, reason} ->
        Logger.error("Failed to create player: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a player by their ID.
  """
  def get_player(player_id) do
    case Database.dirty_read(:players, player_id) do
      # New format with Nostr keys
      {:players, ^player_id, game_id, name, score, role, avatar, joined_at, participation_type,
       npub, nsec} ->
        player = %Player{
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
        }

        {:ok, player}

      # Legacy format without Nostr keys
      {:players, ^player_id, game_id, name, score, role, avatar, joined_at, participation_type} ->
        player = %Player{
          id: player_id,
          game_id: game_id,
          name: name,
          score: score,
          role: role,
          avatar: avatar,
          joined_at: joined_at,
          participation_type: participation_type,
          npub: nil,
          nsec: nil
        }

        {:ok, player}

      # Handle legacy records without participation_type
      {:players, ^player_id, game_id, name, score, role, avatar, joined_at} ->
        participation_type = determine_participation_type(role, %{})

        player = %Player{
          id: player_id,
          game_id: game_id,
          name: name,
          score: score,
          role: role,
          avatar: avatar,
          joined_at: joined_at,
          participation_type: participation_type,
          npub: nil,
          nsec: nil
        }

        {:ok, player}

      nil ->
        {:error, :not_found}

      error ->
        Logger.error("Error getting player #{player_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Lists all players in a game.
  """
  def list_game_players(game_id) do
    try do
      # Match patterns for different record formats
      new_format =
        Database.dirty_match_object({:players, :_, game_id, :_, :_, :_, :_, :_, :_, :_, :_})

      legacy_format = Database.dirty_match_object({:players, :_, game_id, :_, :_, :_, :_, :_, :_})
      old_format = Database.dirty_match_object({:players, :_, game_id, :_, :_, :_, :_, :_})

      players =
        (new_format ++ legacy_format ++ old_format)
        |> Enum.map(fn
          # New format with Nostr keys
          {:players, id, ^game_id, name, score, role, avatar, joined_at, participation_type, npub,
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

          # Legacy format without Nostr keys
          {:players, id, ^game_id, name, score, role, avatar, joined_at, participation_type} ->
            %Player{
              id: id,
              game_id: game_id,
              name: name,
              score: score,
              role: role,
              avatar: avatar,
              joined_at: joined_at,
              participation_type: participation_type,
              npub: nil,
              nsec: nil
            }

          # Handle legacy records without participation_type
          {:players, id, ^game_id, name, score, role, avatar, joined_at} ->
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
        # Remove duplicates
        |> Enum.uniq_by(& &1.id)
        |> Enum.sort_by(& &1.joined_at, DateTime)

      {:ok, players}
    rescue
      error ->
        Logger.error("Error listing players for game #{game_id}: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Updates a player's score.
  """
  def update_score(player_id, new_score) when is_integer(new_score) do
    case get_player(player_id) do
      {:ok, player} ->
        case Database.transaction(fn ->
               Database.dirty_write(
                 {:players, player_id, player.game_id, player.name, new_score, player.role,
                  player.avatar, player.joined_at, player.participation_type, player.npub,
                  player.nsec}
               )
             end) do
          {:ok, _} ->
            updated_player = %{player | score: new_score}
            # Logger.info("Updated score for player #{player.name} to #{new_score}")
            broadcast_score_updated(player.game_id, updated_player)
            {:ok, updated_player}

          {:error, reason} ->
            Logger.error("Failed to update player score: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Authenticates a player for game access.
  Simple authentication based on player existence and game membership.
  """
  def authenticate_player(player_id, game_id) do
    case get_player(player_id) do
      {:ok, %Player{game_id: ^game_id} = player} ->
        # Logger.info("Player #{player.name} authenticated for game #{game_id}")
        {:ok, player}

      {:ok, %Player{game_id: other_game_id}} ->
        Logger.warning(
          "Player #{player_id} tried to access game #{game_id} but belongs to #{other_game_id}"
        )

        {:error, :wrong_game}

      {:error, :not_found} ->
        {:error, :invalid_player}

      error ->
        error
    end
  end

  @doc """
  Records a player's answer to a question.
  """
  def record_answer(player_id, question_id, answer, response_time \\ nil, is_correct \\ nil) do
    answer_id = UUID.uuid4()
    answered_at = DateTime.utc_now()

    case Database.transaction(fn ->
           Database.dirty_write(
             {:player_answers, answer_id, player_id, question_id, answer, is_correct,
              response_time, answered_at}
           )
         end) do
      {:ok, _} ->
        # Logger.info("Recorded answer for player #{player_id}, question #{question_id}")

        {:ok,
         %{
           id: answer_id,
           player_id: player_id,
           question_id: question_id,
           answer: answer,
           response_time: response_time,
           answered_at: answered_at
         }}

      {:error, reason} ->
        Logger.error("Failed to record answer: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Gets a player's answer for a specific question.
  """
  def get_player_answer(player_id, question_id) do
    pattern = {:player_answers, :_, player_id, question_id, :_, :_, :_, :_}

    case Database.dirty_match_object(pattern) do
      [
        {:player_answers, id, ^player_id, ^question_id, answer, is_correct, response_time,
         answered_at}
      ] ->
        {:ok,
         %{
           id: id,
           player_id: player_id,
           question_id: question_id,
           answer: answer,
           is_correct: is_correct,
           response_time: response_time,
           answered_at: answered_at
         }}

      [] ->
        {:error, :not_found}

      error ->
        Logger.error("Error getting player answer: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Gets all answers from players for a specific question.
  """
  def get_question_answers(question_id) do
    pattern = {:player_answers, :_, :_, question_id, :_, :_, :_, :_}

    try do
      answers =
        Database.dirty_match_object(pattern)
        |> Enum.map(fn {:player_answers, id, player_id, ^question_id, answer, is_correct,
                        response_time, answered_at} ->
          %{
            id: id,
            player_id: player_id,
            question_id: question_id,
            answer: answer,
            is_correct: is_correct,
            response_time: response_time,
            answered_at: answered_at
          }
        end)

      {:ok, answers}
    rescue
      error ->
        Logger.error("Error getting question answers: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Gets personal answer statistics for a specific player across all questions they've answered.
  """
  def get_player_answer_statistics(player_id) do
    pattern = {:player_answers, :_, player_id, :_, :_, :_, :_, :_}

    try do
      answers =
        Database.dirty_match_object(pattern)
        |> Enum.map(fn {:player_answers, id, ^player_id, question_id, answer, is_correct,
                        response_time, answered_at} ->
          %{
            id: id,
            player_id: player_id,
            question_id: question_id,
            answer: answer,
            is_correct: is_correct,
            response_time: response_time,
            answered_at: answered_at
          }
        end)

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
    rescue
      error ->
        Logger.error("Error getting player answer statistics: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Removes a player from the game.
  """
  def remove_player(player_id) do
    case get_player(player_id) do
      {:ok, player} ->
        case Database.transaction(fn ->
               Database.dirty_delete(:players, player_id)
             end) do
          {:ok, _} ->
            # Logger.info("Player #{player.name} removed from game #{player.game_id}")
            broadcast_player_removed(player.game_id, player_id)
            :ok

          {:error, reason} ->
            Logger.error("Failed to remove player: #{inspect(reason)}")
            {:error, reason}
        end

      error ->
        error
    end
  end

  @doc """
  Creates a player using Nostr keys if available, or reconnects existing player.
  """
  def create_or_reconnect_player(game_id, player_params) do
    case player_params["npub"] || player_params[:npub] do
      nil ->
        # No Nostr key provided, create new player normally
        create_player(game_id, player_params)

      npub when is_binary(npub) ->
        case find_player_by_npub(npub, game_id) do
          {:ok, existing_player} ->
            # Player exists, reconnect them
            Logger.info("Player reconnecting with npub: #{String.slice(npub, 0, 20)}...")
            {:ok, existing_player}

          {:error, :not_found} ->
            # New player with Nostr key
            create_player(game_id, player_params)
        end
    end
  end

  @doc """
  Finds a player by their npub key in a specific game.
  """
  def find_player_by_npub(npub, game_id) do
    try do
      pattern = {:players, :_, game_id, :_, :_, :_, :_, :_, :_, npub, :_}

      case Database.dirty_match_object(pattern) do
        [
          {:players, id, ^game_id, name, score, role, avatar, joined_at, participation_type,
           ^npub, nsec}
        ] ->
          player = %Player{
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

          {:ok, player}

        [] ->
          {:error, :not_found}

        _ ->
          {:error, :multiple_found}
      end
    rescue
      error ->
        Logger.error("Error finding player by npub: #{inspect(error)}")
        {:error, :database_error}
    end
  end

  @doc """
  Sends a final result message to a player via Nostr.
  """
  def send_final_result(player, game_result) do
    case player.npub do
      nil ->
        # No Nostr key, skip messaging
        Logger.info("Player #{player.name} has no npub, skipping final result message")
        {:ok, :skipped}

      npub ->
        message = create_final_result_message(player, game_result)

        case player.nsec do
          nil ->
            Logger.info("Player #{player.name} has npub but no nsec, cannot send signed message")
            {:ok, :no_private_key}

          nsec ->
            case Nostr.sign_message(nsec, message) do
              {:ok, signature} ->
                Logger.info("Final result message signed for player #{player.name}")
                # In a real implementation, this would send to Nostr relays
                {:ok, %{message: message, signature: signature, npub: npub}}

              {:error, reason} ->
                Logger.error("Failed to sign final result message: #{inspect(reason)}")
                {:error, reason}
            end
        end
    end
  end

  # Private helper functions

  defp determine_player_identification(player_params) do
    npub = player_params["npub"] || player_params[:npub]
    nsec = player_params["nsec"] || player_params[:nsec]

    cond do
      is_binary(npub) and Nostr.valid_npub?(npub) ->
        # Use npub to generate deterministic player ID
        case Nostr.npub_to_player_id(npub) do
          {:ok, player_id} -> {player_id, npub, nsec}
          {:error, _} -> {UUID.uuid4(), npub, nsec}
        end

      true ->
        # No valid Nostr key, use UUID
        {UUID.uuid4(), nil, nil}
    end
  end

  defp create_final_result_message(player, game_result) do
    """
    Quiz Show Final Results

    Player: #{player.name}
    Final Score: #{player.score}
    Game Result: #{inspect(game_result)}
    Completed at: #{DateTime.utc_now() |> DateTime.to_iso8601()}

    Thank you for playing!
    """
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

  defp validate_and_get_name(params) do
    name = params["name"] || params[:name] || ""
    name = String.trim(name)

    if String.length(name) >= 2 and String.length(name) <= 20 do
      name
    else
      raise ArgumentError, "Player name must be between 2 and 20 characters"
    end
  end

  defp validate_and_get_role(params) do
    role_string = params["role"] || params[:role] || "player"
    role = String.to_atom(role_string)

    if role in @player_roles do
      role
    else
      :player
    end
  end

  defp generate_avatar do
    # Generate a random avatar filename or use a default
    avatars = [
      "avatar1.png",
      "avatar2.png",
      "avatar3.png",
      "avatar4.png",
      "avatar5.png",
      "avatar6.png",
      "avatar7.png",
      "avatar8.png",
      "avatar9.png",
      "avatar10.png"
    ]

    Enum.random(avatars)
  end

  defp broadcast_player_created(game_id, player) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:player_created, player}
    )
  end

  defp broadcast_score_updated(game_id, player) do
    Phoenix.PubSub.broadcast(QuizShow.PubSub, "game_updates:#{game_id}", {:score_updated, player})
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

  defp broadcast_player_removed(game_id, player_id) do
    Phoenix.PubSub.broadcast(
      QuizShow.PubSub,
      "game_updates:#{game_id}",
      {:player_removed, player_id}
    )
  end
end
