defmodule NOne.IntegrationRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :n_one,
    adapter: Ecto.Adapters.SQLite3
end
