# Quiz Show Application

A real-time quiz show application built with Elixir Phoenix Liveview and Tailwind CSS. This project allows users to create and join quiz games, host live quizzes, and participate as players or audience members.

## Features

- Create and join games with unique game codes
- Host dashboard for managing questions and game flow
- Player view for participating in the game
- Audience view for spectators
- Real-time updates on scores and game status
- Responsive design for mobile and desktop devices
- WebSocket support for real-time communication
- Modern UI with Tailwind CSS

## Prerequisites

- Elixir (v1.16 or higher)
- Phoenix Framework (v1.6 or higher)
- Mnesia database (for real-time data storage)
- Mnesia store data on disk by using the DETS (Disk Erlang Term Storage) backend
- Docker (optional for containerization)
- Docker Compose (optional for multi-container setup)
- Tailwind CSS for styling
- Phoenix PubSub for real-time communication
- Phoenix Channels for WebSocket support
- Phoenix LiveDashboard for monitoring the application
- Phoenix HTML for rendering HTML templates
- Phoenix LiveView for building interactive web applications
- Phoenix Template for rendering templates
- Phoenix Framework for building web applications
- Phoenix Code Formatter for code formatting
- Phoenix Mix Tasks for running tasks in the Phoenix environment
- Phoenix LiveReload for live reloading during development
- Phoenix Assets for managing static assets

## Setup

1. Clone the repository:
```bash
git clone https://github.com/yourusername/quiz-show.git
cd quiz-show
```

2. Install dependencies:
```bash
mix deps.get
```

3. Create a `.env` file in the root directory with your configuration:
```
API_KEY=your_api_key
```

4. Start the development server:
```bash
mix phx.server
```

## Project Structure

- `lib/quiz_show`: Contains the main application logic
- `lib/quiz_show_web`: Contains the web interface, including LiveView components
- `assets`: Contains static assets like JavaScript, CSS, and images
- `priv/static`: Compiled assets for production
- `config`: Contains configuration files for the application
- `test`: Contains test files for the application
- `mix.exs`: Elixir project file with dependencies and configuration
- `README.md`: Project documentation
- `LICENSE`: License file for the project
- `CHANGELOG.md`: Change log for tracking project updates
- `CONTRIBUTING.md`: Guidelines for contributing to the project
- `CODE_OF_CONDUCT.md`: Code of conduct for project contributors
- `Dockerfile`: Docker configuration for containerization
- `docker-compose.yml`: Docker Compose configuration for multi-container setup
- `tailwind.config.js`: Tailwind CSS configuration file

## Usage

1. Create a new game as a host
2. Share the game code with players and audience
3. Players can join using the game code and their name
4. Audience members can join using the game code
5. Host can reveal questions and mark them as answered
6. Players can see their scores and the game progress
7. Audience can watch the game in real-time

## Contributing

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add some amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

## License

This project is licensed under the MIT License - see the LICENSE file for details.
