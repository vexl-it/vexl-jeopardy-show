defmodule Mix.Tasks.VerifyData do
  @moduledoc """
  Mix task for verifying imported quiz data.

  ## Examples

      # Verify all imported data
      mix verify_data

      # Show detailed game information
      mix verify_data --details
  """

  use Mix.Task
  require Logger

  @shortdoc "Verifies imported quiz show data"

  def run(args) do
    Mix.Task.run("app.start")

    {opts, _args, _invalid} =
      OptionParser.parse(args,
        switches: [details: :boolean],
        aliases: [d: :details]
      )

    # Initialize database
    QuizShow.Database.init()

    # Check games
    games = QuizShow.Database.dirty_match_object({:games, :_, :_, :_, :_, :_, :_, :_})
    IO.puts("📊 Database Summary:")
    IO.puts("   Games: #{length(games)}")

    # Check categories  
    categories = QuizShow.Database.dirty_match_object({:categories, :_, :_, :_, :_, :_, :_})
    IO.puts("   Categories: #{length(categories)}")

    # Check questions
    questions =
      QuizShow.Database.dirty_match_object({:questions, :_, :_, :_, :_, :_, :_, :_, :_, :_, :_})

    IO.puts("   Questions: #{length(questions)}")

    # Check players
    players = QuizShow.Database.dirty_match_object({:players, :_, :_, :_, :_, :_, :_, :_})
    IO.puts("   Players: #{length(players)}")

    if opts[:details] and length(games) > 0 do
      IO.puts("\n🎮 Game Details:")

      Enum.each(games, fn {:games, id, code, status, host_id, _settings, created_at, _updated_at} ->
        IO.puts("   Game: #{code} (#{id})")
        IO.puts("   Status: #{status}")
        IO.puts("   Host: #{host_id}")
        IO.puts("   Created: #{created_at}")

        # Get categories for this game
        game_categories =
          Enum.filter(categories, fn {:categories, _cat_id, game_id, _name, _desc, _pos, _created} ->
            game_id == id
          end)

        IO.puts("   Categories (#{length(game_categories)}):")

        Enum.each(game_categories, fn {:categories, cat_id, _game_id, name, _description,
                                       position, _created_at} ->
          # Count questions in this category
          cat_questions =
            Enum.filter(questions, fn {:questions, _q_id, category_id, _text, _answer, _choices,
                                       _value, _difficulty, _answered, _revealed, _created} ->
              category_id == cat_id
            end)

          IO.puts("     #{position}. #{name} (#{length(cat_questions)} questions)")

          if length(cat_questions) > 0 do
            Enum.take(cat_questions, 2)
            |> Enum.each(fn {:questions, _q_id, _category_id, text, answer, _choices, value,
                             difficulty, _answered, _revealed, _created} ->
              IO.puts("        • #{String.slice(text, 0, 50)}... (#{value} pts, #{difficulty})")
              IO.puts("          Answer: #{answer}")
            end)

            if length(cat_questions) > 2 do
              IO.puts("        ... and #{length(cat_questions) - 2} more questions")
            end
          end
        end)

        IO.puts("")
      end)
    end

    if length(games) == 0 do
      IO.puts("\n⚠️  No data found. Run 'mix seed' to import Bitcoin quiz questions.")
    else
      IO.puts("\n✅ Data verification complete!")
    end
  end
end
