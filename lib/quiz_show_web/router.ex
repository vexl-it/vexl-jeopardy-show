defmodule QuizShowWeb.Router do
  use QuizShowWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {QuizShowWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", QuizShowWeb do
    pipe_through :browser

    live "/", HomeLive, :index

    # Admin interface
    live "/admin", AdminLive, :index

    # Host interface
    live "/host", HostLive, :index
    live "/host/game/:game_code", HostLive, :game

    # Player interface
    live "/play", PlayLive, :join
    live "/play/:game_code", PlayLive, :game

    # Audience interface
    live "/audience", AudienceLive, :index
    live "/audience/:game_code", AudienceEntryLive, :entry
    live "/watch", WatchLive, :join
    live "/watch/:game_code", WatchLive, :game

    # PWA manifest - served by static plug configuration
  end

  # Other scopes may use custom stacks.
  # scope "/api", QuizShowWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:quiz_show, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: QuizShowWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
