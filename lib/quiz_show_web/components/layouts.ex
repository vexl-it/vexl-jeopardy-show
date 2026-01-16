defmodule QuizShowWeb.Layouts do
  @moduledoc """
  This module holds different layouts used by your application.

  See the `layouts` directory for all templates available.
  The "root" layout is a skeleton rendered as part of the
  application router. The "app" layout is set as the default
  layout on both `use QuizShowWeb, :controller` and
  `use QuizShowWeb, :live_view`.
  """
  use QuizShowWeb, :html

  embed_templates "layouts/*"
end
