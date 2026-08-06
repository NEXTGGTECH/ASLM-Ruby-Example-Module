# frozen_string_literal: true

require_relative "settings"

module Settings
  # Contains first-run helpers for settings.json.
  module FirstRun
    module_function

    # Merges manifest defaults with any existing settings.json keys.
    def build_initial_settings(existing, ui_port)
      Store::DEFAULTS.each_with_object(existing.dup) do |(key, default), initial|
        # ASLM passes --port on first_run; preserve an existing example-port if set.
        if key == "example-port"
          initial[key] = existing.fetch(key, ui_port)
        else
          initial[key] = existing.fetch(key, default)
        end
      end
    end

    # Write settings.json on first install (gem install is handled by ASLM).
    def run(log: false, ui_port: Store::DEFAULT_UI_PORT)
      # Read the saved keys before merging defaults so the host port can fill a missing value.
      initial = build_initial_settings(Store.read_persisted_settings, ui_port)
      Store.save_settings(initial)
      print_summary(initial) if log
    end

    # Prints first-run output when --log is enabled.
    def print_summary(initial)
      puts "[ASLM-Example] Settings written to: #{Store::SETTINGS_FILE}"
      puts "[ASLM-Example]   example-port   : #{initial.fetch('example-port')}"
      puts "[ASLM-Example]   example-select : #{initial.fetch('example-select')}"
      puts "[ASLM-Example] First-run setup complete."
      puts "[ASLM-Example] Ruby packages (e.g. railties) are installed by ASLM into the host-managed module gem directory (see ASLM_ENGINE_ENV_DIR)."
    end
    private_class_method :print_summary
  end
end
