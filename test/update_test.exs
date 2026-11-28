defmodule PhoenixCap.UpdateTest do
  use ExUnit.Case, async: false

  alias Mix.Tasks.PhoenixCap.Update

  @moduletag :tmp_dir
  @widget_files ~w(cap.min.js cap-floating.min.js cap.d.ts wasm-hashes.min.js LICENSE)
  @wasm_files ~w(browser/cap_wasm_bg.wasm browser/cap_wasm.js browser/cap_wasm.d.ts browser/cap_wasm_bg.wasm.d.ts)

  setup %{tmp_dir: tmp} do
    npm = Path.join(tmp, "npm")
    File.cp!("test/support/npm", npm)
    File.chmod!(npm, 0o755)
    path = System.fetch_env!("PATH")
    System.put_env("PATH", tmp <> ":" <> path)
    on_exit(fn -> System.put_env("PATH", path) end)

    for {name, files} <- [
          {"widget", @widget_files},
          {"wasm", @wasm_files ++ ["browser/hashwx.wasm"]}
        ] do
      File.write!(Path.join(tmp, "#{name}.version"), "2\n")
      archive(tmp, "#{name}@2", files)
    end

    %{assets: Path.join(tmp, "assets")}
  end

  test "latest installs matching widget, license, solver and manifest", %{assets: assets} do
    Update.run(["--assets-dir", assets])
    assert File.read!(Path.join(assets, "cap.min.js")) == "widget@2:cap.min.js"
    assert File.read!(Path.join(assets, "CAP_WIDGET_LICENSE")) == "widget@2:LICENSE"
    assert File.read!(Path.join(assets, "wasm/hashwx.wasm")) == "wasm@2:browser/hashwx.wasm"
    assert File.read!(Path.join(assets, "VERSIONS")) =~ "@cap.js/widget=2\n@cap.js/wasm=2\n"
  end

  test "pins, downgrades and widget-only refreshes preserve the selected files",
       %{tmp_dir: tmp, assets: assets} do
    archive(tmp, "widget@1", @widget_files ++ ["cap.compat.min.js"])
    archive(tmp, "wasm@1", @wasm_files)
    Update.run(["--assets-dir", assets, "--no-wasm", "--widget", "1"])
    refute File.exists?(Path.join(assets, "wasm"))
    assert File.exists?(Path.join(assets, "cap.compat.min.js"))
    Update.run(["--assets-dir", assets])
    refute File.exists?(Path.join(assets, "cap.compat.min.js"))
    Update.run(["--assets-dir", assets, "--widget", "1", "--no-wasm"])
    assert File.read!(Path.join(assets, "VERSIONS")) =~ "@cap.js/widget=1\n@cap.js/wasm=2\n"
    assert File.exists?(Path.join(assets, "wasm/hashwx.wasm"))
    Update.run(["--assets-dir", assets, "--widget", "1", "--wasm", "1"])
    refute File.exists?(Path.join(assets, "wasm/hashwx.wasm"))
  end

  test "a failed WASM download preserves the previous widget", %{assets: assets} do
    File.mkdir_p!(assets)
    File.write!(Path.join(assets, "cap.min.js"), "previous")

    assert_raise Mix.Error, ~r/Could not download/, fn ->
      Update.run(["--assets-dir", assets, "--wasm", "missing"])
    end

    assert File.read!(Path.join(assets, "cap.min.js")) == "previous"
    refute File.exists?(Path.join(assets, "VERSIONS"))
  end

  test "invalid options and missing npm versions report the cause", %{
    tmp_dir: tmp,
    assets: assets
  } do
    assert_raise Mix.Error, ~r/Invalid options/, fn -> Update.run(["--unknown"]) end
    file = Path.join(tmp, "widget.version")
    File.write!(file, "\n")
    assert_raise Mix.Error, ~r/empty version/, fn -> Update.run(["--assets-dir", assets]) end
    File.rm!(file)

    assert_raise Mix.Error, ~r/Could not resolve latest/, fn ->
      Update.run(["--assets-dir", assets])
    end
  end

  test "refuses to delete a directory occupying a retired asset path", %{assets: assets} do
    path = Path.join(assets, "cap.compat.min.js")
    File.mkdir_p!(path)
    assert_raise File.Error, fn -> Update.run(["--assets-dir", assets]) end
    assert File.dir?(path)
  end

  test "widget-only update reports an unreadable manifest", %{assets: assets} do
    File.mkdir_p!(Path.join(assets, "VERSIONS"))
    assert_raise File.Error, fn -> Update.run(["--assets-dir", assets, "--no-wasm"]) end
  end

  defp archive(tmp, version, files) do
    entries = for file <- files, do: {~c"package/#{file}", "#{version}:#{file}"}
    :ok = :erl_tar.create(to_charlist(Path.join(tmp, version <> ".tgz")), entries, [:compressed])
  end
end
