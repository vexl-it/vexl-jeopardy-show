defmodule QuizShowWeb.UserSocket do
  use Phoenix.Socket
  require Logger

  alias QuizShow.PerformanceMonitor

  ## Channels
  channel("game:*", QuizShowWeb.GameChannel)
  channel("lobby", QuizShowWeb.LobbyChannel)
  channel("admin:*", QuizShowWeb.AdminChannel)

  @impl true
  def connect(params, socket, connect_info) do
    # Check if system can accept new connections
    case PerformanceMonitor.can_accept_connection?() do
      false ->
        Logger.warning("Connection rejected due to system load or capacity limits")
        {:error, :system_overloaded}

      true ->
        # Extract connection parameters
        game_id = params["game_id"]
        user_id = params["user_id"] || UUID.uuid4()
        user_type = params["user_type"] || "audience"
        user_name = params["user_name"] || "Anonymous"

        # Generate connection ID
        connection_id = "#{user_type}_#{user_id}_#{:rand.uniform(999_999)}"

        # Get client info for monitoring
        client_ip = get_client_ip(connect_info)
        user_agent = get_user_agent(connect_info)

        socket =
          socket
          |> assign(:connection_id, connection_id)
          |> assign(:game_id, game_id)
          |> assign(:user_id, user_id)
          |> assign(:user_type, user_type)
          |> assign(:user_name, user_name)
          |> assign(:client_ip, client_ip)
          |> assign(:user_agent, user_agent)
          |> assign(:connected_at, DateTime.utc_now())

        # Register connection with performance monitor
        PerformanceMonitor.register_connection(connection_id, user_type, game_id)

        # Logger.info("WebSocket connection established", %{
        #   connection_id: connection_id,
        #   user_type: user_type,
        #   game_id: game_id,
        #   client_ip: client_ip
        # })

        {:ok, socket}
    end
  end

  @impl true
  def id(socket) do
    if user_id = socket.assigns[:user_id] do
      "user_socket:#{socket.assigns.user_type}:#{user_id}"
    else
      nil
    end
  end

  ## Private helper functions

  defp get_client_ip(connect_info) do
    case connect_info do
      %{peer_data: %{address: address}} ->
        address |> :inet.ntoa() |> to_string()

      _ ->
        "unknown"
    end
  end

  defp get_user_agent(connect_info) do
    case connect_info do
      %{headers: headers} ->
        headers
        |> Enum.find(fn {key, _value} ->
          String.downcase(key) == "user-agent"
        end)
        |> case do
          {_key, value} -> value
          nil -> "unknown"
        end

      _ ->
        "unknown"
    end
  end
end
