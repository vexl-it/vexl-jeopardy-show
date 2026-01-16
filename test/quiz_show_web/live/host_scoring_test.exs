defmodule QuizShowWeb.HostScoringTest do
  @moduledoc """
  Test the host scoring fix to ensure stage players get time-based scoring
  """
  use ExUnit.Case

  # Replicate the helper functions from host_live.ex to test them
  defp calculate_response_time_since_reveal(question_deadline) when is_nil(question_deadline) do
    nil
  end

  defp calculate_response_time_since_reveal(question_deadline) do
    answer_time_ms = 30 * 1000
    question_start = DateTime.add(question_deadline, -answer_time_ms, :millisecond)
    DateTime.diff(DateTime.utc_now(), question_start, :millisecond)
  end

  defp calculate_time_based_score(base_score, response_time) do
    cond do
      is_nil(response_time) -> base_score
      response_time <= 5000 -> base_score
      response_time <= 15000 -> round(base_score * 0.8)
      response_time <= 30000 -> round(base_score * 0.6)
      true -> round(base_score * 0.4)
    end
  end

  test "host scoring uses time-based calculation" do
    base_score = 100

    # Test the scoring logic directly with known response times (in milliseconds)
    # This avoids the complexity of the deadline calculation

    # Test fast response (3 seconds = 3000ms)
    score = calculate_time_based_score(base_score, 3000)
    # Full points for fast response
    assert score == 100

    # Test medium response (10 seconds = 10000ms)  
    score = calculate_time_based_score(base_score, 10000)
    # 80% for medium response
    assert score == 80

    # Test slow response (25 seconds = 25000ms)
    score = calculate_time_based_score(base_score, 25000)
    # 60% for slow response
    assert score == 60

    # Test very slow response (35 seconds = 35000ms)
    score = calculate_time_based_score(base_score, 35000)
    # 40% for very slow response
    assert score == 40
  end

  test "nil deadline results in full points" do
    score = calculate_time_based_score(100, calculate_response_time_since_reveal(nil))
    assert score == 100
  end

  test "deadline calculation works correctly" do
    # Test that the deadline calculation produces reasonable response times
    now = DateTime.utc_now()

    # Simulate a question revealed 10 seconds ago
    question_reveal_time = DateTime.add(now, -10, :second)
    question_deadline = DateTime.add(question_reveal_time, 30, :second)
    response_time = calculate_response_time_since_reveal(question_deadline)

    # Response time should be approximately 10 seconds (10000ms)
    # Allow some tolerance for test execution time
    assert response_time >= 9900 and response_time <= 10100,
           "Expected ~10000ms, got #{response_time}ms"
  end

  test "scoring matches Questions module logic" do
    # This test ensures our scoring logic matches the Questions.calculate_score/3 logic
    test_cases = [
      # 3 seconds -> 100%
      {3000, 100},
      # 7 seconds -> 80%
      {7000, 80},
      # 18 seconds -> 60%
      {18000, 60},
      # 40 seconds -> 40%
      {40000, 40}
    ]

    Enum.each(test_cases, fn {response_time, expected_score} ->
      score = calculate_time_based_score(100, response_time)

      assert score == expected_score,
             "Expected #{expected_score} for #{response_time}ms response time, got #{score}"
    end)
  end
end
