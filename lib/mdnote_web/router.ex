defmodule MDNoteWeb.Router do
  use Phoenix.Router

  pipeline :session do
    plug :fetch_session
    plug MDNoteWeb.CoreSession, :no_cache
  end

  pipeline :authenticated do
    plug MDNoteWeb.CoreSession, :require_user
  end

  pipeline :csrf do
    plug Plug.CSRFProtection
  end

  pipeline :credentials do
    plug Plug.Parsers, parsers: [:json], json_decoder: Jason, length: 16_384
  end

  pipeline :library_json do
    # The UTF-8 body limit is 8 MiB. Allow for JSON escape expansion on the wire.
    plug Plug.Parsers, parsers: [:json], json_decoder: Jason, length: 51 * 1024 * 1024
  end

  pipeline :attachment_form do
    plug Plug.Parsers, parsers: [:multipart], length: 17 * 1024 * 1024
  end

  pipeline :import_form do
    plug Plug.Parsers, parsers: [:multipart], length: 66 * 1024 * 1024
  end

  scope "/api", MDNoteWeb do
    pipe_through [:session, :authenticated, :csrf, :import_form]
    post "/import", LibraryController, :import_markdown
  end

  scope "/api", MDNoteWeb do
    pipe_through [:session, :authenticated, :csrf, :attachment_form]
    post "/attachments", AttachmentController, :create
    get "/attachments/:id", AttachmentController, :show
  end

  scope "/library", MDNoteWeb do
    pipe_through [:session, :authenticated]
    get "/attachments/:filename", AttachmentController, :asset
    get "/private/:unlock/attachments/:filename", AttachmentController, :private_asset, log: false
  end

  scope "/api", MDNoteWeb do
    pipe_through [:session, :authenticated, :csrf]
    post "/notes/:id/private-attachments", AttachmentController, :create_private, log: false
    delete "/notes/:id/unlock", LibraryController, :close_unlock
  end

  scope "/api", MDNoteWeb do
    pipe_through [:session, :authenticated, :csrf, :credentials]
    put "/session/password", SessionController, :change_password, log: false
    post "/notes/:id/unlock", LibraryController, :unlock, log: false
    post "/notes/:id/encryption", LibraryController, :enable_encryption, log: false
    post "/notes/:id/decryption", LibraryController, :disable_encryption, log: false
  end

  scope "/api", MDNoteWeb do
    pipe_through [:session, :csrf, :credentials]

    get "/session", SessionController, :show
    post "/session", SessionController, :create
    delete "/session", SessionController, :delete
  end

  scope "/api", MDNoteWeb do
    pipe_through [:session, :authenticated, :csrf, :library_json]

    get "/search", LibraryController, :search
    post "/search/rebuild", LibraryController, :rebuild_search
    get "/trash", LibraryController, :trash
    delete "/trash", LibraryController, :empty_trash
    post "/trash/:id/restore", LibraryController, :restore_trash
    delete "/trash/:id", LibraryController, :purge_trash
    get "/export", LibraryController, :export_markdown

    get "/notebooks", LibraryController, :notebooks
    post "/notebooks", LibraryController, :create_notebook
    patch "/notebooks/:id", LibraryController, :update_notebook
    delete "/notebooks/:id", LibraryController, :delete_notebook

    get "/notes", LibraryController, :notes
    post "/notes", LibraryController, :create_note
    get "/notes/:id", LibraryController, :note
    put "/notes/:id/content", LibraryController, :save_note
    put "/notes/:id/favorite", LibraryController, :favorite
    patch "/notes/:id", LibraryController, :update_note
    post "/notes/:id/copy", LibraryController, :copy_note
    delete "/notes/:id", LibraryController, :delete_note
  end

  get "/healthz", MDNoteWeb.HealthController, :show

  if Application.compile_env(:mdnote, :stage0_routes) do
    get "/api/stage0/fixtures", MDNoteWeb.Stage0Controller, :fixtures
    get "/api/stage0/fixtures/:id", MDNoteWeb.Stage0Controller, :fixture
    get "/api/stage0/search", MDNoteWeb.Stage0Controller, :search
    get "/stage0/library/attachments/stage0/:name", MDNoteWeb.Stage0Controller, :attachment
    get "/stage0/library/notebooks/*path", MDNoteWeb.Stage0Controller, :note_page
    get "/stage0", MDNoteWeb.Stage0Controller, :index
  end

  get "/login", MDNoteWeb.Stage0Controller, :index
  get "/", MDNoteWeb.Stage0Controller, :index
end
