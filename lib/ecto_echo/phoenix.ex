if Code.ensure_loaded?(Plug.Conn) do
  defmodule EctoEcho.Phoenix do
    @moduledoc """
    Observes a Phoenix request and finishes before response transmission.

    Configure `router: MyAppWeb.Router` for stable route patterns. Without a
    resolvable route, the operation is named `METHOD route unavailable`.
    """

    @behaviour Plug

    import Plug.Conn

    alias EctoEcho.Config
    alias EctoEcho.Instrumentation
    alias EctoEcho.Operation
    alias EctoEcho.Reporter

    @compile {:no_warn_undefined, {Phoenix.Router, :route_info, 4}}
    @impl Plug
    def init(opts) do
      {router, detector_opts} = Keyword.pop(opts, :router)
      %{router: router, detector_opts: detector_opts}
    end

    @impl Plug
    def call(conn, %{router: router, detector_opts: opts}) do
      if Config.enabled?() do
        instrument(conn, router, opts)
      else
        conn
      end
    end

    defp instrument(conn, router, opts) do
      config = Config.new(opts)
      operation = operation_name(conn, router)

      case Instrumentation.observation_token() do
        {:ok, token} ->
          id = Operation.open(operation, config, :phoenix)
          register_before_send(conn, &finish(&1, id, token, operation))

        :unavailable ->
          safe_diagnostic(fn -> Reporter.diagnostic_failure(operation, :instrumentation_unavailable_at_start) end)
          conn
      end
    end

    defp finish(conn, id, token, operation) do
      safe_finish(id, token, operation)
      conn
    end

    defp safe_finish(id, token, operation) do
      case Operation.finish_if_open(id) do
        {:completed, report, diagnostics} ->
          publish_completion(token, operation, report, diagnostics)

        :closed ->
          :ok
      end
    catch
      kind, reason ->
        diagnostic = {:reporting_failed, diagnostic_message(kind, reason)}
        safe_diagnostic(fn -> Reporter.diagnostic_failure(operation, diagnostic) end)
    end

    defp publish_completion(token, operation, report, diagnostics) do
      case Instrumentation.ensure_observation(token) do
        :ok ->
          Enum.each(diagnostics, &publish_diagnostic(operation, &1))
          Reporter.publish(report)

        :unavailable ->
          publish_diagnostic(operation, :instrumentation_changed)
      end
    end

    defp publish_diagnostic(operation, diagnostic),
      do: safe_diagnostic(fn -> Reporter.diagnostic_failure(operation, diagnostic) end)

    defp safe_diagnostic(fun) do
      fun.()
    catch
      _kind, _reason -> :ok
    end

    defp diagnostic_message(:error, error) do
      if is_exception(error), do: Exception.message(error), else: inspect(error)
    end

    defp diagnostic_message(kind, reason), do: "#{kind}: #{inspect(reason)}"

    defp operation_name(conn, nil), do: "#{conn.method} route unavailable"

    defp operation_name(conn, router) do
      case route_info(router, conn.method, conn.request_path, conn.host) do
        %{route: route} when is_binary(route) -> "#{conn.method} #{route}"
        _route_info -> "#{conn.method} route unavailable"
      end
    rescue
      _error -> "#{conn.method} route unavailable"
    end

    defp route_info(router, method, path, host), do: Phoenix.Router.route_info(router, method, path, host)
  end
end
