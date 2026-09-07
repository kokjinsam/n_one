defmodule EctoEcho.TestRouter do
  @moduledoc false

  use Phoenix.Router

  get("/ok", EctoEcho.TestController, :ok, log: false)
  get("/repeated", EctoEcho.TestController, :repeated, log: false)
  get("/error", EctoEcho.TestController, :error, log: false)
  get("/exception", EctoEcho.TestController, :exception, log: false)
end

defmodule EctoEcho.TestController do
  @moduledoc false

  use Phoenix.Controller, formats: [:html]

  alias Ecto.Adapters.SQL

  def ok(conn, _params) do
    query!(1)
    Plug.Conn.send_resp(conn, 200, "ok")
  end

  def repeated(conn, _params) do
    query!(1)
    query!(2)
    Plug.Conn.send_resp(conn, 200, "ok")
  end

  def error(conn, _params) do
    query!(1)
    Plug.Conn.send_resp(conn, 500, "expected error")
  end

  def exception(_conn, _params) do
    query!(1)
    query!(2)
    raise "controller failed"
  end

  defp query!(id) do
    SQL.query!(EctoEcho.IntegrationRepo, "SELECT ? AS id", [id])
  end
end

defmodule EctoEcho.TestErrorText do
  @moduledoc false

  def render("500.text", _assigns), do: "internal server error"
end

defmodule EctoEcho.TestEndpoint do
  @moduledoc false

  use Phoenix.Endpoint, otp_app: :ecto_echo

  plug(EctoEcho.Phoenix, router: EctoEcho.TestRouter, max_occurrences: 1)
  plug(EctoEcho.TestRouter)
end
