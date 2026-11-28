defmodule PhoenixCap.JSON do
  @moduledoc false

  @spec encode!(term()) :: binary()
  def encode!(term) do
    json_library().encode!(term)
  end

  @spec decode(binary()) :: {:ok, term()} | {:error, term()}
  def decode(term) do
    json_library().decode(term)
  end

  defp json_library do
    Application.get_env(:phoenix_cap, :json_library, Elixir.JSON)
  end
end
