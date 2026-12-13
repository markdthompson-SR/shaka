# frozen_string_literal: true

# A stand-in `opencode` for review tests. Its directory, FAKE_OPENCODE_DIR, holds events.jsonl to print for
# `run` and exit_code; REVIEW_TRACE, when set, records how `run` launched.
require 'json'

directory = ENV.fetch('FAKE_OPENCODE_DIR')
if ARGV == ['--version']
  puts 'opencode v2.1.0'
  exit 0
end

prompt = $stdin.read
config = JSON.parse(ENV.fetch('OPENCODE_CONFIG_CONTENT', '{}'))
export = config.dig('permission', 'external_directory')&.keys&.find { it != '*' }&.delete_suffix('/**')
if ENV['REVIEW_TRACE']
  env = ENV.to_h.select { |key, _| key.start_with?('OPENCODE_', 'XDG_') || key == 'PWD' }
  env.delete('OPENCODE_CONFIG_CONTENT')
  files = export && Dir.exist?(export) ? Dir.children(export).sort : []
  File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(args: ARGV, prompt:, cwd: Dir.pwd, config:, files:, env:))
end
print File.read(File.join(directory, 'events.jsonl'))
exit File.read(File.join(directory, 'exit_code')).to_i
