# frozen_string_literal: true

require_relative 'evidence_fixture'
require_relative 'configuration_layout_fixture'
require_relative 'cli_opening_check_fakes'
require_relative 'handoff_helper'
require_relative 'reviewer_command_fixture'

module PrivateDeliveryEvidence
  private

  def evidence_files
    paths = %w[validation review].map { |kind| File.join(@state, "#{kind}.json") }
    File.write(paths.first, validation_result)
    File.write(paths.last, review_result)
    paths
  end

  def validation_result
    output, = capture_io do
      assert_equal 0, Shaka::Evidence::Command.run(
        ['run', '--root', @root, '--ref', @ref, '--repository', 'owner/repo', '--command', 'validate']
      )
    end
    binding = Shaka::Evidence::Result.bind(JSON.parse(output), root: @root, ref: @ref, head: @ref,
                                                               repository: 'owner/repo')
    assert_equal 'bound', binding['status']
    output
  end

  def review_result(*options, head: @ref, error: nil, reviewer: nil)
    reviewer ||= invoke('reviewer', '--implementer', 'codex')['reviewer']
    Dir.mktmpdir('review-cli', @state) do |bin|
      write_executable(bin, reviewer.split('/').first, delivery_reviewer)
      output, stderr, status = run_review_cli(bin, reviewer, head, options)
      assert_equal error.nil?, status.success?, "#{output}\n#{stderr}"
      assert_includes output + stderr, error if error
      output
    end
  end

  def run_review_cli(bin, reviewer, head, options)
    Open3.capture3(
      { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'REVIEW_TRACE' => File.join(@state, 'reviewer.json') },
      *PrivateDeliveryFixture::COMMAND, 'review', 'run', '--root', @root, '--base', @ref, '--head', head,
      '--reviewer', reviewer, '--settings-ref', @ref, '--repository', 'owner/repo', *options
    )
  end

  def assert_reviewer_arguments(*expected)
    args = JSON.parse(File.read(File.join(@state, 'reviewer.json')))['args'].each_cons(2).to_a
    expected.each { |pair| assert_includes args, pair }
  end

  def delivery_reviewer
    <<~'RUBY'
      #!/usr/bin/env ruby
      require 'json'
      prompt = if ARGV.include?('--prompt-file')
                 File.read(ARGV.fetch(ARGV.index('--prompt-file') + 1))
               else
                 STDIN.read
               end
      File.write(ENV.fetch('REVIEW_TRACE'), JSON.generate(args: ARGV, prompt: prompt))
      report = prompt[/REVIEWED [0-9a-f]{40} BY .+? EFFORT \S+ FINDINGS/, 0] + " 0\n"
      case File.basename($PROGRAM_NAME)
      when 'codex' then File.write(ARGV.fetch(ARGV.index('-o') + 1), report)
      when 'claude' then puts JSON.generate(result: report)
      else puts report
      end
    RUBY
  end

  def publish_description(validation, review, opening: false, **expected)
    wip = HandoffFixtures::WIP.merge('revision' => "feature @ #{@ref}")
    path = File.join(@state, 'description.json')
    File.write(path, JSON.generate(description_content.merge('wip' => wip)))
    flags = opening ? ['--opening-reviewer', 'anthropic/claude'] : []
    session = SESSION_ENV_CLEARED.merge(expected.delete(:env) || {})
    invoke('description', '--content-file', path,
           '--validation-result', validation, '--review-result', review, *flags,
           env: session, **expected)
  end

  def assert_reviewer(expected)
    assert_equal expected, invoke('reviewer', '--implementer', 'codex')['reviewer']
  end

  def assert_stale_handoff(result)
    assert(result['owed'].any? { |item| item.include?('publish one for') })
    assert(result['owed'].any? { |item| item.include?('refresh it') })
  end

  def assert_native_gate
    snapshot = invoke('pr')
    assert_equal 'github', snapshot['requiredChecksSource']
    assert_equal(['live-gate'], snapshot['requiredChecks'].map { |check| check['name'] })
  end
end

module PrivateDeliveryFixture
  include EvidenceFixture
  include ConfigurationLayoutFixture
  include CliOpeningCheckFakes
  include PrivateDeliveryEvidence

  COMMAND = SHAKA_COMMAND
  SUMMARY = 'The feature now works.'

  private

  def with_trial
    Dir.mktmpdir('shaka-private-delivery') do |root|
      @root = root
      initialize_trial
      Dir.mktmpdir('shaka-delivery-api') do |state|
        @state = state
        initialize_api
        yield
      end
    end
  end

  def initialize_trial
    File.write(File.join(@root, 'feature'), 'feature')
    GitTemplateFixture.initial_commit(@root, message: 'trusted')
    @ref = GitTemplateFixture.head_sha(@root)
    write_private
    File.write(File.join(@root, '.git/info/exclude'), "/.agents/shaka/\n")
  end

  def initialize_api
    write_executable(@state, 'gh', File.read(File.join(__dir__, 'support/private_delivery_gh.rb')))
    File.write(File.join(@state, 'pull.json'), JSON.generate(
                                                 'snapshot' => { 'headRefOid' => @ref, 'state' => 'OPEN',
                                                                 'isDraft' => false, 'baseRefName' => 'main' },
                                                 'checks' => [],
                                                 'comments' => [HandoffFixtures.usage_snapshot(@ref)]
                                               ))
  end

  def write_private
    FileUtils.mkdir_p(File.join(@root, '.agents/shaka/bin'))
    create_new_commands(@root)
    data = config.merge('wip' => { 'include_checkout_path' => false },
                        'pr_description' => { 'opening_check' => {} })
    File.write(File.join(@root, '.agents/shaka/config.yml'), YAML.dump(data))
  end

  def update_private
    path = File.join(@root, '.agents/shaka/config.yml')
    data = YAML.safe_load_file(path)
    yield data
    File.write(path, YAML.dump(data))
  end

  def alter_pull
    path = File.join(@state, 'pull.json')
    pull = JSON.parse(File.read(path))
    yield pull
    File.write(path, JSON.generate(pull))
  end

  def invoke(command, *, exit_code: 0, error: nil, env: {})
    positional = command == 'reviewer' ? [] : ['owner/repo', '1']
    environment = { 'PATH' => "#{@state}:#{ReviewerCliStubs.path}", 'HOME' => @state }.merge(env)
    output, stderr, status = Open3.capture3(environment, *COMMAND, command, *positional,
                                            '--root', @root, '--ref', @ref, *)
    assert_equal exit_code, status.exitstatus, stderr
    assert_includes stderr, error if error
    JSON.parse(output) unless output.empty?
  end

  def publish_delivery
    publish_description(*evidence_files)
    invoke('walkthrough', '--head', @ref, '--content-file', walkthrough_file)
  end

  def squash_message_file
    path = File.join(@state, 'squash.json')
    File.write(path, JSON.generate('title' => 'Add the feature', 'body' => SUMMARY))
    path
  end

  def walkthrough_file
    path = File.join(@state, 'walkthrough.json')
    data = { 'identity' => { 'agent' => 'Codex' },
             'summary' => "[Feature](https://github.com/owner/repo/blob/#{@ref}/feature) passed validation and review." }
    File.write(path, JSON.generate(data))
    path
  end
end
