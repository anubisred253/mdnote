defmodule MDNote.Library.AttachmentLinks do
  @moduledoc false

  alias MDExNative.Comrak
  alias MDExNative.Comrak.{HtmlBlock, HtmlInline, Image, Link, LinkReferenceDefinition}

  @asset ~r/\Aattachments\/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.[a-z0-9]{1,10}\z/
  @destination ~r/\]\([ \t\r\n]*/u
  @definition ~r/\A\[(?:\\.|[^\]\\])+\]:[ \t\r\n]*/u
  @markdown [
    extension: [table: true, math_dollars: true, math_dollars_block: true, math_code: true],
    parse: [leave_link_reference_definitions: true]
  ]

  def references(body, path) do
    prefix = prefix(path)

    with {:ok, nodes} <- link_nodes(body) do
      ids =
        nodes
        |> Enum.flat_map(fn
          %type{url: url} when type in [Link, Image] ->
            case asset(url, prefix) do
              {id, _path} -> [id]
              nil -> []
            end

          _ ->
            []
        end)
        |> Enum.uniq()

      {:ok, ids}
    end
  end

  def rebase(body, from, to) do
    old = prefix(from)
    new = prefix(to)

    if old == new or not String.contains?(body, old <> "attachments/") do
      {:ok, body}
    else
      remap(
        body,
        fn url ->
          case if(String.starts_with?(url, old), do: asset(url, old)) do
            {_id, path} -> new <> path
            nil -> nil
          end
        end,
        fn html -> String.contains?(html, old <> "attachments/") end
      )
    end
  end

  def replace_assets(body, path, replacements) do
    prefix = prefix(path)

    remap(
      body,
      fn url ->
        case asset(url, prefix) do
          {id, old_path} ->
            case replacements[id] do
              nil ->
                nil

              replacement ->
                filename = hd(String.split(old_path, ["?", "#"], parts: 2))
                suffix = String.replace_prefix(old_path, filename, "")
                prefix <> replacement <> suffix
            end

          nil ->
            nil
        end
      end,
      fn html -> String.contains?(html, "attachments/") end
    )
  end

  def remap(body, destination, html_conflict \\ fn _ -> false end) do
    with {:ok, nodes} <- parse_links(body),
         {:ok, edits} <- plan_edits(nodes, body, destination, html_conflict) do
      {:ok, apply_edits(body, edits)}
    end
  end

  defp prefix(path), do: String.duplicate("../", length(Path.split(path)) - 1)

  defp link_nodes(body) do
    if String.contains?(body, "attachments/") do
      parse_links(body)
    else
      {:ok, []}
    end
  end

  defp parse_links(body) do
    case Comrak.parse_document(body, @markdown) do
      {:ok, document} -> {:ok, collect(document.nodes)}
      {:error, _} -> {:error, :unparsed_attachment_markup}
    end
  end

  defp collect(nodes) do
    Enum.flat_map(nodes, fn node ->
      children = collect(Map.get(node, :nodes, []))

      case node do
        %type{} when type in [Link, Image, LinkReferenceDefinition, HtmlInline, HtmlBlock] ->
          [node | children]

        _ ->
          children
      end
    end)
  end

  defp asset("/api/attachments/" <> origin, _) do
    [id | _] = String.split(origin, ["?", "#"], parts: 2)

    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {uuid, "attachments/" <> origin}
      :error -> nil
    end
  end

  defp asset("/library/" <> path, _), do: relative_asset(path)

  defp asset(url, prefix) do
    if String.starts_with?(url, prefix),
      do: relative_asset(String.replace_prefix(url, prefix, ""))
  end

  defp relative_asset(path) do
    with [filename | _] <- String.split(path, ["?", "#"], parts: 2),
         [_, id] <- Regex.run(@asset, filename) do
      {id, path}
    else
      _ -> nil
    end
  end

  defp plan_edits(nodes, body, destination, html_conflict) do
    line_offsets = body |> :binary.matches("\n") |> Enum.map(fn {at, _} -> at + 1 end)
    offsets = List.to_tuple([0 | line_offsets])
    definition_urls = MapSet.new(for %LinkReferenceDefinition{url: url} <- nodes, do: url)

    Enum.reduce_while(nodes, {:ok, []}, fn node, {:ok, edits} ->
      case destination_edit(node, body, offsets, destination, html_conflict, definition_urls) do
        {:ok, edit} -> {:cont, {:ok, [edit | edits]}}
        :skip -> {:cont, {:ok, edits}}
        :unsupported -> {:halt, {:error, :unparsed_attachment_markup}}
      end
    end)
  end

  defp destination_edit(%{url: url} = node, body, offsets, destination, _html, definition_urls) do
    case destination.(url) do
      replacement when is_binary(replacement) and replacement != url ->
        case destination_span(node, body, offsets, url, MapSet.member?(definition_urls, url)) do
          {:ok, first} -> {:ok, {first, byte_size(url), replacement}}
          :reference_use -> :skip
          :unsupported -> :unsupported
        end

      _ ->
        :skip
    end
  end

  defp destination_edit(
         %{literal: html},
         _body,
         _offsets,
         _destination,
         html_conflict,
         _definitions
       ) do
    if html_conflict.(html), do: :unsupported, else: :skip
  end

  defp destination_span(node, body, offsets, url, defined?) do
    with start when is_integer(start) <- offset(node.sourcepos.start, offsets, :start),
         last when is_integer(last) <- offset(node.sourcepos.end, offsets, :end),
         true <- start < last and last <= byte_size(body) do
      case node do
        %LinkReferenceDefinition{} ->
          destination_at(@definition, body, start, last, url)

        _ ->
          first = after_label(node, offsets, start, last)

          case destination_at(@destination, body, first, last, url) do
            :unsupported when defined? ->
              if :binary.at(body, last - 1) == ?], do: :reference_use, else: :unsupported

            edit ->
              edit
          end
      end
    else
      _ -> :unsupported
    end
  end

  defp destination_at(regex, body, first, last, url) do
    suffix = binary_part(body, first, last - first)

    case Regex.run(regex, suffix, return: :index) do
      [{position, length}] ->
        relative = position + length
        tail = binary_part(suffix, relative, byte_size(suffix) - relative)
        url_size = byte_size(url)

        case tail do
          <<?<, ^url::binary-size(url_size), ?>, _::binary>> ->
            {:ok, first + relative + 1}

          <<^url::binary-size(url_size), rest::binary>> ->
            if rest == "" or :binary.first(rest) in [?), ?\s, ?\t, ?\n, ?\r],
              do: {:ok, first + relative},
              else: :unsupported

          _ ->
            :unsupported
        end

      _ ->
        :unsupported
    end
  end

  # A nested image or the label itself may contain another URL. Begin the
  # destination match after the last child of this specific AST link node.
  defp after_label(node, offsets, start, last) do
    Enum.reduce(node.nodes, start, fn child, start ->
      case offset(child.sourcepos.end, offsets, :end) do
        pos when is_integer(pos) and pos > start and pos < last -> pos
        _ -> start
      end
    end)
  end

  defp offset({line, column}, offsets, edge)
       when line > 0 and column > 0 and line <= tuple_size(offsets) do
    elem(offsets, line - 1) + column - if(edge == :start, do: 1, else: 0)
  end

  defp offset(_, _, _), do: nil

  defp apply_edits(body, edits) do
    {parts, last} =
      edits
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.reduce({[], 0}, fn {start, length, replacement}, {parts, previous} ->
        {[replacement, binary_part(body, previous, start - previous) | parts], start + length}
      end)

    [binary_part(body, last, byte_size(body) - last) | parts]
    |> Enum.reverse()
    |> IO.iodata_to_binary()
  end
end
