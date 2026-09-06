defmodule EctoEcho.Config do
  @moduledoc false

  @operation_options ~w(max_occurrences exclude_sources exclude_queries application_modules suppressor)a
  @application_options [:enabled, :repos, :logger, :ex_unit_verbose | @operation_options]
  @removed_options ~w(mode max_repeats include ignore telemetry_events commands on_violation min_parameter_variants ignore_sources ignore_queries)a

  defstruct max_occurrences: 3,
            exclude_sources: [],
            exclude_queries: [],
            application_modules: [],
            suppressor: nil

  @type t :: %__MODULE__{
          max_occurrences: pos_integer(),
          exclude_sources: [String.t() | nil],
          exclude_queries: [String.t() | Regex.t()],
          application_modules: [module()],
          suppressor: module() | nil
        }

  def new(opts \\ []) do
    validate_application_env!()
    validate_keyword!(opts)
    reject_unknown!(opts, @operation_options, "EctoEcho operation")
    defaults = Application.get_all_env(:ecto_echo)

    %__MODULE__{
      max_occurrences: positive_integer!(value(opts, defaults, :max_occurrences, 3), :max_occurrences),
      exclude_sources: sources!(value(opts, defaults, :exclude_sources, [])),
      exclude_queries: queries!(value(opts, defaults, :exclude_queries, [])),
      application_modules: modules!(value(opts, defaults, :application_modules, [])),
      suppressor: suppressor!(value(opts, defaults, :suppressor, nil))
    }
  end

  def validate_application_env! do
    env = Application.get_all_env(:ecto_echo)
    removed = env |> Keyword.keys() |> Enum.filter(&(&1 in @removed_options))
    if removed != [], do: raise(ArgumentError, "removed EctoEcho configuration key(s): #{inspect(removed)}")

    unknown = env |> Keyword.keys() |> Enum.reject(&(&1 in @application_options or repo_config_key?(&1)))
    if unknown != [], do: raise(ArgumentError, "unknown EctoEcho configuration key(s): #{inspect(unknown)}")

    boolean!(Keyword.get(env, :enabled, true), :enabled)
    boolean!(Keyword.get(env, :logger, true), :logger)
    boolean!(Keyword.get(env, :ex_unit_verbose, false), :ex_unit_verbose)
    repos!(Keyword.get(env, :repos, []))
    validate_defaults!(env)
    :ok
  end

  def enabled?, do: Application.get_env(:ecto_echo, :enabled, true)
  def logger?, do: Application.get_env(:ecto_echo, :logger, true)
  def ex_unit_verbose?, do: Application.get_env(:ecto_echo, :ex_unit_verbose, false)

  def telemetry_events do
    :ecto_echo |> Application.get_env(:repos, []) |> Enum.map(&repo_event!/1) |> Enum.uniq()
  end

  def excluded?(%__MODULE__{} = config, source, query) do
    source in config.exclude_sources or
      Enum.any?(config.exclude_queries, fn
        %Regex{} = regex -> Regex.match?(regex, query)
        exact -> query == exact
      end)
  end

  defp validate_defaults!(env) do
    positive_integer!(Keyword.get(env, :max_occurrences, 3), :max_occurrences)
    sources!(Keyword.get(env, :exclude_sources, []))
    queries!(Keyword.get(env, :exclude_queries, []))
    modules!(Keyword.get(env, :application_modules, []))
    suppressor!(Keyword.get(env, :suppressor))
  end

  defp repo_event!(repo) when is_atom(repo) do
    prefix = if Code.ensure_loaded?(repo) and function_exported?(repo, :config, 0), do: repo.config()[:telemetry_prefix]

    if is_list(prefix) and prefix != [] and Enum.all?(prefix, &is_atom/1) do
      Enum.concat(prefix, [:query])
    else
      raise ArgumentError, "configured Repo #{inspect(repo)} must expose a non-empty atom telemetry prefix"
    end
  end

  defp repo_event!(repo), do: raise(ArgumentError, "expected :repos to contain modules, got: #{inspect(repo)}")
  defp value(opts, defaults, key, fallback), do: Keyword.get(opts, key, Keyword.get(defaults, key, fallback))

  defp validate_keyword!(opts) when is_list(opts),
    do: if(Keyword.keyword?(opts), do: :ok, else: raise(ArgumentError, "expected options to be a keyword list"))

  defp validate_keyword!(opts), do: raise(ArgumentError, "expected options to be a keyword list, got: #{inspect(opts)}")

  defp reject_unknown!(opts, allowed, label) do
    case Keyword.keys(opts) -- allowed do
      [] -> :ok
      keys -> raise ArgumentError, "unknown #{label} option(s): #{inspect(keys)}"
    end
  end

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

  defp modules!(values) when is_list(values) do
    if Enum.all?(values, &(is_atom(&1) and &1 not in [nil, true, false])),
      do: values,
      else: raise(ArgumentError, "expected :application_modules to contain modules")
  end

  defp modules!(value), do: raise(ArgumentError, "expected :application_modules to be a list, got: #{inspect(value)}")
  defp repos!(values) when is_list(values), do: Enum.each(values, &repo_event!/1)
  defp repos!(value), do: raise(ArgumentError, "expected :repos to be a list, got: #{inspect(value)}")
  defp suppressor!(nil), do: nil
  defp suppressor!(module) when is_atom(module), do: module
  defp suppressor!(value), do: raise(ArgumentError, "expected :suppressor to be a module or nil, got: #{inspect(value)}")
  defp repo_config_key?(key), do: is_atom(key) and key |> Atom.to_string() |> String.starts_with?("Elixir.")
end
