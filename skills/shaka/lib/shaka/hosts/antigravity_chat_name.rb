# frozen_string_literal: true

require 'rbconfig'
require 'digest'
require 'fileutils'
require 'json'
require 'net/http'
require 'optparse'
require 'securerandom'
require 'uri'

module Shaka
  # Reads and renames the current Antigravity 2.0 conversation via local ConversationService.
  module AntigravityChatName
    SERVICE = '/product.v1.ConversationService'
    LOOPBACK = %w[localhost 127.0.0.1 ::1].freeze
    EXPLICIT_PORT = %r{\A(?:\[::1\]|[^:\s/]+):\d+\z}
    TIMEOUT_SECONDS = 5

    # Localhost-only HTTP client that bypasses proxies and keeps CSRF credentials out of diagnostics.
    class Client
      class Failure < StandardError; end

      def self.from_env(environment)
        address, csrf, conversation = env_values(environment)
        raise Failure, 'missing_env' if [address, csrf, conversation].any?(&:empty?)
        raise Failure, 'invalid_env' unless valid_header_value?(csrf)

        new(parse_loopback(address), csrf, conversation)
      end

      def self.env_values(environment)
        raw = %w[ANTIGRAVITY_LS_ADDRESS ANTIGRAVITY_CSRF_TOKEN ANTIGRAVITY_CONVERSATION_ID].map { environment[it].to_s }
        raise Failure, 'invalid_env' unless raw.all? { valid_utf8?(it) }

        [raw[0].strip, raw[1], raw[2].strip]
      end

      def self.valid_utf8?(value)
        value.valid_encoding? && value.dup.force_encoding(Encoding::UTF_8).valid_encoding?
      end

      def self.valid_header_value?(value)
        value.valid_encoding? && !value.include?("\r") && !value.include?("\n")
      end

      def self.parse_loopback(address)
        raise Failure, 'non_loopback_address' unless address.match?(EXPLICIT_PORT)

        uri = URI.parse("http://#{address}")
        raise Failure, 'non_loopback_address' unless valid_loopback_uri?(uri)

        uri
      rescue URI::InvalidURIError
        raise Failure, 'non_loopback_address'
      end

      def self.valid_loopback_uri?(uri)
        return false unless uri.scheme == 'http' && [uri.userinfo, uri.query, uri.fragment].all?(&:nil?)

        uri.path.empty? && LOOPBACK.include?(uri.hostname&.downcase) && (1..65_535).cover?(uri.port)
      end

      attr_reader :conversation_id

      def initialize(uri, csrf, conversation_id)
        @uri = uri
        @csrf = csrf
        @conversation_id = conversation_id
      end

      def fetch_conversation
        post('GetConversation', { 'conversationId' => @conversation_id })
      end

      def update_annotations(annotations)
        post('UpdateConversation', { 'conversationId' => @conversation_id, 'annotations' => annotations },
             parse_body: false)
      end

      def build_http(ip_address)
        http = Net::HTTP.new(ip_address, @uri.port, nil)
        http.open_timeout = TIMEOUT_SECONDS
        http.read_timeout = TIMEOUT_SECONDS
        http
      end

      private

      def post(method_name, payload, parse_body: true)
        response = transmit(build_request(method_name, payload))
        raise Failure, "http_#{response.code}" unless response.is_a?(Net::HTTPSuccess)
        return {} unless parse_body

        parse_json(response.body)
      rescue Timeout::Error, SocketError, SystemCallError, IOError, Net::ProtocolError,
             Net::HTTPExceptions, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, JSON::GeneratorError
        raise Failure, 'request_failed'
      end

      def build_request(method_name, payload)
        request = Net::HTTP::Post.new("#{SERVICE}/#{method_name}")
        request['Content-Type'] = 'application/json'
        request['x-codeium-csrf-token'] = @csrf
        request.body = JSON.generate(payload)
        request
      end

      def transmit(request)
        targets = numeric_loopback_targets
        targets.each_with_index do |ip_address, index|
          return build_http(ip_address).request(request)
        rescue Errno::ECONNREFUSED
          raise if index == targets.length - 1
        end
      end

      def numeric_loopback_targets
        host = @uri.hostname.downcase
        host == 'localhost' ? %w[127.0.0.1 ::1] : [host]
      end

      def parse_json(body)
        parsed = JSON.parse(body.to_s)
        raise Failure, 'invalid_response' unless parsed.is_a?(Hash)

        parsed
      rescue JSON::ParserError
        raise Failure, 'invalid_response'
      end
    end

    # Path, symlink, and POSIX-private permission checks shared by StateStore reads and writes.
    module StateTrust
      WINDOWS = RUBY_PLATFORM.match?(/mswin|mingw/)
      OS_SYMLINKS = %w[/var /tmp /etc].freeze

      private

      def trusted_absent?
        return false if symlinked_ancestor?(@root)

        deepest = deepest_existing_dir
        return false unless deepest && writable_trusted_dir?(deepest) && ancestors_private?(deepest)

        @checked.all? { |entry| trusted_dir_or_absent?(entry) }
      end

      def ancestors_private?(path)
        return true if WINDOWS

        current = File.dirname(path)
        until current == File.dirname(current)
          return false unless trusted_ancestor_dir?(current)

          current = File.dirname(current)
        end
        true
      end

      def trusted_ancestor_dir?(entry)
        stat = File.stat(entry)
        stat.directory? && (stat.owned? || stat.uid.zero?) && (stat.mode.nobits?(0o022) || stat.sticky?)
      rescue SystemCallError
        false
      end

      def deepest_existing_dir
        @checked.reverse_each { |entry| return entry if File.exist?(entry) }
        nearest_existing_ancestor(@root)
      end

      def nearest_existing_ancestor(path)
        current = File.dirname(path)
        until File.exist?(current)
          parent = File.dirname(current)
          return nil if parent == current

          current = parent
        end
        current
      end

      def writable_trusted_dir?(entry)
        stat = File.lstat(entry)
        stat.directory? && private_entry?(stat) && writable_dir?(entry, stat)
      rescue SystemCallError
        false
      end

      def writable_dir?(entry, stat)
        WINDOWS ? File.writable?(entry) : (stat.mode.anybits?(0o200) && File.writable?(entry))
      end

      def trusted_dir_or_absent?(entry)
        stat = File.lstat(entry)
        stat.directory? && private_entry?(stat) && writable_dir?(entry, stat)
      rescue Errno::ENOENT
        true
      rescue SystemCallError
        false
      end

      def trusted_directory?
        return false if symlink_in_chain?(@directory)

        [File.dirname(@directory), @directory].all? { |entry| trusted_dir_entry?(entry) }
      end

      def trusted_dir_entry?(entry)
        stat = File.lstat(entry)
        stat.directory? && private_entry?(stat)
      rescue SystemCallError
        false
      end

      def trusted_file?(path)
        stat = File.lstat(path)
        stat.file? && private_entry?(stat)
      rescue SystemCallError
        false
      end

      def private_entry?(stat) = WINDOWS || (stat.owned? && stat.mode.nobits?(0o022))

      def symlink_in_chain?(path)
        return true if @check_ancestors && symlinked_ancestor?(@root)

        (@checked + [path]).any? { |entry| File.symlink?(entry) }
      rescue SystemCallError
        true
      end

      def symlinked_ancestor?(path)
        current = File.dirname(path)
        until current == File.dirname(current)
          return true if !OS_SYMLINKS.include?(current) && File.symlink?(current)

          current = File.dirname(current)
        end
        false
      end
    end

    # Persists the last Shaka-applied title per conversation so later turns need no manual state file.
    class StateStore
      include StateTrust

      SUBDIR = File.join('shaka', 'antigravity-titles')
      SEP = WINDOWS ? %r{[/\\]} : '/'
      TRAILING_SEP = WINDOWS ? %r{[/\\]+\z} : %r{/+\z}

      def self.from_env(environment)
        raw_xdg = environment['XDG_STATE_HOME'].to_s
        unless raw_xdg.empty?
          xdg = valid_absolute_path(raw_xdg)
          return xdg ? new(xdg, check_ancestors: true) : nil
        end

        home = valid_absolute_path(environment['HOME'])
        home ? new(File.join(home, '.local', 'state'), check_ancestors: false) : nil
      end

      def self.valid_absolute_path(value)
        path = value.to_s
        return nil unless Client.valid_utf8?(path) && !path.strip.empty? && File.absolute_path?(path)
        return nil if path.split(SEP).intersect?(%w[. ..])

        trimmed = path.sub(TRAILING_SEP, '')
        File.absolute_path?(trimmed) ? trimmed : nil
      end

      def initialize(root, check_ancestors: false)
        @root = root
        @check_ancestors = check_ancestors
        @directory = File.join(root, SUBDIR)
        @checked = [root, File.dirname(@directory), @directory].freeze
      end

      def lookup(conversation_id)
        path = path_for(conversation_id)
        return [:untrusted, nil] if symlink_in_chain?(path)

        File.lstat(path)
        read_trusted_file(path)
      rescue Errno::ENOENT
        trusted_absent? ? [:absent, nil] : [:untrusted, nil]
      rescue SystemCallError
        [:untrusted, nil]
      end

      def read(conversation_id)
        state, title = lookup(conversation_id)
        state == :saved ? title : nil
      end

      def write(conversation_id, title)
        path = path_for(conversation_id)
        return false if symlink_in_chain?(path) || !directory_ready?
        return false unless trusted_directory? && !File.symlink?(path)

        write_atomically(path, "#{title}\n")
        true
      rescue SystemCallError, IOError
        false
      end

      private

      def path_for(conversation_id) = File.join(@directory, "#{Digest::SHA256.hexdigest(conversation_id)}.txt")

      def directory_ready?
        return false unless ensure_root_ready? && !symlink_in_chain?(@directory)

        [File.dirname(@directory), @directory].all? { |entry| ensure_private_dir?(entry) }
      end

      def ensure_root_ready?
        missing_ancestors(@root).all? { |entry| ensure_private_dir?(entry) } && File.directory?(@root)
      end

      def missing_ancestors(path)
        entries = []
        current = path
        until File.exist?(current)
          entries.unshift(current)
          parent = File.dirname(current)
          return [] if parent == current

          current = parent
        end
        entries
      end

      def ensure_private_dir?(entry)
        return trusted_dir_entry?(entry) if File.exist?(entry)

        mkdir_private(entry)
        File.chmod(0o700, entry) unless WINDOWS
        trusted_dir_entry?(entry)
      rescue Errno::EEXIST
        trusted_dir_entry?(entry)
      end

      def mkdir_private(entry) = Dir.mkdir(entry, 0o700)

      def read_trusted_file(path)
        return [:untrusted, nil] unless trusted_directory? && trusted_file?(path)

        text = AntigravityChatName.read_file_text(path)
        valid_saved_title?(text) ? [:saved, text] : [:untrusted, nil]
      rescue SystemCallError, IOError
        [:untrusted, nil]
      end

      def valid_saved_title?(text) = text.valid_encoding? && !text.strip.empty? && !text.match?(/[\r\n]/)

      def write_atomically(path, content)
        tmp = File.join(@directory, ".#{File.basename(path)}.#{Process.pid}.#{SecureRandom.hex(6)}.tmp")
        File.open(tmp, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.write(content) }
        File.rename(tmp, path)
      ensure
        FileUtils.rm_f(tmp) if tmp && File.exist?(tmp)
      end
    end

    # Coordinates title preservation, annotation merging, and read-back verification.
    class Session
      def initialize(client, state_store: nil)
        @client = client
        @state_store = state_store
      end

      def read
        current = validated_conversation(@client.fetch_conversation)
        return { 'status' => 'fallback', 'reason' => 'invalid_response' } unless current

        { 'status' => 'ok', 'title' => extract_title(current) }
      end

      def rename(new_title, previous: nil)
        return { 'status' => 'fallback', 'reason' => 'invalid_title' } unless valid_title?(new_title)

        current = validated_conversation(@client.fetch_conversation)
        return { 'status' => 'fallback', 'reason' => 'invalid_response' } unless current

        reconcile_title(current, new_title, previous)
      end

      private

      def reconcile_title(current, new_title, previous)
        existing = extract_title(current)
        state, expected = title_state(previous)
        return record_and_return(existing) if existing == new_title && matches_or_initial?(state, expected, existing)
        return { 'status' => 'preserved', 'title' => existing } if preserve?(existing, state, expected)

        apply_rename(current, new_title)
      end

      def title_state(previous)
        return [:saved, previous] unless previous.nil?
        return [:untrusted, nil] unless @state_store

        @state_store.lookup(@client.conversation_id)
      end

      def matches_or_initial?(state, expected, existing)
        state == :absent || (state == :saved && existing == expected)
      end

      def validated_conversation(conversation)
        return nil unless conversation.is_a?(Hash) && conversation['id'] == @client.conversation_id

        annotations = conversation['annotations']
        return nil unless annotations.nil? || valid_annotations?(annotations)

        conversation
      end

      def valid_annotations?(annotations)
        annotations.is_a?(Hash) && (annotations['title'].nil? || annotations['title'].is_a?(String))
      end

      def valid_title?(title)
        title.is_a?(String) && title.valid_encoding? && !title.strip.empty? &&
          !title.include?("\n") && !title.include?("\r")
      end

      def preserve?(existing, state, expected)
        return false if existing.nil? || existing.empty? || state == :absent

        state != :saved || existing != expected
      end

      def apply_rename(current, new_title)
        @client.update_annotations(merged_annotations(current, new_title))
        readback = validated_conversation(@client.fetch_conversation)
        return { 'status' => 'fallback', 'reason' => 'invalid_response' } unless readback

        confirmed = extract_title(readback)
        return record_and_return(confirmed) if confirmed == new_title

        { 'status' => 'fallback', 'reason' => 'readback_mismatch', 'title' => confirmed }
      end

      def record_and_return(title)
        saved = @state_store ? @state_store.write(@client.conversation_id, title) : false
        result = { 'status' => 'renamed', 'title' => title }
        result['state'] = 'unsaved' unless saved
        result
      end

      def merged_annotations(conversation, new_title)
        existing = conversation['annotations']
        (existing.is_a?(Hash) ? existing.dup : {}).merge('title' => new_title)
      end

      def extract_title(conversation)
        annotations = conversation['annotations']
        title = annotations.is_a?(Hash) ? annotations['title'] : nil
        title.is_a?(String) && !title.empty? ? title : nil
      end
    end

    def self.run(argv, env: ENV, stdout: $stdout)
      result = execute(parse_options(argv), env:)
      stdout.puts(JSON.generate(result))
      result['status'] == 'fallback' ? 1 : 0
    rescue OptionParser::ParseError, SystemCallError, IOError
      stdout.puts(JSON.generate('status' => 'fallback', 'reason' => 'invalid_arguments'))
      1
    end

    def self.parse_options(argv)
      options = { mode: :rename, title_file: nil, previous_file: nil }
      remaining = option_parser(options).parse(argv)
      validate_options(options, remaining)
      options
    end

    def self.validate_options(options, remaining)
      raise OptionParser::ParseError, 'unexpected arguments' unless remaining.empty?

      if options[:mode] == :get
        raise OptionParser::ParseError, 'unexpected file flag' if options[:title_file] || options[:previous_file]
      elsif options[:title_file].nil?
        raise OptionParser::ParseError, 'missing title file'
      end
    end

    def self.option_parser(options)
      OptionParser.new do |parser|
        parser.on('--get') { options[:mode] = :get }
        parser.on('--title-file PATH') { |path| options[:title_file] = path }
        parser.on('--previous-file PATH') { |path| options[:previous_file] = path }
      end
    end

    def self.execute(options, env:)
      session = Session.new(Client.from_env(env), state_store: StateStore.from_env(env))
      return session.read if options[:mode] == :get

      title = read_file_text(options[:title_file])
      previous = options[:previous_file] ? read_file_text(options[:previous_file]) : nil
      session.rename(title, previous:)
    rescue Client::Failure => e
      { 'status' => 'fallback', 'reason' => e.message }
    end

    def self.read_file_text(path)
      raw = File.binread(path).force_encoding(Encoding::UTF_8)
      raw.valid_encoding? ? raw.sub(/\r?\n\z/, '') : raw
    end
  end
end
