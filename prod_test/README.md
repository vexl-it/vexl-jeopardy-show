# Quiz Show Production Load Testing Suite

This directory contains comprehensive load testing tools for the Quiz Show application running on https://quiz-show.fly.dev/.

## 🎯 Test Overview

The test suite simulates a realistic game scenario with:
- **500 audience players** (play-along participants)
- **3 stage players** (competitive contestants)
- **1 game host** (managing game flow)
- **Real-time WebSocket connections**
- **Full game simulation** with questions and answers

## 📁 Test Files

### Core Test Scripts

- **`production_test_suite.exs`** - Main orchestrated test runner
- **`load_test.exs`** - Large-scale audience player simulation
- **`game_host_simulator.exs`** - Game host and stage player simulation
- **`websocket_test.exs`** - WebSocket connection stress testing

## 🚀 Quick Start

### Run Complete Test Suite
```bash
# Full production test with default settings
elixir test/production_test_suite.exs

# Custom configuration
elixir test/production_test_suite.exs \
  --host https://quiz-show.fly.dev \
  --audience-count 500 \
  --stage-count 3 \
  --test-duration 15 \
  --output-file results.json
```

### Individual Test Components

#### 1. WebSocket Stress Test Only
```bash
elixir test/websocket_test.exs https://quiz-show.fly.dev 100
```

#### 2. Audience Load Test Only
```bash
elixir test/load_test.exs \
  --host https://quiz-show.fly.dev \
  --audience-count 500 \
  --stage-count 3
```

#### 3. Host & Stage Player Simulation Only
```bash
elixir test/game_host_simulator.exs https://quiz-show.fly.dev
```

## ⚙️ Configuration Options

### Production Test Suite Options

| Option | Description | Default |
|--------|-------------|---------|
| `--host` | Production host URL | `https://quiz-show.fly.dev` |
| `--audience-count` | Number of audience players | `500` |
| `--stage-count` | Number of stage players | `3` |
| `--test-duration` | Test duration in minutes | `15` |
| `--websocket-test` | Enable WebSocket stress test | `true` |
| `--full-simulation` | Enable complete game simulation | `true` |
| `--performance-only` | Only collect performance metrics | `false` |
| `--output-file` | Save detailed report to file | None |

### Example Configurations

#### Light Load Test (Development)
```bash
elixir test/production_test_suite.exs \
  --audience-count 50 \
  --stage-count 2 \
  --test-duration 5
```

#### Heavy Load Test (Stress Testing)
```bash
elixir test/production_test_suite.exs \
  --audience-count 1000 \
  --stage-count 5 \
  --test-duration 30 \
  --output-file stress_test_results.json
```

#### WebSocket Focus Test
```bash
elixir test/production_test_suite.exs \
  --websocket-test \
  --full-simulation false \
  --audience-count 1000
```

## 📊 Test Phases

### Phase 1: WebSocket Stress Test
- Establishes multiple concurrent WebSocket connections
- Tests connection stability and message throughput
- Measures latency and error rates
- Duration: ~2-5 minutes

### Phase 2: Game Simulation Setup
- Creates test game with unique code
- Connects stage players (competitive contestants)
- Connects audience players in batches
- Duration: ~2-3 minutes

### Phase 3: Live Game Play
- Host reveals questions with realistic timing
- Players submit answers with varied response times
- Real-time score updates and leaderboards
- Duration: ~10-15 minutes (depends on question count)

### Phase 4: Performance Monitoring
- Collects memory usage metrics
- Measures response times and error rates
- Monitors concurrent connection counts
- Duration: Throughout entire test

### Phase 5: Results & Cleanup
- Generates comprehensive test report
- Calculates performance scores
- Provides optimization recommendations
- Cleans up test connections
- Duration: ~1 minute

## 📈 Metrics Collected

### Connection Metrics
- Total connections attempted/established
- Connection success rate
- WebSocket stability over time
- Reconnection success rate

### Performance Metrics
- Average/P95/P99 response times
- Memory usage (peak/average)
- Message throughput (messages/second)
- Error rates and types

### Game-Specific Metrics
- Player participation rates
- Answer submission timing
- Real-time update delivery
- Leaderboard update performance

## 🎯 Expected Results

### Healthy System Indicators
- **Connection Success Rate**: >95%
- **WebSocket Stability**: >98% connections remain stable
- **Average Latency**: <100ms
- **Memory Usage**: Stable growth, no memory leaks
- **Error Rate**: <1%

### Performance Benchmarks
- **500 concurrent connections**: Should handle smoothly
- **Message throughput**: >1000 messages/second
- **Game flow**: No delays in question/answer flow
- **Real-time updates**: <200ms delivery time

## 🔧 Troubleshooting

### Common Issues

#### Connection Failures
```
❌ Failed to establish WebSocket connections
```
**Solutions:**
- Check if host URL is accessible
- Verify WebSocket endpoint is available
- Consider reducing connection batch size
- Check firewall/proxy settings

#### Memory Issues
```
⚠️  High memory usage detected
```
**Solutions:**
- Monitor for memory leaks in the application
- Consider reducing concurrent connection count
- Check database connection pooling

#### Timeout Errors
```
❌ WebSocket connection timeout
```
**Solutions:**
- Increase connection timeout values
- Check network latency to production server
- Verify server can handle connection load

### Performance Optimization Tips

1. **Batch Connections**: Connect users in batches rather than all at once
2. **Realistic Timing**: Use realistic delays between user actions
3. **Connection Pooling**: Reuse WebSocket connections where possible
4. **Monitoring**: Continuously monitor server resources during tests

## 📋 Test Scenarios

### Scenario 1: Peak Load Simulation
Simulates the highest expected load during a popular quiz show.
```bash
elixir test/production_test_suite.exs \
  --audience-count 1000 \
  --stage-count 5 \
  --test-duration 20
```

### Scenario 2: Sustained Load Test
Tests system stability over extended periods.
```bash
elixir test/production_test_suite.exs \
  --audience-count 300 \
  --stage-count 3 \
  --test-duration 60
```

### Scenario 3: Connection Stress Test
Focuses on connection establishment and stability.
```bash
elixir test/websocket_test.exs https://quiz-show.fly.dev 2000
```

## 🔍 Reading Test Results

### Sample Output
```
🎯 QUIZ SHOW PRODUCTION TEST SUMMARY
====================================
Host: https://quiz-show.fly.dev
Test Duration: 1200 seconds
Total Participants Simulated: 503

📊 Overall Score: 87.3/100

Performance Breakdown:
- WebSocket Reliability: 95.2/100
- Game Performance: 89.1/100
- System Stability: 77.6/100

🔍 Key Metrics:
WebSocket Test: 98.2% success rate, 67ms avg latency
Game Simulation: 503 participants simulated
Memory Usage: Peak 1456MB, Average 1203MB

💡 Recommendations:
  • System performed well under load - no immediate recommendations
```

### Score Interpretation
- **90-100**: Excellent performance, ready for production
- **80-89**: Good performance, minor optimizations recommended
- **70-79**: Acceptable performance, some issues need attention
- **<70**: Performance issues require investigation

## 📝 Reporting Issues

When reporting performance issues, include:
1. Complete test command used
2. Full console output
3. System specifications (if running locally)
4. Network conditions
5. Time of test execution

## 🔄 Continuous Integration

To integrate with CI/CD pipelines:

```yaml
# Example GitHub Actions step
- name: Run Production Load Test
  run: |
    elixir test/production_test_suite.exs \
      --audience-count 100 \
      --test-duration 5 \
      --output-file ci_results.json
```

## 📚 Additional Resources

- [Phoenix LiveView Documentation](https://hexdocs.pm/phoenix_live_view/)
- [WebSocket Load Testing Best Practices](https://example.com)
- [Elixir Concurrent Programming Guide](https://example.com)

---

**Note**: These tests simulate heavy load on the production system. Coordinate with the operations team before running large-scale tests to avoid impacting real users.