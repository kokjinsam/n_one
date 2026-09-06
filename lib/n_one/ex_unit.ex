defmodule NOne.ExUnit do
  @moduledoc """
  ExUnit helpers for asserting that an operation did not repeat query fingerprints.

  The helper returns the wrapped block result and fails closed if observation
  itself fails.
  """

  @doc """
  Asserts that the wrapped operation does not exceed its occurrence limits.
  """
  defmacro assert_no_repeated_queries(operation, opts) do
    {block, opts} = Keyword.pop(opts, :do)
    build_assertion(operation, opts, block)
  end

  defmacro assert_no_repeated_queries(operation, opts, do: block) do
    build_assertion(operation, opts, block)
  end

  defp build_assertion(operation, opts, block) do
    quote do
      options =
        unquote(opts)
        |> Keyword.put_new(:max_occurrences, 1)
        |> Keyword.put_new(:min_parameter_variants, 1)

      {result, report} = NOne.collect(unquote(operation), options, fn -> unquote(block) end)

      if NOne.Report.indeterminate?(report) do
        report
        |> NOne.Report.observation_error_message()
        |> ExUnit.Assertions.flunk()
      end

      if NOne.Report.violation?(report) do
        report
        |> NOne.Report.message()
        |> ExUnit.Assertions.flunk()
      end

      result
    end
  end
end
