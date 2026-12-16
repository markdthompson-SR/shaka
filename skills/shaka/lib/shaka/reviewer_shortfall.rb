# frozen_string_literal: true

require_relative 'doctor/cli_inventory'
require_relative 'local_review/launch_block'

module Shaka
  # Whether one round's selection falls short of the reviewers it needs. Setup guidance matters
  # to a task only then; `shaka doctor` gives the full guidance every time it runs.
  module ReviewerShortfall
    module_function

    # A fresh host context is not a reviewer this machine runs, so `same_model` selects none.
    def selected(result) = result.fetch('outcome') == 'same_model' ? 0 : result.fetch('reviewers').size

    # Whether a fallback could fill a slot this selection leaves open.
    def open_slots?(result, needed) = selected(result) < needed || result.dig('provider_coverage', 'gaps').any?

    # With nothing listed, no coverage, and one review needed, a fresh host review is the intended
    # reviewer, not a gap. A larger count it cannot fill is still reported.
    def short?(result, needed)
      return false if needed == 1 && result.fetch('considered').empty? && result.dig('provider_coverage', 'gaps').empty?

      open_slots?(result, needed)
    end

    # The `shaka reviewer` fields for setup: notices and a shortfall only when the round is short.
    def fields(result, needed, inventory)
      blocked = LocalReviewLaunchBlock.none_launchable?(inventory) ? LocalReviewLaunchBlock.fields('SHA') : {}
      return { 'setup_notices' => [], **blocked } unless short?(result, needed)

      ran = selected(result)
      { 'setup_notices' => Doctor::CliInventory.setup_notices(inventory),
        'shortfall' => { 'needed' => needed, 'selected' => ran, 'summary' => summary(result, ran, needed) },
        **blocked }
    end

    # Coverage runs one reviewer per listed provider, so a coverage gap always lowers `ran`.
    def summary(result, ran, needed)
      gaps = result.dig('provider_coverage', 'gaps').map { |gap| gap.fetch('provider') }
      text = "This machine can run #{ran} of the #{needed} local reviewers this round needs."
      gaps.empty? ? text : "#{text} None covers #{gaps.join(', ')}."
    end
  end
end
