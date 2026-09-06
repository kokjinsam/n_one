defmodule EctoEcho.FormatterFixtureTest do
  use EctoEcho.Case, async: false

  test "formatter coexists with CLI output and gives stable async suite results" do
    first = run_fixture()
    second = run_fixture()

    assert first =~ "Result: 2 passed"
    assert first =~ "EctoEcho: 2 active finding(s) · 0 suppressed · 2 observed operation(s) · 0 observation failure(s)"
    assert first =~ "EctoEcho.FormatterRegisteredFixtureTest"
    assert first =~ "Test: unavailable"
    assert summary(first) == summary(second)
  end

  test "a surviving operation from run A is not counted in real run B" do
    {output, 0} =
      System.cmd("mix", ["run", "fixtures/ex_unit_two_runs.exs"],
        stderr_to_stdout: true,
        env: %{"MIX_ENV" => "test", "ECTO_ECHO_POSTGRES_URL" => nil, "HEX_API_KEY" => nil}
      )

    [run_a, run_b] = ~r/EctoEcho:.*observed operation\(s\).*/ |> Regex.scan(output) |> List.flatten()
    assert run_a =~ "0 active finding(s) · 0 suppressed · 0 observed operation(s)"
    assert run_b =~ "1 active finding(s) · 0 suppressed · 1 observed operation(s)"
    assert output =~ "run B operation"
    refute output =~ "Operation: \"run A operation\""
  end

  test "formatter sorting uses stable active and suppressed finding content" do
    previous = Application.get_env(:ecto_echo, :ex_unit_verbose)
    on_exit(fn -> restore_env(:ex_unit_verbose, previous) end)
    Application.put_env(:ecto_echo, :ex_unit_verbose, true)

    other_pid = spawn(fn -> :ok end)
    test = %{module: __MODULE__, name: :same, file: "same.exs", line: 10, pid: self()}
    same_test = %{test | pid: other_pid}

    reports = fn ->
      [
        report(test, finding(2), suppressed_finding("Reason Z")),
        report(same_test, finding(3), suppressed_finding("Reason A")),
        report(test, finding(4), suppressed_finding("Equal active Z")),
        report(same_test, finding(4), suppressed_finding("Equal active A")),
        report(nil, finding(5), suppressed_finding("Unavailable Z")),
        report(nil, finding(6), suppressed_finding("Unavailable A"))
      ]
    end

    forward = render(reports)
    reverse = render(fn -> Enum.reverse(reports.()) end)

    expected_counts =
      "EctoEcho: 6 active finding(s) · 6 suppressed · 6 observed operation(s) · 0 observation failure(s)"

    assert forward =~ expected_counts
    assert reverse =~ expected_counts

    assert forward =~ "Suppression: Reason Z"
    assert forward =~ "Suppression: Reason A"
    assert forward =~ "Suppression: Equal active Z"
    assert forward =~ "Suppression: Equal active A"
    assert forward =~ "Suppression: Unavailable Z"
    assert forward =~ "Suppression: Unavailable A"
    assert forward == reverse
  end

  defp run_fixture do
    {output, 0} =
      System.cmd("mix", ["test", "fixtures/ex_unit_suite.exs", "--seed", "0"],
        stderr_to_stdout: true,
        env: %{"ECTO_ECHO_POSTGRES_URL" => nil, "HEX_API_KEY" => nil}
      )

    output
  end

  defp summary(output) do
    [_before, summary] = String.split(output, "EctoEcho:", parts: 2)
    "EctoEcho:" <> summary
  end

  defp render(build_reports) do
    ExUnit.CaptureIO.capture_io(fn ->
      {:ok, formatter} = EctoEcho.ExUnit.Formatter.start_link([])
      GenServer.cast(formatter, {:suite_started, []})
      :sys.get_state(formatter)

      Enum.each(build_reports.(), fn report ->
        send(formatter, {:ecto_echo, [:ecto_echo, :operation, :stop], %{}, %{report: report}})
      end)

      :sys.get_state(formatter)
      GenServer.cast(formatter, {:suite_finished, %{}})
      :sys.get_state(formatter)
      GenServer.stop(formatter)
    end)
  end

  defp report(test, finding, suppressed) do
    %EctoEcho.Report{
      operation: :same,
      query_count: 4,
      findings: [finding],
      suppressed_findings: [suppressed],
      started_at: System.monotonic_time(),
      finished_at: System.monotonic_time(),
      test: test
    }
  end

  defp finding(occurrences) do
    %EctoEcho.Finding{
      id: "EE-SAME",
      repo: EctoEcho.IntegrationRepo,
      source: "same",
      fingerprint: "SELECT ?",
      occurrences: occurrences,
      unique_param_sets: occurrences,
      parameter_pattern: :varied,
      total_time: occurrences,
      timed_occurrences: occurrences
    }
  end

  defp suppressed_finding(reason), do: %{finding(2) | suppression_reason: reason}

  defp restore_env(key, nil), do: Application.delete_env(:ecto_echo, key)
  defp restore_env(key, value), do: Application.put_env(:ecto_echo, key, value)
end
