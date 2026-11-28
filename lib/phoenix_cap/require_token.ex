defmodule PhoenixCap.RequireToken do
  @moduledoc """
  Requires a valid `cap-token` request parameter. A successful check consumes
  the token and continues the pipeline. A failed check sends HTTP 422 and halts.

  Controllers can install this plug using `use PhoenixCap`. The optional
  `:only` list selects Phoenix controller actions by name.
  """

  @behaviour Plug

  import Plug.Conn

  @impl Plug
  @doc "Selects all controller actions by default, or the actions named in `:only`."
  @spec init(keyword()) :: :all | [atom()]
  def init(opts) do
    case Keyword.validate!(opts, [:only]) do
      [] ->
        :all

      [only: actions] ->
        unless is_list(actions) and actions != [] and Enum.all?(actions, &is_atom/1) do
          raise ArgumentError, "expected :only to be a non-empty list of controller action atoms"
        end

        actions
    end
  end

  @impl Plug
  @doc "Checks the parsed top-level `cap-token` parameter before a protected action runs."
  @spec call(Plug.Conn.t(), :all | [atom()]) :: Plug.Conn.t()
  def call(conn, :all), do: require_token(conn)

  def call(%{private: %{phoenix_action: action}} = conn, actions) do
    if action in actions, do: require_token(conn), else: conn
  end

  defp require_token(conn) do
    case PhoenixCap.verify(conn, Map.get(conn.params, "cap-token")) do
      :ok ->
        conn

      {:error, _reason} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(422, "Complete the CAPTCHA and try again.")
        |> halt()
    end
  end
end
