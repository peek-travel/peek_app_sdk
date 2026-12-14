defmodule PeekAppSDK.Plugs.IPAllowlistTest do
  # Not async: the tests change the application environment.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias PeekAppSDK.Plugs.IPAllowlist

  setup do
    on_exit(fn -> Application.delete_env(:peek_app_sdk, IPAllowlist) end)
  end

  defp configure(config), do: Application.put_env(:peek_app_sdk, IPAllowlist, config)

  defp call(path, opts \\ []) do
    conn = Plug.Test.conn(:post, path)
    conn = %{conn | remote_ip: Keyword.get(opts, :remote_ip, {1, 1, 1, 1})}

    opts
    |> Keyword.get(:headers, [])
    |> Enum.reduce(conn, fn {name, value}, conn -> Plug.Conn.put_req_header(conn, name, value) end)
    |> IPAllowlist.call(IPAllowlist.init([]))
  end

  defp refused(path, opts \\ []) do
    {conn, log} = with_log(fn -> call(path, opts) end)

    assert conn.halted
    assert conn.status == 403
    assert conn.resp_body == ~s({"error":"Forbidden"})
    assert Plug.Conn.get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"]

    log
  end

  defp allowed(path, opts \\ []) do
    conn = call(path, opts)

    refute conn.halted
    refute conn.status
  end

  describe "without configuration" do
    test "lets every request through" do
      allowed("/registry/api/a")
    end

    test "lets every request through when there are no rules" do
      configure(rules: [])

      allowed("/registry/api/a")
    end
  end

  describe "rules" do
    setup do
      configure(
        rules: [
          {"/registry/api/a", ["1.1.1.1", "2.2.2.2"]},
          {["registry/api/b", "/registry/api/c/"], ["3.3.3.3"]},
          {"/peek-pro/api/*", ["3.3.3.3", "2001:db8::1"]},
          {"/closed", []}
        ]
      )
    end

    test "allow a listed address on an exact path" do
      allowed("/registry/api/a", remote_ip: {1, 1, 1, 1})
      allowed("/registry/api/a", remote_ip: {2, 2, 2, 2})
    end

    test "refuse an address that is not listed, and log it" do
      log = refused("/registry/api/a?token=secret", remote_ip: {3, 3, 3, 3})

      assert log =~ "IP allowlist refused POST /registry/api/a from 3.3.3.3"
      refute log =~ "secret"
    end

    test "apply to each path of a list" do
      allowed("/registry/api/b", remote_ip: {3, 3, 3, 3})
      allowed("/registry/api/c", remote_ip: {3, 3, 3, 3})
      refused("/registry/api/b", remote_ip: {1, 1, 1, 1})
      refused("/registry/api/c", remote_ip: {1, 1, 1, 1})
    end

    test "match everything below a wildcard" do
      allowed("/peek-pro/api/on-booking-change", remote_ip: {3, 3, 3, 3})
      refused("/peek-pro/api/on-booking-change", remote_ip: {1, 1, 1, 1})
      refused("/peek-pro/api/deeper/path", remote_ip: {1, 1, 1, 1})
    end

    test "leave paths that match no rule open" do
      allowed("/peek-pro/api", remote_ip: {9, 9, 9, 9})
      allowed("/registry/api/a/more", remote_ip: {9, 9, 9, 9})
      allowed("/registry/api/ab", remote_ip: {9, 9, 9, 9})
      allowed("/health", remote_ip: {9, 9, 9, 9})
    end

    test "compare the path as the router sees it" do
      refused("/registry/api/a/", remote_ip: {9, 9, 9, 9})
      refused("/registry//api//a", remote_ip: {9, 9, 9, 9})
      refused("/registry/api/%61", remote_ip: {9, 9, 9, 9})
      refused("/peek-pro/api/a%0Ab", remote_ip: {9, 9, 9, 9})
    end

    test "allow an IPv6 address written in another form" do
      allowed("/peek-pro/api/x", remote_ip: {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1})
      refused("/peek-pro/api/x", remote_ip: {0x2001, 0xDB8, 0, 0, 0, 0, 0, 2})
    end

    test "treat an IPv4-mapped IPv6 address as its IPv4 address" do
      allowed("/registry/api/a", remote_ip: {0, 0, 0, 0, 0, 0xFFFF, 0x0101, 0x0101})
      refused("/registry/api/a", remote_ip: {0, 0, 0, 0, 0, 0xFFFF, 0x0909, 0x0909})
    end

    test "refuse everyone when the list is empty" do
      refused("/closed", remote_ip: {1, 1, 1, 1})
    end
  end

  describe "overlapping rules" do
    test "allow an address listed in any matching rule" do
      configure(rules: [{"/registry/api/a", ["1.1.1.1"]}, {"/registry/api/*", ["3.3.3.3"]}])

      allowed("/registry/api/a", remote_ip: {1, 1, 1, 1})
      allowed("/registry/api/a", remote_ip: {3, 3, 3, 3})
      refused("/registry/api/a", remote_ip: {2, 2, 2, 2})
      refused("/registry/api/b", remote_ip: {1, 1, 1, 1})
    end
  end

  describe "client_ip_header" do
    setup do
      configure(client_ip_header: "fly-client-ip", rules: [{"/registry/api/*", ["1.1.1.1", "2001:db8::1"]}])
    end

    test "reads the client address from the header, not from the connection" do
      allowed("/registry/api/a", remote_ip: {9, 9, 9, 9}, headers: [{"fly-client-ip", "1.1.1.1"}])
      allowed("/registry/api/a", remote_ip: {9, 9, 9, 9}, headers: [{"fly-client-ip", " 2001:DB8:0:0:0:0:0:1 "}])
      allowed("/registry/api/a", remote_ip: {9, 9, 9, 9}, headers: [{"fly-client-ip", "::ffff:1.1.1.1"}])

      log = refused("/registry/api/a", remote_ip: {1, 1, 1, 1}, headers: [{"fly-client-ip", "9.9.9.9"}])
      assert log =~ "from 9.9.9.9"
    end

    test "refuses a restricted path when the header is missing" do
      log = refused("/registry/api/a", remote_ip: {1, 1, 1, 1})

      assert log =~ "from an unknown address"
    end

    test "refuses a restricted path when the header is not one address" do
      refused("/registry/api/a", headers: [{"fly-client-ip", "not-an-address"}])
      refused("/registry/api/a", headers: [{"fly-client-ip", "1.1.1.1, 9.9.9.9"}])
    end

    test "does not need the header on a path that is not restricted" do
      allowed("/health")
    end
  end

  describe "enforce: false" do
    test "logs the request and lets it through" do
      configure(enforce: false, rules: [{"/registry/api/*", ["1.1.1.1"]}])

      {conn, log} = with_log(fn -> call("/registry/api/a", remote_ip: {9, 9, 9, 9}) end)

      refute conn.halted
      refute conn.status
      assert log =~ "IP allowlist would refuse POST /registry/api/a from 9.9.9.9 (not enforced)"
    end
  end

  describe "a rule with an invalid address" do
    test "raises on the paths it restricts" do
      configure(rules: [{"/registry/api/*", ["1.1.1.1/32"]}])

      assert_raise ArgumentError, ~r/invalid address in PeekAppSDK.Plugs.IPAllowlist rules: "1.1.1.1\/32"/, fn ->
        call("/registry/api/a")
      end

      allowed("/health")
    end
  end
end
