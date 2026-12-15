defmodule PeekAppSDK.Plugs.PeekAuthFrameAncestorsTest do
  # Changes the :peek_app_sdk app env, so it cannot run async.
  use ExUnit.Case, async: false

  import Plug.Test
  import Plug.Conn

  alias PeekAppSDK.Plugs.PeekAuth

  setup do
    on_exit(fn ->
      Application.delete_env(:peek_app_sdk, :restrict_frame_ancestors)
      Application.delete_env(:peek_app_sdk, :extra_frame_ancestors)
    end)
  end

  defp csp_with_extra(extra) do
    Application.put_env(:peek_app_sdk, :extra_frame_ancestors, extra)
    conn = PeekAuth.allow_peek_iframe(conn(:get, "/"), %{})
    get_resp_header(conn, "content-security-policy")
  end

  defp platform_sources, do: Enum.join(PeekAuth.platform_frame_ancestors(), " ")

  describe "when :restrict_frame_ancestors is true" do
    setup do
      Application.put_env(:peek_app_sdk, :restrict_frame_ancestors, true)
    end

    test "adds the extra origins after the platform origins" do
      assert csp_with_extra(["https://partner.example.com", "https://app.example.org:8443", "http://localhost:4000"]) ==
               [
                 "frame-ancestors 'self' #{platform_sources()} " <>
                   "https://partner.example.com https://app.example.org:8443 http://localhost:4000"
               ]
    end

    test "an empty list keeps only the platform origins" do
      assert csp_with_extra([]) == ["frame-ancestors 'self' #{platform_sources()}"]
    end

    test "nil keeps only the platform origins" do
      assert csp_with_extra(nil) == ["frame-ancestors 'self' #{platform_sources()}"]
    end

    test "accepts the lowest and the highest port" do
      assert [header] = csp_with_extra(["https://a.example.com:1", "https://b.example.com:65535"])
      assert String.ends_with?(header, " https://a.example.com:1 https://b.example.com:65535")
    end

    test "lists an origin only one time" do
      assert csp_with_extra(["https://p.example.com", "https://p.example.com"]) == [
               "frame-ancestors 'self' #{platform_sources()} https://p.example.com"
             ]
    end

    test "frame_ancestors/0 returns the platform origins and then the extra origins" do
      Application.put_env(:peek_app_sdk, :extra_frame_ancestors, ["https://p-1.example.com"])

      platform = PeekAuth.platform_frame_ancestors()

      assert {^platform, ["https://p-1.example.com"]} = Enum.split(PeekAuth.frame_ancestors(), length(platform))
    end

    test "accepts http://127.0.0.1 for local development" do
      assert [header] = csp_with_extra(["http://127.0.0.1"])
      assert String.ends_with?(header, " http://127.0.0.1")
    end
  end

  describe "when :restrict_frame_ancestors is not true" do
    test "allows each site when the value is not set, and does not add the extra origins" do
      assert csp_with_extra(["https://partner.example.com"]) == ["frame-ancestors 'self' *"]
      assert PeekAuth.frame_ancestors() == ["*"]
    end

    for value <- [false, nil] do
      test "allows each site when the value is #{inspect(value)}" do
        Application.put_env(:peek_app_sdk, :restrict_frame_ancestors, unquote(value))

        assert csp_with_extra(nil) == ["frame-ancestors 'self' *"]
      end
    end
  end

  for bad <- ["true", 1, :yes] do
    test "raises when :restrict_frame_ancestors is #{inspect(bad)}" do
      Application.put_env(:peek_app_sdk, :restrict_frame_ancestors, unquote(bad))

      assert_raise ArgumentError, ~r/:restrict_frame_ancestors must be true or false/, fn -> csp_with_extra(nil) end
    end
  end

  # These run with the restriction off: the SDK checks the extra origins in both modes.
  for bad <- [
        "*",
        "https://*",
        "https://*.example.com",
        "http://partner.example.com",
        "partner.example.com",
        "https://partner.example.com/",
        "https://partner.example.com/path",
        "https://a.example.com https://b.example.com",
        "https://a.example.com,https://b.example.com",
        "https://a.example.com; script-src *",
        "'unsafe-inline'",
        "http://localhost.example.com",
        "https://partner.example.com:",
        "https://partner.example.com:0",
        "https://partner.example.com:65536",
        "https://partner.example.com:99999",
        "https://-partner.example.com",
        "https://partner-.example.com",
        "https://partner..example.com",
        ""
      ] do
    test "raises for the invalid origin #{inspect(bad)}" do
      assert_raise ArgumentError, ~r/invalid origin in config :peek_app_sdk, :extra_frame_ancestors/, fn ->
        csp_with_extra([unquote(bad)])
      end
    end
  end

  test "raises for an origin that is not a string" do
    assert_raise ArgumentError, ~r/invalid origin/, fn -> csp_with_extra([:partner]) end
  end

  test "raises when the config value is not a list" do
    assert_raise ArgumentError, ~r/must be a list of origins/, fn ->
      csp_with_extra("https://partner.example.com")
    end
  end
end
