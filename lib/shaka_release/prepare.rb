# frozen_string_literal: true

require 'fileutils'
require_relative 'candidate_comparison'
require_relative 'preflight'
require_relative 'shell'

module ShakaRelease
  # Builds and checks every release input, then writes the approval file `publish` reads.
  # It changes no remote state.
  class Prepare
    include Shell

    # `options` takes `behavior_records`, `skip_behavior_gate`, `comparison`, and
    # `skip_candidate_comparison`.
    def initialize(root:, shaka:, out:, **options)
      @root = File.realpath(root)
      @shaka = shaka
      @out = File.expand_path(out)
      @options = options
      @behavior_records = options.fetch(:behavior_records, [])
      @skip_behavior_gate = options.fetch(:skip_behavior_gate, false)
    end

    def run
      check_helper
      reserve_out_directory
      commit = run!({}, 'git', '-C', @root, 'rev-parse', 'HEAD').strip
      check_source(commit)
      gate = behavior_gate(commit)
      validation = run_validation(commit)
      approval = preflight(commit, validation).merge('validation' => validation, 'behavior_gate' => gate)
      File.write(File.join(@out, 'approval.json'), "#{JSON.pretty_generate(approval)}\n")
      approval
    end

    private

    # Before the gemspec, the behavior checker, or validation runs, so a missing comparison choice or
    # a moved source stops the release in seconds. bin/release and these modules load from the
    # checkout before this, so the launcher must come from a trusted checkout.
    def check_source(commit)
      @comparison = CandidateComparison.choose(root: @root, commit:, link: @options[:comparison],
                                               skip: @options.fetch(:skip_candidate_comparison, false))
      Preflight.new(root: @root, shaka: @shaka, commit:, gem: nil, validation: nil, notes: nil,
                    candidate: @comparison&.candidate).check_source
    end

    def preflight(commit, validation)
      version = Dir.chdir(@root) { Gem::Specification.load('shaka.gemspec') }&.version&.to_s
      refuse 'Cannot load source gemspec' unless version
      gem = build_gem(version)
      notes = write_notes(version)
      Preflight.new(root: @root, shaka: @shaka, commit:, gem:, validation:, notes:, candidate: @comparison&.candidate)
               .check.merge('gem' => gem, 'notes' => notes, **CandidateComparison.approval_fields(@comparison))
    end

    # The helper runs validation, so it must be trusted before its first call.
    def check_helper
      @shaka = File.realpath(@shaka)
      refuse 'trusted Shaka helper must be an executable outside the release checkout' if
        "#{@shaka}/".start_with?("#{@root}/") || !File.executable?(@shaka)
    rescue SystemCallError => e
      refuse "trusted Shaka helper: #{e.message}"
    end

    # Creating the directory reserves it, so neither a refused run nor a concurrent one can overwrite
    # another release's approved files.
    def reserve_out_directory
      @out = resolved(@out)
      # Checked before creating anything, so a refused path leaves the checkout untouched.
      refuse 'the output directory must be outside the release checkout' if "#{@out}/".start_with?("#{@root}/")
      FileUtils.mkdir_p(File.dirname(@out))
      Dir.mkdir(@out)
    rescue Errno::EEXIST
      refuse 'the output directory must not exist yet; choose a new one for each prepare'
    end

    # The path with its deepest existing ancestor resolved, as File.realpath would resolve it.
    def resolved(path)
      return File.realpath(path) if File.exist?(path)

      File.join(resolved(File.dirname(path)), File.basename(path))
    end

    # Runs before validation so a missing or failing batch stops the release in seconds.
    def behavior_gate(commit)
      refuse 'choose --behavior-records or --skip-behavior-gate' if @skip_behavior_gate == @behavior_records.any?
      return { 'status' => 'skipped' } if @skip_behavior_gate

      records = @behavior_records.each_with_index.map { |path, index| check_behavior(path, index, commit) }
      { 'status' => 'passed', 'records' => records }
    end

    # Keeps the checker's result beside the approval; the records it checked name the profile.
    def check_behavior(path, index, commit)
      require_relative '../../eval/lib/shaka/evaluation/release_behavior'
      records = JSON.parse(File.read(path, encoding: 'UTF-8'))
      result = Shaka::Evaluation::ReleaseBehavior.new(records:, skill: File.join(@root, 'skills/shaka'), commit:).check
      refuse "release behavior batch did not pass: #{path}" unless result['status'] == 'passed'
      { 'path' => File.expand_path(path), 'sha256' => Digest::SHA256.file(path).hexdigest,
        'result' => save_result(result, index) }
    rescue ArgumentError, JSON::ParserError, SystemCallError => e
      refuse "release behavior batch is unreadable or invalid: #{e.class}"
    end

    def save_result(result, index)
      path = File.join(@out, "behavior-result-#{index + 1}.json")
      File.write(path, "#{JSON.pretty_generate(result)}\n")
      path
    end

    def run_validation(commit)
      path = File.join(@out, 'validation.json')
      # The helper writes its result JSON to stdout and the command's own output to stderr.
      output, status = Open3.capture2(@shaka, 'evidence', 'run', '--root', @root, '--ref', commit,
                                      '--repository', 'shakacode/shaka', '--command', 'validate')
      File.write(path, output)
      refuse "validation helper failed; its result is in #{path}" unless status.success?
      path
    end

    def build_gem(version)
      path = File.join(@out, "shaka-#{version}.gem")
      Dir.chdir(@root) { run!({}, 'gem', 'build', 'shaka.gemspec', '--output', path) }
      path
    end

    def write_notes(version)
      entry = Preflight.changelog_entry(@root, version)
      refuse "CHANGELOG.md has no entry for #{version}" unless entry && !entry.strip.empty?
      path = File.join(@out, 'RELEASE_NOTES.md')
      File.write(path, "#{entry.strip}\n")
      path
    end
  end
end
