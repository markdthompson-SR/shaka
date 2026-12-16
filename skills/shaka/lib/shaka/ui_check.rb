# frozen_string_literal: true

require 'json'
require 'optparse'
require_relative 'call_log'
require_relative 'error'
require_relative 'github'
require_relative 'ui_check/composer'
require_relative 'ui_check/link'
require_relative 'ui_check/publisher'

module Shaka
  # Publishes a UI check comment, carrying earlier captures it leaves out, and folds this
  # account's earlier UI checks beneath it. Also composes annotated before/after HTML comparisons.
  module UiCheck
    OPERATIONS = %w[compose].freeze
    USAGE = "Usage: shaka ui-check OWNER/REPO NUMBER --head SHA --content-file PATH\n       " \
            'shaka ui-check compose --spec PATH --output PATH'
    COMPOSE_USAGE = 'Usage: shaka ui-check compose --spec PATH --output PATH'
    CONTENT_HELP = 'JSON: identity, body, captures, originals, retire, earlier'

    module_function

    def run(arguments, github: nil, publisher: Publisher)
      return run_compose(arguments[1..]) if arguments.first == 'compose'

      run_publish(arguments, github:, publisher:)
    rescue Error, OptionParser::ParseError => e
      warn "shaka: #{e.message}"
      1
    end

    def run_publish(arguments, github:, publisher:)
      options = parse(arguments)
      return 0 unless options

      github ||= GitHub.new(*arguments)
      result = publisher.new(github).call(head: options.fetch(:head), content: content(options.fetch(:content)))
      puts JSON.pretty_generate(result)
      result['unavailable'].empty? ? 0 : 1
    end

    def run_compose(arguments)
      options = parse_compose(arguments)
      return 0 unless options

      spec_path = options.fetch(:spec)
      spec = content(spec_path)
      real_spec = File.realpath(spec_path)
      result = Composer.call(spec:, output: options.fetch(:output),
                             base_dir: File.dirname(real_spec), spec_path: real_spec)
      puts JSON.pretty_generate(result)
      0
    end

    def parse(arguments)
      options = {}
      parser = option_parser(options)
      parser.parse!(arguments)
      return nil.tap { puts parser } if options[:help]
      raise OptionParser::InvalidArgument, parser.to_s unless arguments.length == 2 && options.key?(:content)
      raise OptionParser::MissingArgument, '--head' unless options[:head]

      CallLog.tag(head: options[:head])
      options
    end

    def parse_compose(arguments)
      options = {}
      parser = compose_option_parser(options)
      parser.parse!(arguments)
      return nil.tap { puts parser } if options[:help]
      raise OptionParser::InvalidArgument, parser.to_s unless arguments.empty?
      raise OptionParser::MissingArgument, '--spec' unless options[:spec]
      raise OptionParser::MissingArgument, '--output' unless options[:output]

      options
    end

    def option_parser(options)
      OptionParser.new do |flags|
        flags.banner = USAGE
        flags.on('-h', '--help') { options[:help] = true }
        flags.on('--head SHA', /\A\h{40}\z/, 'PR head the captures show') { |sha| options[:head] = sha }
        flags.on('--content-file PATH', CONTENT_HELP) { |path| options[:content] = path }
      end
    end

    def compose_option_parser(options)
      OptionParser.new do |flags|
        flags.banner = COMPOSE_USAGE
        flags.on('-h', '--help') { options[:help] = true }
        flags.on('--spec PATH', 'JSON comparison spec with before, after, viewport, and callouts') do |path|
          options[:spec] = path
        end
        flags.on('--output PATH', 'Path for the standalone comparison HTML file') { |path| options[:output] = path }
      end
    end

    def content(path)
      parsed = JSON.parse(File.read(path, encoding: 'UTF-8'))
      raise Error, 'UI check content must be a JSON object.' unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError, SystemCallError => e
      raise Error, "UI check content is unreadable: #{e.message}"
    end
  end
end
