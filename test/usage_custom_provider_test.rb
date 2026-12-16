# frozen_string_literal: true

require_relative 'usage_test'
require 'shaka/usage/cost_estimate'

# Issue #1448: Codex usage sent through a custom provider showed no implementation cost, and the
# PR headline then showed only the review cost as if it were the total.
class UsageCustomProviderTest < Minitest::Test
  include UsageFixture

  GATEWAY = { type: 'session_meta', payload: { id: UsageFixture::THREAD, model_provider: 'office-gateway' } }.freeze
  REVIEW = { 'label' => 'gpt-6.2-sol review', 'provider' => 'openai', 'model' => 'gpt-6.2-sol', 'routed' => 'UNKNOWN',
             'effort' => 'high', 'credits' => 'UNKNOWN', 'usd' => '$0.160000', 'input' => '50000',
             'cached_input' => '20000', 'output' => '10000', 'reasoning_output' => '0', 'cache_writes' => '0' }.freeze
  IMPLEMENTATION = REVIEW.merge('label' => 'gpt-6.2-sol implementation', 'provider' => 'office-gateway',
                                'usd' => 'UNKNOWN').freeze

  def gateway_report(provider: GATEWAY, model: 'gpt-6.2-sol')
    records = [priced_context('t', model),
               priced_usage('r1', 't', 100_000, cached: 40_000, output: 20_000),
               priced_usage('r2', 't', 100_000, cached: 40_000, output: 20_000)]
    JSON.parse(run_report(records, '--format', 'json', metadata: provider))
  end

  def openai_estimate
    usage = { 'input_tokens' => 100_000, 'cached_input_tokens' => 40_000, 'cache_write_input_tokens' => 0,
              'output_tokens' => 20_000 }
    response = { 'configuration' => %w[openai gpt-6.2-sol UNKNOWN high], 'usage' => usage }
    Shaka::CostEstimate.new([response, response]).snapshot[:columns].first[:api]
  end

  # Break: the configured model had list rates, but the custom provider name left the cost UNKNOWN.
  def test_a_custom_provider_is_priced_at_the_configured_models_list_rates
    report = gateway_report
    column = report.fetch('columns').first
    assert_equal 'office-gateway', column['provider']
    assert_equal format('$%.6f', openai_estimate), column['usd']
    assert_equal 'UNKNOWN', column['credits']
    assert_includes report['note'], 'USD amounts shown for usage through office-gateway use OpenAI API list rates'
  end

  # A Codex gateway may take any name, including another host's.
  def test_a_gateway_named_like_another_host_gets_the_same_list_rates
    cursor = GATEWAY.merge(payload: GATEWAY[:payload].merge(model_provider: 'cursor'))
    column = gateway_report(provider: cursor).fetch('columns').first
    assert_equal ['cursor', format('$%.6f', openai_estimate), 'UNKNOWN'], column.values_at('provider', 'usd', 'credits')
  end

  # Break: a Codex gateway named cursor took Cursor's price for a model with no OpenAI list rate.
  def test_a_codex_gateway_never_takes_cursor_prices
    cursor = GATEWAY.merge(payload: GATEWAY[:payload].merge(model_provider: 'cursor'))
    report = gateway_report(provider: cursor, model: 'gemini-3.1-pro')
    assert_equal %w[cursor UNKNOWN UNKNOWN], report.fetch('columns').first.values_at('provider', 'usd', 'credits')
    refute_includes report['note'], 'Cursor on-demand list prices'
  end

  # Break: the note claimed list-rate pricing for a column it left UNKNOWN.
  def test_a_model_without_list_rates_stays_unpriced_and_unexplained
    report = gateway_report(model: 'gateway-only-model')
    assert_equal 'UNKNOWN', report.fetch('columns').first['usd']
    refute_includes report['note'], 'use OpenAI API list rates'
  end

  def test_a_session_without_a_provider_stays_unpriced
    unnamed = { type: 'session_meta', payload: { id: UsageFixture::THREAD } }
    assert_equal 'UNKNOWN', gateway_report(provider: unnamed).fetch('columns').first['usd']
  end

  # Only Codex reads its provider from the session's own configuration.
  def test_other_hosts_keep_an_unsupported_provider_unpriced
    usage = { 'input_tokens' => 100, 'cached_input_tokens' => 0, 'cache_write_input_tokens' => 0, 'output_tokens' => 0 }
    response = { 'configuration' => %w[office-gateway gpt-6.2-sol UNKNOWN high], 'usage' => usage }
    assert_nil Shaka::CostEstimate.new([response]).snapshot[:columns].first[:api]
  end

  def record(contribution, column)
    USAGE_RECORD.merge('host' => 'codex', 'contribution' => contribution, 'sources' => [contribution],
                       'columns' => [column])
  end

  def estimate(*records) = Shaka::UsageDetails.new('note' => '', 'records' => records).detail.fetch('estimate')

  # Break: the issue's first scenario showed `$0.16+`, which reads as review cost plus a little.
  def test_an_unpriced_implementation_is_named_in_the_headline
    shown = estimate(record('implementation', IMPLEMENTATION), record('review', REVIEW))
    assert_equal '$0.16+ (implementation cost UNKNOWN)', shown
  end

  def test_a_partly_priced_implementation_is_named_in_the_headline
    partial = IMPLEMENTATION.merge('usd' => '$0.2 (partial)')
    shown = estimate(record('implementation', partial), record('review', REVIEW))
    assert_equal '$0.36+ (implementation cost UNKNOWN)', shown
  end

  # Break: the issue's second scenario showed `$0.16` with no sign that implementation was missing.
  def test_a_missing_implementation_report_is_named_in_the_headline
    assert_equal '$0.16+ (implementation cost UNKNOWN)', estimate(record('review', REVIEW))
  end

  # Break: a carried report from before the table hid that implementation was not counted.
  def test_an_earlier_implementation_report_is_named_in_the_headline
    earlier = "#{Shaka::UsageRecords.begin_mark(USAGE_RECORD)}\n| Metric | codex |\n| --- | --- |\n" \
              "| USD estimate | UNKNOWN |\n#{Shaka::UsageRecords::END_MARK}"
    shown = Shaka::UsageDetails.new('note' => '', 'records' => [record('review', REVIEW)], 'carried' => earlier)
                               .detail.fetch('estimate')
    assert_equal '$0.16+ (implementation cost UNKNOWN)', shown
  end

  # Shared planning may hold implementation, but its roles are not read, so the total stays flagged.
  def test_shared_planning_alone_leaves_implementation_flagged
    shared = IMPLEMENTATION.merge('label' => 'gpt-6.2-sol shared-planning', 'usd' => '$0.200000')
    shown = estimate(record('shared-planning', shared), record('review', REVIEW))
    assert_equal '$0.36+ (implementation cost UNKNOWN)', shown
  end

  def test_a_wholly_unpriced_pr_stays_unknown
    unpriced = REVIEW.merge('usd' => 'UNKNOWN')
    assert_equal 'UNKNOWN', estimate(record('implementation', IMPLEMENTATION), record('review', unpriced))
  end

  # Break: the headline read `0.20` as unpriced while the table counted it.
  def test_the_headline_reads_amounts_as_the_table_does
    plain = IMPLEMENTATION.merge('usd' => '0.20')
    assert_equal '$0.36', estimate(record('implementation', plain), record('review', REVIEW))
  end

  def test_a_priced_implementation_keeps_the_plain_total
    priced = IMPLEMENTATION.merge('usd' => '$0.200000')
    assert_equal '$0.36', estimate(record('implementation', priced), record('review', REVIEW))
  end
end
