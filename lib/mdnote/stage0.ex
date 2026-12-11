defmodule MDNote.Stage0 do
  @moduledoc """
  Read-only example documents and a disposable search corpus for stage 0.
  """

  import Ecto.Query

  alias MDNote.Repo

  @fixtures [
    %{
      id: "roundtrip",
      title: "Markdown 往返样本",
      path: "/stage0/library/notebooks/lab/roundtrip"
    },
    %{
      id: "relocated",
      title: "迁移后的图片样本",
      path: "/stage0/library/notebooks/archive/lab/relocated"
    }
  ]

  def fixtures, do: @fixtures

  def fixture(id) do
    if fixture = Enum.find(@fixtures, &(&1.id == id)) do
      Map.put(fixture, :markdown, read_fixture!(id))
    end
  end

  def seed! do
    entries = [
      %{id: "roundtrip", title: "Markdown 往返样本", body: read_fixture!("roundtrip")},
      %{id: "relocated", title: "迁移后的图片样本", body: read_fixture!("relocated")},
      %{id: "search", title: "研发手册 Phoenix", body: "全文检索支持NAS内网，进度100%。"}
    ]

    Repo.insert_all("stage0_search_entries", entries,
      conflict_target: [:id],
      on_conflict: {:replace, [:title, :body]}
    )
  end

  def search(query) do
    case String.trim(query) do
      "" ->
        []

      term ->
        Repo.all(
          from entry in "stage0_search_entries",
            where:
              fragment("instr(lower(?), lower(?)) > 0", entry.title, ^term) or
                fragment("instr(lower(?), lower(?)) > 0", entry.body, ^term),
            order_by: [
              desc: fragment("instr(lower(?), lower(?)) > 0", entry.title, ^term),
              asc: entry.id
            ],
            select: %{id: entry.id, title: entry.title},
            limit: 50
        )
    end
  end

  defp read_fixture!(id) do
    :mdnote
    |> Application.app_dir("priv/stage0/#{id}.md")
    |> File.read!()
  end
end
