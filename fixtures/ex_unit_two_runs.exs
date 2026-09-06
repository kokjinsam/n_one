ExUnit.start(autorun: false, formatters: [ExUnit.CLIFormatter, EctoEcho.ExUnit.Formatter])

defmodule EctoEcho.FirstRunFixtureTest do
  use EctoEcho.Case, async: false

  test "leaves one operation open in a surviving worker" do
    test_process = self()

    worker =
      spawn(fn ->
        try do
          reply_to = EctoEcho.observe("run A operation", [max_occurrences: 1], fn ->
            send(test_process, {:opened, self()})
            repeat("run-a")

            receive do
              {:finish, reply_to} ->
                send(reply_to, :finishing)
                reply_to
            end
          end)

          formatter =
            [:ecto_echo, :operation, :stop]
            |> :telemetry.list_handlers()
            |> Enum.find_value(fn
              %{id: {EctoEcho.ExUnit.Formatter, pid, _reference}} when is_pid(pid) -> pid
              _handler -> nil
            end)

          :sys.get_state(formatter)
          send(reply_to, :old_operation_finished)
        catch
          kind, reason -> send(Process.whereis(EctoEcho.TwoRunCoordinator), {:worker_failed, kind, reason, __STACKTRACE__})
        end
      end)

    assert_receive {:opened, ^worker}, 1_000
    :persistent_term.put({__MODULE__, :worker}, worker)
  end

  defp repeat(source) do
    for id <- 1..2,
        do:
          :telemetry.execute([:ecto_echo_test, :repo, :query], %{}, %{
            repo: EctoEcho.IntegrationRepo,
            source: source,
            query: "SELECT * FROM fixtures WHERE id = $1",
            params: [id]
          })
  end
end

Process.register(self(), EctoEcho.TwoRunCoordinator)
IO.puts("RUN A")
ExUnit.run()

defmodule EctoEcho.SecondRunFixtureTest do
  use EctoEcho.Case, async: false

  test "finishes the old operation and completes a current operation" do
    worker = :persistent_term.get({EctoEcho.FirstRunFixtureTest, :worker})
    send(worker, {:finish, self()})
    assert_receive :finishing

    EctoEcho.observe("run B operation", [max_occurrences: 1], fn ->
      for id <- 1..2,
          do:
            :telemetry.execute([:ecto_echo_test, :repo, :query], %{}, %{
              repo: EctoEcho.IntegrationRepo,
              source: "run-b",
              query: "SELECT * FROM fixtures WHERE id = $1",
              params: [id]
            })
    end)

    assert_receive :old_operation_finished
  end
end

IO.puts("RUN B")
ExUnit.run()
