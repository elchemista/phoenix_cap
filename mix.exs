defmodule PhoenixCap.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/elchemista/phoenix_cap"

  def project do
    [
      app: :phoenix_cap,
      name: "PhoenixCap",
      version: @version,
      elixir: "~> 1.19",
      build_embedded: Mix.env() == :prod,
      start_permanent: Mix.env() == :prod,
      description:
        "Self-hosted Cap CAPTCHA for Phoenix controllers and LiveView with a bundled WebAssembly solver",
      source_url: @source_url,
      homepage_url: @source_url,
      package: package(),
      docs: docs(),
      test_coverage: [summary: [threshold: 90]],
      test_ignore_filters: [&String.starts_with?(&1, "test/support/")],
      dialyzer: [plt_add_apps: [:mix]],
      deps: deps()
    ]
  end

  def application do
    [mod: {PhoenixCap.Application, []}, extra_applications: [:logger, :crypto]]
  end

  defp package do
    [
      name: "phoenix_cap",
      maintainers: ["Yuriy Zhar"],
      files: ~w(assets lib guides mix.exs README.md CHANGELOG.md RELEASE.md LICENSE),
      licenses: ["MIT", "Apache-2.0"],
      links: %{"GitHub" => @source_url, "Upstream Cap" => "https://github.com/tiagozip/cap"}
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v#{@version}",
      extras: ["README.md", "guides/javascript.md", "CHANGELOG.md", "RELEASE.md", "LICENSE"],
      groups_for_modules: [
        "Phoenix integration": [PhoenixCap, PhoenixCap.Components, PhoenixCap.RequireToken],
        "Protocol and adapters": [PhoenixCap.Challenge, PhoenixCap.Plug, PhoenixCap.Token]
      ]
    ]
  end

  defp deps do
    [
      {:plug, "~> 1.20 and >= 1.20.4"},
      {:phoenix_live_view, "~> 1.0", optional: true},
      {:ex_doc, "~> 0.40.3", only: :dev, runtime: false},
      {:credo, "~> 1.7.19", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4.7", only: [:dev, :test], runtime: false}
    ]
  end
end
