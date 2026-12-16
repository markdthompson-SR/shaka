# frozen_string_literal: true

require_relative 'check'
require_relative '../local_review/path_guard'
require_relative '../local_review/opencode'
require_relative '../reviewer_selection'
require_relative '../review_coverage'
require_relative '../configuration/machine_reviewers'
require_relative '../local_review/openrouter'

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
        @api_key_error = OpenrouterReview.credentials_error(environment.fetch('OPENROUTER_API_KEY', ''))
        @home = Configuration::MachineReviewers.home(environment)
      end

      # The machine reviewer list; a malformed file raises, so callers refuse rather than guess.
      def machine = Configuration::MachineReviewers.load(home: @home, root: @root)

      # Looks up every supported CLI, each configured one, and each a fallback from the machine
      # reviewer list runs. One CLI may run several configured models, so each family keeps all its
      # entries.
      def call(review, machine: self.machine)
        agents = review && Array(review['local_review_agents']).grep(Hash)
        configured = agents&.group_by { |entry| family(entry) }
        fallbacks = fallback_families(agents, machine, covered = covered(review))
        identities(configured, fallbacks).map { |identity| entry(identity, configured, covered, fallbacks[identity]) }
      end

      # A configured or fallback OpenCode row names its company, so it replaces the bare presence row.
      def identities(configured, fallbacks)
        identities = SETUP.keys | configured.to_h.keys | fallbacks.keys
        identities.any? { LocalReviewOpencode.reviewer?(it) } ? identities - ['opencode'] : identities
      end

      # One read of the machine reviewer list serves selection and the CLI lookups.
      def with_machine(review)
        machine = self.machine
        [machine, call(review, machine:)]
      end

      def covered(review) = review ? Configuration::MachineReviewers.covered(review) : []

      # How many fallbacks each CLI runs. Only fallbacks selection can pick are looked up, so notices
      # and the launch block agree with it.
      def fallback_families(agents, machine, covered)
        counts = agents && machine ? machine.fallbacks(agents, covered:).map { |entry| family(entry) }.tally : {}
        counts.tap { it.default = 0 }
      end

      # Reviewers selection can pick on its own whose setup is incomplete: configured ones and
      # fallbacks. A reviewer coverage leaves out runs only when a task names it, so it gets no notice.
      def self.setup_notices(entries)
        entries.select { |entry| runs?(entry) && !entry[:optional] && !entry[:installed] }.map do |entry|
          { 'reviewer' => entry.fetch(:identity), 'summary' => notice_summary(entry),
            'guidance' => entry[:guidance] || 'Ask the repository maintainer which supported reviewer to configure.' }
        end
      end

      def self.notice_summary(entry)
        source = entry[:configured] ? 'This repository configures' : "This machine's reviewer list names"
        "#{source} #{entry.fetch(:identity)} reviews, but local setup is incomplete."
      end

      # The PROVIDER/FAMILY of each configured or fallback CLI this machine definitely lacks. A lookup
      # that could not be checked is left to the review run, which reports its own failure.
      def self.not_set_up(entries)
        entries.select { |entry| runs?(entry) && !entry[:installed] && !entry[:unchecked] }
               .map { |entry| entry.fetch(:identity) }
      end

      # A CLI selection can choose: one the repository lists, or one a fallback runs.
      def self.runs?(entry) = entry[:configured] || entry[:fallback]

      private

      def family(entry) = entry.values_at('provider', 'model_family').join('/').downcase

      def executable(name, path, root)
        LocalReviewPathGuard.safe_executable(path, name, root)
      end

      # With provider_coverage, a configured entry from a provider it does not name runs only when a
      # task names it.
      # `reviewers` counts the configured and fallback reviewers this CLI runs.
      def entry(identity, configured, covered, fallbacks)
        provider = company(identity)
        own = Array(configured && configured[identity])
        optional = own.any? && !covered.empty? && !covered.include?(provider)
        result = { identity:, provider:, configured: own.any?, optional:, fallback: fallbacks.positive?,
                   reviewers: own.size + fallbacks }
        result.merge(lookup(identity, role(result, configured)))
      end

      # An unconfigured OpenCode row has no company until a model names one.
      def company(identity) = (identity.split('/').first if identity.include?('/'))

      def role(entry, configured)
        return 'fallback from this machine\'s reviewer list' if entry[:fallback] && !entry[:configured]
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
        unless @api_key_error
          return { installed: true,
                   summary: "deepseek/openrouter: OPENROUTER_API_KEY present; API access unverified (#{role})." }
        end

        state = @api_key_error.last == 'credentials_missing' ? 'missing' : 'has invalid characters'
        { installed: false, summary: "deepseek/openrouter: OPENROUTER_API_KEY #{state} (#{role}).",
          guidance: 'Set OPENROUTER_API_KEY for the opt-in DeepSeek API reviewer.' }
      end
    end
  end
end
