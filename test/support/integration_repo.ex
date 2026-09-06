defmodule EctoEcho.IntegrationRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :ecto_echo,
    adapter: Ecto.Adapters.SQLite3
end

defmodule EctoEcho.SharedPrefixRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :ecto_echo,
    adapter: Ecto.Adapters.SQLite3
end

defmodule EctoEcho.OtherPrefixRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :ecto_echo,
    adapter: Ecto.Adapters.SQLite3
end

defmodule EctoEcho.PostgresRepo do
  @moduledoc false

  use Ecto.Repo,
    otp_app: :ecto_echo,
    adapter: Ecto.Adapters.Postgres
end

defmodule EctoEcho.Author do
  @moduledoc false

  use Ecto.Schema

  schema "authors" do
    field(:name, :string)
    has_many(:posts, EctoEcho.Post)
  end
end

defmodule EctoEcho.Post do
  @moduledoc false

  use Ecto.Schema

  schema "posts" do
    field(:title, :string)
    belongs_to(:author, EctoEcho.Author)
  end
end
