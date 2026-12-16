# frozen_string_literal: true

require_relative 'check'
require_relative '../configuration'
require_relative 'cli_inventory'
require_relative '../review_coverage'

module Shaka
  class Doctor
    # Presence on PATH is evidence of an installed CLI, not of authentication or quota.
    class ReviewerClis
      include Check

      # An OpenCode host may run any company's model, so it has no provider here.
      PROVIDERS = { 'codex' => 'openai', 'claude-code' => 'anthropic', 'antigravity' => 'google' }.freeze
      GUIDE = 'https://github.com/shakacode/shaka/blob/main/docs/settings.md#add-a-second-reviewer'

      def initialize(root:, host:, environment:, system:, probe_reviewers: false)
        @root = root
        @probe_reviewers = probe_reviewers
        @provider = PROVIDERS[host]
        @inventory = CliInventory.new(root:, environment:, system:)
      end

      def call(seam)
        report(seam[:status] == 'failed' ? nil : Configuration.worktree(root: @root).review)
      rescue Shaka::Error, SystemCallError
        report(nil)
      end

      private

      def report(review)
        machine, machine_error = machine_list
        entries = @inventory.call(review, machine:)
        warnings = readiness(entries, review) + machine_error
        summary = summary_lines(entries, review, machine_lines(machine, review) + warnings)
        check('Reviewer CLIs', warnings.empty? ? 'healthy' : 'degraded', summary.join("\n    "),
              guidance: guidance(entries, warnings))
      end

      def summary_lines(entries, review, notes)
        lines = entries.map { |entry| entry.fetch(:summary) } + notes
        lines << 'No local reviewers configured; fresh host review remains available.' if
          review && entries.none? { |entry| entry[:configured] }
        lines << launch_summary
      end

      # A malformed list is a warning here; review runs refuse to start until it is fixed.
      def machine_list
        [@inventory.machine, []]
      rescue Shaka::Error => e
        [nil, ["#{e.message}; local reviews refuse to start until it is fixed."]]
      end

      # One list serves every repository. Doctor names each entry no repository entry matches: a
      # fallback here, or why it is not one.
      def machine_lines(machine, review)
        return [] unless machine

        listed = machine.labels.empty? ? 'none listed' : machine.labels.join(', ')
        agents = Array(review&.fetch('local_review_agents', nil)).grep(Hash)
        rows = fallback_rows(machine, agents, review)
        ["Machine reviewers: #{listed} available on this machine (#{machine.path}).",
         *rows.map { |label, reason| fallback_line(label, reason) }]
      end

      def fallback_rows(machine, agents, review)
        machine.fallback_review(agents, covered: review ? covered(review) : [])
               .map { |entry, reason| [machine.label(entry), reason] }
      end

      def fallback_line(label, reason)
        return "#{label} is a fallback: it reviews when a repository reviewer cannot." unless reason

        "#{label} is not a fallback here: #{reason}."
      end

      def launch_summary
        return 'CLI presence does not establish sign-in, quota, or model access; see the availability probe.' if
          @probe_reviewers

        'Sign-in, quota, and CLI compatibility are unverified; no reviewer was launched.'
      end

      def readiness(entries, review)
        return ['Repository configuration unavailable; reviewer readiness is not assessed.'] unless review

        # Fallbacks count toward the reviewers this machine can run, as selection counts them.
        lines = warnings(entries.select { |entry| CliInventory.runs?(entry) }, review)
        lines.concat(CliInventory.setup_notices(entries).map { |notice| notice.fetch('summary') })
        lines << 'Some CLI lookups could not be checked.' if entries.any? { |entry| entry[:unchecked] }
        lines
      end

      # Coverage names the providers that must review, so a count of other providers does not satisfy it.
      # Otherwise each model is its own reviewer, as selection counts it.
      def shortfall(providers, available, review)
        return covered_shortfall(providers, review) unless covered(review).empty?

        count = ReviewCoverage.count(review)
        return [] unless available < count

        ["#{available} reviewer#{'s' unless available == 1} available; #{count} reviewers requested."]
      end

      def covered_shortfall(providers, review)
        (covered(review) - providers.map(&:downcase)).map do |name|
          "No configured reviewer is installed for covered provider #{name}."
        end
      end

      def covered(review) = ReviewCoverage.names(ReviewCoverage.setting(review, ReviewCoverage::KEY))

      def guidance(entries, warnings)
        lines = entries.filter_map { |entry| entry[:guidance] }
        lines << "Reviewer setup: #{GUIDE}" unless warnings.empty?
        lines << 'Configured reviewer setup is recommended; other providers are optional.' unless lines.empty?
        lines.empty? ? nil : lines.join("\n    ")
      end

      # Without configured reviewers a fresh host review covers one review, unless coverage names
      # providers. Missing fallbacks keep their setup notice without adding a 1-reviewer shortfall.
      def warnings(entries, review)
        installed = entries.select { |entry| entry[:installed] }
        providers = installed.filter_map { |entry| entry[:provider] }.uniq
        return covered_shortfall(providers, review) if entries.empty? || fresh_host_only?(entries, installed, review)

        lines = shortfall(providers, installed.sum { |entry| entry.fetch(:reviewers, 1) }, review)
        if providers == [@provider]
          lines << "Only the current host's provider (#{@provider}) is available; no different-provider CLI was found."
        end
        lines
      end

      def fresh_host_only?(entries, installed, review)
        installed.empty? && entries.none? { it[:configured] } && ReviewCoverage.count(review) == 1
      end
    end
  end
end
