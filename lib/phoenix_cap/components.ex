if Code.ensure_loaded?(Phoenix.Component) do
  defmodule PhoenixCap.Components do
    @moduledoc """
    HEEx components for the PhoenixCap assets and widget.

    Add `<PhoenixCap.Components.assets />` to your root layout and render
    `<PhoenixCap.Components.widget id="signup-captcha" />` in your form.
    """

    use Phoenix.Component

    @default_endpoint "/cap"

    @doc """
    Loads the widget and theme from the endpoint. Render once in the root layout.

        <PhoenixCap.Components.assets />

    For a custom mount, pass the same public path to both components.
    """
    attr(:endpoint, :string,
      default: @default_endpoint,
      doc: "Public path where PhoenixCap is mounted."
    )

    attr(:nonce, :string, default: nil, doc: "Optional CSP nonce for the widget script.")

    @spec assets(map()) :: Phoenix.LiveView.Rendered.t()
    def assets(assigns) do
      assigns =
        assign(assigns, :assets_path, String.trim_trailing(assigns.endpoint, "/") <> "/assets")

      ~H"""
      <link rel="stylesheet" href={@assets_path <> "/phoenix_cap.css"} />
      <script type="module" nonce={@nonce} src={@assets_path <> "/phoenix_cap.js"}>
      </script>
      """
    end

    @doc """
    Renders a widget with a stable DOM ID. An enclosing form automatically
    submits the hidden `cap-token` field. To position the widget elsewhere,
    set `form` to the target form's ID.

        <PhoenixCap.Components.widget id="signup-check" form="signup" />

    A standalone widget emits a `solve` event with the token in
    `event.detail.token`. See the [JavaScript guide](javascript.md).
    """
    attr(:id, :string, required: true, doc: "Stable DOM ID of the widget.")

    attr(:endpoint, :string,
      default: @default_endpoint,
      doc: "Public path where PhoenixCap is mounted."
    )

    attr(:form, :string, default: nil, doc: "DOM ID of the form to associate with the widget.")

    attr(:required, :boolean,
      default: true,
      doc: "Require a solved widget before submitting its form."
    )

    attr(:rest, :global)

    @spec widget(map()) :: Phoenix.LiveView.Rendered.t()
    def widget(assigns) do
      ~H"""
      <phoenix-cap
        id={@id}
        form={@form}
        required={@required}
        data-cap-api-endpoint={@endpoint}
        {@rest}
        phx-update="ignore"
      >
      </phoenix-cap>
      """
    end
  end
end
