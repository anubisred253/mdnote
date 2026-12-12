defmodule MDNote.Application do
  use Application

  @impl true
  def start(_type, _args) do
    Supervisor.start_link(
      [
        MDNote.Repo,
        MDNote.Accounts.LoginThrottle,
        Supervisor.child_spec({MDNote.Accounts.LoginThrottle, :note_unlock_throttle},
          id: :note_unlock_throttle
        ),
        Supervisor.child_spec({MDNote.Accounts.LoginThrottle, :password_change_throttle},
          id: :password_change_throttle
        ),
        MDNote.Library.NoteGrants,
        MDNote.Library.Server,
        MDNoteWeb.Endpoint
      ],
      strategy: :rest_for_one,
      name: MDNote.Supervisor
    )
  end
end
