defmodule QuizShowWeb.PageController do
  use QuizShowWeb, :controller

  alias QuizShow.Games

  def home(conn, _params) do
    # The home page is often custom made,
    # so skip the default app layout.
    render(conn, :home, layout: false)
  end

  def create_game(conn, %{"host_password" => password}) do
    host_id = UUID.uuid4()

    case Games.create_game(host_id, password) do
      {:ok, game} ->
        conn
        |> redirect(to: ~p"/host/game/#{game.code}")

      {:error, reason} ->
        conn
        |> put_flash(:error, "Failed to create game: #{inspect(reason)}")
        |> redirect(to: ~p"/")
    end
  end
end
