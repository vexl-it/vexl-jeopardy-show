defmodule QuizShow.QuestionsTest do
  use ExUnit.Case
  alias QuizShow.Questions
  alias QuizShow.Database

  setup do
    # Initialize in-memory database for testing
    Database.start_link()
    Database.initialize()

    # Clear all data to ensure clean test environment
    QuizShow.Seed.clear_all_data()
    :ok
  end

  describe "categories" do
    test "create_category/2 creates a new category" do
      game_id = "test_game_123"

      category_params = %{
        "name" => "Test Category",
        "description" => "A test category",
        "position" => 1
      }

      assert {:ok, category} = Questions.create_category(game_id, category_params)
      assert category.name == "Test Category"
      assert category.description == "A test category"
      assert category.position == 1
      assert category.game_id == game_id
    end

    test "list_all_categories/0 returns all categories" do
      game_id = "test_game_456"
      Questions.create_category(game_id, %{"name" => "Category 1"})
      Questions.create_category(game_id, %{"name" => "Category 2"})

      assert {:ok, categories} = Questions.list_all_categories()
      assert length(categories) >= 2
      assert Enum.any?(categories, &(&1.name == "Category 1"))
      assert Enum.any?(categories, &(&1.name == "Category 2"))
    end
  end

  describe "questions" do
    setup do
      game_id = "test_game_789"
      {:ok, category} = Questions.create_category(game_id, %{"name" => "Test Questions Category"})
      %{category_id: category.id}
    end

    test "create_question/2 creates a new question", %{category_id: category_id} do
      question_params = %{
        "text" => "What is 2 + 2?",
        "answer" => "4",
        "difficulty" => "easy",
        "choices" => ["3", "4", "5"],
        "is_final_jeopardy" => false,
        "is_active" => true
      }

      assert {:ok, question} = Questions.create_question(category_id, question_params)
      assert question.text == "What is 2 + 2?"
      assert question.answer == "4"
      assert question.difficulty == :easy
      assert question.choices == ["3", "4", "5"]
      assert question.is_final_jeopardy == false
      assert question.is_active == true
      assert question.usage_count == 0
      assert question.rating == 0.0
      assert question.rating_count == 0
    end

    test "get_question/1 retrieves a question by ID", %{category_id: category_id} do
      {:ok, created_question} =
        Questions.create_question(category_id, %{
          "text" => "Test question",
          "answer" => "Test answer"
        })

      assert {:ok, question} = Questions.get_question(created_question.id)
      assert question.id == created_question.id
      assert question.text == "Test question"
      assert question.answer == "Test answer"
    end

    test "update_question/2 updates question fields", %{category_id: category_id} do
      {:ok, question} =
        Questions.create_question(category_id, %{
          "text" => "Original text",
          "answer" => "Original answer"
        })

      update_params = %{
        "text" => "Updated text",
        "answer" => "Updated answer",
        "difficulty" => "hard"
      }

      assert {:ok, updated_question} = Questions.update_question(question.id, update_params)
      assert updated_question.text == "Updated text"
      assert updated_question.answer == "Updated answer"
      assert updated_question.difficulty == :hard
    end

    test "delete_question/1 removes a question", %{category_id: category_id} do
      {:ok, question} =
        Questions.create_question(category_id, %{
          "text" => "Question to delete",
          "answer" => "Answer to delete"
        })

      assert {:ok, _deleted_question} = Questions.delete_question(question.id)
      assert {:error, :not_found} = Questions.get_question(question.id)
    end

    test "rate_question/2 updates question rating", %{category_id: category_id} do
      {:ok, question} =
        Questions.create_question(category_id, %{
          "text" => "Rate this question",
          "answer" => "Rating answer"
        })

      # Rate with thumbs up (1)
      assert {:ok, rated_question} = Questions.rate_question(question.id, 1)
      assert rated_question.rating == 1.0
      assert rated_question.rating_count == 1

      # Rate with thumbs down (-1)
      assert {:ok, rated_question} = Questions.rate_question(question.id, -1)
      # (1 + -1) / 2 = 0
      assert rated_question.rating == 0.0
      assert rated_question.rating_count == 2
    end

    test "list_all_questions/0 returns all questions", %{category_id: category_id} do
      Questions.create_question(category_id, %{"text" => "Question 1", "answer" => "Answer 1"})
      Questions.create_question(category_id, %{"text" => "Question 2", "answer" => "Answer 2"})

      assert {:ok, questions} = Questions.list_all_questions()
      assert length(questions) >= 2
      assert Enum.any?(questions, &(&1.text == "Question 1"))
      assert Enum.any?(questions, &(&1.text == "Question 2"))
    end

    test "list_active_questions/0 returns only active questions", %{category_id: category_id} do
      Questions.create_question(category_id, %{
        "text" => "Active Question",
        "answer" => "Answer",
        "is_active" => true
      })

      Questions.create_question(category_id, %{
        "text" => "Inactive Question",
        "answer" => "Answer",
        "is_active" => false
      })

      assert {:ok, active_questions} = Questions.list_active_questions()
      active_texts = Enum.map(active_questions, & &1.text)
      assert "Active Question" in active_texts
      refute "Inactive Question" in active_texts
    end

    test "list_final_jeopardy_questions/0 returns only final jeopardy questions", %{
      category_id: category_id
    } do
      Questions.create_question(category_id, %{
        "text" => "Final Jeopardy",
        "answer" => "Answer",
        "is_final_jeopardy" => true
      })

      Questions.create_question(category_id, %{
        "text" => "Regular Question",
        "answer" => "Answer",
        "is_final_jeopardy" => false
      })

      assert {:ok, final_questions} = Questions.list_final_jeopardy_questions()
      final_texts = Enum.map(final_questions, & &1.text)
      assert "Final Jeopardy" in final_texts
      refute "Regular Question" in final_texts
    end
  end
end
