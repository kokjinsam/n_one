defmodule EctoEcho.Query do
  @moduledoc false

  @enforce_keys [:fingerprint, :identity, :params]
  defstruct [:fingerprint, :identity, :params, :total_time, stacktrace: []]

  @type params :: {:known, non_neg_integer()} | :unknown
  @type t :: %__MODULE__{
          fingerprint: String.t(),
          identity: {:normalized | :original, String.t()},
          params: params(),
          total_time: non_neg_integer() | nil,
          stacktrace: Exception.stacktrace()
        }

  def prepare(query, measurements, metadata) when is_map(measurements) and is_map(metadata) do
    query = to_query(query)
    {identity_kind, fingerprint} = normalize(query)

    %__MODULE__{
      fingerprint: fingerprint,
      identity: {identity_kind, fingerprint},
      params: prepare_params(metadata),
      total_time: prepare_total_time(measurements),
      stacktrace: prepare_stacktrace(metadata)
    }
  end

  def normalize(query) when is_binary(query) do
    case scan(query, [], false) do
      {:ok, tokens} -> {:normalized, tokens |> trim_space() |> Enum.reverse() |> IO.iodata_to_binary()}
      :error -> {:original, query}
    end
  end

  def normalize(other), do: {:original, inspect(other)}

  defp scan(<<>>, tokens, _identifier_before?), do: {:ok, tokens}

  defp scan(<<character, rest::binary>>, tokens, _identifier_before?) when character in [9, 10, 11, 12, 13, 32] do
    scan_whitespace(rest, put_space(tokens))
  end

  defp scan(<<"--", rest::binary>>, tokens, _identifier_before?) do
    {comment, rest} = take_line_comment(rest, "--")
    scan_after_line_comment(rest, [comment | tokens])
  end

  defp scan(<<"/*", rest::binary>>, tokens, _identifier_before?) do
    case take_block_comment(rest, "/*") do
      {:ok, comment, rest} -> scan(rest, [comment | tokens], false)
      :error -> :error
    end
  end

  defp scan(<<prefix, "'", _rest::binary>>, _tokens, false) when prefix in [?E, ?e], do: :error

  defp scan(<<"'", rest::binary>>, tokens, _identifier_before?) do
    case take_quoted(rest, "'", "''", "'") do
      {:ok, _literal, rest} -> scan(rest, ["?" | tokens], false)
      :error -> :error
    end
  end

  defp scan(<<"\"", rest::binary>>, tokens, _identifier_before?) do
    case take_quoted(rest, "\"", "\"\"", "\"") do
      {:ok, identifier, rest} -> scan(rest, [identifier | tokens], true)
      :error -> :error
    end
  end

  defp scan(<<"`", rest::binary>>, tokens, _identifier_before?) do
    case take_quoted(rest, "`", "``", "`") do
      {:ok, identifier, rest} -> scan(rest, [identifier | tokens], true)
      :error -> :error
    end
  end

  defp scan(<<"[", rest::binary>>, tokens, _identifier_before?) do
    case take_quoted(rest, "]", "]]", "[") do
      {:ok, identifier, rest} -> scan(rest, [identifier | tokens], true)
      :error -> :error
    end
  end

  defp scan(<<"$", _rest::binary>> = query, tokens, true), do: scan_one(query, tokens, true)

  defp scan(<<"$", _rest::binary>> = query, tokens, false) do
    case Regex.run(~r/^\$(?:[A-Za-z_][A-Za-z0-9_]*)?\$/, query) do
      [delimiter] -> normalize_dollar_quoted(query, delimiter, tokens)
      nil -> normalize_placeholder(query, tokens)
    end
  end

  defp scan(<<character, _rest::binary>> = query, tokens, identifier_before?) when character in ?0..?9 do
    [number] = Regex.run(~r/^\d+(?:\.\d+)?(?:[eE][+-]?\d+)?/, query)
    rest = binary_part(query, byte_size(number), byte_size(query) - byte_size(number))

    if not identifier_before? and not identifier_start?(rest) do
      scan(rest, ["?" | tokens], false)
    else
      scan(rest, [number | tokens], true)
    end
  end

  defp scan(query, tokens, identifier_before?), do: scan_one(query, tokens, identifier_before?)

  defp normalize_placeholder(query, tokens) do
    case Regex.run(~r/^\$\d+/, query) do
      [placeholder] ->
        rest = binary_part(query, byte_size(placeholder), byte_size(query) - byte_size(placeholder))
        scan(rest, ["?" | tokens], false)

      nil ->
        :error
    end
  end

  defp normalize_dollar_quoted(query, delimiter, tokens) do
    rest = binary_part(query, byte_size(delimiter), byte_size(query) - byte_size(delimiter))

    case take_until(rest, delimiter, delimiter) do
      {:ok, _literal, rest} -> scan(rest, ["?" | tokens], false)
      :error -> :error
    end
  end

  defp scan_one(query, tokens, _identifier_before?) do
    {character, rest} = String.next_grapheme(query)

    if byte_size(character) > 1 and not identifier_character?(character) do
      :error
    else
      scan(rest, [character | tokens], identifier_character?(character))
    end
  end

  defp scan_whitespace(<<character, rest::binary>>, tokens) when character in [9, 10, 11, 12, 13, 32],
    do: scan_whitespace(rest, tokens)

  defp scan_whitespace(rest, tokens), do: scan(rest, tokens, false)

  defp scan_after_line_comment(<<character, rest::binary>>, tokens) when character in [9, 10, 11, 12, 13, 32],
    do: scan_after_line_comment(rest, tokens)

  defp scan_after_line_comment(rest, tokens), do: scan(rest, tokens, false)

  defp put_space([]), do: []
  defp put_space([" " | _rest] = tokens), do: tokens
  defp put_space(tokens), do: [" " | tokens]

  defp trim_space([" " | tokens]), do: tokens
  defp trim_space(tokens), do: tokens

  defp take_line_comment(<<character, rest::binary>>, comment) when character not in [10, 13],
    do: take_line_comment(rest, <<comment::binary, character>>)

  defp take_line_comment("\r\n" <> rest, comment), do: {comment <> "\n", rest}
  defp take_line_comment(<<character, rest::binary>>, comment) when character in [10, 13], do: {comment <> "\n", rest}
  defp take_line_comment(rest, comment), do: {comment, rest}

  defp take_block_comment(<<"/*", _rest::binary>>, _collected), do: :error

  defp take_block_comment(<<"*/", rest::binary>>, collected), do: {:ok, collected <> "*/", rest}

  defp take_block_comment(<<character, rest::binary>>, collected),
    do: take_block_comment(rest, <<collected::binary, character>>)

  defp take_block_comment(<<>>, _collected), do: :error

  defp take_until(rest, delimiter, collected) do
    case :binary.match(rest, delimiter) do
      {index, length} ->
        content = binary_part(rest, 0, index + length)
        tail = binary_part(rest, index + length, byte_size(rest) - index - length)
        {:ok, collected <> content, tail}

      :nomatch ->
        :error
    end
  end

  defp take_quoted(<<escaped::binary-size(2), rest::binary>>, delimiter, escaped, collected),
    do: take_quoted(rest, delimiter, escaped, collected <> escaped)

  defp take_quoted(<<delimiter::binary-size(1), rest::binary>>, delimiter, _escaped, collected),
    do: {:ok, collected <> delimiter, rest}

  defp take_quoted(<<character, rest::binary>>, delimiter, escaped, collected),
    do: take_quoted(rest, delimiter, escaped, <<collected::binary, character>>)

  defp take_quoted(<<>>, _delimiter, _escaped, _collected), do: :error

  defp prepare_params(metadata) do
    case Map.fetch(metadata, :params) do
      {:ok, nil} -> :unknown
      {:ok, params} -> {:known, :erlang.phash2(params)}
      :error -> :unknown
    end
  end

  defp prepare_total_time(measurements) do
    case Map.get(measurements, :total_time) do
      time when is_integer(time) and time >= 0 -> time
      _other -> nil
    end
  end

  defp prepare_stacktrace(metadata) do
    case Map.get(metadata, :stacktrace) do
      stacktrace when is_list(stacktrace) -> stacktrace
      _other -> []
    end
  end

  defp identifier_start?(value) do
    case String.next_grapheme(value) do
      {character, _rest} -> identifier_character?(character)
      nil -> false
    end
  end

  defp identifier_character?(character), do: Regex.match?(~r/^[\p{L}\p{M}\p{N}_$]+$/u, character)

  defp to_query(query) when is_binary(query), do: query
  defp to_query(query), do: inspect(query)
end
