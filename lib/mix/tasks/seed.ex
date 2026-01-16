defmodule Mix.Tasks.Seed do
  @moduledoc """
  Mix task for seeding the quiz show database with questions.

  ## Examples

      # Import Bitcoin quiz questions
      mix seed

      # Clear all data
      mix seed --clear

      # Import Bitcoin questions after clearing
      mix seed --clear --import
  """

  use Mix.Task
  require Logger

  @shortdoc "Seeds the quiz show database with questions"

  def run(args) do
    Mix.Task.run("app.start")

    {opts, _args, _invalid} =
      OptionParser.parse(args,
        switches: [clear: :boolean, import: :boolean],
        aliases: [c: :clear, i: :import]
      )

    cond do
      opts[:clear] && opts[:import] ->
        Logger.info("Clearing existing data and importing Bitcoin questions...")
        QuizShow.Seed.clear_all_data()
        QuizShow.Seed.run()

      opts[:clear] ->
        Logger.info("Clearing all quiz data...")
        QuizShow.Seed.clear_all_data()

      true ->
        Logger.info("Importing Bitcoin quiz questions...")
        QuizShow.Seed.run()
    end
  end
end
