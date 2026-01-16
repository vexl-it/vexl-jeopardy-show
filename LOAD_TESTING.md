# Load Testing Guide for Conference Scale

## Why Load Test?

Before your 1000+ user event, you should test with at least 500 concurrent users to:
1. Validate optimizations are working
2. Find bottlenecks before the event
3. Establish baseline performance metrics
4. Practice emergency procedures

## Quick Load Test (Basic)

### Option 1: Artillery (Recommended)

Install Artillery:
```bash
npm install -g artillery
```

Create test config `artillery-quiz-test.yml`:
```yaml
config:
  target: "http://your-server:4000"
  phases:
    # Warm-up: 100 users over 30 seconds
    - duration: 30
      arrivalRate: 10
      name: "Warm-up"

    # Ramp-up: 300 more users over 60 seconds
    - duration: 60
      arrivalRate: 30
      name: "Ramp-up"

    # Sustained load: 500 concurrent users for 2 minutes
    - duration: 120
      arrivalRate: 50
      name: "Sustained load"

    # Peak: 1000 users for 1 minute
    - duration: 60
      arrivalRate: 100
      name: "Peak load"

  websocket:
    timeout: 60000

scenarios:
  - name: "Join game and answer questions"
    engine: "ws"
    flow:
      # Join game via HTTP
      - get:
          url: "/play/{{ $randomString() }}"
          headers:
            User-Agent: "LoadTest/1.0"

      # Connect to LiveView WebSocket
      - ws:
          url: "ws://your-server:4000/live"

      # Simulate answering questions
      - think: 5
      - ws:
          send: '{"event":"submit_answer","payload":{"answer":"A"}}'

      - think: 10
      - ws:
          send: '{"event":"submit_answer","payload":{"answer":"B"}}'

      # Stay connected for 30 seconds
      - think: 30
```

Run test:
```bash
artillery run artillery-quiz-test.yml --output load-test-results.json

# Generate HTML report
artillery report load-test-results.json
```

### Option 2: Simple Script (Python)

Create `load_test.py`:
```python
#!/usr/bin/env python3
import asyncio
import websockets
import json
import time
from concurrent.futures import ThreadPoolExecutor

BASE_URL = "ws://your-server:4000/live/websocket"
GAME_CODE = "YOUR_GAME_CODE"

async def simulate_player(player_id):
    """Simulate a single player joining and playing"""
    try:
        uri = f"{BASE_URL}?player_id={player_id}&game_code={GAME_CODE}"

        async with websockets.connect(uri, compression=None) as ws:
            print(f"Player {player_id} connected")

            # Join game
            await ws.send(json.dumps({
                "event": "join_game",
                "payload": {
                    "player_name": f"Player_{player_id}",
                    "game_code": GAME_CODE
                }
            }))

            # Listen for questions and answer
            while True:
                try:
                    message = await asyncio.wait_for(ws.recv(), timeout=60)
                    data = json.loads(message)

                    # If question revealed, submit answer
                    if data.get("event") == "question_revealed":
                        await asyncio.sleep(2)  # Think time
                        await ws.send(json.dumps({
                            "event": "submit_answer",
                            "payload": {"answer": "A"}
                        }))
                        print(f"Player {player_id} submitted answer")

                except asyncio.TimeoutError:
                    break

    except Exception as e:
        print(f"Player {player_id} error: {e}")

async def load_test(num_players=100):
    """Run load test with specified number of players"""
    tasks = []

    # Stagger player connections
    for i in range(num_players):
        tasks.append(simulate_player(i))
        if i % 10 == 0:  # Add 10 players per second
            await asyncio.sleep(1)

    await asyncio.gather(*tasks, return_exceptions=True)

if __name__ == "__main__":
    print(f"Starting load test with 100 players...")
    start_time = time.time()

    asyncio.run(load_test(100))

    duration = time.time() - start_time
    print(f"Load test completed in {duration:.2f} seconds")
```

Run it:
```bash
chmod +x load_test.py
./load_test.py
```

## Monitoring During Load Test

### 1. Server Metrics

Terminal 1 - Watch connections:
```bash
watch -n 2 'netstat -an | grep :4000 | grep ESTABLISHED | wc -l'
```

Terminal 2 - Monitor resources:
```bash
watch -n 2 'ps aux | grep beam.smp | head -1'
```

Terminal 3 - Check bandwidth:
```bash
ifstat -i eth0 1  # Replace eth0 with your interface
```

### 2. LiveDashboard

Keep this open during test: `http://your-server:4000/dashboard`

Watch:
- Memory usage (should stay under 80%)
- CPU usage (should stay under 70%)
- WebSocket connections count
- PubSub message queue

### 3. Browser Console

Open a real player session and watch console:
```javascript
// Monitor WebSocket traffic
window.liveSocket.socket.conn.binaryType
window.liveSocket.socket.conn.protocol

// Check question cache
console.log("Cached questions:", Object.keys(window.cachedQuestions || {}).length)

// Monitor latency
let start = Date.now();
// Submit answer
// Check time: Date.now() - start
```

## Success Criteria

### ✅ PASS - Ready for Conference
- 90%+ connection success rate
- Average latency <500ms for answer submissions
- Server CPU <70%, Memory <80%
- No connection drops during 5-minute sustained load
- Total bandwidth <400MB for 1000 users

### ⚠️ MARGINAL - Needs Tuning
- 80-90% connection success rate
- Average latency 500ms-1s
- Server CPU 70-85%, Memory 80-90%
- Occasional connection drops (<5%)
- Bandwidth 400-600MB

### ❌ FAIL - Not Ready
- <80% connection success rate
- Average latency >1s
- Server CPU >85%, Memory >90%
- Frequent connection drops
- Bandwidth >800MB

## Bottleneck Identification

### If CPU is high (>80%):
```elixir
# Increase debounce intervals in game_server.ex
batch_timer_ref = Process.send_after(self(), :execute_leaderboard_update, 5000)
# Increase from 2000ms to 5000ms
```

### If Memory is high (>85%):
```elixir
# Reduce leaderboard size in game_server.ex
|> Enum.take(5)  # Reduce from 10 to 5
```

### If Bandwidth is high:
```elixir
# Remove more data from broadcasts
# In broadcast_answer_received, remove unnecessary fields
%{
  question_id: question_id,
  total_answers: live_stats.total_answers
  # Remove everything else
}
```

### If Connections are dropping:
```elixir
# In config/prod.exs
max_connections: 3000  # Increase from 2000

# In endpoint.ex
timeout: 120_000  # Increase from 60_000
```

## Load Test Scenarios

### Scenario 1: Gradual Ramp-Up
Simulates real conference attendance pattern:
- 0-5 min: 100 users join
- 5-10 min: 300 more users join
- 10-15 min: 600 more users join
- 15-20 min: All 1000 users active

### Scenario 2: Flash Crowd
Simulates everyone joining at once (worst case):
- All 1000 users join within 60 seconds
- Everyone answers simultaneously

### Scenario 3: Sustained Load
Tests stability over time:
- 500 concurrent users
- 30 minutes duration
- Continuous question/answer cycles

## Recommended Test Schedule

**Week Before Event:**
1. Day 1: Test with 100 users (establish baseline)
2. Day 2: Test with 300 users (identify issues)
3. Day 3: Test with 500 users (tune performance)
4. Day 4: Fix any issues found
5. Day 5: Test with 1000 users (final verification)
6. Day 6: Buffer day for emergency fixes
7. Day 7: Event day (no changes!)

## What to Do If Tests Fail

### High Latency (>1s)
1. Check network between test client and server
2. Increase debounce intervals
3. Reduce broadcast frequency
4. Consider adding Redis for PubSub (advanced)

### Connection Failures
1. Check max_connections setting
2. Verify firewall/load balancer settings
3. Test WebSocket compression settings
4. Enable long-poll fallback explicitly

### Out of Memory
1. Reduce cached data per connection
2. Limit leaderboard sizes
3. Add memory limits to GenServers
4. Consider adding swap space (temporary fix)

### High CPU
1. Reduce broadcast frequency
2. Optimize database queries
3. Add database connection pooling
4. Profile with `:observer.start()` to find hotspots

## Emergency Load Shedding

If server is overwhelmed during event:

```elixir
# Add this to game_server.ex init
# Only allow first 800 connections, rest get "game full" message
if connection_count() > 800 do
  {:error, :game_full}
end
```

## Post-Test Analysis

After each test, record:
```
Test Date: _______
User Count: _______
Duration: _______
Success Rate: _______%
Avg Latency: _______ms
Peak CPU: _______%
Peak Memory: _______%
Total Bandwidth: _______MB
Issues Found: _______________________
```

Compare with previous tests to track improvements.

## Advanced: Distributed Load Testing

For testing from multiple geographic locations:

```bash
# Run load tests from 3 different machines simultaneously
# Machine 1: 300 users
# Machine 2: 300 users
# Machine 3: 400 users
# Total: 1000 users

# Coordinate start time
artillery run --overrides.target http://your-server:4000 \
  --overrides.phases[0].arrivalRate 100 \
  --overrides.phases[0].duration 60
```

---

**Remember**: It's better to discover issues during load testing than during your conference!

**Pro Tip**: Record your load tests with `script` command to review later:
```bash
script -a load-test-$(date +%Y%m%d-%H%M%S).log
# Run your tests
# exit
```
