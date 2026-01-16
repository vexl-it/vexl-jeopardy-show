defmodule QuizShowWeb.PageControllerTest do
  use QuizShowWeb.ConnCase

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Join Game"
  end
end
