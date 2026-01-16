Optimization Plan for 1000+ Conference Audience

Problem Analysis

Your quiz game struggled with 1000+ users because:
1. Every user loads 1MB JavaScript + 63KB CSS on initial 
connection
2. LiveView sends frequent DOM updates over WebSocket to ALL 
users
3. PubSub broadcasts game state to every connected socket
4. Conference WiFi becomes saturated with redundant data
5. Each question reveal triggers full game state sync

Recommended Solutions (Priority Order)

🔥 Priority 1: Optimize Data Transfer (Quick Wins)

A. Pre-load All Questions at Game Start
- Load entire question set when player joins (one-time ~50KB 
transfer)
- Server only sends question IDs, not full question data
- Reduces per-question traffic from ~5KB to ~100 bytes (98% 
reduction)

B. Implement Differential Updates
- Only send changed data (score deltas, not full player lists)
- Use event-driven updates instead of full state broadcasts
- Compress WebSocket messages with erlang term compression

C. Static Asset Optimization
- Enable gzip compression (reduce 1MB JS to ~250KB)
- Implement asset caching with service workers
- Split bundles - load only what's needed per role

Estimated Impact: 90% reduction in bandwidth per user

🚀 Priority 2: Connection Strategy

A. Implement HTTP Long Polling Fallback
- Phoenix LiveView supports longpoll (already configured)
- Reduces concurrent WebSocket connections
- Better for saturated WiFi environments

B. Connection Pooling & Rate Limiting
- Limit PubSub broadcast frequency (debounce updates)
- Batch score updates every 2-3 seconds instead of real-time
- Implement client-side optimistic updates

Estimated Impact: 70% reduction in connection overhead

🎯 Priority 3: Architecture Changes

A. Read-Only Audience Mode
- Audience members receive broadcasts only (no bi-directional 
sync)
- Use EventSource (SSE) instead of WebSocket for watch-only 
users
- Drastically reduces server memory per connection

B. CDN for Static Content
- Serve question data, images via CDN
- Reduces load on your server
- Better geographic distribution

C. Progressive Enhancement
- Question grid loads lazily
- Leaderboards update every 5 seconds instead of real-time
- Disable animations in high-load scenarios

Estimated Impact: 80% reduction in server load

🌐 Alternative: Mesh/P2P Approach (Advanced)

Nostr Protocol Integration (you already have Nostr support!)
- Use Nostr relays for question distribution
- Signed events ensure authenticity
- Players fetch questions from multiple relays
- Your server only sends answer validation

Benefits:
- Decentralized load distribution
- Works even if WiFi is congested
- Leverages existing Nostr infrastructure

Trade-offs:
- Requires Nostr relay access at venue
- More complex client implementation
- Depends on relay availability

Recommended Implementation Order

Phase 1: Immediate Fixes (1-2 days)

1. Enable gzip compression on static assets
2. Pre-load all questions on game join
3. Implement differential score updates
4. Add connection pooling limits

Phase 2: Architecture (3-5 days)

1. Separate audience into read-only mode
2. Implement SSE for watch-only users
3. Add client-side question caching
4. Optimize PubSub broadcast batching

Phase 3: Advanced (Optional, 1 week)

1. Nostr relay integration for question distribution
2. P2P score synchronization
3. Offline-first PWA enhancements

Specific Code Changes Needed

1. Endpoint.ex: Enable compression, configure connection limits
2. GameServer.ex: Batch broadcasts, differential updates
3. PlayLive.ex: Pre-load questions, client-side caching
4. app.js: Service worker for offline caching
5. config/prod.exs: Production WebSocket tuning

Expected Results

Before: 1000 users × 1MB initial + 5KB per question = 1GB+ WiFi
    traffic
After: 1000 users × 250KB initial + 100 bytes per question = 
250MB traffic (75% reduction)

Plus: Reduced CPU, memory, and real-time sync requirements