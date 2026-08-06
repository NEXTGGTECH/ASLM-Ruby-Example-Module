# frozen_string_literal: true

require "json"
require "optparse"

require_relative "Settings/settings"

ROOT_DIR = File.expand_path(__dir__)

# Represents a user-facing command failure without a Ruby backtrace.
class CommandError < StandardError; end

# Parses command-line options shared by every ASLM entry point.
def parse_options(arguments)
  options = {
    port: nil,
    key: nil,
    value: nil,
    file: nil,
    log: false
  }

  parser = OptionParser.new do |definition|
    definition.banner = "Usage: ruby main.rb <command> [options]"
    port_help = "Port for runserver or first_run (fallback: #{Settings::Store::DEFAULT_UI_PORT})"
    definition.on("--port PORT", Integer, port_help) { |value| options[:port] = value }
    definition.on("--key KEY", String, "Setting key") { |value| options[:key] = value }
    definition.on("--value VALUE", String, "Setting value") { |value| options[:value] = value }
    definition.on("--file PATH", String, "Host JSON snapshot path") { |value| options[:file] = value }
    definition.on("--log", "Enable verbose output") { options[:log] = true }
    definition.on("-h", "--help", "Show command help") { options[:help] = true }
  end

  parser.parse!(arguments)
  [options, parser]
rescue OptionParser::ParseError => error
  raise CommandError, error.message
end

# Prints the module name for commands that are not machine-readable hooks.
def print_banner(command)
  silent_commands = %w[get_setting set_setting downloads_bridge apply_aslm_host_theme apply_aslm_locale]
  return if silent_commands.include?(command)

  manifest = JSON.parse(File.read(File.join(ROOT_DIR, "ASLM_Module.json"), encoding: Encoding::UTF_8))
  puts "[ASLM-Example] #{manifest.fetch('name', 'Example Ruby Module')} v#{manifest.fetch('version', '')}"
rescue JSON::ParserError, SystemCallError
  nil
end

# Prefer the CLI port, then the host-assigned port, then persisted settings.
def resolve_runserver_port(requested_port)
  return requested_port unless requested_port.nil?

  environment_port = Integer(ENV["ASLM_UI_PORT"], 10, exception: false)
  return environment_port unless environment_port.nil?

  saved_port = Integer(Settings::Store.get("example-port"), exception: false)
  saved_port || Settings::Store::DEFAULT_UI_PORT
end

# Starts the Rails UI server on the requested port.
def run_server(port, log: false)
  puts "[ASLM-Example] Starting server on port #{port}..." if log
  require_relative "App/app"
  App::Server.run(port: port, log: log)
end

# Runs Settings/first_run.rb (settings.json only; portable runtime is host-managed).
def run_first_run(port)
  require_relative "Settings/first_run"
  Settings::FirstRun.run(log: true, ui_port: port)
end

# Prints one setting value to stdout for ASLM getExec.
def get_setting(key)
  raise CommandError, "--key argument is required." if key.nil? || key.empty?

  value = Settings::Store.get(key)
  puts serialize_cli_value(value)
end

# Parses {value} and persists one setting for ASLM setExec.
def set_setting(key, raw_value)
  raise CommandError, "--key and --value arguments are required." if key.nil? || key.empty? || raw_value.nil?

  value = Settings::Store.normalize_setting_value(raw_value)
  Settings::Store.set(key, value)
  puts "[ASLM-Example] Setting '#{key}' updated to #{value.inspect}"
end

# Loads host theme JSON from --file and writes Settings/host_theme.json.
def apply_host_theme(path)
  require_relative "Settings/host_theme"
  Settings::HostTheme.save_payload(read_json_object(path, "theme"))
  puts "[ASLM-Example] Host theme snapshot updated."
end

# Loads host locale JSON from --file and writes Settings/host_locale.json.
def apply_host_locale(path)
  require_relative "Settings/host_locale"
  Settings::HostLocale.save_payload(read_json_object(path, "locale"))
  puts "[ASLM-Example] Host locale snapshot updated."
end

# Reads and validates one host-provided JSON snapshot.
def read_json_object(path, label)
  raise CommandError, "--file argument is required." if path.nil? || path.empty?
  raise CommandError, "#{label} file not found: #{path}" unless File.file?(path)

  raw = File.read(path, encoding: Encoding::UTF_8).delete_prefix("\uFEFF").strip
  payload = JSON.parse(raw)
  raise CommandError, "host #{label} JSON must be an object." unless payload.is_a?(Hash)

  payload
rescue JSON::ParserError => error
  raise CommandError, "invalid JSON in #{label} file: #{error.message}"
rescue SystemCallError => error
  raise CommandError, "could not read #{label} file: #{error.message}"
end

# Converts Ruby values into stable getExec stdout text.
def serialize_cli_value(value)
  case value
  when nil then ""
  when true then "true"
  when false then "false"
  when Hash, Array then JSON.generate(value)
  else value.to_s
  end
end

# Dispatches one bridge request from stdin and prints the JSON response.
def run_downloads_bridge
  require_relative "Services/downloads_bridge"
  Services::DownloadsBridge.run_cli
end

# Parses argv, dispatches the requested command, and returns its exit code.
def main(arguments = ARGV)
  command = arguments.shift.to_s
  options, parser = parse_options(arguments)
  command = "help" if options[:help]
  print_banner(command)

  # Hooks must emit only machine-readable stdout and avoid loading Rails.
  case command
  when "runserver" then run_server(resolve_runserver_port(options[:port]), log: options[:log])
  when "first_run" then run_first_run(options[:port] || Settings::Store::DEFAULT_UI_PORT)
  when "get_setting" then get_setting(options[:key])
  when "set_setting" then set_setting(options[:key], options[:value])
  when "apply_aslm_host_theme" then apply_host_theme(options[:file])
  when "apply_aslm_locale" then apply_host_locale(options[:file])
  when "downloads_bridge" then return run_downloads_bridge
  when "help", ""
    puts parser
  else
    raise CommandError, "Unknown command '#{command}'. Run 'ruby main.rb help' for usage."
  end

  0
rescue CommandError => error
  warn "Error: #{error.message}"
  1
end

$stdout.sync = true
exit(main) if $PROGRAM_NAME == __FILE__
