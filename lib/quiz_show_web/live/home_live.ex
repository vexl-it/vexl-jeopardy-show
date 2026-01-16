defmodule QuizShowWeb.HomeLive do
  use QuizShowWeb, :live_view

  alias QuizShow.Games

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Vexl Quiz Show")
      |> assign(:creating_game, false)
      |> assign(:host_password, "")

    {:ok, socket}
  end

  @impl true
  def handle_event("create_game", %{"host_password" => password}, socket) do
    socket = assign(socket, :creating_game, true)
    host_id = UUID.uuid4()

    case Games.create_game(host_id, password) do
      {:ok, game} ->
        socket =
          socket
          |> assign(:creating_game, false)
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
end
