defmodule Mix.Tasks.PhoenixCap.Update do
  @moduledoc """
  Updates bundled Cap widget and WASM assets from npm.

      mix phoenix_cap.update
      mix phoenix_cap.update --widget latest --wasm latest
      mix phoenix_cap.update --widget 0.1.65 --wasm 0.0.8
      mix phoenix_cap.update --no-wasm

  The task intentionally uses `npm pack` instead of depending on a JavaScript
  package manager layout in this repository. It copies only the files
  PhoenixCap vendors.
  """

  use Mix.Task

  @shortdoc "Updates bundled Cap widget and WASM assets"

  @widget_package "@cap.js/widget"
  @wasm_package "@cap.js/wasm"

  @widget_files [
    {"cap.min.js", "cap.min.js"},
    {"cap-floating.min.js", "cap-floating.min.js"},
    {"cap.d.ts", "cap.d.ts"},
    {"wasm-hashes.min.js", "wasm-hashes.min.js"},
    {"LICENSE", "CAP_WIDGET_LICENSE"}
  ]
  @optional_widget_files [{"cap.compat.min.js", "cap.compat.min.js"}]

  @wasm_files [
    {"browser/cap_wasm_bg.wasm", "wasm/cap_wasm_bg.wasm"},
    {"browser/cap_wasm.js", "wasm/cap_wasm.js"},
    {"browser/cap_wasm.d.ts", "wasm/cap_wasm.d.ts"},
    {"browser/cap_wasm_bg.wasm.d.ts", "wasm/cap_wasm_bg.wasm.d.ts"}
  ]
  @optional_wasm_files [{"browser/hashwx.wasm", "wasm/hashwx.wasm"}]

  @impl Mix.Task
  @doc "Downloads widget and browser WASM assets and records their versions in the destination."
  @spec run([String.t()]) :: :ok | nil
  def run(args) do
    {opts, _argv, invalid} =
      OptionParser.parse(args,
        strict: [
          widget: :string,
          wasm: :string,
          assets_dir: :string,
          no_wasm: :boolean
        ]
      )

    if invalid != [] do
      Mix.raise("Invalid options: #{inspect(invalid)}")
    end

    assets_dir = Keyword.get(opts, :assets_dir, "assets")
    widget_version = Keyword.get(opts, :widget, "latest")
    wasm_version = Keyword.get(opts, :wasm, "latest")
    include_wasm? = !Keyword.get(opts, :no_wasm, false)

    widget = read_package!(@widget_package, widget_version, @widget_files, @optional_widget_files)

    wasm =
      if include_wasm? do
        read_package!(@wasm_package, wasm_version, @wasm_files, @optional_wasm_files)
      end

    File.mkdir_p!(assets_dir)
    write_assets!(assets_dir, widget.files)
    if wasm, do: write_assets!(assets_dir, wasm.files)
    write_versions!(assets_dir, widget, wasm)

    Mix.shell().info("Updated Cap assets in #{assets_dir}")
    Mix.shell().info("  widget: #{widget.version}")

    if wasm do
      Mix.shell().info("  wasm:   #{wasm.version}")
    end
  end

  defp read_package!(package, requested_version, required_files, optional_files) do
    version = resolve_version!(package, requested_version)

    with_tmp_dir(fn tmp_dir ->
      package_dir = download_package!(package, version, tmp_dir)

      required =
        Enum.map(required_files, fn {source, destination} ->
          {destination, File.read!(Path.join(package_dir, source))}
        end)

      optional =
        Enum.map(optional_files, fn {source, destination} ->
          {destination, read_optional_file!(Path.join(package_dir, source))}
        end)

      %{version: version, files: required ++ optional}
    end)
  end

  defp read_optional_file!(path) do
    case File.read(path) do
      {:ok, contents} -> contents
      {:error, :enoent} -> nil
      {:error, reason} -> raise File.Error, reason: reason, action: "read file", path: path
    end
  end

  defp write_assets!(assets_dir, files) do
    Enum.each(files, fn
      {name, nil} ->
        path = Path.join(assets_dir, name)

        case File.rm(path) do
          :ok -> :ok
          {:error, :enoent} -> :ok
          {:error, reason} -> raise File.Error, reason: reason, action: "remove file", path: path
        end

      {name, contents} ->
        path = Path.join(assets_dir, name)
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, contents)
    end)
  end

  defp resolve_version!(package, "latest") do
    case System.cmd("npm", ["view", package, "version"], stderr_to_stdout: true) do
      {version, 0} ->
        version
        |> String.trim()
        |> require_version!(package)

      {output, _status} ->
        Mix.raise("Could not resolve latest #{package} version:\n#{output}")
    end
  end

  defp resolve_version!(_package, version), do: version

  defp require_version!("", package),
    do: Mix.raise("npm returned an empty version for #{package}")

  defp require_version!(version, _package), do: version

  defp download_package!(package, version, tmp_dir) do
    case System.cmd(
           "npm",
           [
             "pack",
             "#{package}@#{version}",
             "--pack-destination",
             tmp_dir,
             "--ignore-scripts",
             "--silent"
           ],
           stderr_to_stdout: true
         ) do
      {output, 0} ->
        tgz_name =
          output
          |> String.split("\n", trim: true)
          |> List.last()

        tgz_path = Path.join(tmp_dir, tgz_name)
        unpack_dir = Path.join(tmp_dir, "unpacked")
        File.mkdir_p!(unpack_dir)

        :ok =
          tgz_path
          |> String.to_charlist()
          |> :erl_tar.extract([:compressed, {:cwd, String.to_charlist(unpack_dir)}])

        Path.join(unpack_dir, "package")

      {output, _status} ->
        Mix.raise("Could not download #{package}@#{version}:\n#{output}")
    end
  end

  defp write_versions!(assets_dir, widget, wasm) do
    path = Path.join(assets_dir, "VERSIONS")

    wasm_line =
      if wasm do
        ["#{@wasm_package}=#{wasm.version}"]
      else
        (read_optional_file!(path) || "")
        |> String.split("\n")
        |> Enum.filter(&String.starts_with?(&1, "#{@wasm_package}="))
      end

    lines = [
      "# Generated by mix phoenix_cap.update",
      "#{@widget_package}=#{widget.version}"
    ]

    File.write!(path, Enum.join(lines ++ wasm_line, "\n") <> "\n")
  end

  defp with_tmp_dir(fun) do
    suffix = Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
    tmp_dir = Path.join(System.tmp_dir!(), "phoenix_cap_assets_#{suffix}")

    File.mkdir!(tmp_dir)

    try do
      fun.(tmp_dir)
    after
      File.rm_rf!(tmp_dir)
    end
  end
end
