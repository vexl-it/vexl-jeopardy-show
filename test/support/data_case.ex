defmodule QuizShow.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  Since this app uses Mnesia instead of Ecto, we handle
  Mnesia table cleanup for testing.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      alias QuizShow.Games
      alias QuizShow.Questions
      alias QuizShow.PlayerTypes

      import QuizShow.DataCase
    end
  end

  setup tags do
    setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  For Mnesia, we clear the tables before each test.
  """
  def setup_sandbox(_tags) do
    # Clear all Mnesia tables before each test
    clear_mnesia_tables()
    :ok
  end

  defp clear_mnesia_tables do
    # Clear all data from Mnesia tables
    :mnesia.clear_table(:games)
    :mnesia.clear_table(:categories)
    :mnesia.clear_table(:questions)
    :mnesia.clear_table(:player_answers)
  rescue
    # If tables don't exist yet, that's fine
    _ -> :ok
  end
end
