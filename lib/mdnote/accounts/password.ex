defmodule MDNote.Accounts.Password do
  @moduledoc false

  @rounds 600_000
  @rounds_string Integer.to_string(@rounds)
  @salt_size 16
  @key_size 32

  def hash(password) do
    salt = :crypto.strong_rand_bytes(@salt_size)
    digest = derive(password, salt)
    "pbkdf2-sha256:#{@rounds}:#{Base.encode64(salt)}:#{Base.encode64(digest)}"
  end

  def verify(password, encoded) do
    with ["pbkdf2-sha256", @rounds_string, salt, digest] <- String.split(encoded || "", ":"),
         {:ok, <<salt::binary-size(@salt_size)>>} <- Base.decode64(salt),
         {:ok, <<digest::binary-size(@key_size)>>} <- Base.decode64(digest) do
      Plug.Crypto.secure_compare(derive(password, salt), digest)
    else
      _ ->
        # Keep the missing-user path approximately as expensive as a bad password.
        derive(password, <<0::size(@salt_size * 8)>>)
        false
    end
  end

  defp derive(password, salt),
    do: :crypto.pbkdf2_hmac(:sha256, password, salt, @rounds, @key_size)
end
