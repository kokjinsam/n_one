defmodule EctoEcho.Case do
  @moduledoc false
  use ExUnit.CaseTemplate

  using do
    quote do
      :ok
    end
  end

  setup context do
    EctoEcho.ExUnit.register_test(context)
    :ok
  end
end
