defmodule QuizShow.Nostr do
  @moduledoc """
  Simplified Nostr protocol integration for Quiz Show.

  Handles Nostr-style key validation and player identification.
  Uses a simplified approach compatible with Nostr key formats.
  """

  require Logger

  @doc """
  Generates a new Nostr-style key pair.
  Returns {nsec, npub} tuple.
  """
  def generate_key_pair do
    # Generate 32 random bytes for private key
    private_key_bytes = :crypto.strong_rand_bytes(32)
    private_hex = Base.encode16(private_key_bytes, case: :lower)

    # For simplicity, derive public key by hashing private key
    # In real Nostr, this would use secp256k1 elliptic curve
    public_key_bytes = :crypto.hash(:sha256, private_key_bytes)
    public_hex = Base.encode16(public_key_bytes, case: :lower)

    # Create Nostr-style keys (simplified format)
    nsec = "nsec1" <> String.slice(private_hex, 0, 59)
    npub = "npub1" <> String.slice(public_hex, 0, 59)

    {:ok, {nsec, npub}}
  end

  @doc """
  Validates an nsec (private key) format.
  """
  def valid_nsec?(nsec) when is_binary(nsec) do
    String.starts_with?(nsec, "nsec1") and String.length(nsec) == 64
  end

  def valid_nsec?(_), do: false

  @doc """
  Validates an npub (public key) format.
  """
  def valid_npub?(npub) when is_binary(npub) do
    String.starts_with?(npub, "npub1") and String.length(npub) == 64
  end

  def valid_npub?(_), do: false

  @doc """
  Converts nsec to npub (derive public key from private key).
  """
  def nsec_to_npub(nsec) do
    case valid_nsec?(nsec) do
      true ->
        # Extract hex from nsec
        private_hex = String.slice(nsec, 5, 59)

        # Pad to full 64 chars if needed
        private_hex = String.pad_trailing(private_hex, 64, "0")

        case Base.decode16(private_hex, case: :mixed) do
          {:ok, private_key_bytes} ->
            # Derive public key by hashing
            public_key_bytes = :crypto.hash(:sha256, private_key_bytes)
            public_hex = Base.encode16(public_key_bytes, case: :lower)

            npub = "npub1" <> String.slice(public_hex, 0, 59)
            {:ok, npub}

          :error ->
            {:error, :invalid_nsec}
        end

      false ->
        {:error, :invalid_nsec}
    end
  end

  @doc """
  Extracts the hex representation from an npub key.
  """
  def npub_to_hex(npub) do
    case valid_npub?(npub) do
      true ->
        hex = String.slice(npub, 5, 59)
        {:ok, hex}

      false ->
        {:error, :invalid_npub}
    end
  end

  @doc """
  Creates a deterministic player ID from an npub.
  """
  def npub_to_player_id(npub) do
    case npub_to_hex(npub) do
      {:ok, hex} ->
        # Create UUID-like format from hex
        player_id =
          "#{String.slice(hex, 0, 8)}-#{String.slice(hex, 8, 4)}-#{String.slice(hex, 12, 4)}-#{String.slice(hex, 16, 4)}-#{String.slice(hex, 20, 12)}"

        {:ok, player_id}

      error ->
        error
    end
  end

  @doc """
  Signs a message using an nsec private key.
  """
  def sign_message(nsec, message) when is_binary(nsec) and is_binary(message) do
    case valid_nsec?(nsec) do
      true ->
        # Extract hex and create signature
        private_hex = String.slice(nsec, 5, 59)
        private_hex = String.pad_trailing(private_hex, 64, "0")

        case Base.decode16(private_hex, case: :mixed) do
          {:ok, private_key_bytes} ->
            signature = :crypto.mac(:hmac, :sha256, private_key_bytes, message)
            {:ok, Base.encode16(signature, case: :lower)}

          :error ->
            {:error, :invalid_nsec}
        end

      false ->
        {:error, :invalid_nsec}
    end
  end

  @doc """
  Generates a fallback key pair for users who don't have Nostr keys.
  """
  def generate_fallback_keys do
    case generate_key_pair() do
      {:ok, {nsec, npub}} ->
        {nsec, npub}

      {:error, _} ->
        uuid = UUID.uuid4()
        {nil, uuid}
    end
  end

  @doc """
  Creates a reconnection token from npub and game_id.
  This allows players to rejoin games using their Nostr keys.
  """
  def create_reconnection_token(npub, game_id) do
    case valid_npub?(npub) do
      true ->
        token_data = "#{npub}:#{game_id}:#{System.system_time(:second)}"
        token_hash = :crypto.hash(:sha256, token_data)
        token = Base.encode64(token_hash, padding: false)
        {:ok, token}

      false ->
        {:error, :invalid_npub}
    end
  end

  @doc """
  Validates a reconnection token and extracts npub and game_id.
  """
  def validate_reconnection_token(token, npub, game_id) when is_binary(token) do
    case Base.decode64(token, padding: false) do
      {:ok, _hash} ->
        # For now, just validate that npub and game_id are provided
        case valid_npub?(npub) and is_binary(game_id) do
          true -> {:ok, {npub, game_id}}
          false -> {:error, :invalid_token}
        end

      :error ->
        {:error, :invalid_token}
    end
  end
end
