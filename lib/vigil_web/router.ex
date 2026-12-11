defmodule VigilWeb.Router do
  use VigilWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {VigilWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", VigilWeb do
    pipe_through :browser

    live "/", DashboardLive, :index
  end

  # The ingest path. No session, no CSRF token: this is called by devices, and
  # a device has no browser to hold a cookie.
  scope "/api", VigilWeb do
    pipe_through :api

    post "/ingest", IngestController, :create
    get "/streams", IngestController, :streams
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:vigil, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: VigilWeb.Telemetry
    end
  end
end
