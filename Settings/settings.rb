# frozen_string_literal: true

require "json"
require "monitor"

module Settings
  # Stores typed settings and ASLM environment metadata for the reference module.
  module Store
    # Path to the persisted settings file.
    SETTINGS_FILE = File.join(__dir__, "settings.json")
    # Keys withheld from GET /api/settings (password fields show *** when set).
    SECRET_KEYS = ["example-password"].freeze
    # Default setting values (must match ASLM_Module.json defaults).
    DEFAULT_UI_PORT = 20_000
    DEFAULTS = {
      "example-port" => DEFAULT_UI_PORT,
      "example-string" => "Example Ruby Module - ASLM reference UI",
      "example-bool" => true,
      "example-int" => 10_000,
      "example-number" => 0.25,
      "example-password" => "sk-1234-5678-9012-3456-7890",
      "example-select" => "debug",
      "ruby-runtime" => true,
      "ruby-runtime_path" => nil,
      "ruby-runtime_data" => nil,
      "ruby-runtime_models" => nil
    }.freeze

    # In-memory settings cache guarded for concurrent Rails requests.
    @lock = Monitor.new
    @cache = nil

    module_function

    # Loads settings.json merged with DEFAULTS.
    def load_settings
      @lock.synchronize do
        return @cache.dup unless @cache.nil?

        # Read disk once, then overlay DEFAULTS for missing keys.
        persisted = read_persisted_settings
        @cache = DEFAULTS.merge(persisted)
        @cache.dup
      end
    end

    # Persists settings.json using a replace-on-success write.
    def save_settings(values)
      @lock.synchronize do
        directory = File.dirname(SETTINGS_FILE)
        Dir.mkdir(directory) unless Dir.exist?(directory)
        # Atomic replace avoids half-written settings.json on crash.
        temporary = "#{SETTINGS_FILE}.tmp"

        begin
          File.write(temporary, "#{JSON.pretty_generate(values)}\n", mode: "w", encoding: Encoding::UTF_8)
          File.rename(temporary, SETTINGS_FILE)
        ensure
          File.delete(temporary) if File.exist?(temporary)
        end

        @cache = values.dup
      end
    end

    # Returns one setting value for get_setting.
    def get(key)
      values = load_settings
      values.key?(key) ? values[key] : DEFAULTS[key]
    end

    # Persists one setting value for set_setting.
    def set(key, value)
      @lock.synchronize do
        values = load_settings
        values[key] = value
        save_settings(values)
      end
    end

    # Coerces an ASLM {value} string into a Ruby scalar or JSON value.
    def normalize_setting_value(raw)
      return nil if raw.nil?

      stripped = raw.strip
      lowered = stripped.downcase

      # Boolean literals from ASLM setExec.
      return true if lowered == "true"
      return false if lowered == "false"
      return nil if lowered == "null"

      # Integer before float so "42" stays an integer.
      integer = parse_integer(stripped)
      return integer unless integer.nil?

      # Fallback: accept a comma decimal separator (for example "0,25" → 0.25).
      number = parse_float(stripped)
      return number unless number.nil?

      # JSON object or array when the host sends structured values.
      structured = parse_structured_json(stripped)
      structured.nil? ? raw : structured
    end

    # Returns settings for the dashboard API with secrets redacted.
    def public_settings
      load_settings.to_h do |key, value|
        redacted = SECRET_KEYS.include?(key) && !value.nil? && value != "" ? "***" : value
        [key, redacted]
      end
    end

    # Returns all ASLM_* variables injected by the host.
    def collect_aslm_environment
      ENV.each_with_object({}) do |(key, value), result|
        result[key] = value if key.start_with?("ASLM_")
      end.sort.to_h
    end

    # Read previously saved settings before first-run defaults are applied.
    def read_persisted_settings
      return {} unless File.file?(SETTINGS_FILE)

      parsed = JSON.parse(File.read(SETTINGS_FILE, encoding: Encoding::UTF_8))
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError, SystemCallError
      # Let callers use defaults when a settings file cannot be read.
      {}
    end

    # Parses a strict base-10 integer without accepting partial text.
    def parse_integer(value)
      Integer(value, 10)
    rescue ArgumentError
      nil
    end
    private_class_method :parse_integer

    # Parses an invariant or comma-decimal floating-point number.
    def parse_float(value)
      Float(value.tr(",", "."))
    rescue ArgumentError
      nil
    end
    private_class_method :parse_float

    # Parses JSON objects and arrays while leaving ordinary strings untouched.
    def parse_structured_json(value)
      return nil unless value.start_with?("{", "[")

      JSON.parse(value)
    rescue JSON::ParserError
      nil
    end
    private_class_method :parse_structured_json
  end
end
