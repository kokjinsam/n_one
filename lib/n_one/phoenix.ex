defmodule NOne.Phoenix do
  @moduledoc """
  Observes one Phoenix request as a process-local NOne operation.

  Place this plug immediately before the router in the endpoint:

      plug NOne.Phoenix
      plug MyAppWeb.Router

  The operation finishes in a `before_send` callback, before the response is
  transmitted. With the default `:raise` policy, repeated queries raise
  `NOne.Violation` instead of sending a successful response.

  Phoenix router exceptions cancel the operation before error rendering, so an
  existing controller or router exception is never replaced by an NOne
  violation.
  """

  alias NOne.OperationStack

  if Code.ensure_loaded?(Plug.Conn) do
    @behaviour Plug

    import Plug.Conn

    alias NOne.Config
    alias NOne.Instrumentation

    @impl Plug
    def init(opts), do: opts

    @impl Plug
    def call(conn, opts) do
      if Config.enabled?() do
        instrument(conn, Config.new(opts))
      else
        conn
      end
    end

    defp instrument(conn, %Config{} = config) do
      if Config.off?(config) do
        conn
      else
        observation_token = Instrumentation.observation_token!()
        operation_id = conn |> operation_name() |> OperationStack.open(config, :phoenix)

        register_before_send(conn, fn conn ->
          finish_response(conn, operation_id, observation_token, config)
        end)
      end
    end

    defp finish_response(conn, operation_id, observation_token, config) do
      case OperationStack.finish_if_open(operation_id) do
        {:ok, report} -> enforce_response(conn, report, observation_token, config)
        :closed -> conn
      end
    end

    defp enforce_response(conn, report, observation_token, config) do
      Instrumentation.ensure_observation!(observation_token)
      NOne.enforce!(report, config)
      conn
    end

    defp operation_name(conn), do: "#{conn.method} #{conn.request_path}"
  end
end
