# frozen_string_literal: true

require_relative 'evidence'
require_relative 'risk'
require_relative '../publication/risk_review'

module Shaka
  # A separate judgment from the verdict: whether the description's checks prove what its intent rests on,
  # shown beside the risk rating. Mixed into the checkpoint publication, which supplies @head, @state,
  # @result, @previews, and any @disposition_line.
  module PostImplementationAdequacy
    # A reader needs to know whose judgment the gaps got, because the maintainer has accepted nothing yet.
    DISPLAYED = { 'adequate with named gaps' => 'Adequate, with gaps the reviewer judged acceptable' }.freeze

    private

    def checks(report)
      verdict = adequacy(report)
      rating = risk_rating(report)
      preview = auto_merge_line if @state == 'ready'
      guidance = RiskReview.checkpoint_guidance(@risk_assessment, auto_merge: preview)
      [verdict, *excluded_files, rating, guidance].join("\n\n")
    end

    # Ruby's own record of what the reviewer never received, whatever the report says.
    def excluded_files = @result['excluded_files'] ? ["**Excluded files:** #{@result['excluded_files']}"] : []

    def auto_merge_line
      @previews[:auto_merge]&.call(verdict: @adequacy&.fetch('verdict'))
    end

    # Without a risk preview, as in a test, changed files count as unread and the rating as high.
    def risk_rating(report)
      rating = report.fetch('risk')
      rate = @previews[:risk] || ->(value) { PostImplementationRisk.assess(value, {}, nil) }
      @risk_assessment = rate.call(rating.fetch('rating'))
      RiskReview.checkpoint_rating(@risk_assessment, rating.fetch('reasons'))
    end

    def adequacy(report)
      @adequacy = report.fetch('verification_adequacy')
      verdict = @adequacy.fetch('verdict')
      "**Verification:** #{DISPLAYED.fetch(verdict) { verdict.capitalize }}.\n\n" \
        "- Weakest claim: #{@adequacy.fetch('weakest_claim')}\n- Next check: #{@adequacy.fetch('next_check')}"
    end

    # The rating and verdict markers let merge and the description read them without trusting free text. They
    # sit above the owner's disposition line and the attestation, which close the comment.
    def footer
      verdict = @adequacy && PostImplementationEvidence.adequacy(@adequacy.fetch('verdict'))
      rating = verdict && @risk_assessment && PostImplementationEvidence.risk(@risk_assessment.fetch('rating'))
      [rating, verdict, @disposition_line].compact.sum('') { "#{it}\n" } +
        PostImplementationEvidence.attestation(@head, @state)
    end
  end
end
