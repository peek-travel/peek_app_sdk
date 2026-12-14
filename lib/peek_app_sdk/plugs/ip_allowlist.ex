defmodule PeekAppSDK.Plugs.IPAllowlist do
  @moduledoc """
  Restricts paths to a list of client addresses.

  With no rules configured, every path is reachable from everywhere.

  ## Usage

  Add the plug to the endpoint of the app, before `Plug.Parsers`:

      plug PeekAppSDK.Plugs.IPAllowlist

  There, it runs before the body is parsed and before the router, so a refused
  request never reaches authentication.

  ## Configuration

      config :peek_app_sdk, PeekAppSDK.Plugs.IPAllowlist,
        client_ip_header: "fly-client-ip",
        rules: [
          {"/peek-pro/api/a", ["1.1.1.1", "2.2.2.2"]},
          {["/peek-pro/api/b", "/peek-pro/api/c"], ["3.3.3.3"]},
          {"/registry/api/*", ["3.3.3.3", "2001:db8::1"]}
        ]

  * `:rules` - a list of `{paths, addresses}`. `paths` is one path or a list of
    paths. `*` in a path matches any run of characters, slashes included, so
    `"/registry/api/*"` covers everything below `/registry/api/` (but not
    `/registry/api` itself). `addresses` are IPv4 or IPv6 addresses, written as
    strings. An empty list refuses everyone.
  * `:client_ip_header` - the request header that carries the client address.
    Leave it out to use the address of the connection (`conn.remote_ip`). Behind a
    proxy, the connection address is the proxy's, so name the header the proxy
    sets (`"fly-client-ip"` on Fly.io). Only name a header that the proxy
    overwrites on every request: a header the client can set lets anyone claim an
    allowed address. A request to a restricted path without a readable address in
    that header is refused.
  * `:enforce` - `false` logs the requests that would be refused and lets them
    through. Use it to check a new rule against real traffic first. Defaults to
    `true`.

  ## Matching

  A path that matches no rule is not restricted. When a path matches several
  rules, an address listed in any of them is allowed.

  Paths are compared the way the router sees them: percent-decoded, without
  empty segments or a trailing slash. `/registry/api//a/` and `/registry/api/%61`
  both match `"/registry/api/a"`.

  A refused request gets `403` with `{"error":"Forbidden"}` and a warning in the
  log with the method, the path and the client address.

  The rules cover requests that go through the endpoint's plugs. The LiveView
  socket (`/live`) does not.
  """

  import Bitwise
  import Plug.Conn

  require Logger

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    config = Application.get_env(:peek_app_sdk, __MODULE__, [])
    path = Enum.map_join(conn.path_info, "/", &URI.decode/1)

    matching = Enum.filter(Keyword.get(config, :rules, []), fn {patterns, _addresses} -> matches_any?(patterns, path) end)

    case Enum.map(matching, fn {_patterns, addresses} -> addresses end) do
      [] -> conn
      allowed -> check(conn, client_ip(conn, config[:client_ip_header]), allowed, Keyword.get(config, :enforce, true))
    end
  end

  defp matches_any?(patterns, path), do: patterns |> List.wrap() |> Enum.any?(&matches?(&1, path))

  defp matches?(pattern, path) do
    source =
      pattern
      |> String.split("/", trim: true)
      |> Enum.join("/")
      |> String.split("*")
      |> Enum.map_join(".*", &Regex.escape/1)

    Regex.match?(Regex.compile!("\\A#{source}\\z", "s"), path)
  end

  defp check(conn, ip, allowed, enforce?) do
    cond do
      ip in Enum.map(List.flatten(allowed), &parse!/1) ->
        conn

      enforce? ->
        Logger.warning("IP allowlist refused #{conn.method} #{conn.request_path} from #{format(ip)}")

        conn
        |> put_resp_content_type("application/json")
        |> send_resp(403, ~s({"error":"Forbidden"}))
        |> halt()

      true ->
        Logger.warning("IP allowlist would refuse #{conn.method} #{conn.request_path} from #{format(ip)} (not enforced)")
        conn
    end
  end

  defp client_ip(conn, nil), do: normalize(conn.remote_ip)

  defp client_ip(conn, header) do
    with [value] <- get_req_header(conn, header),
         {:ok, ip} <- parse(value) do
      ip
    else
      _ -> nil
    end
  end

  defp parse(address) do
    with {:ok, ip} <- address |> String.trim() |> String.to_charlist() |> :inet.parse_address() do
      {:ok, normalize(ip)}
    end
  end

  defp parse!(address) do
    case parse(address) do
      {:ok, ip} -> ip
      {:error, _} -> raise ArgumentError, "invalid address in #{inspect(__MODULE__)} rules: #{inspect(address)}"
    end
  end

  # An IPv4 client on an IPv6 listener arrives as ::ffff:a.b.c.d.
  defp normalize({0, 0, 0, 0, 0, 0xFFFF, high, low}), do: {high >>> 8, high &&& 0xFF, low >>> 8, low &&& 0xFF}
  defp normalize(ip), do: ip

  defp format(nil), do: "an unknown address"
  defp format(ip), do: ip |> :inet.ntoa() |> to_string()
end
