defmodule QuizShowWeb.AdminLiveTest do
  use QuizShowWeb.ConnCase
  import Phoenix.LiveViewTest

  @admin_password Application.compile_env(:quiz_show, :admin_password, "changeme")

  describe "AdminLive" do
    test "mounts successfully without authentication", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/admin")

      # Should show authentication form
      assert html =~ "Admin Access"
      assert html =~ "Enter Admin Password"
    end

    test "renders admin panel after authentication", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin")

      # Authenticate with admin password
      html =
        view
        |> form("#form", %{password: @admin_password})
        |> render_submit()

      # Should now show admin panel
      assert html =~ "Admin Panel"
      assert html =~ "Categories"
      assert html =~ "Questions"
    end

    test "shows questions tab interface when authenticated", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin")

      # Authenticate
      view
      |> form("#form", %{password: @admin_password})
      |> render_submit()

      # Switch to questions tab
      html =
        view
        |> element("button", "❓ Questions")
        |> render_click()

      assert html =~ "Questions"
      assert html =~ "+ Add Question"
      # Table header
      assert html =~ "Question"
      # Table header
      assert html =~ "Category"
      # Table header
      assert html =~ "Difficulty"
    end

    test "has proper navigation tabs", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin")

      # Authenticate
      view
      |> form("#form", %{password: @admin_password})
      |> render_submit()

      # Check for navigation tabs
      html = render(view)
      assert html =~ "📂 Categories"
      assert html =~ "❓ Questions"
      assert html =~ "🎮 Games"
      assert html =~ "📊 Statistics"
    end
  end
end
