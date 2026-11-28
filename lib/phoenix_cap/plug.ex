defmodule PhoenixCap.Plug do
  @moduledoc """
  Cap challenge and redemption endpoint with self-hosted widget assets.

      forward "/cap", PhoenixCap.Plug

  Forward the route outside the browser pipeline so the widget can send its
  challenge and redemption requests. Protect the action that consumes the
  token with your app's usual pipeline.
  """

  @behaviour Plug
  import Plug.Conn

  alias PhoenixCap.Challenge
  alias PhoenixCap.JSON

  @asset_dir Path.expand("../../assets", __DIR__)
  @asset_files [
    {"phoenix_cap.css", "text/css"},
    {"phoenix_cap.js", "text/javascript"},
    {"cap.min.js", "text/javascript"},
    {"wasm/cap_wasm_bg.wasm", "application/wasm"},
    {"wasm/hashwx.wasm", "application/wasm"}
  ]

  @assets (for {name, content_type} <- @asset_files, into: %{} do
             path = Path.join(@asset_dir, name)
             @external_resource path
             {name, {content_type, File.read(path)}}
           end)

  @impl Plug
  @doc "Accepts the options supplied to the forwarded Plug."
  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @impl Plug
  @doc "Serves widget assets and handles the relative `POST /challenge` and `POST /redeem` paths."
  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(%Plug.Conn{method: method, path_info: ["assets" | path]} = conn, _opts)
      when method in ["GET", "HEAD"] do
    case Map.get(@assets, Enum.join(path, "/")) do
      {content_type, {:ok, contents}} ->
        conn
        |> put_resp_content_type(content_type, nil)
        |> put_resp_header("x-content-type-options", "nosniff")
        |> send_resp(200, if(method == "HEAD", do: "", else: contents))

      _ ->
        send_resp(conn, 404, "not found")
    end
  end

  def call(%Plug.Conn{method: "POST", path_info: ["challenge"]} = conn, _opts) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, JSON.encode!(Challenge.create()))
  end

  def call(%Plug.Conn{method: "POST", path_info: ["redeem"]} = conn, _opts) do
    with {:ok, conn, params} <- read_json(conn),
         {:ok, response} <- Challenge.redeem(conn, params) do
      json(conn, 200, response)
    else
      {:error, message} when is_binary(message) ->
        json(conn, 200, %{success: false, message: message})
    end
  end

  def call(conn, _opts) do
    send_resp(conn, 404, "not found")
  end

  defp read_json(%Plug.Conn{body_params: %Plug.Conn.Unfetched{}} = conn) do
    case read_body(conn) do
      {:ok, "", conn} ->
        {:ok, conn, %{}}

      {:ok, body, conn} ->
        case JSON.decode(body) do
          {:ok, params} -> {:ok, conn, params}
          {:error, _reason} -> {:error, "Invalid body"}
        end

      {:more, _partial, _conn} ->
        {:error, "Invalid body"}

      {:error, _reason} ->
        {:error, "Invalid body"}
    end
  end

  defp read_json(%Plug.Conn{body_params: params} = conn) when is_map(params) do
    {:ok, conn, params}
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, JSON.encode!(body))
  end
end
