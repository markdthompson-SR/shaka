# frozen_string_literal: true

require_relative 'support/fake_command'
require_relative 'support/git_template_fixture'

# Fake model and GitHub commands for the command-level opening check tests.
module CliOpeningCheckFakes
  USAGE_COLUMN = {
    'label' => 'codex', 'provider' => 'openai', 'model' => 'gpt-5.6-terra', 'routed' => 'UNKNOWN',
    'effort' => 'medium', 'credits' => 'UNKNOWN', 'usd' => 'UNKNOWN', 'input' => '1',
    'cached_input' => '0', 'output' => '0', 'reasoning_output' => 'UNKNOWN', 'cache_writes' => 'UNKNOWN'
  }.freeze
  USAGE = { 'note' => 'Native usage is PARTIAL.',
            'records' => [USAGE_RECORD.merge('columns' => [USAGE_COLUMN])] }.freeze

  private

  def run_description(dir, root: self.class::ROOT, reviewer: nil, model: nil, ref: nil)
    write_fake_commands(dir)
    yield(dir) if block_given?
    content = File.join(dir, 'content.json')
    File.write(content, JSON.generate(description_content))
    options = ['--root', root, '--content-file', content]
    options.concat(ref_option(root, ref, reviewer))
    options.push('--opening-reviewer', reviewer) if reviewer
    options.push('--opening-model', model) if model
    Open3.capture3({ 'PATH' => FakeCommand.path(dir), 'HOME' => dir },
                   *self.class::COMMAND, 'description', 'owner/repo', '1', *options)
  end

  def write_fake_commands(dir)
    write_executable(dir, 'gh', fake_gh)
    write_executable(dir, 'claude', fake_claude)
  end

  def commit(root)
    return GitTemplateFixture.initial_commit(root, message: 'trusted') unless File.exist?(File.join(root, '.git'))

    system('git', '-C', root, 'add', '.', exception: true)
    system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
           'commit', '-qm', 'trusted', exception: true)
  end

  def fixture_ref(root) = GitTemplateFixture.head_sha(root)

  def ref_option(root, ref, reviewer)
    return [] unless ref.nil? ? reviewer : ref

    ['--ref', ref.is_a?(String) ? ref : fixture_ref(root)]
  end

  def description_content
    provenance = %w[task_source initial_prompt requested_model requested_effort
                    recommended_model recommended_effort active_model active_effort].to_h { |key| [key, 'UNKNOWN'] }
    provenance['task_source'] = 'issue'
    provenance['initial_prompt'] = 'EXCLUDED'
    provenance['task_url_omission_reason'] = 'Unavailable.'
    { 'identity' => { 'agent' => 'Codex' }, 'summary' => self.class::SUMMARY, 'deployment' => 'none',
      'steps_besides_merging' => 'none',
      'intent' => INTENT, 'verification' => VERIFICATION,
      'table' => { 'columns' => %w[Check Result], 'rows' => [%w[validate pass]] },
      'provenance' => provenance, 'usage' => USAGE, 'details' => [] }
  end

  def write_executable(dir, name, source) = FakeCommand.write(dir, name, source)

  def fake_gh
    <<~RUBY
      require 'json'
      raw = STDIN.read
      request = raw.strip.empty? ? {} : JSON.parse(raw)
      case ARGV[1]
      when 'repos/owner/repo/pulls/1'
        if ARGV.include?('PATCH')
          File.write(File.join(ENV.fetch('HOME'), 'published.md'), request.fetch('body'))
          puts JSON.generate(request)
        else
          puts JSON.generate('body' => '', 'head' => { 'sha' => 'c' * 40 }, 'changed_files' => 0)
        end
      when %r{pulls/1/files?} then puts '[]'
      when 'markdown' then puts JSON.generate('<table></table>' * 10)
      when 'graphql'
        nodes = [{ 'number' => 1, 'repository' => { 'nameWithOwner' => 'owner/repo' } }]
        references = { 'totalCount' => 1, 'nodes' => nodes }
        puts JSON.generate('data' => { 'repository' => { 'pullRequest' => { 'closingIssuesReferences' => references } } })
      else abort "unexpected gh request: \#{ARGV.inspect}"
      end
    RUBY
  end

  def fake_claude
    <<~RUBY
      require 'json'
      File.write(File.join(ENV.fetch('HOME'), 'opening-prompt.txt'), STDIN.read)
      File.write(File.join(ENV.fetch('HOME'), 'claude-args.json'), JSON.generate(ARGV))
      abort 'description was not published' unless File.file?(File.join(ENV.fetch('HOME'), 'published.md'))
      File.write(File.join(ENV.fetch('HOME'), 'claude-called'), '')
      sentence = { 'character' => 'shaka merge', 'reader_facing' => false, 'character_can_act' => true,
                   'action' => 'checks',
                   'object' => 'head', 'hidden_actions' => [], 'internal_terms' => [] }
      terms = File.join(ENV.fetch('HOME'), 'unclear-terms.json')
      unclear_terms = File.file?(terms) ? JSON.parse(File.read(terms)) : []
      puts JSON.generate('is_error' => false,
                         'result' => JSON.generate('sentences' => [sentence], 'unclear_terms' => unclear_terms))
    RUBY
  end
end

# Sends fixed host output to the saved launcher using the publication's returned arguments.
module OpeningHostVerdictFixture
  private

  def walkthrough_host_verdict(opening)
    apply_host_verdict(opening, action: 'keeps')
  end

  def description_host_verdict(opening)
    terms = [{ term: 'that head', where: 'Why', plain_wording: 'that commit' }]
    apply_host_verdict(opening, action: 'now keeps', unclear_terms: terms)
  end

  def apply_host_verdict(opening, action:, **prose)
    sentence = { character: 'A pull request', reader_facing: true, character_can_act: true, action:,
                 object: 'its open decisions', hidden_actions: ['deciding'], internal_terms: [] }
    report = JSON.generate({ sentences: [sentence] }.merge(prose))
    output, error, status = Open3.capture3(*SHAKA_COMMAND, *opening.fetch('verdict_command'), stdin_data: report)
    assert_predicate status, :success?, error
    JSON.parse(output)
  end
end
