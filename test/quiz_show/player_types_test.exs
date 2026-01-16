defmodule QuizShow.PlayerTypesTest do
  use ExUnit.Case, async: true

  alias QuizShow.Games

  describe "player types and participation" do
    test "can create on-stage competing player" do
      {:ok, game} = Games.create_game("host-1", "test-password")

      player_params = %{
        "name" => "Stage Player",
        "role" => "player",
        "participation_type" => "competing"
      }

      {:ok, player} = Games.add_player(game.id, player_params)

      assert player.name == "Stage Player"
      assert player.role == :player
      assert player.participation_type == :competing
    end

    test "can create audience play-along player" do
      {:ok, game} = Games.create_game("host-1", "test-password")

      player_params = %{
        "name" => "Audience Player",
        "role" => "audience",
        "participation_type" => "play_along"
      }

      {:ok, player} = Games.add_player(game.id, player_params)

      assert player.name == "Audience Player"
      assert player.role == :audience
      assert player.participation_type == :play_along
    end

    test "can create audience just-watching player" do
      {:ok, game} = Games.create_game("host-1", "test-password")

      player_params = %{
        "name" => "Watcher",
        "role" => "audience",
        "participation_type" => "just_watch"
      }

      {:ok, player} = Games.add_player(game.id, player_params)

      assert player.name == "Watcher"
      assert player.role == :audience
      assert player.participation_type == :watching
    end

    test "defaults audience to play_along when no participation_type specified" do
      {:ok, game} = Games.create_game("host-1", "test-password")

      player_params = %{
        "name" => "Default Audience",
        "role" => "audience"
      }

      {:ok, player} = Games.add_player(game.id, player_params)

      assert player.name == "Default Audience"
      assert player.role == :audience
      assert player.participation_type == :play_along
    end

    test "game state includes players with different participation types" do
      {:ok, game} = Games.create_game("host-1", "test-password")

      # Add on-stage player
      {:ok, _stage_player} =
        Games.add_player(game.id, %{
          "name" => "Stage Player",
          "role" => "player",
          "participation_type" => "competing"
        })

      # Add play-along audience player
      {:ok, _audience_player} =
        Games.add_player(game.id, %{
          "name" => "Audience Player",
          "role" => "audience",
          "participation_type" => "play_along"
        })

      # Add just-watching audience player
      {:ok, _watcher} =
        Games.add_player(game.id, %{
          "name" => "Watcher",
          "role" => "audience",
          "participation_type" => "just_watch"
        })

      {:ok, updated_game} = Games.get_game_state(game.id)

      assert length(updated_game.players) == 3

      # Find players by role and participation type
      stage_players =
        Enum.filter(
          updated_game.players,
          &(&1.role == :player && &1.participation_type == :competing)
        )

      play_along_players =
        Enum.filter(
          updated_game.players,
          &(&1.role == :audience && &1.participation_type == :play_along)
        )

      watching_players =
        Enum.filter(
          updated_game.players,
          &(&1.role == :audience && &1.participation_type == :watching)
        )

      assert length(stage_players) == 1
      assert length(play_along_players) == 1
      assert length(watching_players) == 1
    end
  end
end
