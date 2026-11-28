defmodule PhoenixCap.Token do
  @moduledoc """
  Behaviour for configured verification token modules.

  The configured token module follows the same API shape as `Phoenix.Token`:

      config :phoenix_cap,
        token_module: Phoenix.Token

  Custom token modules should implement `sign/3` and `verify/4` with the same
  argument order.
  """

  @typedoc "Failure reported by the configured signing module."
  @type reason :: term()

  @doc "Signs the verification payload using the endpoint context and configured salt."
  @callback sign(term(), binary(), term()) :: binary()
  @doc "Authenticates the token and returns its payload. Honor the supplied `:max_age` in seconds."
  @callback verify(term(), binary(), binary(), keyword()) :: {:ok, term()} | {:error, reason()}
end
