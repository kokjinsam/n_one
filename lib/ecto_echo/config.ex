defmodule EctoEcho.Config do
  @moduledoc false

  @key {__MODULE__, :snapshot}
  @application_options ~w(enabled repos max_occurrences exclude_sources exclude_queries suppressor logger ex_unit_verbose)a
  @operation_options [:max_occurrences]

  defstruct enabled: true,
            repos: [],
            max_occurrences: 3,
            exclude_sources: [],
            exclude_queries: [],
            suppressor: nil,
            logger: true,
            ex_unit_verbose: false,
            telemetry_events: []

  @type t :: %__MODULE__{
          enabled: boolean(),
          repos: [module()],
          max_occurrences: pos_integer(),
          exclude_sources: [String.t() | nil],
          exclude_queries: [String.t() | Regex.t()],
          suppressor: module() | nil,
          logger: boolean(),
          ex_unit_verbose: boolean(),
          telemetry_events: [[atom()]]
        }

  def load! do
    env = Application.get_all_env(:ecto_echo)
    unknown = env |> Keyword.keys() |> Enum.reject(&(&1 in @application_options or module_config_key?(&1)))
    if unknown != [], do: raise(ArgumentError, "unknown EctoEcho configuration key(s): #{inspect(unknown)}")
    repos = repos!(Keyword.get(env, :repos, []))

    config = %__MODULE__{
      enabled: boolean!(Keyword.get(env, :enabled, true), :enabled),
      repos: repos,
      max_occurrences: positive_integer!(Keyword.get(env, :max_occurrences, 3), :max_occurrences),
      exclude_sources: sources!(Keyword.get(env, :exclude_sources, [])),
      exclude_queries: queries!(Keyword.get(env, :exclude_queries, [])),
      suppressor: suppressor!(Keyword.get(env, :suppressor)),
      logger: boolean!(Keyword.get(env, :logger, true), :logger),
      ex_unit_verbose: boolean!(Keyword.get(env, :ex_unit_verbose, false), :ex_unit_verbose),
      telemetry_events: repos |> Enum.map(&repo_event!/1) |> Enum.uniq()
    }

    :persistent_term.put(@key, config)
    config
  end

  def snapshot, do: :persistent_term.get(@key)

  def operation(opts) do
    with :ok <- keyword(opts),
         :ok <- known_options(opts),
         {:ok, max_occurrences} <- positive_integer(Keyword.get(opts, :max_occurrences, snapshot().max_occurrences)) do
      {:ok, %{snapshot() | max_occurrences: max_occurrences}}
    else
      _invalid -> :error
    end
  catch
    _kind, _reason -> :error
  end

  def enabled?, do: snapshot().enabled
  def logger?, do: snapshot().logger
  def ex_unit_verbose?, do: snapshot().ex_unit_verbose
  def telemetry_events, do: snapshot().telemetry_events

  def excluded?(%__MODULE__{} = config, source, query) do
    source in config.exclude_sources or
      Enum.any?(config.exclude_queries, fn
        %Regex{} = regex -> Regex.match?(regex, query)
        exact -> query == exact
      end)
  end

  defp keyword(opts) when is_list(opts), do: if(Keyword.keyword?(opts), do: :ok, else: :error)
  defp keyword(_opts), do: :error
  defp known_options(opts), do: if(Keyword.keys(opts) -- @operation_options == [], do: :ok, else: :error)
  defp positive_integer(value) when is_integer(value) and value > 0, do: {:ok, value}
  defp positive_integer(_value), do: :error
  defp positive_integer!(value, _key) when is_integer(value) and value > 0, do: value

  defp positive_integer!(value, key),
    do: raise(ArgumentError, "expected :#{key} to be a positive integer, got: #{inspect(value)}")

  defp boolean!(value, _key) when is_boolean(value), do: value
  defp boolean!(value, key), do: raise(ArgumentError, "expected :#{key} to be a boolean, got: #{inspect(value)}")

  defp sources!(values) when is_list(values) do
    if Enum.all?(values, &(is_binary(&1) or is_nil(&1))),
      do: values,
      else: raise(ArgumentError, "expected :exclude_sources to contain strings or nil")
  end

  defp sources!(value), do: raise(ArgumentError, "expected :exclude_sources to be a list, got: #{inspect(value)}")

  defp queries!(values) when is_list(values) do
    if Enum.all?(values, &(is_binary(&1) or is_struct(&1, Regex))),
      do: values,
      else: raise(ArgumentError, "expected :exclude_queries to contain strings or regexes")
  end

  defp queries!(value), do: raise(ArgumentError, "expected :exclude_queries to be a list, got: #{inspect(value)}")
  defp repos!(values) when is_list(values), do: Enum.map(values, &repo!/1)
  defp repos!(value), do: raise(ArgumentError, "expected :repos to be a list, got: #{inspect(value)}")
  defp repo!(repo) when is_atom(repo) and repo not in [nil, true, false], do: repo
  defp repo!(repo), do: raise(ArgumentError, "expected :repos to contain modules, got: #{inspect(repo)}")
  defp suppressor!(nil), do: nil
  defp suppressor!(module) when is_atom(module), do: module
  defp suppressor!(value), do: raise(ArgumentError, "expected :suppressor to be a module or nil, got: #{inspect(value)}")

  defp repo_event!(repo) do
    prefix = if Code.ensure_loaded?(repo) and function_exported?(repo, :config, 0), do: repo.config()[:telemetry_prefix]

    if is_list(prefix) and prefix != [] and Enum.all?(prefix, &is_atom/1) do
      Enum.concat(prefix, [:query])
    else
      raise ArgumentError, "configured Repo #{inspect(repo)} must expose a non-empty atom telemetry prefix"
    end
  end

  defp module_config_key?(key), do: is_atom(key) and key |> Atom.to_string() |> String.starts_with?("Elixir.")
end
