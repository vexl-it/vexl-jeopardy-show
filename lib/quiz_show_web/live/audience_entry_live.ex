defmodule QuizShowWeb.AudienceEntryLive do
  use QuizShowWeb, :live_view

  @impl true
  def mount(%{"game_code" => game_code}, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Join Game #{game_code}")
      |> assign(:game_code, String.upcase(game_code))
      |> assign(:pwa_button_id, "pwa-install-btn-#{System.unique_integer()}")

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"game_code" => game_code}, _uri, socket) do
    socket = assign(socket, :game_code, String.upcase(game_code))
    {:noreply, socket}
  end

  @impl true
  def handle_event("play_along", _params, socket) do
    socket = push_navigate(socket, to: ~p"/play/#{socket.assigns.game_code}")
    {:noreply, socket}
  end

  def handle_event("just_watch", _params, socket) do
    socket = push_navigate(socket, to: ~p"/watch/#{socket.assigns.game_code}")
    {:noreply, socket}
  end

  def handle_event("install_pwa", _params, socket) do
    socket = push_event(socket, "install_pwa", %{})
    {:noreply, socket}
  end
end
