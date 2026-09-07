defmodule EctoEcho.ExUnit do
  @moduledoc "Test attribution support for the EctoEcho ExUnit formatter."
  @test_key {__MODULE__, :test}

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

  def current_test, do: Process.get(@test_key)
end

defmodule EctoEcho.ExUnit.Formatter do
  @moduledoc "An additive ExUnit formatter that prints one suite-level EctoEcho summary."
  use GenServer

  @event [:ecto_echo, :operation, :stop]

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl GenServer
  def init(_opts) do
    id = {__MODULE__, self(), make_ref()}
    :ok = :telemetry.attach(id, @event, &__MODULE__.handle_telemetry/4, self())
    {:ok, %{id: id, reports: [], operations: 0, suite_open: false, suite_started_at: nil}}
  end

  def handle_telemetry(event, measurements, metadata, formatter),
    do: send(formatter, {:ecto_echo, event, measurements, metadata})

  @impl GenServer
  def handle_cast({:suite_started, _opts}, state),
    do: {:noreply, %{state | reports: [], operations: 0, suite_open: true, suite_started_at: System.monotonic_time()}}

  def handle_cast({:suite_finished, _times}, state) do
    state |> format_summary() |> IO.write()
    {:noreply, %{state | reports: [], operations: 0, suite_open: false, suite_started_at: nil}}
  end

  def handle_cast(_event, state), do: {:noreply, state}

  @impl GenServer
  def handle_info({:ecto_echo, @event, _measurements, %{report: report}}, %{suite_open: true} = state) do
    if current_suite_report?(report, state) do
      reports =
        if report.findings == [] and report.suppressed_findings == [], do: state.reports, else: [report | state.reports]

      {:noreply, %{state | reports: reports, operations: state.operations + 1}}
    else
      {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state), do: :telemetry.detach(state.id)

  defp format_summary(state) do
    reports = Enum.sort_by(state.reports, &report_sort_key/1)
    active = Enum.flat_map(reports, &Enum.map(&1.findings, fn finding -> {&1, finding} end))
    suppressed = Enum.flat_map(reports, &Enum.map(&1.suppressed_findings, fn finding -> {&1, finding} end))

    header =
      "\nEctoEcho: #{length(active)} active finding(s) · #{length(suppressed)} suppressed · #{state.operations} observed operation(s)\n"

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
    {test_sort_key(report.test), to_string(report.operation), Enum.map(report.findings, &finding_sort_key/1),
     Enum.map(report.suppressed_findings, &finding_sort_key/1)}
  end

  defp finding_sort_key(finding),
    do:
      {finding.id, inspect(finding.repo), inspect(finding.source), finding.query, finding.occurrences,
       finding.parameter_pattern, call_site_sort_key(finding.call_site), finding.suppression_reason}

  defp call_site_sort_key(nil), do: nil
  defp call_site_sort_key(site), do: {inspect(site.module), site.function, site.arity, site.file, site.line}
end
