defmodule NOne.IntegrationRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :n_one,
    adapter: Ecto.Adapters.SQLite3
end

defmodule NOne.SharedPrefixRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :n_one,
    adapter: Ecto.Adapters.SQLite3
end

defmodule NOne.OtherPrefixRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :n_one,
    adapter: Ecto.Adapters.SQLite3
end

defmodule NOne.PostgresRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :n_one,
    adapter: Ecto.Adapters.Postgres
end

defmodule NOne.Author do
  @moduledoc false

  use Ecto.Schema

  schema "authors" do
    field(:name, :string)
    has_many(:posts, NOne.Post)
  end
end

defmodule NOne.Post do
  @moduledoc false

  use Ecto.Schema

  schema "posts" do
    field(:title, :string)
    belongs_to(:author, NOne.Author)
  end
end
