defmodule NOne.TestRouter do
  @moduledoc false

  use Phoenix.Router

  get("/ok", NOne.TestController, :ok, log: false)
  get("/repeated", NOne.TestController, :repeated, log: false)
  get("/exception", NOne.TestController, :exception, log: false)
end

defmodule NOne.TestController do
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

  def exception(_conn, _params) do
    query!(1)
    query!(2)
    raise "controller failed"
  end

  defp query!(id) do
    SQL.query!(NOne.IntegrationRepo, "SELECT ? AS id", [id])
  end
end

defmodule NOne.TestErrorText do
  @moduledoc false

  def render("500.text", _assigns), do: "internal server error"
end

defmodule NOne.TestEndpoint do
  @moduledoc false

  use Phoenix.Endpoint, otp_app: :n_one

  plug(NOne.Phoenix, max_occurrences: 1)
  plug(NOne.TestRouter)
end
