defmodule QuizShowWeb.AudienceLive do
  use QuizShowWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Join Game")
      |> assign(:audience_step, nil)
      |> assign(:pwa_button_id, "pwa-install-btn-#{System.unique_integer()}")

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("audience_mode_select", _params, socket) do
    socket = assign(socket, :audience_step, "select")
    {:noreply, socket}
  end

  def handle_event("audience_play_along", _params, socket) do
    socket = push_navigate(socket, to: ~p"/play")
    {:noreply, socket}
  end

  def handle_event("audience_just_watch", _params, socket) do
    socket = push_navigate(socket, to: ~p"/watch")
    {:noreply, socket}
  end

  def handle_event("audience_back", _params, socket) do
    socket = assign(socket, :audience_step, nil)
    {:noreply, socket}
  end

  def handle_event("install_pwa", _params, socket) do
    socket = push_event(socket, "install_pwa", %{})
    {:noreply, socket}
  end
end
