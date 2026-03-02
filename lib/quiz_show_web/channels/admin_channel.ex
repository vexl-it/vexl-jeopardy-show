defmodule QuizShowWeb.AdminChannel do
  use QuizShowWeb, :channel
  require Logger

  @impl true
  def join("admin:questions", %{"password" => password}, socket) do
    if password == admin_password() do
      # Logger.info("Admin joined questions channel")
      {:ok, socket}
    else
      Logger.warning("Unauthorized admin channel access attempt")
      {:error, %{reason: "unauthorized"}}
    end
  end

  def join("admin:categories", %{"password" => password}, socket) do
    if password == admin_password() do
      # Logger.info("Admin joined categories channel")
      {:ok, socket}
    else
      Logger.warning("Unauthorized admin channel access attempt")
      {:error, %{reason: "unauthorized"}}
    end
  end

  def join("admin:" <> _topic, _payload, _socket) do
    {:error, %{reason: "unauthorized"}}
  end

  @impl true
  def handle_in("ping", payload, socket) do
    {:reply, {:ok, payload}, socket}
  end

  @impl true
  def handle_in("sync_questions", _payload, socket) do
    # Trigger questions refresh for all connected admin clients
    broadcast(socket, "questions_updated", %{})
    {:noreply, socket}
  end

  @impl true
  def handle_in("sync_categories", _payload, socket) do
    # Trigger categories refresh for all connected admin clients
    broadcast(socket, "categories_updated", %{})
    {:noreply, socket}
  end

  # Intercept outgoing messages to ensure admin-only broadcasts
  @impl true
  def handle_out(event, payload, socket)
      when event in [
             "question_created",
             "question_updated",
             "question_deleted",
             "category_created",
             "category_updated",
             "category_deleted"
           ] do
    push(socket, event, payload)
    {:noreply, socket}
  end

  def handle_out(_event, _payload, socket) do
    {:noreply, socket}
  end

  defp admin_password, do: Application.get_env(:quiz_show, :admin_password, "changeme")
end
