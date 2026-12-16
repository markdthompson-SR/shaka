# frozen_string_literal: true

require_relative 'cli_merge_fixture'

# Adds GitHub branch activity, label history, and attention writes to the merge fixture.
module CliRequiredLabelsFixture
  include CliMergeFixture

  PUSH = '2026-11-28T12:01:00Z'
  CURRENT = '2026-11-28T12:02:00Z'

  QA_GH = <<~'RUBY_SCRIPT'
    require 'uri'

    if ARGV[0, 2] == %w[api repos/owner/repo/git/matching-refs/shaka/qa-required/1/decision]
      if ENV['QA_RECORD_DENIED']
        warn "gh: cannot read the QA record (HTTP #{ENV.fetch('QA_RECORD_DENIED')})"
        exit 1
      end

      record = { 'ref' => 'refs/shaka/qa-required/1/decision', 'object' => { 'type' => 'commit', 'sha' => 'b' * 40 } }
      puts JSON.generate(ENV['QA_RECORDED'] || File.exist?(ENV.fetch('QA_LATE_RECORD', '')) ? [record] : [])
      exit 0
    end

    if ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/issues/1/events?')
      new_event = ENV['QA_REAPPLIED']
      if ENV['QA_PAGED_EVENT']
        puts JSON.generate(Array.new(100, JSON.parse(ENV.fetch('QA_PAGED_EVENT'))))
      elsif new_event && File.exist?(new_event) && ARGV[1].end_with?('page=1')
        puts JSON.generate(JSON.parse(ENV.fetch('QA_EVENTS')) + [JSON.parse(File.read(new_event))].flatten(1))
      else
        puts(ARGV[1].end_with?('page=1') ? ENV.fetch('QA_EVENTS', '[]') : '[]')
      end
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/fork/repo/activity?') &&
          URI.decode_www_form(URI.parse(ARGV[1]).query).to_h['ref'] == 'refs/heads/qa/feature'
      File.write(ENV['QA_LATE_FAILURE'], 'failed') if ENV['QA_LATE_FAILURE']
      File.write(ENV['QA_LATE_HOLD'], 'held') if ENV['QA_LATE_HOLD']
      if ENV['QA_REAPPLIED'] && !ENV['QA_FINAL_REAPPLICATION']
        File.write(ENV['QA_REAPPLIED'], ENV.fetch('QA_LATE_EVENT'))
      end
      File.write(ENV['QA_LATE_REMOVAL'], 'removed') if ENV['QA_LATE_REMOVAL']
      activity = JSON.parse(ENV.fetch('QA_ACTIVITY', '[]'))
      if File.exist?(ENV.fetch('QA_LATE_ACTIVITY', ''))
        activity.first.merge!('id' => 2, 'timestamp' => ENV.fetch('QA_REPUSH_AT', activity.first['timestamp']))
      end
      puts JSON.generate(activity)
      exit 0
    elsif ARGV[0, 2] == ['pr', 'checks'] && ENV['QA_LATE_FAILURE']
      rows = [{ 'name' => 'checks', 'state' => 'SUCCESS', 'bucket' => 'pass' }]
      unless ARGV.include?('--required')
        failed = File.exist?(ENV['QA_LATE_FAILURE'])
        rows << { 'name' => 'seam', 'state' => failed ? 'FAILURE' : 'SUCCESS', 'bucket' => failed ? 'fail' : 'pass' }
      end
      puts JSON.generate(rows)
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1] =~ %r{repos/owner/repo/collaborators/(qa-writer\d*|qa-triage)/permission}
      login = Regexp.last_match(1)
      if ['1', login].include?(ENV['QA_PERMISSION_DENIED'])
        warn 'gh: cannot read collaborator permissions (HTTP 403)'
        exit 1
      end
      File.write(ENV['QA_LATE_ACTIVITY'], 'push back') if ENV['QA_LATE_ACTIVITY']
      puts JSON.generate('user' => { 'login' => login }, 'permission' => login == 'qa-triage' ? 'read' : 'write')
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1] == 'repos/owner/repo/issues/1/labels' && ARGV.include?('POST')
      File.write(ENV.fetch('ATTENTION_LABEL'), $stdin.read)
      puts '[]'
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/issues/1/labels/') && ARGV.include?('DELETE')
      File.write(ENV.fetch('ATTENTION_LABEL') + '-deleted', ARGV[1].split('/').last)
      puts '[]'
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/issues/1/labels?')
      File.write(ENV['QA_FINAL_REMOVAL'], 'removed') if ENV['QA_FINAL_REMOVAL']
      puts JSON.generate(ENV.fetch('PR_LABELS', '').split(',').map { |name| { 'name' => name } })
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/labels/')
      puts '{}'
      exit 0
    end
  RUBY_SCRIPT

  QA_SNAPSHOT_LABELS = <<~RUBY_SCRIPT
    labels << { 'name' => 'hold' } if File.exist?(ENV.fetch('QA_LATE_HOLD', ''))
    removed = %w[QA_LATE_REMOVAL QA_FINAL_REMOVAL].any? { |hook| File.exist?(ENV.fetch(hook, '')) }
    labels.reject! { |label| label['name'].casecmp?('qa-approved') } if removed
  RUBY_SCRIPT

  def qa_github(root, prefix: '')
    fake = File.join(root, 'fake-bin', 'gh')
    fixture = File.read(fake).sub("require 'json'\n") { "require 'json'\n#{prefix}#{QA_GH}" }
    fixture = fixture.sub('labels = ENV') do
      "pull['headRepository'] = { 'nameWithOwner' => 'fork/repo' }\npull['headRefName'] = 'qa/feature'\nlabels = ENV"
    end
    fixture = fixture.sub("pull['labels'] =") { "#{QA_SNAPSHOT_LABELS}pull['labels'] =" }
    File.write(fake, fixture)
  end

  def with_gate(prefix: '')
    with_merge_repository(merge_policy.merge('required_labels' => ['qa-approved'])) do |root, ref, mutation|
      qa_github(root, prefix:)
      yield root, ref, mutation
    end
  end

  def qa_env(*events, labels: 'QA-Approved', head: HEAD, required: true)
    activity = { 'ref' => 'refs/heads/qa/feature', 'after' => head, 'timestamp' => PUSH }
    { 'PR_LABELS' => labels, 'QA_EVENTS' => JSON.generate(events), 'QA_ACTIVITY' => JSON.generate([activity]),
      'QA_RECORDED' => ('1' if required) }
  end

  def event(actor, at: CURRENT, action: 'labeled')
    { 'event' => action, 'actor' => { 'login' => actor }, 'label' => { 'name' => 'qa-approved' }, 'created_at' => at }
  end
end
