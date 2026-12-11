defmodule MDNote.AttachmentLinksTest do
  use ExUnit.Case, async: true

  alias MDNote.Library.AttachmentLinks

  @id "477acb34-6c73-481c-a325-cfee51e48535"
  @path "attachments/#{@id}.png"
  @from "notebooks/浅/原.md"
  @to "notebooks/深/归档/新.md"

  test "rebases only parsed destinations and preserves CRLF, label bytes, titles and code" do
    old = "../../" <> @path
    new = "../../../" <> @path

    body =
      "中文 ![示例](#{old}) 🧪 [下载](<#{old}> \"备注\")\r\n\r\n" <>
        "[![内嵌](#{old})](#{old})\r\n\r\n" <>
        "|附件|\r\n|---|\r\n|[表内](#{old})|\r\n\r\n" <>
        "\x60![代码](#{old})\x60\r\n\r\n~~~mermaid\r\n#{old}\r\n~~~\r\n" <>
        "[外部](https://example.org/#{@path})\r\n"

    assert {:ok, [@id]} = AttachmentLinks.references(body, @from)
    assert {:ok, rebased} = AttachmentLinks.rebase(body, @from, @to)

    assert rebased ==
             "中文 ![示例](#{new}) 🧪 [下载](<#{new}> \"备注\")\r\n\r\n" <>
               "[![内嵌](#{new})](#{new})\r\n\r\n" <>
               "|附件|\r\n|---|\r\n|[表内](#{new})|\r\n\r\n" <>
               "\x60![代码](#{old})\x60\r\n\r\n~~~mermaid\r\n#{old}\r\n~~~\r\n" <>
               "[外部](https://example.org/#{@path})\r\n"

    assert {:ok, [@id]} = AttachmentLinks.references(rebased, @to)
  end

  test "rewrites Markdown reference definitions and protects raw HTML attachment markup" do
    reference = "![图][ref]\n\n[ref]: ../../#{@path}\n"
    assert {:ok, [@id]} = AttachmentLinks.references(reference, @from)
    assert {:ok, ^reference} = AttachmentLinks.rebase(reference, @from, "notebooks/另一个/新.md")

    assert {:ok, "![图][ref]\n\n[ref]: ../../../" <> @path <> "\n"} =
             AttachmentLinks.rebase(reference, @from, @to)

    html = ~s(<img src="../../#{@path}">)
    assert {:error, :unparsed_attachment_markup} = AttachmentLinks.rebase(html, @from, @to)
  end
end
