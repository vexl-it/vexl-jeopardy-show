# Claude Context for Quiz Show Elixir Project

## Development Notes
- Use the `vexljeopardy` project as a blueprint for the Elixir application structure and features. Its located in ../vexljeopardy/src/ folder.

### Project Features:
- Real-time answer statistics and voting percentages
- Mobile-first responsive design 
- Professional stage broadcast experience
- Load tested for 500+ concurrent users
- WebSocket real-time communication
- Mnesia Realtime Database

### Seeding Questions
To seed the database with Bitcoin quiz questions from the JSON file:

```bash
# Import questions from priv/data/bitcoin_quiz_questions.json
mix seed

# Clear all data and import fresh
mix seed --clear --import

# Clear only
mix seed --clear
```

**Note**: Data is stored in RAM-only Mnesia tables and will be lost on application restart. Run `mix seed` after each restart to reload questions.

### Application Management
- Do not start the app because the app is already running if you need to restart please ask me