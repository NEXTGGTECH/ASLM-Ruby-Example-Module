# frozen_string_literal: true

require "json"
require "logger"
require "rbconfig"
require "erb"
require "rails"
require "action_controller/railtie"

require_relative "../Settings/settings"
require_relative "../Settings/host_theme"
require_relative "../Settings/host_locale"
require_relative "../Services/downloads_bridge"
require_relative "../Services/aslm_interop_client"

module App
  ROOT_DIR = File.expand_path("..", __dir__)
  TEMPLATE_FILE = File.join(__dir__, "templates", "index.html")
  STYLESHEET_FILE = File.join(__dir__, "static", "css", "style.css")
  JAVASCRIPT_FILE = File.join(__dir__, "static", "js", "main.js")
  MANIFEST_FILE = File.join(ROOT_DIR, "ASLM_Module.json")

  # Hosts the reference dashboard without generated Rails scaffolding.
  class Application < Rails::Application
    config.load_defaults 8.1
    config.eager_load = false
    config.cache_classes = true
    config.consider_all_requests_local = false
    config.secret_key_base = "aslm-ruby-example-local-loopback-application"
    config.hosts.clear
    config.logger = Logger.new($stderr)
    config.log_level = :info
  end

  # Protects state-changing dashboard requests with Rails forgery handling.
  class ApplicationController < ActionController::Base
    protect_from_forgery with: :null_session
  end

  # Serves the HTML shell and its stylesheet.
  class DashboardController < ApplicationController
    # Renders the reference dashboard.
    def index
      template = File.read(TEMPLATE_FILE, encoding: Encoding::UTF_8)
      replacements = {
        "{{ theme_payload | safe }}" => json_for_script(Settings::HostTheme.load_payload || {}),
        "{{ version }}" => ERB::Util.html_escape(manifest.fetch("version", ""))
      }
      replacements.each { |token, value| template = template.gsub(token, value) }
      render html: template.html_safe, content_type: "text/html"
    end

    # Sends the checked-in stylesheet through a same-origin Rails route.
    def stylesheet
      render plain: File.read(STYLESHEET_FILE, encoding: Encoding::UTF_8), content_type: "text/css; charset=utf-8"
    end

    private

    # Loads ASLM_Module.json for page-level template values.
    def manifest
      JSON.parse(File.read(MANIFEST_FILE, encoding: Encoding::UTF_8))
    rescue JSON::ParserError, SystemCallError
      {}
    end

    # Escapes JSON so embedded script data cannot terminate its element.
    def json_for_script(payload)
      JSON.generate(payload).gsub("</", "<\\/")
    end
  end

  # Exposes dashboard data, downloads, and module interop endpoints.
  class ApiController < ApplicationController
    # Returns ASLM env vars, manifest summary, and runtime paths.
    def info
      render json: {
        "moduleId" => ENV.fetch("ASLM_MODULE_ID", "(not set — not launched by ASLM)"),
        "moduleDir" => ENV.fetch("ASLM_MODULE_DIR", ROOT_DIR),
        "uiPort" => ENV.fetch("ASLM_UI_PORT", "(not set)"),
        "engineEnvDir" => ENV.fetch("ASLM_ENGINE_ENV_DIR", "(not set)"),
        "rubyExecutable" => RbConfig.ruby,
        "rubyVersion" => RUBY_VERSION,
        "railsVersion" => Rails.version,
        "interopBaseUrl" => ENV.fetch("ASLM_MODULE_INTEROP_BASE_URL", "(not set)"),
        "interopPort" => ENV.fetch("ASLM_MODULE_INTEROP_PORT", "(not set)"),
        "allAslmEnvVars" => Settings::Store.collect_aslm_environment,
        "manifest" => manifest_summary
      }
    end

    # Returns settings.json values enriched with manifest metadata.
    def settings
      # Build a lookup table from manifest setting definitions.
      metadata = setting_metadata

      # Join runtime values with type, labels, categories, and dependencies for the UI table.
      enriched = Settings::Store.public_settings.map do |key, value|
        definition = metadata.fetch(key, {})
        {
          "key" => key,
          "value" => value,
          "type" => definition.fetch("type", "string"),
          "name" => definition.fetch("name", key),
          "description" => definition.fetch("description", ""),
          "allowedValues" => definition["allowedValues"],
          "default" => definition["default"],
          "category" => definition["category"],
          "categoryName" => category_names[definition["category"]],
          "dependsOn" => definition["dependsOn"]
        }
      end
      render json: { "settings" => enriched, "categories" => manifest.fetch("settingCategories", []) }
    end

    # Returns Settings/host_theme.json (canonical colors.* tokens).
    def theme
      payload = Settings::HostTheme.load_payload
      unless payload
        render json: {
          "available" => false,
          "message" => "No theme snapshot yet — ASLM has not pushed a theme to this module.",
          "theme" => "dark",
          "appearance" => "Dark",
          "colors" => {}
        }
        return
      end

      render json: payload.merge(
        "available" => true,
        "theme" => Settings::HostTheme.effective_theme,
        "snapshotPath" => Settings::HostTheme::HOST_THEME_FILE,
        "rawPayload" => payload
      )
    end

    # Returns Settings/host_locale.json (language, displayName).
    def locale
      payload = Settings::HostLocale.load_payload
      unless payload
        render json: {
          "available" => false,
          "message" => "No locale snapshot yet — ASLM has not pushed a locale to this module.",
          "language" => "en",
          "displayName" => "English"
        }
        return
      end

      render json: payload.merge(
        "available" => true,
        "language" => Settings::HostLocale.language,
        "snapshotPath" => Settings::HostLocale::HOST_LOCALE_FILE,
        "rawPayload" => payload
      )
    end

    # Show a filtered catalog, item details, and the requests ASLM sends for a selected variant.
    def downloads
      bridge_service = Services::DownloadsBridge
      item, detail = bridge_service::CATALOG.first
      item_request = { "categoryId" => bridge_service::CATEGORY_ID, "resourceKey" => item.fetch("resourceKey") }
      variant_request = item_request.merge("resourceKey" => detail.fetch("variants").last.fetch("resourceKey"))
      demo_calls = [
        ["list_categories", {}],
        ["list_items", { "categoryId" => bridge_service::CATEGORY_ID, "filters" => ["with-variants"] }],
        ["describe_item", item_request],
        ["resolve_install", variant_request],
        ["resolve_uninstall", variant_request]
      ]

      # Use the CLI dispatcher so the dashboard shows the bridge's actual responses.
      operations = demo_calls.map do |operation, values|
        request_body = { "protocolVersion" => bridge_service::PROTOCOL_VERSION, "operation" => operation }.merge(values)
        {
          "operation" => operation,
          "request" => request_body,
          "response" => bridge_service.dispatch(request_body)
        }
      end

      # Keep the illustrative download action separate from the live resolve_install response.
      bridge = manifest.fetch("downloadsBridge", {})
      render json: {
        "protocolVersion" => bridge.fetch("protocolVersion", bridge_service::PROTOCOL_VERSION),
        "entryPoint" => bridge.fetch("entryPoint", "main.rb downloads_bridge"),
        "protocolNote" => "Example 1 combines details, tags, variants, and information blocks. Example 3 is minimal.",
        "operations" => operations,
        "manifestCategories" => bridge.fetch("categories", []),
        "manifestTargets" => bridge.fetch("targets", {}),
        "exampleInstallManifest" => variant_request.merge(
          "targetRef" => "example_data",
          "actions" => [{ "type" => "download_file", "url" => "https://example.invalid/example.txt" }]
        )
      }
    end

    # Proxies GET /v1/registry and includes host HTTP exchange metadata.
    def interop
      unless Services::AslmInteropClient.available?
        render json: interop_unavailable
        return
      end

      registry, exchange = Services::AslmInteropClient.registry_exchange
      caller_id = ENV.fetch("ASLM_MODULE_ID", "aslm-ruby-example")
      render json: registry.merge(
        "available" => true,
        "callerModuleId" => caller_id,
        "hostExchange" => exchange
      )
    rescue StandardError => error
      render json: { "available" => false, "error" => error.message }, status: :bad_gateway
    end

    # Returns INTEROP_API_SPEC for the Supported HTTP API table.
    def interop_spec
      render json: Services::AslmInteropClient::INTEROP_API_SPEC.merge(
        "available" => Services::AslmInteropClient.available?,
        "interopBaseUrl" => ENV.fetch("ASLM_MODULE_INTEROP_BASE_URL", "").strip.presence
      )
    end

    # Proxies POST /v1/modules/start for the dashboard Start actions.
    def interop_start
      unless Services::AslmInteropClient.available?
        render json: {
          "available" => false,
          "message" => "ASLM_MODULE_INTEROP_BASE_URL is not set."
        }, status: :service_unavailable
        return
      end

      module_ids = Array(params["moduleIds"]).map(&:to_s).reject(&:empty?)
      if module_ids.empty?
        render json: { "error" => "moduleIds array is required" }, status: :bad_request
        return
      end

      caller_id = ENV.fetch("ASLM_MODULE_ID", "aslm-ruby-example")
      # Forward to POST /v1/modules/start on the host interop server.
      result, exchange = Services::AslmInteropClient.request_start_exchange(
        caller_module_id: caller_id,
        module_ids: module_ids
      )
      render json: result.merge(
        "available" => true,
        "callerModuleId" => caller_id,
        "hostExchange" => exchange,
        "proxyRequest" => {
          "method" => "POST",
          "path" => "/api/interop/start",
          "body" => { "moduleIds" => module_ids }
        }
      )
    rescue StandardError => error
      render json: { "available" => false, "error" => error.message }, status: :bad_gateway
    end

    private

    # Loads the current module manifest or returns an empty object.
    def manifest
      @manifest ||= JSON.parse(File.read(MANIFEST_FILE, encoding: Encoding::UTF_8))
    rescue JSON::ParserError, SystemCallError
      @manifest = {}
    end

    # Returns setting definitions keyed by their stable manifest key.
    def setting_metadata
      manifest.fetch("settings", []).each_with_object({}) do |definition, result|
        key = definition.fetch("key", "")
        result[key] = definition unless key.empty?
      end
    end

    # Returns category display names keyed by category id.
    def category_names
      @category_names ||= manifest.fetch("settingCategories", []).to_h do |category|
        [category.fetch("id", ""), category.fetch("name", category.fetch("id", ""))]
      end
    end

    # Builds a compact ASLM_Module.json summary for GET /api/info.
    def manifest_summary
      # Summarize bridge, interop, engine, platform, category, and dependency sections.
      bridge = manifest.fetch("downloadsBridge", {})
      interop = manifest.fetch("moduleInterop", {})
      engines = manifest.fetch("engines", []).map do |engine|
        {
          "id" => engine["id"],
          "name" => engine["name"],
          "version" => engine["version"],
          "supportedPlatforms" => engine.fetch("supportedPlatforms", [])
        }
      end

      {
        "fileVersion" => manifest["fileVersion"],
        "id" => manifest["id"],
        "name" => manifest["name"],
        "version" => manifest["version"],
        "type" => manifest["type"],
        "author" => manifest["author"],
        "hasPage" => manifest["hasPage"],
        "supportedPlatforms" => manifest.fetch("supportedPlatforms", []),
        "engines" => engines,
        "settingCategories" => manifest.fetch("settingCategories", []),
        "downloadsBridge" => {
          "protocolVersion" => bridge["protocolVersion"],
          "entryPoint" => bridge["entryPoint"],
          "operations" => bridge.fetch("operations", []),
          "categories" => bridge.fetch("categories", []),
          "targets" => bridge.fetch("targets", {})
        },
        "moduleInterop" => {
          "protocolVersion" => interop["protocolVersion"],
          "clientEnabled" => interop.fetch("client", {}).fetch("enabled", nil)
        },
        "dependencies" => manifest.fetch("dependencies", {}),
        "settingsCount" => manifest.fetch("settings", []).length,
        "settingTypes" => manifest.fetch("settings", []).map { |setting| setting.fetch("type", "string") }.uniq.sort
      }
    end

    # Returns a consistent message when the host did not inject interop access.
    def interop_unavailable
      {
        "available" => false,
        "message" => "ASLM_MODULE_INTEROP_BASE_URL is not set. This endpoint only works when the module is launched by ASLM with moduleInterop.client.enabled: true."
      }
    end
  end

  Application.initialize!
  Application.routes.draw do
    get "/", to: DashboardController.action(:index)
    get "/static/css/style.css", to: DashboardController.action(:stylesheet)
    # Serves JavaScript as a static Rack response without controller origin checks.
    get "/static/js/main.js", to: lambda { |_environment|
      javascript = File.binread(JAVASCRIPT_FILE)
      [
        200,
        {
          "content-type" => "application/javascript; charset=utf-8",
          "content-length" => javascript.bytesize.to_s
        },
        [javascript]
      ]
    }
    get "/api/info", to: ApiController.action(:info)
    get "/api/settings", to: ApiController.action(:settings)
    get "/api/theme", to: ApiController.action(:theme)
    get "/api/locale", to: ApiController.action(:locale)
    get "/api/downloads", to: ApiController.action(:downloads)
    get "/api/interop", to: ApiController.action(:interop)
    get "/api/interop/spec", to: ApiController.action(:interop_spec)
    post "/api/interop/start", to: ApiController.action(:interop_start)
  end

  # Runs the Rails application through WEBrick on ASLM's loopback port.
  module Server
    module_function

    # Starts the UI server and installs graceful shutdown hooks.
    def run(port:, log: false)
      require "rackup"
      require "rackup/handler/webrick"
      require "webrick"

      logger = WEBrick::Log.new($stderr, log ? WEBrick::Log::DEBUG : WEBrick::Log::INFO)
      options = {
        Host: "127.0.0.1",
        Port: port,
        AccessLog: [[$stderr, "%m %{access_log_path}n %s"]],
        Logger: logger,
        RequestCallback: ->(request, _response) {
          request.attributes["access_log_path"] = request.unparsed_uri.partition("?").first
        }
      }

      Rackup::Handler::WEBrick.run(Application, **options) do |server|
        # Report readiness after WEBrick has bound the port and started.
        server.config[:StartCallback] = lambda do
          puts "[ASLM-Example] UI server listening at http://127.0.0.1:#{server.config[:Port]}/"
        end
        install_shutdown_handlers(server)
      end
    end

    # Stops WEBrick when ASLM terminates or interrupts the module process.
    def install_shutdown_handlers(server)
      %w[INT TERM].each do |signal|
        Signal.trap(signal) { server.shutdown }
      rescue ArgumentError
        nil
      end
    end
    private_class_method :install_shutdown_handlers
  end
end
