defmodule PhoenixCap.Verification do
  @moduledoc false

  alias PhoenixCap.Store.ETS

  @token_ttl_seconds 20 * 60
  @default_token_salt "phoenix-cap-token"

  @spec issue(Plug.Conn.t()) :: {:ok, binary(), pos_integer()} | {:error, term()}
  def issue(conn) do
    expires = now_ms() + @token_ttl_seconds * 1000
    context = token_context(conn)

    payload = %{
      nonce: random_hex(16),
      solved_at: System.system_time(:second)
    }

    with {:ok, module} <- token_module(context),
         token when is_binary(token) <- module.sign(context, token_salt(), payload) do
      :ok = ETS.put_token(hash(token), expires)
      {:ok, token, expires}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :token_sign_failed}
    end
  end

  @spec verify(PhoenixCap.context() | nil, term()) :: PhoenixCap.verification_result()
  def verify(_source, token) when not is_binary(token) or token == "",
    do: {:error, :missing_token}

  def verify(source, token) do
    context = token_context(source)

    with {:ok, module} <- token_module(context),
         {:ok, _payload} <-
           module.verify(context, token_salt(), token, max_age: @token_ttl_seconds),
         {:ok, _expires} <- ETS.take_token(hash(token)) do
      :ok
    else
      {:error, :not_found} -> {:error, :used_or_unknown}
      {:error, :expired} -> {:error, :expired}
      {:error, reason} -> {:error, reason}
      _ -> {:error, :invalid}
    end
  end

  defp token_module(context) do
    case Application.fetch_env(:phoenix_cap, :token_module) do
      {:ok, module} -> {:ok, module}
      :error -> default_token_module(context)
    end
  end

  defp default_token_module(context) do
    if phoenix_context?(context) and Code.ensure_loaded?(Phoenix.Token) do
      {:ok, Phoenix.Token}
    else
      {:error, :missing_token_module}
    end
  end

  defp phoenix_context?(endpoint) when is_atom(endpoint) do
    Code.ensure_loaded?(endpoint) and function_exported?(endpoint, :config, 1)
  end

  defp phoenix_context?(_context), do: false

  defp token_context(source) do
    Application.get_env(:phoenix_cap, :token_context) || endpoint_context(source)
  end

  defp endpoint_context(%Plug.Conn{private: private} = conn),
    do: private[:phoenix_endpoint] || conn

  defp endpoint_context(%{__struct__: Phoenix.LiveView.Socket, endpoint: endpoint}), do: endpoint
  # Custom token modules historically receive an empty connection when no context is configured.
  defp endpoint_context(nil), do: %Plug.Conn{}
  defp endpoint_context(endpoint), do: endpoint

  defp token_salt do
    Application.get_env(:phoenix_cap, :token_salt, @default_token_salt)
  end

  defp hash(token) do
    :sha256
    |> :crypto.hash(token)
    |> Base.encode16(case: :lower)
  end

  defp random_hex(bytes) do
    bytes
    |> :crypto.strong_rand_bytes()
    |> Base.encode16(case: :lower)
  end

  defp now_ms, do: System.system_time(:millisecond)
end
