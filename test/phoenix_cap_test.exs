defmodule PhoenixCap.TestRouter do
  use Plug.Router

  plug(:match)
  plug(:dispatch)

  forward("/cap", to: PhoenixCap.Plug)
end

defmodule PhoenixCap.TestJSON do
  defdelegate encode!(term), to: JSON
  defdelegate decode(term), to: JSON
end

defmodule PhoenixCap.TestEndpointPipeline do
  use Plug.Builder

  plug(PhoenixCap)
  plug(:next)

  defp next(conn, _opts), do: Plug.Conn.send_resp(conn, 200, "next plug")
end

defmodule PhoenixCap.ScopedController do
  use Phoenix.Controller, formats: [:html]
  use PhoenixCap, only: [:create]

  def new(conn, _params), do: send_resp(conn, 200, "form")
  def create(conn, _params), do: send_resp(conn, 201, "created")
end

defmodule PhoenixCap.ProtectedController do
  use Phoenix.Controller, formats: [:html]
  use PhoenixCap

  def index(conn, _params), do: send_resp(conn, 200, "protected")
end

defmodule PhoenixCap.TestEndpoint do
  def config(:secret_key_base), do: String.duplicate("phoenix-cap-test", 5)
end

defmodule PhoenixCap.FailingTestToken do
  def sign(_context, _salt, _payload), do: nil
  def verify(_context, _salt, _token, _opts), do: :unexpected_response
end

defmodule PhoenixCap.TestToken do
  @behaviour PhoenixCap.Token

  def sign(context, salt, payload) do
    "custom:" <>
      Base.url_encode64(:erlang.term_to_binary({context, salt, payload}), padding: false)
  end

  def verify(context, salt, "custom:" <> encoded, _opts) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, binary} -> verify_payload(binary, context, salt)
      :error -> {:error, :invalid}
    end
  end

  def verify(_context, _salt, _token, _opts), do: {:error, :invalid}

  defp verify_payload(binary, context, salt) do
    case :erlang.binary_to_term(binary) do
      {^context, ^salt, payload} -> {:ok, payload}
      _other -> {:error, :invalid}
    end
  end
end

defmodule PhoenixCapTest do
  use ExUnit.Case, async: false
  import Phoenix.LiveViewTest, only: [render_component: 2]
  import Plug.Conn
  import Plug.Test

  alias PhoenixCap.Challenge
  alias PhoenixCap.Store.ETS

  @opts PhoenixCap.TestRouter.init([])
  @vector_token "0123456789abcdef0123456789abcdef0123456789abcdef01"
  @vector_challenge %{c: 5, s: 32, d: 3}
  @vector_solutions [4146, 1619, 11_542, 957, 3638]

  setup do
    Application.put_env(:phoenix_cap, :json_library, JSON)
    Application.put_env(:phoenix_cap, :token_module, PhoenixCap.TestToken)
    Application.put_env(:phoenix_cap, :token_context, :test_context)
    Application.delete_env(:phoenix_cap, :token_salt)
    ETS.reset()
    :ok
  end

  test "prng matches Cap's JavaScript implementation" do
    assert Challenge.prng("abc", 32) == "0bb9adb8ffd8e55f8d1de826333f356a"
    assert Challenge.prng("token1", 32) == "8539570754e5fd8b81c9ec01357bd685"
    assert Challenge.prng("token1d", 32) == "4bb7d8dfa52071a9c9b580434e064f3d"
  end

  test "solution verification matches Cap's JavaScript challenge vectors" do
    assert Challenge.prng("#{@vector_token}1", 32) == "2b5c4ca2fbc3e5066b0fb0573da6c475"
    assert Challenge.prng("#{@vector_token}1d", 3) == "b94"
    assert Challenge.verify_solutions(@vector_token, @vector_challenge, @vector_solutions) == :ok
  end

  # Reference nonces returned by solve_pow in the bundled browser WebAssembly.
  test "Cap wasm odd-difficulty challenge vector verifies" do
    assert Challenge.verify_challenge_pair("02679e6558", "eeffc", 1_127_415)
  end

  test "Cap wasm challenge vectors verify" do
    vectors = [
      {"e455cea65e98bc3c36287f43769da211", "dceb", 63_625},
      {"fb8d25f6abac5aa9b6360051f37e010b", "93f1", 62_420},
      {"91ef47db578fbeb2565d3f9c82bb7960", "3698", 42_515},
      {"b7ad7667486a691cda8ef297098f64a7", "d72a", 32_395},
      {"1aca3fb7cef7a2be0dee563ed4136758", "3b58", 53_368}
    ]

    for {salt, target, nonce} <- vectors do
      assert Challenge.verify_challenge_pair(salt, target, nonce)
      refute Challenge.verify_challenge_pair(salt, target, nonce - 1)
    end
  end

  test "forwarded plug creates a widget-compatible challenge" do
    conn = dispatch(conn(:post, "/cap/challenge"))

    assert conn.status == 200
    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "application/json"

    assert %{
             "challenge" => %{"c" => 50, "s" => 32, "d" => 4},
             "token" => token,
             "expires" => expires
           } = JSON.decode!(conn.resp_body)

    assert is_binary(token)
    assert is_integer(expires)
  end

  test "the endpoint plug handles only its mounted path and halts after responding" do
    pipeline = PhoenixCap.TestEndpointPipeline
    challenge = pipeline.call(conn(:post, "/cap/challenge"), pipeline.init([]))
    assert challenge.halted and challenge.status == 200
    assert %{"challenge" => %{}} = JSON.decode!(challenge.resp_body)

    for path <- ["/", "/challenge", "/caption", "/caps/challenge"] do
      assert pipeline.call(conn(:get, path), pipeline.init([])).resp_body == "next plug"
    end

    missing = pipeline.call(conn(:get, "/cap/missing"), pipeline.init([]))
    assert missing.halted and missing.status == 404
  end

  test "a custom mount serves assets and preserves the outer connection path" do
    mount = PhoenixCap.init(at: "/security/cap/")
    request = %{conn(:get, "/security/cap/assets/phoenix_cap.js") | script_name: ["app"]}
    response = PhoenixCap.call(request, mount)
    assert response.halted and response.status == 200
    assert response.resp_body == File.read!("assets/phoenix_cap.js")
    assert response.path_info == request.path_info
    assert response.script_name == request.script_name

    unrelated = conn(:get, "/security/captcha")
    assert PhoenixCap.call(unrelated, mount) == unrelated
  end

  test "a scoped controller check consumes the token only for a protected action" do
    request = conn(:post, "/signup")
    {:ok, token, _expires} = PhoenixCap.Verification.issue(request)
    submitted = conn(:post, "/signup", %{"cap-token" => token})
    assert PhoenixCap.ScopedController.call(submitted, :new).resp_body == "form"
    assert PhoenixCap.ScopedController.call(submitted, :create).status == 201

    for failed <- [submitted, request, conn(:post, "/signup", %{"cap-token" => "invalid"})] do
      response = PhoenixCap.ScopedController.call(failed, :create)
      assert response.halted and response.status == 422
    end
  end

  test "plain use PhoenixCap also requires a token for read actions" do
    response = PhoenixCap.ProtectedController.call(conn(:get, "/"), :index)
    assert response.halted and response.status == 422
  end

  test "challenge token and expiry match Cap server defaults" do
    before_request = System.system_time(:millisecond)
    conn = dispatch(conn(:post, "/cap/challenge"))
    after_request = System.system_time(:millisecond)

    assert %{"token" => token, "expires" => expires} = JSON.decode!(conn.resp_body)
    assert String.length(token) == 50
    assert token =~ ~r/^[0-9a-f]+$/
    assert expires >= before_request + 600_000
    assert expires <= after_request + 600_000
  end

  test "challenge response does not include standalone-only instrumentation by default" do
    conn = dispatch(conn(:post, "/cap/challenge"))

    refute Map.has_key?(JSON.decode!(conn.resp_body), "instrumentation")
  end

  test "plug uses configured JSON library" do
    Application.put_env(:phoenix_cap, :json_library, PhoenixCap.TestJSON)

    conn = dispatch(conn(:post, "/cap/challenge"))

    assert %{"challenge" => %{"c" => 50}} = JSON.decode!(conn.resp_body)
  end

  test "the forwarded plug serves the widget, styles and WASM from the same route" do
    for {path, type} <- [
          {"phoenix_cap.js", "text/javascript"},
          {"phoenix_cap.css", "text/css"},
          {"cap.min.js", "text/javascript"},
          {"wasm/cap_wasm_bg.wasm", "application/wasm"},
          {"wasm/hashwx.wasm", "application/wasm"}
        ] do
      conn = dispatch(conn(:get, "/cap/assets/#{path}"))

      assert conn.status == 200
      assert get_resp_header(conn, "content-type") == [type]
      assert conn.resp_body == File.read!("assets/#{path}")
    end

    assert dispatch(conn(:get, "/cap/assets/VERSIONS")).status == 404
  end

  test "the HEEx components support a custom endpoint and form ownership" do
    assets = render_component(&PhoenixCap.Components.assets/1, %{endpoint: "/nested/cap/"})
    assert assets =~ ~s(href="/nested/cap/assets/phoenix_cap.css")
    assert assets =~ ~s(src="/nested/cap/assets/phoenix_cap.js")

    widget =
      render_component(&PhoenixCap.Components.widget/1, %{
        endpoint: "/nested/cap",
        id: "captcha",
        form: "signup"
      })

    assert widget =~ ~s(<phoenix-cap id="captcha" form="signup" required)
    assert widget =~ ~s(data-cap-api-endpoint="/nested/cap")
    assert widget =~ ~s(phx-update="ignore")
  end

  test "default JSON and Phoenix token work across the endpoint and LiveView" do
    for key <- [:json_library, :token_module, :token_context] do
      Application.delete_env(:phoenix_cap, key)
    end

    conn =
      :post
      |> conn("/cap/challenge")
      |> put_private(:phoenix_endpoint, PhoenixCap.TestEndpoint)
      |> dispatch()

    assert %{"challenge" => %{"c" => 50}} = JSON.decode!(conn.resp_body)
    assert {:ok, token, _expires} = PhoenixCap.Verification.issue(conn)

    socket = %Phoenix.LiveView.Socket{endpoint: PhoenixCap.TestEndpoint}
    assert PhoenixCap.verify(socket, token) == :ok
    assert PhoenixCap.verify(conn, token) == {:error, :used_or_unknown}
    assert PhoenixCap.verify(conn, "") == {:error, :missing_token}
  end

  test "valid proof-of-work redeems and verifies once" do
    challenge = create_challenge()
    solutions = solve(challenge)

    redeem_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{token: challenge["token"], solutions: solutions}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert redeem_conn.status == 200

    assert %{"success" => true, "token" => verify_token, "expires" => expires} =
             JSON.decode!(redeem_conn.resp_body)

    assert is_integer(expires)

    assert PhoenixCap.verify(redeem_conn, verify_token) == :ok
    assert PhoenixCap.verify(redeem_conn, verify_token) == {:error, :used_or_unknown}
  end

  test "redeem rejects missing token" do
    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{solutions: []}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  test "concurrent requests can redeem a challenge and consume its Phoenix token only once" do
    Application.delete_env(:phoenix_cap, :token_module)
    Application.delete_env(:phoenix_cap, :token_context)
    endpoint = PhoenixCap.TestEndpoint
    conn = put_private(conn(:post, "/cap/redeem"), :phoenix_endpoint, endpoint)
    body = solved_challenge()

    redemptions = run_concurrently(fn -> Challenge.redeem(conn, body) end)
    assert [token] = for({:ok, %{token: token}} <- redemptions, do: token)
    assert Enum.count(redemptions, &(&1 == {:error, "Challenge invalid or expired"})) == 15

    checks = run_concurrently(fn -> PhoenixCap.verify(endpoint, token) end)
    assert Enum.frequencies(checks) == %{:ok => 1, {:error, :used_or_unknown} => 15}
  end

  test "redeem rejects missing solutions" do
    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{token: "abc"}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  test "redeem rejects non-list solutions" do
    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{token: "abc", solutions: "nope"}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  test "redeem rejects non-integer solution values as invalid body" do
    challenge = create_challenge()

    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{token: challenge["token"], solutions: ["bad"]}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  test "redeem rejects too few solutions" do
    challenge = create_challenge()

    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{token: challenge["token"], solutions: []}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid solution"} = JSON.decode!(conn.resp_body)
  end

  test "redeem rejects too many solutions" do
    body = solved_challenge()
    body = Map.update!(body, "solutions", &(&1 ++ [0]))

    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid solution"} = JSON.decode!(conn.resp_body)
  end

  test "redeem rejects unknown challenge token" do
    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(%{token: "missing", solutions: []}))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Challenge invalid or expired"} =
             JSON.decode!(conn.resp_body)
  end

  test "redeem rejects malformed JSON" do
    conn =
      :post
      |> conn("/cap/redeem", "{")
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  test "redeem rejects empty body" do
    conn = dispatch(conn(:post, "/cap/redeem"))

    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  test "verify token can use configured token context without a conn" do
    body = solved_challenge()

    redeem_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => true, "token" => verify_token} = JSON.decode!(redeem_conn.resp_body)
    assert PhoenixCap.verify(verify_token) == :ok
  end

  test "custom token salt is passed to configured token module" do
    Application.put_env(:phoenix_cap, :token_salt, "my-cap-token")
    body = solved_challenge()

    redeem_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => true, "token" => verify_token} = JSON.decode!(redeem_conn.resp_body)
    assert {:ok, _} = PhoenixCap.TestToken.verify(:test_context, "my-cap-token", verify_token, [])
    assert PhoenixCap.verify(redeem_conn, verify_token) == :ok
  end

  test "changing token salt rejects previously issued tokens" do
    body = solved_challenge()

    redeem_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => true, "token" => verify_token} = JSON.decode!(redeem_conn.resp_body)

    Application.put_env(:phoenix_cap, :token_salt, "rotated-cap-token")

    assert PhoenixCap.verify(redeem_conn, verify_token) == {:error, :invalid}
  end

  test "custom token module can be configured" do
    body = solved_challenge()

    redeem_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => true, "token" => "custom:" <> _ = token} =
             JSON.decode!(redeem_conn.resp_body)

    assert PhoenixCap.verify(redeem_conn, token) == :ok
  end

  test "redeem fails clearly when token module is not configured" do
    Application.delete_env(:phoenix_cap, :token_module)
    body = solved_challenge()

    conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Token module not configured"} =
             JSON.decode!(conn.resp_body)
  end

  test "redeem accepts body params parsed by an upstream parser" do
    body = solved_challenge()

    conn =
      :post
      |> conn("/redeem")
      |> Map.put(:path_info, ["redeem"])
      |> Map.put(:body_params, body)
      |> PhoenixCap.Plug.call([])

    assert %{"success" => true, "token" => token} = JSON.decode!(conn.resp_body)
    assert PhoenixCap.verify(conn, token) == :ok
  end

  test "invalid solution fails and consumes the challenge" do
    challenge = create_challenge()
    body = %{token: challenge["token"], solutions: List.duplicate(0, challenge["challenge"]["c"])}

    first_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Invalid solution"} =
             JSON.decode!(first_conn.resp_body)

    second_conn =
      :post
      |> conn("/cap/redeem", JSON.encode!(body))
      |> put_req_header("content-type", "application/json")
      |> dispatch()

    assert %{"success" => false, "message" => "Challenge invalid or expired"} =
             JSON.decode!(second_conn.resp_body)
  end

  test "malformed and missing tokens fail verification" do
    conn = conn(:post, "/")

    assert PhoenixCap.verify(conn, nil) == {:error, :missing_token}
    assert match?({:error, _reason}, PhoenixCap.verify(conn, "not-a-real-token"))
  end

  test "expired challenge and token entries are rejected" do
    ETS.put_challenge("expired-challenge", %{
      challenge: %{c: 1, s: 32, d: 4},
      expires: System.system_time(:millisecond) - 1
    })

    assert Challenge.redeem(conn(:post, "/"), %{
             "token" => "expired-challenge",
             "solutions" => [1]
           }) ==
             {:error, "Challenge invalid or expired"}

    token = PhoenixCap.TestToken.sign(:test_context, "phoenix-cap-token", %{nonce: "expired"})
    hash = :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
    ETS.put_token(hash, System.system_time(:millisecond) - 1)

    conn = conn(:post, "/")

    assert PhoenixCap.verify(conn, token) == {:error, :expired}
  end

  test "expired entries can be cleaned from ETS" do
    ETS.put_challenge("expired-challenge", %{
      challenge: %{c: 1, s: 32, d: 4},
      expires: System.system_time(:millisecond) - 1
    })

    ETS.put_token("expired-token", System.system_time(:millisecond) - 1)
    assert ETS.cleanup() == :ok

    assert ETS.take_challenge("expired-challenge") == {:error, :not_found}
    assert ETS.take_token("expired-token") == {:error, :not_found}
  end

  test "unknown paths return 404" do
    conn = dispatch(conn(:post, "/cap/other"))

    assert conn.status == 404
  end

  test "configuration errors are detected while initializing the plugs" do
    assert_raise ArgumentError, ~r/absolute URL path/, fn -> PhoenixCap.init(at: "cap") end

    assert_raise ArgumentError, ~r/controller action atoms/, fn ->
      PhoenixCap.RequireToken.init(only: ["create"])
    end
  end

  test "direct protocol verification rejects malformed solutions" do
    refute Challenge.verify_challenge_pair("salt", "0", nil)

    assert {:error, :invalid_solution} =
             Challenge.verify_solutions("token", %{c: 1, s: 4, d: 1}, ["invalid"])
  end

  test "failed signing prevents redemption and malformed adapter responses fail verification" do
    Application.put_env(:phoenix_cap, :token_module, PhoenixCap.FailingTestToken)
    request = conn(:post, "/redeem")
    assert {:error, "Invalid body"} = Challenge.redeem(request, solved_challenge())
    assert PhoenixCap.verify(request, "bad") == {:error, :invalid}
  end

  test "an endpoint module verifies directly and a bare connection needs token configuration" do
    Application.delete_env(:phoenix_cap, :token_context)
    Application.delete_env(:phoenix_cap, :token_module)
    conn = put_private(conn(:post, "/redeem"), :phoenix_endpoint, PhoenixCap.TestEndpoint)
    {:ok, token, _expires} = PhoenixCap.Verification.issue(conn)
    assert PhoenixCap.verify(PhoenixCap.TestEndpoint, token) == :ok
    assert PhoenixCap.verify(token) == {:error, :missing_token_module}
  end

  test "scheduled cleanup removes expired entries and preserves live tokens" do
    now = System.system_time(:millisecond)
    ETS.put_token("expired", now - 1)
    ETS.put_token("active", now + 60_000)
    send(ETS, :cleanup)
    :sys.get_state(ETS)
    assert ETS.take_token("expired") == {:error, :not_found}
    assert {:ok, _expires} = ETS.take_token("active")
  end

  test "redeem rejects a request body larger than the read limit" do
    conn = dispatch(conn(:post, "/cap/redeem", :binary.copy(" ", 8_000_001)))
    assert %{"success" => false, "message" => "Invalid body"} = JSON.decode!(conn.resp_body)
  end

  # Reuse a solved Cap vector when a test exercises redemption or signing.
  defp solved_challenge do
    ETS.put_challenge(@vector_token, %{
      challenge: @vector_challenge,
      expires: System.system_time(:millisecond) + 60_000
    })

    %{"token" => @vector_token, "solutions" => @vector_solutions}
  end

  defp create_challenge do
    conn = dispatch(conn(:post, "/cap/challenge"))
    JSON.decode!(conn.resp_body)
  end

  defp dispatch(conn) do
    PhoenixCap.TestRouter.call(conn, @opts)
  end

  defp run_concurrently(operation) do
    parent = self()

    tasks =
      for _ <- 1..16 do
        Task.async(fn ->
          send(parent, {:ready, self()})

          receive do
            :start -> operation.()
          end
        end)
      end

    for %{pid: pid} <- tasks, do: assert_receive({:ready, ^pid}, 5_000)
    for %{pid: pid} <- tasks, do: send(pid, :start)
    Task.await_many(tasks)
  end

  defp solve(%{"token" => token, "challenge" => %{"c" => count, "s" => size, "d" => difficulty}}) do
    for index <- 1..count do
      salt = Challenge.prng("#{token}#{index}", size)
      target = Challenge.prng("#{token}#{index}d", difficulty)
      solve_one(salt, target, 0)
    end
  end

  defp solve_one(salt, target, nonce) do
    digest =
      :sha256
      |> :crypto.hash(salt <> Integer.to_string(nonce))
      |> Base.encode16(case: :lower)

    if String.starts_with?(digest, target) do
      nonce
    else
      solve_one(salt, target, nonce + 1)
    end
  end
end
