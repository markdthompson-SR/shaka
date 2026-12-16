# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/worker_plan'
require 'fileutils'

class WorkerPlanShardTest < Minitest::Test
  NAMES = %w[A B C D E F G H].freeze
  INVALID_MERGE_CASES = {
    'corrupt.json' => ['{bad', JSON::ParserError],
    'array.json' => ['[]', ArgumentError],
    'bad.json' => ['{"A":"slow"}', ArgumentError],
    'neg.json' => ['{"A":-1.0}', ArgumentError]
  }.freeze

  def test_parse_shard_accepts_blank_and_valid_specs
    assert_equal [1, 1], WorkerPlan.parse_shard(nil)
    assert_equal [1, 1], WorkerPlan.parse_shard('')
    assert_equal [1, 1], WorkerPlan.parse_shard('1/1')
    assert_equal [2, 4], WorkerPlan.parse_shard('2/4')
    assert_equal [4, 4], WorkerPlan.parse_shard('4/4')
  end

  def test_parse_shard_rejects_malformed_or_out_of_range_specs
    %w[0/4 5/4 1/0 01/4 1/04 -1/4 abc 1/2/3].each do |spec|
      assert_raises(ArgumentError, "expected #{spec.inspect} to fail") { WorkerPlan.parse_shard(spec) }
    end
  end

  def test_shards_partition_every_class_once_with_or_without_recorded_durations
    seconds = { 'A' => 20.0, 'B' => 19.0, 'C' => 11.0, 'D' => 10.0, 'Gone' => 99.0 }
    [{}, seconds].each do |durations|
      shards = (1..4).map { |index| WorkerPlan.shard(NAMES.reverse, index, 4, durations) }

      assert_equal NAMES, shards.flatten.sort
      assert_equal NAMES.size, shards.flatten.size
    end
  end

  def test_sharding_balances_heavy_classes_across_shards_and_workers_independently
    seconds = { 'A' => 20.0, 'B' => 18.0, 'C' => 5.0, 'D' => 4.0, 'E' => 3.0, 'F' => 2.0, 'G' => 1.0, 'H' => 1.0 }
    shard_one = WorkerPlan.shard(NAMES, 1, 2, seconds)
    shard_two = WorkerPlan.shard(NAMES, 2, 2, seconds)

    assert_includes shard_one, 'A'
    assert_includes shard_two, 'B'
    # Different local worker counts per shard still cover every class exactly once.
    covered = WorkerPlan.assign(shard_one, 2, seconds) + WorkerPlan.assign(shard_two, 3, seconds)

    assert_equal NAMES, covered.flatten.sort
  end

  def test_more_shards_than_classes_leaves_trailing_shards_empty
    shards = (1..4).map { |index| WorkerPlan.shard(%w[A B], index, 4, { 'A' => 3.0 }) }

    assert_equal [%w[A], %w[B], [], []], shards
  end

  def test_shard_rejects_out_of_range_index_or_total
    assert_raises(ArgumentError) { WorkerPlan.shard(NAMES, 0, 2, {}) }
    assert_raises(ArgumentError) { WorkerPlan.shard(NAMES, 3, 2, {}) }
    assert_raises(ArgumentError) { WorkerPlan.shard(NAMES, 1, 0, {}) }
  end

  def test_merge_combines_shard_files_and_sorts_entries
    Dir.mktmpdir('worker-plan-merge') do |directory|
      first = File.join(directory, 'shard-1.json')
      second = File.join(directory, 'shard-2.json')
      output = File.join(directory, 'nested/merged.json')
      File.write(first, '{"B":2.51234,"":9.0}')
      File.write(second, '{"A":1.0}')

      WorkerPlan.merge([first, second], output, expected: 2)

      assert_equal '{"A":1.0,"B":2.512}', File.read(output)
    end
  end

  def test_merge_rejects_wrong_count_or_missing_file
    Dir.mktmpdir('worker-plan-merge') do |directory|
      valid = File.join(directory, 'valid.json')
      output = File.join(directory, 'merged.json')
      File.write(valid, '{"A":1.0}')

      assert_raises(ArgumentError) { WorkerPlan.merge([valid], output, expected: 2) }
      assert_raises(Errno::ENOENT) { WorkerPlan.merge([File.join(directory, 'missing.json')], output) }
    end
  end

  def test_merge_rejects_corrupt_or_invalid_entries
    Dir.mktmpdir('worker-plan-merge') do |directory|
      output = File.join(directory, 'merged.json')
      INVALID_MERGE_CASES.each do |name, (body, err)|
        path = File.join(directory, name)
        File.write(path, body)
        assert_raises(err) { WorkerPlan.merge([path], output) }
      end
    end
  end
end
