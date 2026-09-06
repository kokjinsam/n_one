defmodule EctoEcho.ExUnitAttributionTest do
  use EctoEcho.Case

  @event [:ecto_echo_test, :repo, :query]

  test "automatic reports retain direct test identity" do
    report = observe_report(fn -> repeat() end)
    assert report.test.module == __MODULE__
    assert report.test.name == :"test automatic reports retain direct test identity"
    assert report.test.pid == self()
  end

  test "bounded caller ancestry attributes child-process operations without propagating queries" do
    parent = self()

    fn ->
      report = observe_report(fn -> repeat() end)
      send(parent, {:child_report, report})
    end
    |> Task.async()
    |> Task.await()

    assert_receive {:child_report, report}
    assert report.test.module == __MODULE__
    assert report.query_count == 2

    {_result, parent_report} =
      EctoEcho.collect(:parent, [max_occurrences: 1], fn -> fn -> repeat() end |> Task.async() |> Task.await() end)

    assert parent_report.query_count == 0
  end

  test "remote and terminated ancestry are skipped while a valid local candidate remains usable" do
    parent = self()
    dead = spawn(fn -> :ok end)
    monitor = Process.monitor(dead)
    assert_receive {:DOWN, ^monitor, :process, ^dead, :normal}
    remote = remote_pid()

    worker =
      spawn(fn ->
        Process.put(:"$callers", [remote, dead, parent])
        report = observe_report(fn -> repeat() end)
        send(parent, {:mixed_ancestry_report, report})
      end)

    worker_monitor = Process.monitor(worker)
    assert_receive {:mixed_ancestry_report, report}
    assert report.test.module == __MODULE__
    assert report.test.pid == self()
    assert_receive {:DOWN, ^worker_monitor, :process, ^worker, :normal}
  end

  test "remote and terminated ancestry give unavailable attribution without stopping work" do
    parent = self()
    dead = spawn(fn -> :ok end)
    monitor = Process.monitor(dead)
    assert_receive {:DOWN, ^monitor, :process, ^dead, :normal}
    remote = remote_pid()

    worker =
      spawn(fn ->
        Process.put(:"$callers", [remote, dead])
        Process.put(:runs, 0)

        report =
          observe_report(fn ->
            Process.put(:runs, Process.get(:runs) + 1)
            repeat()
          end)

        send(parent, {:unavailable_ancestry_report, report, Process.get(:runs)})
      end)

    worker_monitor = Process.monitor(worker)
    assert_receive {:unavailable_ancestry_report, %{test: nil}, 1}
    assert_receive {:DOWN, ^worker_monitor, :process, ^worker, :normal}
  end

  defp observe_report(fun) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ecto_echo, :operation, :stop], &__MODULE__.forward/4, self())

    try do
      EctoEcho.observe(:attributed, [max_occurrences: 1], fun)
      assert_receive {:report, report}
      report
    after
      :telemetry.detach(id)
    end
  end

  def forward(_event, _measurements, %{report: report}, pid), do: send(pid, {:report, report})

  defp remote_pid do
    :erlang.binary_to_term(<<131, 103, 100, 0, 16, "ecto_echo@remote", 0, 0, 0, 1, 0, 0, 0, 0, 0>>)
  end

  defp repeat do
    for id <- 1..2,
        do:
          :telemetry.execute(@event, %{}, %{
            repo: EctoEcho.IntegrationRepo,
            source: "posts",
            query: "SELECT * FROM posts WHERE id = $1",
            params: [id]
          })
  end
end
