defmodule QuizShow.GameGrid do
  @moduledoc """
  Static game grid structure that pre-calculates the jeopardy board layout.
  This eliminates the need for complex dynamic calculations during gameplay.
  """

  defstruct [
    :game_id,
    :round_1,
    :round_2,
    :categories,
    :created_at
  ]

  defmodule GridPosition do
    @moduledoc """
    Represents a single position in the jeopardy grid.
    """
    defstruct [
      :row,
      :col,
      :category_id,
      :question_id,
      :question,
      :score_value,
      :difficulty
    ]
  end

  defmodule RoundGrid do
    @moduledoc """
    Represents the grid for a single round.
    """
    defstruct [
      :round_number,
      # 2D array: positions[row][col] = GridPosition
      :positions,
      # List of category names/ids for column headers
      :categories,
      # List of score values for row headers
      :values
    ]
  end

  @doc """
  Creates a new game grid from categories and game settings.
  """
  def create_game_grid(game_id, categories, game_settings \\ %{}) do
    questions_per_category = Map.get(game_settings, :questions_per_category, 5)
    categories_per_round = Map.get(game_settings, :categories_per_round, 4)

    # Sort categories by position and ensure we have enough questions for one round
    valid_categories =
      categories
      |> Enum.filter(&(&1.is_active && has_enough_questions?(&1, questions_per_category)))
      |> Enum.sort_by(& &1.position)

    # We need enough categories for both rounds (different categories per round)
    total_categories_needed = categories_per_round * 2

    if length(valid_categories) < total_categories_needed do
      {:error, :insufficient_categories}
    else
      # Use first N categories for round 1, next N categories for round 2
      round_1_categories = Enum.take(valid_categories, categories_per_round)

      round_2_categories =
        Enum.slice(valid_categories, categories_per_round, categories_per_round)

      round_1 = create_round_grid(1, round_1_categories, questions_per_category)
      round_2 = create_round_grid(2, round_2_categories, questions_per_category)

      all_used_categories = round_1_categories ++ round_2_categories

      grid = %__MODULE__{
        game_id: game_id,
        round_1: round_1,
        round_2: round_2,
        categories: Enum.map(all_used_categories, &{&1.id, &1.name}),
        created_at: DateTime.utc_now()
      }

      {:ok, grid}
    end
  end

  @doc """
  Gets the grid position for a specific question.
  """
  def get_question_position(grid, question_id, round) do
    round_grid = if round == 2, do: grid.round_2, else: grid.round_1

    Enum.find_value(round_grid.positions, fn row ->
      Enum.find(row, fn pos -> pos.question_id == question_id end)
    end)
  end

  @doc """
  Gets the score value for a question based on its grid position.
  """
  def get_question_score(grid, question_id, round) do
    case get_question_position(grid, question_id, round) do
      %GridPosition{score_value: value} -> value
      # fallback
      nil -> 100
    end
  end

  @doc """
  Gets all questions for a specific round.
  """
  def get_round_questions(grid, round) do
    round_grid = if round == 2, do: grid.round_2, else: grid.round_1

    round_grid.positions
    |> List.flatten()
    |> Enum.map(& &1.question)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  Gets questions for a specific category in a round.
  """
  def get_category_questions(grid, category_id, round) do
    round_grid = if round == 2, do: grid.round_2, else: grid.round_1

    # Find the column index for this category
    col_index = Enum.find_index(round_grid.categories, &(elem(&1, 0) == category_id))

    if col_index do
      round_grid.positions
      |> Enum.map(&Enum.at(&1, col_index))
      |> Enum.map(& &1.question)
      |> Enum.reject(&is_nil/1)
    else
      []
    end
  end

  @doc """
  Gets the grid structure for rendering in templates.
  """
  def get_render_data(grid, round) do
    round_grid = if round == 2, do: grid.round_2, else: grid.round_1

    %{
      categories: round_grid.categories,
      values: round_grid.values,
      positions: round_grid.positions
    }
  end

  @doc """
  Updates a question in the game grid when it changes (e.g., answered state).
  Returns updated grid or original grid if question not found.
  """
  def update_question_in_grid(grid, updated_question) do
    updated_round_1 = update_question_in_round_grid(grid.round_1, updated_question)
    updated_round_2 = update_question_in_round_grid(grid.round_2, updated_question)

    %{grid | round_1: updated_round_1, round_2: updated_round_2}
  end

  # Private functions

  defp update_question_in_round_grid(round_grid, updated_question) do
    updated_positions =
      Enum.map(round_grid.positions, fn row ->
        Enum.map(row, fn position ->
          if position.question_id == updated_question.id do
            %{position | question: updated_question}
          else
            position
          end
        end)
      end)

    %{round_grid | positions: updated_positions}
  end

  defp create_round_grid(round_number, categories, questions_per_category) do
    base_value = if round_number == 2, do: 200, else: 100
    values = Enum.map(0..(questions_per_category - 1), &(base_value + &1 * base_value))

    # Create 2D array of positions
    positions =
      Enum.map(0..(questions_per_category - 1), fn row ->
        Enum.with_index(categories, fn category, col ->
          questions =
            get_category_questions_for_round(category, round_number, questions_per_category)

          question = Enum.at(questions, row)

          %GridPosition{
            row: row,
            col: col,
            category_id: category.id,
            question_id: if(question, do: question.id),
            question: question,
            score_value: Enum.at(values, row),
            difficulty: if(question, do: question.difficulty)
          }
        end)
      end)

    %RoundGrid{
      round_number: round_number,
      positions: positions,
      categories: Enum.map(categories, &{&1.id, &1.name}),
      values: values
    }
  end

  defp get_category_questions_for_round(category, round_number, questions_per_category) do
    questions = category.questions || []

    # Sort questions by difficulty to ensure consistent grid positioning
    sorted_questions = sort_questions_by_difficulty(questions)

    case round_number do
      1 ->
        Enum.slice(sorted_questions, 0, questions_per_category)

      2 ->
        # Since we use different categories for round 2, use the same question range (0-4)
        # from the round 2 categories, rather than trying to use questions 5-9
        Enum.slice(sorted_questions, 0, questions_per_category)
    end
  end

  defp sort_questions_by_difficulty(questions) do
    difficulty_order = %{"easy" => 1, "moderate" => 2, "medium" => 3, "tough" => 4, "hard" => 5}

    Enum.sort_by(questions, fn question ->
      {Map.get(difficulty_order, question.difficulty, 99), question.id}
    end)
  end

  defp has_enough_questions?(category, required_count) do
    question_count = length(category.questions || [])
    question_count >= required_count
  end
end
