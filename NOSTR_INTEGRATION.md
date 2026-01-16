# Nostr Integration Guide

## Overview

The Quiz Show application now supports Nostr protocol for player identification, enabling:
- **Persistent Identity**: Players use nsec/npub keys instead of temporary UUIDs
- **Reconnection**: Players can rejoin games after connection drops
- **Final Result Messages**: Signed messages sent to players at game end

## Key Features

### 1. Nostr Key Support
- **nsec**: Private key (nsec1...) - keeps player identity secure
- **npub**: Public key (npub1...) - used for player identification
- Players can generate keys or bring their own from Nostr clients

### 2. Player Identification
```elixir
# Traditional player (backward compatible)
%{"name" => "Alice", "role" => "player"}

# Nostr-enabled player
%{
  "name" => "Alice",
  "role" => "player",
  "npub" => "npub1...",
  "nsec" => "nsec1..."  # optional for reconnection
}
```

### 3. Automatic Reconnection
When a player with an npub rejoins a game:
- System recognizes them by their npub
- Restores their previous state (score, role, etc.)
- No duplicate players created

### 4. Final Result Messaging
At game end, players with Nostr keys receive:
- Signed message with game results
- Their final score and ranking
- Authentication via their nsec signature

## API Changes

### Updated Functions

**QuizShow.Games.add_player/2** - Now supports Nostr keys
```elixir
# Will create new player or reconnect existing Nostr player
Games.add_player(game_id, %{
  "name" => "Alice",
  "npub" => "npub1...",
  "nsec" => "nsec1..."
})
```

**QuizShow.Players.create_or_reconnect_player/2** - New function
```elixir
# Handles both new player creation and reconnection
Players.create_or_reconnect_player(game_id, player_params)
```

**QuizShow.Players.send_final_result/2** - New function
```elixir
# Send signed final results to Nostr-enabled players
Players.send_final_result(player, game_result)
```

### Database Schema Updates

The `players` table now includes:
- `npub`: Player's public key (nullable for backward compatibility)
- `nsec`: Player's private key (nullable, used for signing)

## Frontend Integration

### Adding Nostr Support to Forms

To enable Nostr integration in your LiveView forms, add optional npub/nsec fields:

```heex
<.simple_form for={@player_form} phx-submit="add_player">
  <.input field={@player_form[:name]} label="Player Name" required />
  <.input field={@player_form[:role]} type="select" label="Role"
          options={[{"Player", "player"}, {"Audience", "audience"}]} />

  <!-- Optional Nostr fields -->
  <div class="nostr-fields">
    <.input field={@player_form[:npub]} label="Nostr Public Key (npub)"
            placeholder="npub1..." />
    <.input field={@player_form[:nsec]} label="Nostr Private Key (nsec)"
            placeholder="nsec1..." type="password" />
  </div>
</.simple_form>
```

### JavaScript Key Generation

For client-side key generation, you can integrate with Nostr libraries:

```javascript
// Generate keys on the frontend
async function generateNostrKeys() {
  const keys = await QuizShow.Nostr.generateKeyPair();
  document.getElementById('player_npub').value = keys.npub;
  document.getElementById('player_nsec').value = keys.nsec;
}
```

## Usage Examples

### 1. Basic Player Creation
```elixir
# Create player without Nostr (backward compatible)
{:ok, player} = Games.add_player(game_id, %{
  "name" => "Bob",
  "role" => "player"
})
```

### 2. Nostr-Enabled Player
```elixir
# Generate keys server-side
{:ok, {nsec, npub}} = QuizShow.Nostr.generate_key_pair()

# Create player with Nostr keys
{:ok, player} = Games.add_player(game_id, %{
  "name" => "Alice",
  "role" => "player",
  "npub" => npub,
  "nsec" => nsec
})
```

### 3. Player Reconnection
```elixir
# Player reconnects with just their npub
{:ok, player} = Games.add_player(game_id, %{
  "name" => "Alice",
  "npub" => "npub1abcd..."  # System finds existing player
})
```

### 4. End Game Results
```elixir
# Send results to all players
{:ok, players} = Players.list_game_players(game_id)

results = Enum.map(players, fn player ->
  case Players.send_final_result(player, %{winner: "Alice", total: 5}) do
    {:ok, message} -> "Sent to #{player.name}"
    {:ok, :skipped} -> "#{player.name} (no Nostr key)"
    {:error, reason} -> "Failed: #{reason}"
  end
end)
```

## Testing

Run the comprehensive test:
```elixir
# In IEx console
{:ok, {nsec, npub}} = QuizShow.Nostr.generate_key_pair()

{:ok, player} = QuizShow.Games.add_player("test_game", %{
  "name" => "TestPlayer",
  "role" => "player",
  "npub" => npub,
  "nsec" => nsec
})

# Test reconnection
{:ok, same_player} = QuizShow.Games.add_player("test_game", %{
  "name" => "TestPlayer Reconnected",
  "npub" => npub
})

IO.puts("Reconnection works: #{player.id == same_player.id}")
```

## Migration Notes

- **Backward Compatible**: Existing UUID-based players continue to work
- **Database Reset**: New schema requires table reset (handled automatically)
- **Mixed Support**: Games can have both Nostr and traditional players
- **Optional Keys**: Nostr fields are optional - system gracefully handles missing keys

## Security Considerations

- **nsec Storage**: Private keys should be handled securely on the client side
- **Key Validation**: All Nostr keys are validated before use
- **Signed Messages**: Final results are cryptographically signed for authenticity
- **No Key Persistence**: Consider client-side storage options for user convenience