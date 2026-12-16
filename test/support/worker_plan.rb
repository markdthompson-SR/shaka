# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'

# Splits test classes among bin/run-tests shards and workers. With class times recorded by an
# earlier run, the longest class goes first to the least-loaded share, so shards and workers finish
# close together. Without a record, share N keeps every Nth class by name. Every worker computes the
# same split from the same snapshot, so each class runs in exactly one shard and one worker.
module WorkerPlan
  SHARD = %r{\A([1-9]\d*)/([1-9]\d*)\z}

  module_function

  def parse_shard(spec)
    return [1, 1] if spec.nil? || spec.empty?

    match = SHARD.match(spec.to_s)
    index, total = match.captures.map(&:to_i) if match
    return [index, total] if index && index <= total

    raise ArgumentError, "Invalid shard #{spec.inspect}; expected INDEX/TOTAL with 1 <= INDEX <= TOTAL"
  end

  def shard(names, index, total, seconds)
    unless total.is_a?(Integer) && index.is_a?(Integer) && total >= 1 && index.between?(1, total)
      raise ArgumentError, "Invalid shard #{index}/#{total}"
    end
    return names.sort if total == 1

    assign(names, total, seconds).fetch(index - 1)
  end

  def assign(names, workers, seconds)
    names = names.sort
    known = names.filter_map { seconds[it] }
    return Array.new(workers) { |worker| names.select.with_index { |_, i| i % workers == worker } } if known.empty?

    # A class the record lacks, such as a new one, counts as an average class.
    estimate = known.sum / known.size
    balance(names.to_h { [it, seconds.fetch(it, estimate)] }, workers)
  end

  def balance(estimates, workers)
    loads = Array.new(workers, 0.0)
    shares = Array.new(workers) { [] }
    estimates.sort_by { |name, value| [-value, name] }.each do |name, value|
      worker = loads.each_index.min_by { [loads[it], it] }
      loads[worker] += value
      shares[worker] << name
    end
    shares
  end

  # Kept in the repository's shared Git directory, so every worktree of a clone reuses it.
  def record_path(root)
    chosen = ENV.fetch('SHAKA_TEST_DURATIONS', '')
    return chosen unless chosen.empty?

    # Git prints the directory relative to root unless it is elsewhere; --path-format needs Git 2.31.
    common, status = Open3.capture2('git', '-C', root, 'rev-parse', '--git-common-dir', err: File::NULL)
    File.join(File.expand_path(common.strip, root), 'shaka-test-durations.json') if status.success?
  rescue SystemCallError # No git: run without a record.
    nil
  end

  def read(path)
    times = path && File.exist?(path) ? JSON.parse(File.read(path)) : {}
    times.is_a?(Hash) ? times.select { |name, value| name.is_a?(String) && value.is_a?(Numeric) } : {}
  rescue JSON::ParserError, SystemCallError
    {}
  end

  # A whole-suite run replaces the record; a partial run updates only the classes it ran.
  def write(path, seconds, whole:)
    return unless path

    times = (whole ? {} : read(path)).merge(seconds.reject { |name, _| name.empty? })
    write_atomic(path, times)
  rescue SystemCallError
    nil
  end

  def merge(paths, output, expected: nil)
    if expected && paths.size != expected
      raise ArgumentError, "Expected #{expected} shard duration files, got #{paths.size}"
    end

    merged = paths.each_with_object({}) { |path, acc| acc.merge!(read_strict(path)) }
    write_atomic(output, merged)
  end

  def read_strict(path)
    parsed = JSON.parse(File.read(path))
    raise ArgumentError, "Shard durations must be a JSON object: #{path}" unless parsed.is_a?(Hash)

    parsed.each_with_object({}) do |(name, value), entries|
      next if name == ''
      raise ArgumentError, "Invalid duration entry #{name.inspect} in #{path}" unless valid_duration?(name, value)

      entries[name] = value.round(3)
    end
  end

  def valid_duration?(name, value)
    name.is_a?(String) && value.is_a?(Numeric) && value.finite? && value >= 0
  end

  def write_atomic(path, times)
    FileUtils.mkdir_p(File.dirname(path))
    temporary = "#{path}.#{Process.pid}"
    File.write(temporary, JSON.generate(times.sort.to_h))
    File.rename(temporary, path)
  rescue SystemCallError
    FileUtils.rm_f(temporary) if temporary
    raise
  end
end
