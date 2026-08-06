# frozen_string_literal: true

require "json"

module Settings
  # Stores the host theme snapshot used by the dashboard.
  module HostTheme
    HOST_THEME_FILE = File.join(__dir__, "host_theme.json")

    module_function

    # Persists host theme JSON from apply_aslm_host_theme --file.
    def save_payload(payload)
      raise TypeError, "host theme payload must be an object" unless payload.is_a?(Hash)

      atomic_write_json(HOST_THEME_FILE, payload)
    end

    # Returns Settings/host_theme.json or nil if missing or invalid.
    def load_payload
      return nil unless File.file?(HOST_THEME_FILE)

      parsed = JSON.parse(File.read(HOST_THEME_FILE, encoding: Encoding::UTF_8).delete_prefix("\uFEFF"))
      parsed.is_a?(Hash) ? parsed : nil
    rescue SystemCallError => error
      warn "[ASLM-Example] Could not read host theme file #{HOST_THEME_FILE}: #{error.message}"
      nil
    rescue JSON::ParserError => error
      warn "[ASLM-Example] Could not parse host theme file #{HOST_THEME_FILE}: #{error.message}"
      nil
    end

    # Returns the effective theme id (dark or light).
    def effective_theme
      String(load_payload&.fetch("theme", "dark") || "dark").downcase
    end

    # Writes JSON atomically through a temporary file.
    def atomic_write_json(path, payload)
      temporary = "#{path}.tmp"
      begin
        File.write(temporary, "#{JSON.pretty_generate(payload)}\n", mode: "w", encoding: Encoding::UTF_8)
        File.rename(temporary, path)
      ensure
        File.delete(temporary) if File.exist?(temporary)
      end
    end
    private_class_method :atomic_write_json
  end
end
