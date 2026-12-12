defmodule MDNote.Library.NoteCipher do
  @moduledoc false

  @rounds 600_000
  @overhead 28
  @canonical_path "notebooks/note.md"

  def overhead, do: @overhead
  def canonical_path, do: @canonical_path

  def password(password) when is_binary(password) and byte_size(password) in 6..1024 do
    if String.valid?(password) and length(String.codepoints(password)) >= 6,
      do: :ok,
      else: {:error, :invalid_note_password}
  end

  def password(_), do: {:error, :invalid_note_password}

  def create(id, password) do
    salt = :crypto.strong_rand_bytes(16)
    key = :crypto.strong_rand_bytes(32)
    wrapped = seal(derive(password, salt), "wrap:" <> id, key)
    {key, "v1:" <> Base.encode64(salt <> wrapped)}
  end

  def unwrap(id, "v1:" <> encoded, password) do
    with :ok <- password(password),
         {:ok, <<salt::binary-size(16), wrapped::binary-size(60)>>} <- Base.decode64(encoded),
         {:ok, key} <- open(derive(password, salt), "wrap:" <> id, wrapped) do
      {:ok, key}
    else
      _ -> {:error, :wrong_note_password}
    end
  end

  def unwrap(_, _, _), do: {:error, :wrong_note_password}

  def seal(key, context, bytes) do
    nonce = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, bytes, aad(context), true)

    nonce <> tag <> ciphertext
  end

  def open(key, context, <<nonce::binary-size(12), tag::binary-size(16), ciphertext::binary>>) do
    case :crypto.crypto_one_time_aead(
           :aes_256_gcm,
           key,
           nonce,
           ciphertext,
           aad(context),
           tag,
           false
         ) do
      :error -> {:error, :external_change}
      bytes -> {:ok, bytes}
    end
  end

  def open(_, _, _), do: {:error, :external_change}

  defp derive(password, salt), do: :crypto.pbkdf2_hmac(:sha256, password, salt, @rounds, 32)
  defp aad(context), do: "mdnote-note-v1:" <> context
end
