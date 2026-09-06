defmodule NOne.Config do
  @moduledoc false

  @violation_actions ~w(off log raise telemetry)a
  @operation_options ~w(on_violation max_occurrences min_parameter_variants ignore_sources ignore_queries application_modules)a
  @removed_application_options ~w(mode max_repeats include ignore telemetry_events commands)a

  defstruct on_violation: :raise,
            max_occurrences: 3,
            min_parameter_variants: 1,
            ignore_sources: [],
            ignore_queries: [],
            application_modules: []

  @type violation_action :: :off | :log | :raise | :telemetry
  @type t :: %__MODULE__{
          on_violation: violation_action(),
          max_occurrences: pos_integer(),
          min_parameter_variants: pos_integer(),
          ignore_sources: [String.t() | nil],
          ignore_queries: [String.t() | Regex.t()],
          application_modules: [module()]
        }

  def new(opts \\ []) do
    validate_application_env!()
    validate_keyword_list!(opts)
    validate_options!(opts)
    defaults = Application.get_all_env(:n_one)
    on_violation = Keyword.get(opts, :on_violation, Keyword.get(defaults, :on_violation, :raise))

    max_occurrences =
      Keyword.get(opts, :max_occurrences, Keyword.get(defaults, :max_occurrences, 3))

    min_parameter_variants =
      Keyword.get(
        opts,
        :min_parameter_variants,
        Keyword.get(defaults, :min_parameter_variants, 1)
      )

    ignore_sources = Keyword.get(opts, :ignore_sources, Keyword.get(defaults, :ignore_sources, []))
    ignore_queries = Keyword.get(opts, :ignore_queries, Keyword.get(defaults, :ignore_queries, []))

    application_modules =
      Keyword.get(opts, :application_modules, Keyword.get(defaults, :application_modules, []))

    validate_on_violation!(on_violation)
    validate_max_occurrences!(max_occurrences)
    validate_min_parameter_variants!(min_parameter_variants)

    %__MODULE__{
      on_violation: on_violation,
      max_occurrences: max_occurrences,
      min_parameter_variants: min_parameter_variants,
      ignore_sources: validate_ignore_sources!(ignore_sources),
      ignore_queries: validate_ignore_queries!(ignore_queries),
      application_modules: validate_application_modules!(application_modules)
    }
  end

  def validate_application_env! do
    removed_options =
      Enum.filter(@removed_application_options, fn option ->
        Application.fetch_env(:n_one, option) != :error
      end)

    if removed_options != [] do
      raise ArgumentError,
            "removed v0.1 application option(s): #{inspect(removed_options)}; use the v0.2 configuration keys"
    end

    :ok
  end

  def enabled? do
    Application.get_env(:n_one, :enabled, true)
  end

  def off?(%__MODULE__{on_violation: :off}), do: true
  def off?(%__MODULE__{}), do: false

  def telemetry_events do
    validate_application_env!()

    if enabled?() do
      :n_one
      |> Application.get_env(:repos, [])
      |> repo_events()
      |> Enum.uniq()
      |> validate_telemetry_events!()
    else
      []
    end
  end

  def ignored?(%__MODULE__{} = config, source, query) do
    source in config.ignore_sources or
      Enum.any?(config.ignore_queries, fn
        %Regex{} = regex -> Regex.match?(regex, query)
        expected -> query == expected
      end)
  end

  defp repo_events(repos) do
    repos
    |> List.wrap()
    |> Enum.map(&repo_event!/1)
  end

  defp repo_event!(repo) do
    prefix = repo_telemetry_prefix(repo)

    if valid_telemetry_prefix?(prefix) do
      query_event(prefix)
    else
      raise ArgumentError,
            "expected configured repo #{inspect(repo)} to expose a non-empty telemetry prefix of atoms, got: #{inspect(prefix)}"
    end
  end

  defp query_event(prefix) do
    Enum.reverse([:query | Enum.reverse(prefix)])
  end

  defp repo_telemetry_prefix(repo) when is_atom(repo) do
    if Code.ensure_loaded?(repo) and function_exported?(repo, :config, 0) do
      repo.config()[:telemetry_prefix]
    end
  end

  defp repo_telemetry_prefix(_other), do: nil

  defp valid_telemetry_prefix?(prefix) do
    is_list(prefix) and prefix != [] and Enum.all?(prefix, &is_atom/1)
  end

  defp validate_keyword_list!(opts) do
    if Keyword.keyword?(opts) do
      :ok
    else
      raise ArgumentError, "expected options to be a keyword list, got: #{inspect(opts)}"
    end
  end

  defp validate_options!(opts) do
    unknown_options = Keyword.keys(opts) -- @operation_options

    if unknown_options != [] do
      raise ArgumentError, "unknown NOne option(s): #{inspect(unknown_options)}"
    end
  end

  defp validate_on_violation!(action) when action in @violation_actions, do: :ok

  defp validate_on_violation!(action) do
    raise ArgumentError,
          "expected :on_violation to be one of #{inspect(@violation_actions)}, got: #{inspect(action)}"
  end

  defp validate_max_occurrences!(max_occurrences) when is_integer(max_occurrences) and max_occurrences >= 1, do: :ok

  defp validate_max_occurrences!(max_occurrences) do
    raise ArgumentError,
          "expected :max_occurrences to be a positive integer, got: #{inspect(max_occurrences)}"
  end

  defp validate_min_parameter_variants!(minimum) when is_integer(minimum) and minimum >= 1, do: :ok

  defp validate_min_parameter_variants!(minimum) do
    raise ArgumentError,
          "expected :min_parameter_variants to be a positive integer, got: #{inspect(minimum)}"
  end

  defp validate_ignore_sources!(sources) when is_list(sources) do
    if Enum.all?(sources, &(is_binary(&1) or is_nil(&1))) do
      sources
    else
      raise ArgumentError,
            "expected :ignore_sources to contain only strings or nil, got: #{inspect(sources)}"
    end
  end

  defp validate_ignore_sources!(sources) do
    raise ArgumentError, "expected :ignore_sources to be a list, got: #{inspect(sources)}"
  end

  defp validate_ignore_queries!(queries) when is_list(queries) do
    if Enum.all?(queries, &(is_binary(&1) or is_struct(&1, Regex))) do
      queries
    else
      raise ArgumentError,
            "expected :ignore_queries to contain only strings or regexes, got: #{inspect(queries)}"
    end
  end

  defp validate_ignore_queries!(queries) do
    raise ArgumentError, "expected :ignore_queries to be a list, got: #{inspect(queries)}"
  end

  defp validate_application_modules!(modules) when is_list(modules) do
    if Enum.all?(modules, &(is_atom(&1) and &1 not in [nil, true, false])) do
      modules
    else
      raise ArgumentError,
            "expected :application_modules to contain only modules, got: #{inspect(modules)}"
    end
  end

  defp validate_application_modules!(modules) do
    raise ArgumentError, "expected :application_modules to be a list, got: #{inspect(modules)}"
  end

  defp validate_telemetry_events!(events) do
    if Enum.all?(events, &(is_list(&1) and &1 != [] and Enum.all?(&1, fn part -> is_atom(part) end))) do
      events
    else
      raise ArgumentError,
            "expected configured telemetry events to be non-empty lists of atoms, got: #{inspect(events)}"
    end
  end
end
