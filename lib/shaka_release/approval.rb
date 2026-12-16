# frozen_string_literal: true

require 'digest'
require 'json'
require_relative 'candidate'
require_relative 'shell'

module ShakaRelease
  # The approval file that `prepare` wrote and a person approved, with its files checked on each use.
  class Approval
    include Shell

    REQUIRED = %w[commit version gem gem_sha256 notes notes_sha256 behavior_gate candidate_comparison].freeze
    SKIPPED_GATE = 'The release behavior gate did not run for this release.'
    SKIPPED_COMPARISON = 'This release was not tested as a candidate against the previous release.'

    def initialize(path)
      @values = JSON.parse(File.read(path))
      refuse 'approval file must hold a JSON object' unless @values.is_a?(Hash)
      missing = REQUIRED.reject { |key| @values[key] }
      refuse "approval file lacks #{missing.join(', ')}" unless missing.empty?
      check_shape
      check_candidate
    end

    def commit = @values.fetch('commit')
    def version = @values.fetch('version')
    def gem_sha256 = @values.fetch('gem_sha256')
    def prerelease? = Gem::Version.new(version).prerelease?
    # The approved vVERSION.rc.N tag, or nil for a release of main's tip.
    def candidate = @values['candidate']

    # The gem path, after its bytes are checked against the approved digest.
    def gem = checked('gem')

    # The approved notes, plus a statement for each release check that did not run.
    def release_body
      notes = File.read(checked('notes'))
      skipped = [(SKIPPED_GATE if gate_skipped?), (SKIPPED_COMPARISON if comparison_skipped?)].compact
      skipped.empty? ? notes : "#{notes.chomp}\n\n#{skipped.join("\n\n")}\n"
    end

    def gate_skipped? = @values.dig('behavior_gate', 'status') == 'skipped'
    def comparison_skipped? = @values.dig('candidate_comparison', 'status') == 'skipped'

    def check_files = %w[gem notes].each { checked(it) }

    private

    # Checked before any publication step, so a malformed file cannot stop publish halfway.
    def check_shape
      refuse 'approval file was not ready for approval' unless @values['status'] == 'ready_for_approval'
      refuse 'approval file has an invalid version' unless Gem::Version.correct?(@values['version'].to_s)
      refuse 'approval file has an invalid commit' unless @values['commit'].to_s.match?(/\A\h{40}\z/)
      gate = @values['behavior_gate']
      refuse 'approval file has an invalid behavior gate' unless
        gate.is_a?(Hash) && %w[passed skipped].include?(gate['status'])
    end

    # A passed comparison belongs to a candidate and a skipped one to a release of main's tip.
    def check_candidate
      check_comparison
      refuse 'approval file has an invalid candidate' unless candidate.nil? || candidate.is_a?(String)
      refuse 'approval file must pair a candidate with a passed comparison' unless
        candidate.nil? == comparison_skipped?
      check_candidate_link if candidate
    end

    # A candidate's version matches, and its comparison links the notes the maintainer reads.
    def check_candidate_link
      Candidate.new(root: nil, name: candidate).check_version(version)
      link = @values.dig('candidate_comparison', 'evidence')
      refuse 'approval file lacks the comparison link' unless link.is_a?(String)
    end

    def check_comparison
      comparison = @values['candidate_comparison']
      refuse 'approval file has an invalid candidate comparison' unless
        comparison.is_a?(Hash) && %w[passed skipped].include?(comparison['status'])
    end

    def checked(name)
      path = @values.fetch(name)
      refuse "#{name} file differs from the approval" unless
        Digest::SHA256.file(path).hexdigest == @values.fetch("#{name}_sha256")
      path
    rescue SystemCallError => e
      refuse "#{name} file: #{e.message}"
    end
  end
end
