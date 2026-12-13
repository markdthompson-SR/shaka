# frozen_string_literal: true

require_relative 'check'
require_relative '../local_review/path_guard'
require_relative '../local_review/opencode'
require_relative '../reviewer_selection'
require_relative '../review_coverage'
require_relative '../configuration/machine_reviewers'

module Shaka
  class Doctor
    # Look up supported reviewers without launching them, even before repository setup.
    class CliInventory
      include Check

      SETUP = {
        'openai/codex' => ['codex', 'https://github.com/openai/codex', 'run `codex login`'],
        'anthropic/claude' => ['claude', 'https://code.claude.com/docs/en/setup', 'run `claude` and sign in'],
        'xai/grok' => ['grok', 'https://docs.x.ai/build/overview', 'run `grok` and sign in'],
        'google/gemini' => ['agy', 'https://antigravity.google/docs/get-started', 'run `agy` and sign in'],
        # OpenCode's company depends on the model, so its rows are keyed by COMPANY/opencode once configured.
        'opencode' => ['opencode', 'https://opencode.ai/docs/', 'run `opencode auth login`']
      }.freeze

      def initialize(root:, environment:, system: nil)
        @root = root
        @path = environment.fetch('PATH', '')
        @executable = system ? system.executable : method(:executable)
        @api_key_present = !environment.fetch('OPENROUTER_API_KEY', '').b.strip.empty?
        @home = environment['HOME']
      end

      # The machine reviewer list; a malformed file raises, so callers refuse rather than guess.
      def machine = Configuration::MachineReviewers.load(home: @home)

      def call(review, machine: self.machine)
        # One CLI may run several configured models, so each family keeps all its entries.
        configured = review && Array(review['local_review_agents']).grep(Hash).group_by do |entry|
          entry.values_at('provider', 'model_family').join('/').downcase
        end
        covered = review ? ReviewCoverage.names(ReviewCoverage.setting(review, ReviewCoverage::KEY)) : []
        identities(configured).map { |identity| entry(identity, configured, covered, machine) }
      end

      # A configured OpenCode row names its company, so it replaces the bare presence row.
      def identities(configured)
        identities = SETUP.keys | Array(configured&.keys)
        identities.any? { LocalReviewOpencode.reviewer?(it) } ? identities - ['opencode'] : identities
      end

      # Notices cover the reviewers this machine needs: without a machine list, those selection can
      # pick on its own; with one, those a machine entry matches plus every covered provider.
      def self.setup_notices(entries)
        entries.select { |entry| entry[:configured] && entry[:noticed] && !entry[:installed] }.map do |entry|
          { 'reviewer' => entry.fetch(:identity),
            'summary' => "This repository configures #{entry.fetch(:identity)} reviews, but local setup is incomplete.",
            'guidance' => entry[:guidance] || 'Ask the repository maintainer which supported reviewer to configure.' }
        end
      end

      # The PROVIDER/FAMILY of each configured CLI this machine definitely lacks. A lookup that could not
      # be checked is left to the review run, which reports its own failure.
      def self.not_set_up(entries)
        entries.select { |entry| entry[:configured] && !entry[:installed] && !entry[:unchecked] }
               .map { |entry| entry.fetch(:identity) }
      end

      private

      def executable(name, path, root)
        LocalReviewPathGuard.safe_executable(path, name, root)
      end

      # With provider_coverage, a configured entry from a provider it does not name runs only when a
      # task names it.
      def entry(identity, configured, covered, machine)
        # An unconfigured OpenCode row has no company until a model names one.
        provider = identity.split('/').first if identity.include?('/')
        settings = configured && configured[identity]
        listed = !settings.nil?
        optional = listed && !covered.empty? && !covered.include?(provider)
        result = { identity:, provider:, configured: listed, optional:,
                   noticed: noticed?(machine, settings, covered.include?(provider), optional) }
        result.merge(lookup(identity, role(result, configured)))
      end

      # The machine list matches repository entries by the rule the review runner applies.
      def noticed?(machine, settings, covered, optional)
        machine ? Array(settings).any? { !machine.match(it).nil? } || covered : !optional
      end

      def role(entry, configured)
        return 'configuration unavailable' unless configured
        return 'optional' unless entry[:configured]

        entry[:optional] ? 'optional: runs only when a task names it' : 'configured'
      end

      def lookup(identity, role)
        return openrouter(role) if identity == 'deepseek/openrouter'
        return cli_lookup(identity, role, 'opencode') if LocalReviewOpencode.reviewer?(identity)
        return { installed: false, summary: "#{identity}: no supported CLI adapter." } unless SETUP.key?(identity)

        cli_lookup(identity, role)
      end

      def cli_lookup(identity, role, setup = identity)
        command, url, sign_in = SETUP.fetch(setup)
        path = @executable.call(command, @path, @root)
        state = path ? "on PATH#{" at #{path}" if path.is_a?(String)}" : 'missing from PATH'
        { installed: !path.nil? && path != false, summary: "#{identity}: #{command} #{state} (#{role}).",
          guidance: path ? nil : "Install #{command}: #{url}; then #{sign_in}." }
      rescue Shaka::Error, SystemCallError => e
        { installed: false, summary: "#{identity}: #{command} not checked: #{first_line(e.message)}",
          guidance: "Repair the #{command} PATH entry, then rerun `shaka doctor`.", unchecked: true }
      end

      def openrouter(role)
        state = @api_key_present ? 'present; API access unverified' : 'missing'
        { installed: @api_key_present, summary: "deepseek/openrouter: OPENROUTER_API_KEY #{state} (#{role}).",
          guidance: (@api_key_present ? nil : 'Set OPENROUTER_API_KEY for the opt-in DeepSeek API reviewer.') }
      end
    end
  end
end
