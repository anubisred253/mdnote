defmodule MDNote.Application do
  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(
      [MDNote.Repo, MDNote.Accounts.LoginThrottle, MDNote.Library.Server, MDNoteWeb.Endpoint],
      strategy: :rest_for_one,
      name: MDNote.Supervisor
    )
  end
end
