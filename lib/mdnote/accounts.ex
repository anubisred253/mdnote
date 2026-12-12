defmodule MDNote.Accounts do
  import Ecto.Query

  alias MDNote.Accounts.{Password, Session, User}
  alias MDNote.Repo

  @session_seconds 7 * 24 * 60 * 60

  def create_user(username, password) do
    cond do
      not valid_username?(username) ->
        {:error, :invalid_username}

      not valid_password?(password) ->
        {:error, :invalid_password}

      Repo.exists?(User) ->
        {:error, :account_exists}

      true ->
        now = DateTime.utc_now(:microsecond)

        attrs = %{
          id: 1,
          username: username,
          password_hash: Password.hash(password),
          inserted_at: now,
          updated_at: now
        }

        case Repo.insert_all(User, [attrs], on_conflict: :nothing, conflict_target: [:id]) do
          {1, _} -> {:ok, struct!(User, attrs)}
          {0, _} -> {:error, :account_exists}
        end
    end
  end

  def authenticate(username, password) do
    if is_binary(username) and byte_size(username) <= 64 and
         is_binary(password) and byte_size(password) <= 1024 do
      user = Repo.get_by(User, username: username)
      valid = Password.verify(password, user && user.password_hash)

      if valid and user, do: {:ok, user}, else: {:error, :invalid_credentials}
    else
      {:error, :invalid_credentials}
    end
  end

  def new_session(user, previous_token) do
    now = DateTime.utc_now(:second)

    Repo.transact(fn ->
      case Repo.get(User, user.id) do
        %User{password_hash: hash} when hash == user.password_hash ->
          Repo.delete_all(from session in Session, where: session.expires_at <= ^now)
          revoke_session(previous_token)
          {:ok, insert_session(user.id, now)}

        _ ->
          {:error, :invalid_credentials}
      end
    end)
  end

  def change_password(user, token, current, password, confirmation) do
    cond do
      not valid_password?(password) ->
        {:error, :invalid_password}

      password != confirmation ->
        {:error, :password_mismatch}

      not (is_binary(current) and byte_size(current) <= 1024 and
               Password.verify(current, user.password_hash)) ->
        {:error, :wrong_current_password}

      true ->
        replace_password(user, token, Password.hash(password))
    end
  end

  defp replace_password(user, token, hash) do
    Repo.transact(fn ->
      case current_user(token) do
        %User{id: id, password_hash: current_hash}
        when id == user.id and current_hash == user.password_hash ->
          {:ok, _} = user |> Ecto.Changeset.change(password_hash: hash) |> Repo.update()
          Repo.delete_all(from session in Session, where: session.user_id == ^id)
          {:ok, insert_session(id, DateTime.utc_now(:second))}

        _ ->
          {:error, :authentication_required}
      end
    end)
  end

  defp insert_session(user_id, now) do
    token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)

    Repo.insert!(%Session{
      token_hash: token_hash(token),
      user_id: user_id,
      expires_at: DateTime.add(now, @session_seconds, :second)
    })

    token
  end

  def current_user(<<token::binary-size(43)>>) do
    hash = token_hash(token)
    now = DateTime.utc_now(:second)

    Repo.one(
      from session in Session,
        join: user in User,
        on: session.user_id == user.id,
        where: session.token_hash == ^hash and session.expires_at > ^now,
        select: user
    )
  end

  def current_user(_), do: nil

  def revoke_session(<<token::binary-size(43)>>) do
    hash = token_hash(token)
    Repo.delete_all(from session in Session, where: session.token_hash == ^hash)
    :ok
  end

  def revoke_session(_), do: :ok

  def session_seconds, do: @session_seconds

  defp token_hash(token), do: :crypto.hash(:sha256, token)

  defp valid_username?(username) when is_binary(username) and byte_size(username) in 1..64,
    do: String.valid?(username) and not Regex.match?(~r/[\s\p{Cc}]/u, username)

  defp valid_username?(_), do: false

  defp valid_password?(password) when is_binary(password) and byte_size(password) <= 1024,
    do: String.valid?(password) and String.length(password) >= 12

  defp valid_password?(_), do: false
end
