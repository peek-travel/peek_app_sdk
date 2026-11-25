defmodule PeekAppSDK.Client do
  require Logger
  use Retry

  alias PeekAppSDK.Config

  # Response keys that this SDK and its callers read as atoms. `known_keys/0`
  # uses this list, so the atoms exist once this module is loaded. Keep it.
  @known_keys [:data, :errors, :message, :path, :locations, :extensions, :customizations]

  @doc """
  Creates a Tesla client with the appropriate middleware configuration.

  Response JSON keys are decoded to atoms only when the atom already exists.
  A key with no existing atom stays a string.
  """
  def client do
    middleware = [
      {Tesla.Middleware.JSON, engine_opts: [keys: &decode_key/1]}
    ]

    Tesla.client(middleware)
  end

  @doc false
  @spec known_keys() :: [atom()]
  def known_keys, do: @known_keys

  @doc false
  @spec decode_key(String.t()) :: atom() | String.t()
  def decode_key(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> key
  end

  @doc """
  Queries the Peek Pro API.

  Response keys are decoded as described in `PeekAppSDK.Client.client/0`: a key
  is an atom when that atom already exists, otherwise a string.

  ## Examples

  Using the default configuration:

      iex> PeekAppSDK.Client.query_peek_pro("install_id", "query { test }")
      {:ok, %{test: "success"}}

  Using a specific application's configuration:

      iex> PeekAppSDK.Client.query_peek_pro("install_id", "query { test }", %{}, :project_name)
      {:ok, %{test: "success"}}
  """
  @spec query_peek_pro(String.t(), String.t(), map(), atom() | nil) ::
          {:ok, map()} | {:error, any()}
  def query_peek_pro(install_id, gql_query, gql_variables \\ %{}, config_id \\ nil) do
    retry with: 200 |> exponential_backoff() |> randomize() |> cap(2000) |> Stream.take(5), atoms: [:rate_limited] do
      case do_query_peek_pro(install_id, gql_query, gql_variables, config_id) do
        {:error, 429} -> :rate_limited
        result -> result
      end
    after
      result -> result
    else
      error -> error
    end
  end

  defp do_query_peek_pro(install_id, gql_query, gql_variables, config_id) do
    body_params = %{
      "query" => gql_query,
      "variables" => gql_variables
    }

    config = Config.get_config(config_id)
    peek_app_id = config.peek_app_id
    peek_api_key = config.peek_api_key

    operation_name = operation_name(gql_query)

    url = build_backoffice_url(config, peek_app_id, operation_name)
    method = :post

    case Tesla.request(client(),
           method: method,
           url: url,
           query: sdk_query_params(),
           body: body_params,
           headers: headers(install_id, config_id, peek_api_key)
         ) do
      {:ok, %Tesla.Env{status: 200, body: %{errors: [_error | _rest] = errors}}} ->
        {:error, errors}

      {:ok, %Tesla.Env{status: 200, body: %{data: data}}} ->
        {:ok, data}

      {:ok, %Tesla.Env{status: status}} ->
        log_unexpected_status("PeekPro", method, url, status)
        {:error, status}
    end
  end

  @registry_hosts ["apps.peek.com", "stage.apps.peek.com"]
  @extra_hosts_env "PEEK_REGISTRY_EXTRA_HOSTS"

  @doc """
  Queries a platform API and returns the raw response body.

  Response keys are decoded as described in `PeekAppSDK.Client.client/0`: a key
  is an atom when that atom already exists, otherwise a string.

  The request is sent only when `url` uses `https` and its host is a registry
  host: `apps.peek.com`, `stage.apps.peek.com`, or a host listed in the
  comma-separated `PEEK_REGISTRY_EXTRA_HOSTS` environment variable. The host
  must match in full (case-insensitive); subdomains do not match.

  For any other URL, no request is sent, a warning with the host is logged,
  and `{:error, :host_not_allowed}` is returned.
  """
  @spec query_platform(String.t(), atom(), String.t(), map()) ::
          {:ok, map()} | {:error, list() | integer() | :host_not_allowed | term()}
  def query_platform(install_id, method, url, body_params) do
    case check_registry_host(url) do
      :ok ->
        do_query_platform(install_id, method, url, body_params)

      {:error, host} ->
        Logger.warning("query_platform: host not allowed: #{inspect(host)}")
        {:error, :host_not_allowed}
    end
  end

  defp do_query_platform(install_id, method, url, body_params) do
    config = Config.get_config(nil)
    peek_api_key = config.peek_api_key

    case Tesla.request(client(),
           method: method,
           url: url,
           query: sdk_query_params(),
           body: body_params,
           headers: headers(install_id, nil, peek_api_key)
         ) do
      {:ok, %Tesla.Env{status: 200, body: %{errors: [_error | _rest] = errors}}} ->
        {:error, errors}

      {:ok, %Tesla.Env{status: 200, body: %{data: data}}} ->
        {:ok, data}

      {:ok, %Tesla.Env{status: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %Tesla.Env{status: status}} ->
        log_unexpected_status("Platform", method, url, status)
        {:error, status}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Logs only the method, the URL path and the status. The query string,
  # the request and response bodies and the headers are not logged.
  defp log_unexpected_status(service, method, url, status) do
    method = method |> to_string() |> String.upcase()
    path = URI.parse(url).path || "/"

    Logger.error("Unexpected #{service} response: #{method} #{path} returned status #{status}")
  end

  @doc """
  Returns the hosts that `query_platform/4` sends requests to: the built-in
  registry hosts and the hosts in `PEEK_REGISTRY_EXTRA_HOSTS`, in lower case.
  """
  @spec registry_hosts() :: [String.t()]
  def registry_hosts do
    extra =
      (System.get_env(@extra_hosts_env) || "")
      |> String.split(",")
      |> Enum.map(&(&1 |> String.trim() |> String.downcase()))
      |> Enum.reject(&(&1 == ""))

    Enum.uniq(@registry_hosts ++ extra)
  end

  defp check_registry_host(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{scheme: "https", host: host} when is_binary(host) and host != "" ->
        if String.downcase(host) in registry_hosts(), do: :ok, else: {:error, host}

      %URI{host: host} ->
        {:error, host}
    end
  end

  defp check_registry_host(_url), do: {:error, nil}

  @sdk_header_name "x-peek-sdk"
  @sdk_platform "el"

  @doc """
  The SDK identifier, `el-<version>`, e.g. `el-1.2.0`.

  It is sent on every request as both the `x-peek-sdk` header and the `sdk`
  query parameter, so the Peek side can attribute traffic to this package and
  its version. The format matches the JS (`js-<version>`) and Python
  (`py-<version>`) SDKs.
  """
  @spec sdk_identifier() :: String.t()
  def sdk_identifier do
    "#{@sdk_platform}-#{sdk_version()}"
  end

  @doc """
  The `x-peek-sdk` header, sent on every outbound request.
  """
  @spec sdk_header() :: {String.t(), String.t()}
  def sdk_header do
    {@sdk_header_name, sdk_identifier()}
  end

  @doc """
  Query parameters appended to every outbound request, including the
  `PeekAppSDK.InstallationsApi` requests. The API ignores them.
  """
  @spec sdk_query_params() :: [sdk: String.t()]
  def sdk_query_params do
    [sdk: sdk_identifier()]
  end

  defp sdk_version do
    case Application.spec(:peek_app_sdk, :vsn) do
      nil -> "unknown"
      vsn -> to_string(vsn)
    end
  end

  def operation_name(query) do
    regex = ~r/\b(query|mutation|subscription)\s+(\w+)/

    case Regex.run(regex, query) do
      [_, _, operation_name] ->
        Macro.underscore(operation_name)

      _ ->
        raise """
        Please include an operation name in all GraphQL queries/mutations.

        bad:

        query($id: ID!) {
          booking(id: $id) {
            displayId
          }
        }

        good:

        query GetBooking($id: ID!) {
          booking(id: $id) {
            displayId
          }
        }
        """
    end
  end

  def headers(install_id, config_id, nil) do
    [x_peek_auth_header(install_id, config_id), sdk_header()]
  end

  def headers(install_id, config_id, peek_api_key) do
    [
      x_peek_auth_header(install_id, config_id),
      {"pk-api-key", peek_api_key},
      sdk_header()
    ]
  end

  defp x_peek_auth_header(install_id, config_id),
    do: {"X-Peek-Auth", "Bearer #{PeekAppSDK.Token.new_for_app_installation!(install_id, nil, config_id)}"}

  # Migration helper for building backoffice URLs
  defp build_backoffice_url(config, peek_app_id, operation_name) do
    # Check if legacy peek_api_url is configured
    legacy_url = Application.get_env(:peek_app_sdk, :peek_api_url)

    if legacy_url do
      Logger.warning("""
      DEPRECATION WARNING: peek_api_url configuration is deprecated.
      Please update your configuration to use peek_api_base_url instead.

      Current (deprecated): peek_api_url: "#{legacy_url}"
      Recommended: peek_api_base_url: "https://apps.peekapis.com"

      Using legacy URL for backoffice calls: #{legacy_url}
      """)

      # Use the legacy URL directly without appending /backoffice-gql
      "#{String.trim(legacy_url)}/#{peek_app_id}/#{operation_name}"
    else
      # Use the new base URL and append /backoffice-gql
      "#{String.trim(config.peek_api_base_url)}/backoffice-gql/#{peek_app_id}/#{operation_name}"
    end
  end
end
