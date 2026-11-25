defmodule PeekAppSDK.ClientTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog

  alias PeekAppSDK.Client

  describe "query_peek_pro/4" do
    test "successfully queries Peek Pro with default config" do
      install_id = "test_install_id"
      query = "query TestOperationName { test }"
      variables = %{"foo" => "bar"}
      response_data = %{test: "success"}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert env.method == :post

        assert env.url ==
                 "https://apps.example.peekapis.com/backoffice-gql/test_app_id/test_operation_name"

        assert Jason.decode!(env.body) == %{
                 "query" => query,
                 "variables" => variables
               }

        assert Enum.any?(env.headers, fn {k, v} ->
                 k == "X-Peek-Auth" && String.starts_with?(v, "Bearer ")
               end)

        {:ok, %Tesla.Env{status: 200, body: %{data: response_data}}}
      end)

      assert {:ok, ^response_data} = Client.query_peek_pro(install_id, query, variables)
    end

    test "sends the sdk identifier as the x-peek-sdk header and the sdk query param" do
      version = :peek_app_sdk |> Application.spec(:vsn) |> to_string()
      identifier = "el-#{version}"

      assert Client.sdk_identifier() == identifier
      assert identifier =~ ~r/^el-\d+\.\d+\.\d+/

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert {"x-peek-sdk", identifier} in env.headers
        assert env.query == [sdk: identifier]

        assert Tesla.build_url(env.url, env.query) ==
                 "https://apps.example.peekapis.com/backoffice-gql/test_app_id/test?sdk=#{identifier}"

        {:ok, %Tesla.Env{status: 200, body: %{data: %{}}}}
      end)

      assert {:ok, %{}} = Client.query_peek_pro("test_install_id", "query Test { test }")
    end

    test "successfully queries Peek Pro with atom config_id" do
      install_id = "test_install_id"
      query = "query Test { test }"
      variables = %{"foo" => "bar"}
      response_data = %{test: "success"}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert env.method == :post

        assert env.url ==
                 "https://apps.example.peekapis.com/backoffice-gql/project_name_app_id/test"

        assert Jason.decode!(env.body) == %{
                 "query" => query,
                 "variables" => variables
               }

        assert Enum.any?(env.headers, fn {k, v} ->
                 k == "X-Peek-Auth" && String.starts_with?(v, "Bearer ")
               end)

        assert Enum.any?(env.headers, fn {k, v} ->
                 k == "pk-api-key" && v == "project_name_api_key"
               end)

        {:ok, %Tesla.Env{status: 200, body: %{data: response_data}}}
      end)

      assert {:ok, ^response_data} =
               Client.query_peek_pro(install_id, query, variables, :project_name)
    end

    test "token is signed with the right peek_app_secret" do
      install_id = "test_install_id"
      query = "query Test { test }"
      variables = %{"foo" => "bar"}
      response_data = %{test: "success"}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert env.method == :post

        assert env.url ==
                 "https://apps.example.peekapis.com/backoffice-gql/project_name_app_id/test"

        assert Jason.decode!(env.body) == %{
                 "query" => query,
                 "variables" => variables
               }

        bearer_token =
          env.headers
          |> Enum.find(fn {k, _v} ->
            k == "X-Peek-Auth"
          end)
          |> elem(1)

        assert String.starts_with?(bearer_token, "Bearer ")
        assert String.length(bearer_token) > 10

        token = String.replace_prefix(bearer_token, "Bearer ", "")

        assert {:ok, ^install_id, _claims} =
                 PeekAppSDK.Token.verify_peek_auth(token, :project_name)

        assert PeekAppSDK.Token.verify_peek_auth(token) == {:error, :unauthorized}

        {:ok, %Tesla.Env{status: 200, body: %{data: response_data}}}
      end)

      assert {:ok, ^response_data} =
               Client.query_peek_pro(install_id, query, variables, :project_name)
    end

    test "pk-api-key only sent if peek_api_key is set" do
      install_id = "test_install_id"
      query = "query Test { test }"
      variables = %{"foo" => "bar"}
      response_data = %{test: "success"}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert env.method == :post
        assert env.url == "https://apps.example.peekapis.com/backoffice-gql/other_app_id/test"

        assert Jason.decode!(env.body) == %{
                 "query" => query,
                 "variables" => variables
               }

        assert Enum.any?(env.headers, fn {k, v} ->
                 k == "X-Peek-Auth" && String.starts_with?(v, "Bearer ")
               end)

        assert Enum.filter(env.headers, fn {k, _v} ->
                 k == "pk-api-key"
               end) == []

        {:ok, %Tesla.Env{status: 200, body: %{data: response_data}}}
      end)

      assert {:ok, ^response_data} =
               Client.query_peek_pro(install_id, query, variables, :other_app)
    end

    test "handles error response" do
      install_id = "test_install_id"
      query = "query Test { test }"

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        {:ok, %Tesla.Env{status: 400}}
      end)

      assert {:error, 400} = Client.query_peek_pro(install_id, query)
    end

    test "handles error response with body" do
      install_id = "test_install_id"
      query = "query Test { test }"
      error_body = %{errors: [%{message: "Something went wrong"}]}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        {:ok, %Tesla.Env{status: 400, body: error_body}}
      end)

      assert {:error, 400} = Client.query_peek_pro(install_id, query)
    end

    test "bubbles up errors from PeekPro when status is 200 but errors key is present" do
      install_id = "test_install_id"
      query = "query Test { test }"

      errors = [
        %{message: "Field 'test' is required"},
        %{message: "Invalid input provided"}
      ]

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        {:ok, %Tesla.Env{status: 200, body: %{errors: errors}}}
      end)

      assert {:error, ^errors} = Client.query_peek_pro(install_id, query)
    end

    test "uses legacy peek_api_url when configured and logs warning" do
      install_id = "test_install_id"
      query = "query TestOperationName { test }"
      response_data = %{test: "success"}

      # Temporarily set the legacy config
      original_value = Application.get_env(:peek_app_sdk, :peek_api_url)

      Application.put_env(
        :peek_app_sdk,
        :peek_api_url,
        "https://legacy.peekapis.com/backoffice-gql"
      )

      try do
        # Capture log output
        log_output =
          capture_log(fn ->
            Tesla.Adapter.Finch
            |> Mimic.stub(:call, fn env, _opts ->
              assert env.method == :post
              # Should use legacy URL directly without appending /backoffice-gql
              assert env.url ==
                       "https://legacy.peekapis.com/backoffice-gql/test_app_id/test_operation_name"

              {:ok, %Tesla.Env{status: 200, body: %{data: response_data}}}
            end)

            assert {:ok, ^response_data} = Client.query_peek_pro(install_id, query)
          end)

        assert log_output =~ "DEPRECATION WARNING: peek_api_url configuration is deprecated"
      after
        # Restore original value
        if original_value do
          Application.put_env(:peek_app_sdk, :peek_api_url, original_value)
        else
          Application.delete_env(:peek_app_sdk, :peek_api_url)
        end
      end
    end
  end

  describe "query_platform/4" do
    test "successfully returns raw response body for 200 status" do
      install_id = "test_install_id"
      url = "https://apps.peek.com/some/endpoint"
      body_params = %{}
      response_body = %{result: "success", other_field: "value"}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert env.method == :get
        assert env.url == url
        assert Jason.decode!(env.body) == body_params

        assert Enum.any?(env.headers, fn {k, v} ->
                 k == "X-Peek-Auth" && String.starts_with?(v, "Bearer ")
               end)

        assert {"x-peek-sdk", Client.sdk_identifier()} in env.headers
        assert env.query == [sdk: Client.sdk_identifier()]
        assert Tesla.build_url(env.url, env.query) == "#{url}?sdk=#{Client.sdk_identifier()}"

        {:ok, %Tesla.Env{status: 200, body: response_body}}
      end)

      assert {:ok, ^response_body} = PeekAppSDK.query_platform(install_id, :get, url, body_params)
    end

    test "returns data when 200 response has data key (backwards compatible)" do
      install_id = "test_install_id"
      url = "https://apps.peek.com/api/resource"
      data = %{result: "success"}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        {:ok, %Tesla.Env{status: 200, body: %{data: data}}}
      end)

      assert {:ok, ^data} = Client.query_platform(install_id, :get, url, %{})
    end

    test "successfully returns raw response body for 201 status" do
      install_id = "test_install_id"
      url = "https://apps.peek.com/api/resource"
      body_params = %{"key" => "value"}
      response_body = %{created: true, id: 123}

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        assert env.method == :post
        assert env.url == url
        assert Jason.decode!(env.body) == body_params

        {:ok, %Tesla.Env{status: 201, body: response_body}}
      end)

      assert {:ok, ^response_body} = Client.query_platform(install_id, :post, url, body_params)
    end

    test "handles error response" do
      install_id = "test_install_id"
      url = "https://apps.peek.com/api/resource"

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        {:ok, %Tesla.Env{status: 404, body: %{error: "Not found"}}}
      end)

      assert {:error, 404} = Client.query_platform(install_id, :get, url, %{})
    end

    test "bubbles up errors when status is 200 but errors key is present" do
      install_id = "test_install_id"
      url = "https://apps.peek.com/api/resource"

      errors = [%{message: "Validation failed"}]

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        {:ok, %Tesla.Env{status: 200, body: %{errors: errors}}}
      end)

      assert {:error, ^errors} = Client.query_platform(install_id, :post, url, %{})
    end
  end

  describe "client/0 JSON key decoding" do
    defp json_response(json) do
      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        {:ok, %Tesla.Env{env | status: 200, headers: [{"content-type", "application/json"}], body: json}}
      end)
    end

    test "returns known keys as atom keys" do
      json_response(~s({"data": {"test": "success"}}))

      assert {:ok, %{test: "success"}} =
               Client.query_peek_pro("test_install_id", "query Test { test }")

      json_response(~s({"errors": [{"message": "bad", "path": ["a"], "locations": [], "extensions": {}}]}))

      assert {:error, [%{message: "bad", path: ["a"], locations: [], extensions: %{}}]} =
               Client.query_peek_pro("test_install_id", "query Test { test }")
    end

    test "decodes each known key to its atom" do
      assert Client.known_keys() == [:data, :errors, :message, :path, :locations, :extensions, :customizations]

      for key <- Client.known_keys() do
        assert Client.decode_key(Atom.to_string(key)) == key
      end
    end

    test "returns unknown keys as strings and creates no atoms" do
      url = "https://apps.peek.com/api/resource"

      # First call loads the modules on this path, so it is not counted.
      json_response(~s({"first_call_key_without_atom": 1}))
      assert {:ok, _} = Client.query_platform("test_install_id", :get, url, %{})

      keys = for i <- 1..500, do: "unknown_key_#{System.unique_integer([:positive])}_#{i}"
      json = keys |> Map.new(&{&1, %{("nested_" <> &1) => 1}}) |> Jason.encode!()
      json_response(json)

      before_count = :erlang.system_info(:atom_count)
      assert {:ok, body} = Client.query_platform("test_install_id", :get, url, %{})
      after_count = :erlang.system_info(:atom_count)

      # 500 keys and 500 nested keys would make 1000 atoms with String.to_atom/1.
      # A small margin allows for atoms that other processes make at the same time.
      assert after_count - before_count < 10
      assert map_size(body) == 500
      assert Enum.all?(Map.keys(body), &is_binary/1)
      assert body[hd(keys)] == %{("nested_" <> hd(keys)) => 1}
    end

    test "returns a mix of atom and string keys in one response" do
      json_response(~s({"data": {"test": "success", "other_key_without_atom": 2}}))

      assert {:ok, %{"other_key_without_atom" => 2, test: "success"}} =
               Client.query_peek_pro("test_install_id", "query Test { test }")
    end
  end

  describe "error logging" do
    @response_body %{error: "response-body-marker", detail: "more response text"}

    defp stub_status_and_capture_headers(status) do
      test_pid = self()

      Mimic.stub(Tesla.Adapter.Finch, :call, fn env, _opts ->
        send(test_pid, {:request_headers, env.headers})
        {:ok, %Tesla.Env{status: status, body: @response_body}}
      end)
    end

    defp assert_log_has_no_secrets(log) do
      assert_received {:request_headers, headers}
      assert headers != []

      for {_name, value} <- headers do
        refute log =~ value
      end

      refute log =~ "Bearer"
      refute log =~ "test_api_key"
      refute log =~ "response-body-marker"
      refute log =~ "more response text"
    end

    test "query_peek_pro logs the method, the path and the status only" do
      stub_status_and_capture_headers(500)

      log =
        capture_log(fn ->
          assert {:error, 500} =
                   Client.query_peek_pro("test_install_id", "query BodyMarker { secretField }", %{
                     "variable" => "request-body-marker"
                   })
        end)

      assert log =~ "POST /backoffice-gql/test_app_id/body_marker returned status 500"
      refute log =~ "secretField"
      refute log =~ "request-body-marker"
      refute log =~ "https://"
      assert_log_has_no_secrets(log)
    end

    test "query_platform logs the method, the path and the status only" do
      stub_status_and_capture_headers(404)

      log =
        capture_log(fn ->
          assert {:error, 404} =
                   Client.query_platform(
                     "test_install_id",
                     :put,
                     "https://apps.peek.com/api/resource?token=query-marker",
                     %{name: "request-body-marker"}
                   )
        end)

      assert log =~ "PUT /api/resource returned status 404"
      refute log =~ "query-marker"
      refute log =~ "request-body-marker"
      refute log =~ "apps.peek.com"
      assert_log_has_no_secrets(log)
    end

    test "query_platform logs / as the path when the URL has no path" do
      stub_status_and_capture_headers(503)

      log =
        capture_log(fn ->
          assert {:error, 503} =
                   Client.query_platform("test_install_id", :get, "https://apps.peek.com", %{})
        end)

      assert log =~ "GET / returned status 503"
      assert_log_has_no_secrets(log)
    end
  end

  describe "query_platform/4 host check" do
    setup do
      previous = System.get_env("PEEK_REGISTRY_EXTRA_HOSTS")
      System.delete_env("PEEK_REGISTRY_EXTRA_HOSTS")

      on_exit(fn ->
        if previous,
          do: System.put_env("PEEK_REGISTRY_EXTRA_HOSTS", previous),
          else: System.delete_env("PEEK_REGISTRY_EXTRA_HOSTS")
      end)
    end

    defp expect_request(url) do
      test_pid = self()

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        send(test_pid, {:requested, env.url, env.headers})
        {:ok, %Tesla.Env{status: 200, body: %{ok: true}}}
      end)

      assert {:ok, %{ok: true}} = Client.query_platform("test_install_id", :get, url, %{})
      assert_received {:requested, ^url, headers}
      assert {"pk-api-key", "test_api_key"} in headers
      assert Enum.any?(headers, fn {k, _v} -> k == "X-Peek-Auth" end)
    end

    defp refute_request(url) do
      test_pid = self()

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn env, _opts ->
        send(test_pid, {:requested, env.url, env.headers})
        {:ok, %Tesla.Env{status: 200, body: %{ok: true}}}
      end)

      log =
        capture_log(fn ->
          assert {:error, :host_not_allowed} =
                   Client.query_platform("test_install_id", :get, url, %{})
        end)

      refute_received {:requested, _, _}
      log
    end

    test "sends the request to apps.peek.com" do
      expect_request("https://apps.peek.com/installations-api/app/endpoint")
    end

    test "sends the request to stage.apps.peek.com" do
      expect_request("https://stage.apps.peek.com/installations-api/app/endpoint")
    end

    test "matches the host without case" do
      expect_request("https://Apps.PEEK.com/endpoint")
    end

    test "accepts an explicit port on a registry host" do
      expect_request("https://apps.peek.com:443/endpoint")
    end

    test "accepts another port on a registry host" do
      expect_request("https://apps.peek.com:8443/endpoint")
    end

    test "sends no request to a registry host with a trailing dot" do
      refute_request("https://apps.peek.com./endpoint")
    end

    test "returns the transport error when the request fails" do
      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts -> {:error, :econnrefused} end)

      assert {:error, :econnrefused} =
               Client.query_platform("test_install_id", :get, "https://apps.peek.com/endpoint", %{})
    end

    test "sends the request to a host in PEEK_REGISTRY_EXTRA_HOSTS" do
      System.put_env("PEEK_REGISTRY_EXTRA_HOSTS", " first.example.ngrok.app , Local.Example.ngrok.app,")
      expect_request("https://first.example.ngrok.app/endpoint")
      expect_request("https://local.example.ngrok.app/endpoint")
    end

    test "sends no request to an unknown host and logs the host" do
      log = refute_request("https://other.example.com/endpoint?token=abc")
      assert log =~ "other.example.com"
      refute log =~ "token=abc"
    end

    test "sends no request over http to a registry host" do
      refute_request("http://apps.peek.com/endpoint")
    end

    test "sends no request to a host that ends with a registry host" do
      refute_request("https://apps.peek.com.example.org/endpoint")
    end

    test "sends no request to a subdomain of a registry host" do
      refute_request("https://sub.apps.peek.com/endpoint")
    end

    test "sends no request when the registry host is only in the user info" do
      refute_request("https://apps.peek.com@other.example.com/endpoint")
    end

    test "sends no request to an http host in PEEK_REGISTRY_EXTRA_HOSTS" do
      System.put_env("PEEK_REGISTRY_EXTRA_HOSTS", "local.example.ngrok.app")
      refute_request("http://local.example.ngrok.app/endpoint")
    end

    test "sends no request for a relative URL or a URL that is not a string" do
      refute_request("/installations-api/app/endpoint")
      refute_request(nil)
    end

    test "registry_hosts/0 lists only the built-in hosts when the env var is empty" do
      assert Client.registry_hosts() == ["apps.peek.com", "stage.apps.peek.com"]
      System.put_env("PEEK_REGISTRY_EXTRA_HOSTS", " , ")
      assert Client.registry_hosts() == ["apps.peek.com", "stage.apps.peek.com"]
    end
  end

  describe "operation_name/1" do
    test "extracts operation name from query" do
      query = "query TestOperation { test }"
      assert Client.operation_name(query) == "test_operation"
    end

    test "extracts operation name from mutation" do
      query = "mutation UpdateTest { update }"
      assert Client.operation_name(query) == "update_test"
    end

    test "extracts operation name from subscription" do
      query = "subscription WatchTest { watch }"
      assert Client.operation_name(query) == "watch_test"
    end

    test "raises error when no operation name is provided" do
      query = "query { test }"
      assert_raise RuntimeError, fn -> Client.operation_name(query) end
    end
  end

  describe "query_peek_pro/4 retry behavior" do
    test "retries on 429 rate limit and succeeds on subsequent attempt" do
      install_id = "test_install_id"
      query = "query Test { test }"
      response_data = %{test: "success"}

      call_count = :counters.new(1, [:atomics])

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        count = :counters.get(call_count, 1)
        :counters.add(call_count, 1, 1)

        if count < 2 do
          {:ok, %Tesla.Env{status: 429, body: %{error: "rate limited"}}}
        else
          {:ok, %Tesla.Env{status: 200, body: %{data: response_data}}}
        end
      end)

      assert {:ok, ^response_data} = Client.query_peek_pro(install_id, query)
      assert :counters.get(call_count, 1) == 3
    end

    test "returns error after exhausting all retry attempts on persistent 429" do
      install_id = "test_install_id"
      query = "query Test { test }"

      call_count = :counters.new(1, [:atomics])

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        :counters.add(call_count, 1, 1)
        {:ok, %Tesla.Env{status: 429, body: %{error: "rate limited"}}}
      end)

      assert :rate_limited = Client.query_peek_pro(install_id, query)
      # 1 initial attempt + 5 retries = 6 total calls
      assert :counters.get(call_count, 1) == 6
    end

    test "does not retry on non-429 errors" do
      install_id = "test_install_id"
      query = "query Test { test }"

      call_count = :counters.new(1, [:atomics])

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        :counters.add(call_count, 1, 1)
        {:ok, %Tesla.Env{status: 500, body: %{error: "server error"}}}
      end)

      assert {:error, 500} = Client.query_peek_pro(install_id, query)
      assert :counters.get(call_count, 1) == 1
    end

    test "does not retry on GraphQL errors" do
      install_id = "test_install_id"
      query = "query Test { test }"
      errors = [%{message: "Invalid query"}]

      call_count = :counters.new(1, [:atomics])

      Tesla.Adapter.Finch
      |> Mimic.stub(:call, fn _env, _opts ->
        :counters.add(call_count, 1, 1)
        {:ok, %Tesla.Env{status: 200, body: %{errors: errors}}}
      end)

      assert {:error, ^errors} = Client.query_peek_pro(install_id, query)
      assert :counters.get(call_count, 1) == 1
    end
  end
end
