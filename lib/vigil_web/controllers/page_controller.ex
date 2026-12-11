defmodule VigilWeb.PageController do
  use VigilWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
