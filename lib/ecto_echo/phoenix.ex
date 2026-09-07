if Code.ensure_loaded?(Plug.Conn) do
  defmodule EctoEcho.Phoenix do
    @moduledoc """
    Observes a Phoenix request and finishes before response transmission.

    Configure `router: MyAppWeb.Router` for stable route patterns. Reaching
    `before_send`, including for an error response, completes the operation.
    """

    @behaviour Plug

    import Plug.Conn

    @compile {:no_warn_undefined, {Phoenix.Router, :route_info, 4}}

    @impl Plug
    def init(opts) do
      {router, detector_opts} = Keyword.pop(opts, :router)
      %{router: router, detector_opts: detector_opts}
    end

    @impl Plug
    def call(conn, %{router: router, detector_opts: opts}) do
      safe(fn -> EctoEcho.Operation.discard(:phoenix) end)

      case open(operation_name(conn, router), opts) do
        nil -> conn
        id -> register_before_send(conn, &finish(&1, id))
      end
    end

    defp open(operation, opts) do
      with true <- EctoEcho.Config.enabled?(),
           {:ok, config} <- EctoEcho.Config.operation(opts) do
        EctoEcho.Operation.open(operation, config, :phoenix)
      else
        _disabled -> nil
      end
    catch
      _kind, _reason -> nil
    end

    defp finish(conn, id) do
      safe(fn ->
        with {:ok, report} <- EctoEcho.Operation.finish(id) do
          EctoEcho.Reporter.publish(report)
        end
      end)

      conn
    end

    defp safe(fun) do
      fun.()
    catch
      _kind, _reason -> :ok
    end

    defp operation_name(conn, nil), do: "#{conn.method} route unavailable"

    defp operation_name(conn, router) do
      case Phoenix.Router.route_info(router, conn.method, conn.request_path, conn.host) do
        %{route: route} when is_binary(route) -> "#{conn.method} #{route}"
        _route_info -> "#{conn.method} route unavailable"
      end
    rescue
      _error -> "#{conn.method} route unavailable"
    catch
      _kind, _reason -> "#{conn.method} route unavailable"
    end
  end
end
