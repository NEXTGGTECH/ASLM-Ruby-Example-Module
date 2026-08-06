# frozen_string_literal: true

require "json"

module Settings
  # Stores the host locale snapshot used by the dashboard.
  module HostLocale
    HOST_LOCALE_FILE = File.join(__dir__, "host_locale.json")

    module_function

    # Persists host locale JSON from apply_aslm_locale --file.
    def save_payload(payload)
      raise TypeError, "host locale payload must be an object" unless payload.is_a?(Hash)

      atomic_write_json(HOST_LOCALE_FILE, payload)
    end

    # Returns Settings/host_locale.json or nil if missing or invalid.
    def load_payload
      return nil unless File.file?(HOST_LOCALE_FILE)

      parsed = JSON.parse(File.read(HOST_LOCALE_FILE, encoding: Encoding::UTF_8).delete_prefix("\uFEFF"))
      parsed.is_a?(Hash) ? parsed : nil
    rescue SystemCallError => error
      warn "[ASLM-Example] Could not read host locale file #{HOST_LOCALE_FILE}: #{error.message}"
      nil
    rescue JSON::ParserError => error
      warn "[ASLM-Example] Could not parse host locale file #{HOST_LOCALE_FILE}: #{error.message}"
      nil
    end

    # Returns the BCP-47 language code from the snapshot.
    def language
      String(load_payload&.fetch("language", "en") || "en")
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
