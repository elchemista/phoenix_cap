defmodule PhoenixCap do
  @moduledoc """
  Mounts the Cap endpoints and verifies one-time tokens in Phoenix.

  Add `plug PhoenixCap` before your router in `endpoint.ex`. The plug serves
  Cap under `/cap`. Set `:at` to mount it at a different path.

  In a controller, add `use PhoenixCap, only: [:create]` after
  `use MyAppWeb, :controller` to require a token for the create action.
  Plain `use PhoenixCap` protects every action in that controller.
  """

  @behaviour Plug

  alias PhoenixCap.Verification

  @typedoc "Source of the Phoenix endpoint and its signing configuration."
  @type context :: Plug.Conn.t() | Phoenix.LiveView.Socket.t() | module()

  @typedoc "A successful check consumes the token. A token adapter may return additional errors."
  @type verification_result :: :ok | {:error, PhoenixCap.Token.reason()}

  @impl Plug
  @doc "Builds the path prefix for the endpoint plug. The default mount is `/cap`."
  @spec init(keyword()) :: [String.t()]
  def init(opts) do
    case Keyword.validate!(opts, at: "/cap")[:at] do
      "/" <> _ = path ->
        String.split(path, "/", trim: true)

      path ->
        raise ArgumentError, "expected :at to be an absolute URL path, got: #{inspect(path)}"
    end
  end

  @impl Plug
  @doc "Handles requests under the mount and passes other connections to the next plug."
  @spec call(Plug.Conn.t(), [String.t()]) :: Plug.Conn.t()
  def call(conn, prefix) do
    case Enum.split(conn.path_info, length(prefix)) do
      {^prefix, rest} ->
        conn |> Plug.forward(rest, PhoenixCap.Plug, []) |> Plug.Conn.halt()

      _ ->
        conn
    end
  end

  @doc """
  Adds `PhoenixCap.RequireToken` to a controller's plug pipeline.
  Pass `only: [:create, :update]` to select the protected actions.

      use MyAppWeb, :controller
      use PhoenixCap, only: [:create]

  The action receives its usual connection and parameters after a successful
  check. A missing, invalid, expired or previously consumed token returns HTTP 422.
  """
  defmacro __using__(opts) do
    quote do
      plug(PhoenixCap.RequireToken, unquote(opts))
    end
  end

  @doc """
  Verifies and consumes a Cap verification token using a Plug connection,
  a Phoenix LiveView socket, or a Phoenix endpoint.

      case PhoenixCap.verify(socket, params["cap-token"]) do
        :ok -> {:noreply, assign(socket, :verified, true)}
        {:error, _reason} -> {:noreply, put_flash(socket, :error, "Please verify again.")}
      end

  Run this check when the protected action executes. Each verification token
  can succeed once and expires after 20 minutes.
  """
  @spec verify(context(), term()) :: verification_result()
  def verify(context, token) do
    Verification.verify(context, token)
  end

  @doc """
  Verifies and consumes a Cap verification token using configured token options.

  Configure `:token_context` with the endpoint that issued the token to use
  this form from a process that has no connection or LiveView socket.

      config :phoenix_cap, token_context: MyAppWeb.Endpoint
  """
  @spec verify(term()) :: verification_result()
  def verify(token) do
    Verification.verify(nil, token)
  end
end
