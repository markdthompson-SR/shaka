# frozen_string_literal: true

require_relative 'attention'
require_relative 'error'
require_relative 'publication_sections'

module Shaka
  # Keeps awaiting-answer aligned with the description's decisions list.
  class DecisionLabels
    # A closed fence hides the marker. An unclosed opener does not, so a broken
    # fence in an earlier section cannot drop a published question.
    # The opener is atomic, so it cannot shrink to let a later shorter fence close it.
    # As in CommonMark, a backtick opener's info string has no backticks; such a line is inline code.
    # CommonMark fenced blocks allow at most three leading spaces; four spaces is indented code.
    FENCE = /
      ^[ ]{0,3}(?<fence>(?>(?<mark>[`~])\k<mark>{2,}))(?:(?<=~)[^\n]*|[^`\n]*)\n
      .*?^[ ]{0,3}\k<fence>\k<mark>*[ \t]*$
    /mx

    def self.guard(github, content, existing_body = nil)
      decisions = list(content)
      if decisions.nil? && asks_for_decisions?(existing_body)
        raise Error, 'Pass decisions or an empty list; the pull request already asks for decisions.'
      end
      return if decisions.nil? || decisions.empty?
      raise Error, 'Pull request is not open.' unless github.state_snapshot['state'] == 'OPEN'

      Attention.new(github).refuse_merge_wait
    end

    def self.sync(github, content, manage_qa: false)
      decisions = list(content)
      return if decisions.nil?

      attention = Attention.new(github, manage_qa:)
      decisions.empty? ? attention.release_answer : attention.call(state: 'answer', refuse_merge: true)
    end

    def self.asks_for_decisions?(body)
      body.to_s.gsub(FENCE, '').each_line.any? { |line| line.strip == PublicationSections::MARKER }
    end

    def self.list(content)
      return unless content.key?('decisions')

      decisions = content['decisions']
      raise Error, 'Publication decisions must be a list.' unless decisions.is_a?(Array)

      decisions
    end

    private_class_method :list
  end
end
