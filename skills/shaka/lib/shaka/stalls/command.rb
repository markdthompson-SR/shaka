# frozen_string_literal: true

require 'json'
require 'open3'
require 'optparse'
require_relative '../call_log'
require_relative '../defaults'
require_relative '../error'
require_relative '../github'
require_relative '../github/stall_alert'
require_relative '../public_comments/writers'
require_relative '../stalls'
require_relative 'reader'

module Shaka
  class Stalls
    # `shaka stalls OWNER/REPO`: prints the stalled open PRs as JSON, and with --post keeps one alert
    # comment on each. It runs on demand from a person's account: the publisher refuses installation tokens.
    module Command
      QUIET_HOURS = Defaults.fetch('runtime', 'stalls', 'quiet_hours')
      CHECK_WAIT_HOURS = Defaults.fetch('runtime', 'stalls', 'check_wait_hours')
      REPOSITORY = %r{\A[\w-]+/[\w.-]+\z}

      module_function

      # `permissions` maps commenters to their repository permission; it defaults to GitHub's answer.
      def run(arguments, runner: nil, now: Time.now, permissions: nil)
        options = parse(arguments)
        return 0 if options[:help]
        raise Error, 'Expected OWNER/REPO.' unless arguments.length == 1 && arguments.first.match?(REPOSITORY)

        CallLog.tag(repository: arguments.first)
        report(scan(arguments.first, options, now:, runner:, permissions:))
      rescue OptionParser::ParseError, Error, SystemCallError, JSON::ParserError => e
        warn "shaka stalls: #{e.message.gsub(/[\r\n]+/, ' ')}"
        1
      ensure
        # The scan covers the whole repository, though the GitHub clients it makes each name one PR.
        CallLog.tags.delete('number')
      end

      # A failed alert write fails the run after every PR has had its turn, so the caller sees it.
      def report(result)
        puts JSON.generate(result)
        result.fetch('post_errors', []).empty? ? 0 : 1
      end

      def scan(repository, options, now:, runner:, permissions:)
        pulls = read(repository, runner || default_runner)
        judged = pulls.select { Stalls.skip_reason(it).nil? }
        lookup = permissions || method(:repository_permissions)
        activity = Activity.new(permissions: lookup.call(repository, judged))
        Stalls.new(now:, quiet_hours: options[:quiet_hours], check_wait_hours: options[:check_wait_hours],
                   activity:).call(pulls, poster: (poster(repository) if options[:post]))
      end

      # Review-thread replies count as agent activity, so each PR the scan judges also reads them.
      def read(repository, runner)
        reader = Reader.new(repository, runner)
        reader.pulls.map { Stalls.skip_reason(it).nil? ? reader.with_review_comments(it) : it }
      end

      def poster(repository)
        lambda do |number, stalled, cleared, fresh|
          GitHub.new(repository, number).stall_alert(stalled:, cleared:, fresh:)
        end
      end

      # Organization membership alone can mean read access, so each commenter's permission is looked up once,
      # only for the PRs the scan judges. A failed lookup leaves every login unverified: those comments then
      # withhold an alert instead of stopping the scan.
      # Members and outside accounts are looked up apart, so outside logins cannot push the members past
      # the writer check's limits; a failed outside lookup withholds alerts only where outsiders commented.
      def repository_permissions(repository, pulls, writers: PublicComments::Writers)
        Activity.commenters(pulls).reject(&:empty?).reduce({}) do |map, logins|
          map.merge(permissions_for(repository, pulls, logins, writers))
        end
      end

      def permissions_for(repository, pulls, logins, writers)
        writers.new(GitHub.new(repository, pulls.first['number'])).permissions(logins)
      rescue Error
        logins.to_h { [it, 'unavailable'] }
      end

      def default_runner = ->(argv, input) { Open3.capture3(*argv, stdin_data: input) }

      def parse(arguments)
        options = { quiet_hours: QUIET_HOURS, check_wait_hours: CHECK_WAIT_HOURS }
        parser(options).parse!(arguments)
        options
      end

      def parser(options)
        OptionParser.new do |flags|
          flags.banner = 'Usage: shaka stalls OWNER/REPO [--quiet-hours N] [--check-wait-hours N] [--post]'
          flags.on('--quiet-hours N', Float) { options[:quiet_hours] = hours(it) }
          flags.on('--check-wait-hours N', Float) { options[:check_wait_hours] = hours(it) }
          flags.on('--post', 'Write or clear one alert comment on each PR') { options[:post] = true }
          flags.on('-h', '--help') do
            puts flags
            options[:help] = true
          end
        end
      end

      def hours(value)
        raise Error, 'Thresholds must be positive hours.' unless value.positive?

        (value % 1).zero? ? value.to_i : value
      end
    end
  end
end
