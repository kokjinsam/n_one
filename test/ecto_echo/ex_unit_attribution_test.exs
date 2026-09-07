defmodule EctoEcho.ExUnitAttributionTest do
  use EctoEcho.Case

  test "reports read only direct test registration" do
    report = observe_report()
    assert report.test.module == __MODULE__
    assert report.test.pid == self()
  end

  test "child-process reports are unattributed" do
    parent = self()
    fn -> send(parent, {:child_report, observe_report()}) end |> Task.async() |> Task.await()
    assert_receive {:child_report, %{test: nil, query_count: 0}}
  end

  defp observe_report do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ecto_echo, :operation, :stop], &__MODULE__.forward/4, self())
    EctoEcho.observe(:attributed, [], fn -> :ok end)
    assert_receive {:report, report}
    :telemetry.detach(id)
    report
  end

  def forward(_event, _measurements, %{report: report}, pid), do: send(pid, {:report, report})
end
