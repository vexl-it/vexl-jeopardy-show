defmodule QuizShowWeb.LobbyChannel do
  use QuizShowWeb, :channel

  alias QuizShow.Games

  @impl true
  def join("lobby", _payload, socket) do
    # Anyone can join the lobby to get general game information
    {:ok, socket}
  end

  # Handle game creation requests
  @impl true
  def handle_in("create_game", %{"host_password" => password}, socket) do
    case Games.create_game(UUID.uuid4(), password) do
      {:ok, game} ->
        broadcast!(socket, "game_created", %{
          game_id: game.id,
          game_code: game.code
        })

        {:reply, {:ok, %{game: game}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end

  # Handle game lookup by code
  @impl true
  def handle_in("find_game", %{"game_code" => code}, socket) do
    case Games.get_game_by_code(code) do
      {:ok, game} ->
        {:reply, {:ok, %{game: game}}, socket}

      {:error, :not_found} ->
        {:reply, {:error, %{reason: "Game not found"}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end

  # Handle listing active games (for debugging/admin purposes)
  @impl true
  def handle_in("list_games", _payload, socket) do
    case Games.list_active_games() do
      {:ok, games} ->
        {:reply, {:ok, %{games: games}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{reason: reason}}, socket}
    end
  end
end
