defmodule MDNote.MixProject do
  use Mix.Project

  def project do
    [
      app: :mdnote,
      version: "0.2.5",
      elixir: "~> 1.19.5",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases()
    ]
  end

  def application do
    [mod: {MDNote.Application, []}, extra_applications: [:logger, :crypto]]
  end

  defp deps do
    [
      {:phoenix, "1.8.18"},
      {:bandit, "1.15.0"},
      {:ecto_sqlite3, "0.27.0"},
      {:mdex_native, "0.3.7"},
      {:jason, "1.4.5"}
    ]
  end

  defp aliases do
    [
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/stage0_seed.exs"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end
end
