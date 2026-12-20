# frozen_string_literal: true

require_relative 'merge_test'
require 'shaka/attention'

# Once GitHub confirms the merge, the PR stops carrying the labels that said it waited.
class MergeAttentionTest < Minitest::Test
  include MergeFixtures

  # Serves the PR's labels and records every label call; `failing` lists paths that answer with a GitHub error.
  module LabelApi
    attr_accessor :labels, :failing

    def label_calls = (@label_calls ||= [])

    def api_list(path)
      label_calls << ['GET', path]
      raise Shaka::Error.new('HTTP 502', http_status: 502) if failing&.include?('GET')

      path.end_with?('page=1') ? labels.map { |name| { 'name' => name } } : []
    end

    def api(path, method: 'GET', **)
      label_calls << [method, path]
      raise Shaka::Error.new('HTTP 403', http_status: 403) if failing&.include?(method)

      labels.delete(path.split('/').last) if method == 'DELETE'
      []
    end
  end

  LABELS = 'repos/owner/repo/issues/42/labels'

  def setup
    super
    @client.extend(LabelApi)
    @client.labels = %w[bug awaiting-merge-approval]
    @merge.attention = Shaka::Attention.new(@client)
  end

  def test_a_confirmed_merge_removes_the_merge_wait_and_keeps_other_labels
    result = merge

    assert_equal 'MERGED', result.fetch('state')
    assert_equal 'removed: awaiting-merge-approval', result.fetch('attention_labels')
    assert_includes @client.label_calls, ['DELETE', "#{LABELS}/awaiting-merge-approval"]
    assert_equal %w[bug], @client.labels
  end

  def test_every_attention_label_goes_once_the_pr_merges
    @client.labels = %w[awaiting-answer awaiting-resume]

    assert_equal 'removed: awaiting-answer, awaiting-resume', merge.fetch('attention_labels')
    assert_empty @client.labels
  end

  def test_qa_label_stays_unless_shaka_manages_it
    @client.labels = %w[awaiting-qa awaiting-merge-approval]

    assert_equal 'removed: awaiting-merge-approval', merge.fetch('attention_labels')
    assert_equal %w[awaiting-qa], @client.labels

    @client.labels = %w[awaiting-qa]
    @merge.attention = Shaka::Attention.new(@client, manage_qa: true)

    assert_equal 'removed: awaiting-qa', merge.fetch('attention_labels')
  end

  def test_reports_none_when_no_attention_label_was_left
    @client.labels = %w[bug]

    assert_equal 'none', merge.fetch('attention_labels')
    refute(@client.label_calls.any? { |method, _| method == 'DELETE' })
  end

  def test_a_failed_label_read_or_removal_reports_the_merge_it_cannot_undo
    %w[GET DELETE].each do |method|
      @client.labels = %w[awaiting-merge-approval]
      @client.failing = [method]

      result = merge

      assert_equal 'MERGED', result.fetch('state')
      assert_match(/\Afailed: HTTP/, result.fetch('attention_labels'))
    end
  end

  def test_a_queued_pull_request_keeps_its_labels_until_it_merges
    entry = queue_entry
    ready = snapshot.merge('isMergeQueueEnabled' => true, 'mergeStateStatus' => 'BLOCKED')
    @client.snapshots = [ready, ready, ready.merge('isInMergeQueue' => true, 'mergeQueueEntry' => entry)]
    @client.mutation_result = { 'enqueuePullRequest' => { 'mergeQueueEntry' => entry } }

    assert_equal 'kept_merge_queue', merge.fetch('attention_labels')
    assert_empty @client.label_calls
  end

  def test_without_an_attention_the_labels_are_left_alone
    @merge.attention = nil

    refute merge.key?('attention_labels')
    assert_empty @client.label_calls
  end

  private

  def merge = @merge.call(head: HEAD, base: BASE, walkthrough: 17)
end
