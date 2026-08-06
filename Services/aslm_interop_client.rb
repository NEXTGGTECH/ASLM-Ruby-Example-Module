# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module Services
  # Calls the loopback module interop API exposed by ASLM.
  module AslmInteropClient
    INTEROP_API_SPEC = {
      "protocolVersion" => 1,
      "baseUrlEnv" => "ASLM_MODULE_INTEROP_BASE_URL",
      "portEnv" => "ASLM_MODULE_INTEROP_PORT",
      "constraints" => [
        "Loopback clients only (127.0.0.1 / ::1).",
        "Caller module must be running before POST /v1/modules/start."
      ],
      "endpoints" => [
        {
          "method" => "GET",
          "path" => "/v1/registry",
          "summary" => "List installed and running module snapshots with port/host data.",
          "requestBody" => nil,
          "successStatus" => 200,
          "responseFields" => {
            "interopBaseUrl" => "Loopback root URL of this listener.",
            "aslmApi" => "AslmApiDto — ASLM API mirror server state.",
            "installedModules" => "Array of InstalledModuleDto.",
            "runningModules" => "Array of RunningModuleDto with hosts."
          },
          "installedModuleFields" => %w[id name version installed enabled firstRunCompleted hasRunCommands hasMultipleInstances instanceFolder],
          "runningModuleFields" => %w[id name instanceFolder sourcePath pageUrl hosts],
          "moduleHostFields" => %w[hostKey routeKey port targetUrl mirrorUrl],
          "aslmApiFields" => %w[enabled running port baseUrl],
          "errorResponses" => []
        },
        {
          "method" => "GET",
          "path" => "/v1/ports",
          "summary" => "Return ASLM API state and port/host data for running modules only.",
          "requestBody" => nil,
          "successStatus" => 200,
          "responseFields" => {
            "aslmApi" => "AslmApiDto — ASLM API mirror server state.",
            "runningModules" => "Array of RunningModuleDto with hosts."
          },
          "runningModuleFields" => %w[id name instanceFolder sourcePath pageUrl hosts],
          "moduleHostFields" => %w[hostKey routeKey port targetUrl mirrorUrl],
          "aslmApiFields" => %w[enabled running port baseUrl],
          "errorResponses" => []
        },
        {
          "method" => "POST",
          "path" => "/v1/modules/start",
          "summary" => "Start or ensure running state for one or more modules.",
          "requestBody" => {
            "callerModuleId" => "string — id of the running module making the call",
            "moduleIds" => ["string — module ids to start"]
          },
          "successStatus" => 200,
          "responseFields" => {
            "results" => "Array of { moduleId, status, message? }."
          },
          "resultStatuses" => %w[started alreadyRunning notFound noRunCommands firstRunFailed error],
          "errorResponses" => [
            { "status" => 400, "code" => "bad_request", "message" => "JSON body / callerModuleId / moduleIds invalid." },
            { "status" => 403, "code" => "caller_not_running", "message" => "callerModuleId is not a running module." },
            { "status" => 403, "code" => "forbidden", "message" => "Non-loopback client." },
            { "status" => 404, "code" => "not_found", "message" => "Unknown route." },
            { "status" => 500, "code" => "error", "message" => "Internal server error." }
          ]
        }
      ]
    }.freeze

    module_function

    # Returns whether ASLM_MODULE_INTEROP_BASE_URL is set.
    def available?
      !ENV.fetch("ASLM_MODULE_INTEROP_BASE_URL", "").strip.empty?
    end

    # Returns the GET /v1/registry payload.
    def registry
      registry_exchange.first
    end

    # Calls GET /v1/registry and includes exchange metadata.
    def registry_exchange
      http_exchange("GET", "v1/registry", timeout: 30)
    end

    # Returns the GET /v1/ports payload.
    def ports
      ports_exchange.first
    end

    # Calls GET /v1/ports and includes exchange metadata.
    def ports_exchange
      http_exchange("GET", "v1/ports", timeout: 30)
    end

    # Returns the POST /v1/modules/start payload.
    def request_start(caller_module_id:, module_ids:)
      request_start_exchange(caller_module_id: caller_module_id, module_ids: module_ids).first
    end

    # Calls POST /v1/modules/start and includes exchange metadata.
    def request_start_exchange(caller_module_id:, module_ids:)
      body = {
        "callerModuleId" => caller_module_id,
        "moduleIds" => Array(module_ids)
      }
      http_exchange("POST", "v1/modules/start", body: body, timeout: 120)
    end

    # Returns the interop base URL from ASLM_MODULE_INTEROP_BASE_URL.
    def base_url
      value = ENV.fetch("ASLM_MODULE_INTEROP_BASE_URL", "").strip
      if value.empty?
        raise "ASLM_MODULE_INTEROP_BASE_URL is not set. Ensure moduleInterop.client.enabled is true in ASLM_Module.json and that this module was launched by ASLM."
      end

      "#{value.delete_suffix('/')}/"
    end
    private_class_method :base_url

    # Performs one request and captures metadata for the dashboard exchange log.
    def http_exchange(method, path, body: nil, timeout:)
      uri = URI.join(base_url, path.sub(%r{\A/+}, ""))
      request = build_request(method, uri, body)
      request_headers = body.nil? ? {} : { "Content-Type" => "application/json; charset=utf-8" }
      exchange = {
        "method" => method,
        "url" => uri.to_s,
        "requestHeaders" => request_headers,
        "requestBody" => body,
        "statusCode" => nil,
        "responseBody" => nil
      }

      # Success and HTTP error responses both remain available to the dashboard.
      response = Net::HTTP.start(
        uri.host,
        uri.port,
        use_ssl: uri.scheme == "https",
        open_timeout: timeout,
        read_timeout: timeout
      ) { |http| http.request(request) }

      parsed = parse_response_body(response.body)
      exchange["statusCode"] = response.code.to_i
      exchange["responseBody"] = parsed
      [parsed, exchange]
    end
    private_class_method :http_exchange

    # Builds the correct Net::HTTP request and optional JSON body.
    def build_request(method, uri, body)
      request_class = method == "POST" ? Net::HTTP::Post : Net::HTTP::Get
      request = request_class.new(uri)
      return request if body.nil?

      request["Content-Type"] = "application/json; charset=utf-8"
      request.body = JSON.generate(body)
      request
    end
    private_class_method :build_request

    # Parses a host response into a JSON object suitable for the dashboard.
    def parse_response_body(raw)
      parsed = raw.nil? || raw.empty? ? {} : JSON.parse(raw)
      parsed.is_a?(Hash) ? parsed : { "value" => parsed }
    rescue JSON::ParserError
      { "raw" => raw.to_s }
    end
    private_class_method :parse_response_body
  end
end
