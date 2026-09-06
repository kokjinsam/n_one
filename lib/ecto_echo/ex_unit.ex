defmodule EctoEcho.ExUnit do
  @moduledoc "Test attribution support for the EctoEcho ExUnit formatter."
  @test_key {__MODULE__, :test}
  @ancestry_limit 16

  @doc "Registers the current ExUnit test process. Call this from a shared setup hook."
  def register_test(context) when is_map(context) do
    test = %{
      pid: Map.get(context, :test_pid, self()),
      module: Map.fetch!(context, :module),
      name: Map.fetch!(context, :test),
      file: Map.fetch!(context, :file),
      line: Map.fetch!(context, :line)
    }

    Process.put(@test_key, test)
    :ok
  end

  def current_test do
    Process.get(@test_key) || find_test(related_pids(), MapSet.new(), @ancestry_limit)
  end

  defp related_pids do
    dictionary_links(Process.get())
  end

  defp find_test(_pids, _seen, 0), do: nil
  defp find_test([], _seen, _remaining), do: nil

  defp find_test([pid | rest], seen, remaining) when is_pid(pid) do
    if MapSet.member?(seen, pid) do
      find_test(rest, seen, remaining)
    else
      seen = MapSet.put(seen, pid)

      case registered_test(pid) do
        {:ok, test} ->
          test

        {:next, next} ->
          find_test(rest ++ next, seen, remaining - 1)

        :gone ->
          find_test(rest, seen, remaining - 1)
      end
    end
  end

  defp find_test([_other | rest], seen, remaining), do: find_test(rest, seen, remaining - 1)

  defp registered_test(pid) do
    if node(pid) == node(), do: local_registered_test(pid), else: :gone
  end

  defp local_registered_test(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dictionary} ->
        case List.keyfind(dictionary, @test_key, 0) do
          {@test_key, test} -> {:ok, test}
          nil -> {:next, dictionary_links(dictionary)}
        end

      nil ->
        :gone
    end
  rescue
    ArgumentError -> :gone
  end

  defp dictionary_links(dictionary) do
    callers = dictionary |> Keyword.get(:"$callers") |> List.wrap()
    ancestors = dictionary |> Keyword.get(:"$ancestors") |> List.wrap()
    callers ++ ancestors
  end
end

defmodule EctoEcho.ExUnit.Formatter do
  @moduledoc "An additive ExUnit formatter that prints one suite-level EctoEcho summary."
  use GenServer

  @events [[:ecto_echo, :operation, :stop], [:ecto_echo, :operation, :aborted], [:ecto_echo, :diagnostic, :failure]]

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl GenServer
  def init(_opts) do
    id = {__MODULE__, self(), make_ref()}
    :ok = :telemetry.attach_many(id, @events, &__MODULE__.handle_telemetry/4, self())
    {:ok, %{id: id, reports: [], failures: [], aborted: 0, operations: 0, suite_open: false, suite_started_at: nil}}
  end

  def handle_telemetry(event, measurements, metadata, formatter) do
    send(formatter, {:ecto_echo, event, measurements, metadata})
  end

  @impl GenServer
  def handle_cast({:suite_started, _opts}, state),
    do:
      {:noreply,
       %{
         state
         | reports: [],
           failures: [],
           aborted: 0,
           operations: 0,
           suite_open: true,
           suite_started_at: System.monotonic_time()
       }}

  def handle_cast({:suite_finished, _times}, state) do
    state |> format_summary() |> IO.write()
    {:noreply, close_suite(state)}
  end

  def handle_cast(_event, state), do: {:noreply, state}

  @impl GenServer
  def handle_info(
        {:ecto_echo, [:ecto_echo, :operation, :stop], _measurements, %{report: report}},
        %{suite_open: true} = state
      ) do
    if current_suite_report?(report, state) do
      reports =
        if report.findings == [] and report.suppressed_findings == [], do: state.reports, else: [report | state.reports]

      {:noreply, %{state | reports: reports, operations: state.operations + 1}}
    else
      {:noreply, state}
    end
  end

  def handle_info(
        {:ecto_echo, [:ecto_echo, :diagnostic, :failure] = event, _measurements, metadata},
        %{suite_open: true} = state
      ), do: {:noreply, %{state | failures: [{event, metadata} | state.failures]}}

  def handle_info(
        {:ecto_echo, [:ecto_echo, :operation, :aborted], _measurements, _metadata},
        %{suite_open: true} = state
      ), do: {:noreply, %{state | aborted: state.aborted + 1}}

  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state), do: :telemetry.detach(state.id)

  defp format_summary(state) do
    reports = Enum.sort_by(state.reports, &report_sort_key/1)
    active = Enum.flat_map(reports, &Enum.map(&1.findings, fn finding -> {&1, finding} end))
    suppressed = Enum.flat_map(reports, &Enum.map(&1.suppressed_findings, fn finding -> {&1, finding} end))

    header =
      "\nEctoEcho: #{length(active)} active finding(s) · #{length(suppressed)} suppressed · #{state.operations} observed operation(s) · #{length(state.failures)} observation failure(s) · #{state.aborted} aborted operation(s)\n"

    details = Enum.map_join(active, "\n\n", &format_entry/1)

    suppressed_details =
      if EctoEcho.Config.ex_unit_verbose?(), do: Enum.map_join(suppressed, "\n\n", &format_suppressed/1), else: ""

    guidance =
      if active == [],
        do: "",
        else:
          "\nThese findings are diagnostic and do not fail the test suite. Fix unintended repetition or add a narrow suppression with a reason.\n"

    Enum.join([header, details, suppressed_details, guidance])
  end

  defp close_suite(state),
    do: %{state | reports: [], failures: [], aborted: 0, operations: 0, suite_open: false, suite_started_at: nil}

  defp format_entry({report, finding}),
    do:
      format_test(report.test) <>
        "\n  Operation: #{inspect(report.operation)}\n" <> indent(EctoEcho.Text.format_finding(finding))

  defp format_suppressed({report, finding}),
    do: format_entry({report, finding}) <> "\n  Suppression: #{finding.suppression_reason}"

  defp format_test(nil), do: "  Test: unavailable"
  defp format_test(test), do: "  Test: #{inspect(test.module)} #{inspect(test.name)} at #{test.file}:#{test.line}"
  defp indent(text), do: text |> String.split("\n") |> Enum.map_join("\n", &("  " <> &1))
  defp test_sort_key(nil), do: {"", 0, ""}
  defp test_sort_key(test), do: {test.file, test.line, inspect(test.name)}

  defp current_suite_report?(%{started_at: started_at}, %{suite_started_at: suite_started_at}),
    do: is_integer(started_at) and started_at >= suite_started_at

  defp report_sort_key(report) do
    {
      test_sort_key(report.test),
      to_string(report.operation),
      Enum.map(report.findings, &finding_sort_key/1),
      Enum.map(report.suppressed_findings, &finding_sort_key/1)
    }
  end

  defp finding_sort_key(finding) do
    {
      finding.id,
      inspect(finding.repo),
      inspect(finding.source),
      finding.fingerprint,
      finding.occurrences,
      finding.unique_param_sets,
      finding.parameter_pattern,
      Enum.map(finding.call_sites, &call_site_sort_key/1),
      finding.other_call_site_occurrences,
      finding.unknown_call_site_occurrences,
      finding.total_time,
      finding.timed_occurrences,
      finding.suppression_reason
    }
  end

  defp call_site_sort_key(site),
    do: {inspect(site.module), site.function, site.arity, site.file, site.line, site.occurrences}
end
