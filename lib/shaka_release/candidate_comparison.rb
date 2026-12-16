# frozen_string_literal: true

require 'uri'
require_relative 'candidate'

module ShakaRelease
  # The maintainer's link to their notes on testing the candidate against the last good release.
  # Ruby checks that it is an https link and finds the candidate tag; the maintainer judges the notes
  # when approving the release.
  class CandidateComparison
    include Shell

    attr_reader :candidate

    # The comparison the maintainer linked, or nil when they chose to skip it.
    def self.choose(root:, commit:, link:, skip:)
      raise Shaka::Error, 'choose --comparison or --skip-candidate-comparison' if skip == !link.nil?

      new(root:, commit:, link:) if link
    end

    # The approval's candidate fields; a nil comparison records the skip.
    def self.approval_fields(comparison)
      { 'candidate' => comparison&.candidate&.name,
        'candidate_comparison' => comparison ? comparison.record : { 'status' => 'skipped' } }
    end

    def initialize(root:, commit:, link:)
      refuse '--comparison needs an https link to your comparison notes' unless link?(link)
      @link = link
      @candidate = Candidate.find(root:, commit:)
    end

    def record = { 'status' => 'passed', 'evidence' => @link }

    private

    # A parsed https URL with a usable port and a host that names something, so a placeholder such as
    # https://... is refused.
    def link?(text)
      uri = URI.parse(text.to_s)
      uri.is_a?(URI::HTTPS) && uri.host.to_s.match?(/[[:alnum:]]/) && uri.port.between?(1, 65_535)
    rescue URI::InvalidURIError
      false
    end
  end
end
