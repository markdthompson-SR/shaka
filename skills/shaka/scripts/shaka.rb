# frozen_string_literal: true

require_relative '../lib/shaka/ruby_requirement'

require 'json'
require_relative '../lib/shaka/call_log'

Shaka::CallLog.start(ARGV.dup)

require_relative '../lib/shaka/configuration/git_memo'

Shaka::Configuration::GitMemo.enable

require_relative '../lib/shaka/startup_notice'

Shaka::StartupNotice.call(ARGV)

require_relative '../lib/shaka/subcommands'

if ARGV.empty?
  require_relative '../lib/shaka/welcome'
  exit Shaka::Welcome.run
end

if ARGV.first == 'pr' && ARGV[1] == 'watch'
  require_relative '../lib/shaka/pr_watch/command'
  ARGV.shift(2)
  exit Shaka::PrWatch::Command.run(ARGV)
end

if ARGV.first == 'pr' && ARGV[1] == 'stats'
  require_relative '../lib/shaka/pr_watch/stats_command'
  ARGV.shift(2)
  exit Shaka::PrWatch::StatsCommand.run(ARGV)
end

if ARGV.first == 'pr' && ARGV[1] == 'open'
  require_relative '../lib/shaka/pull_open'
  ARGV.shift(2)
  exit Shaka::PullOpen.run(ARGV)
end

if ARGV.first == 'repo' && ARGV[1] == 'view'
  require_relative '../lib/shaka/repo_view'
  ARGV.shift(2)
  exit Shaka::RepoView.run(ARGV)
end

if Shaka::Subcommands::TABLE.key?(ARGV.first)
  subcommand = Shaka::Subcommands::TABLE.fetch(ARGV.shift)
  exit subcommand.run.call(ARGV)
end

require 'optparse'
require_relative '../lib/shaka/github'
require_relative '../lib/shaka/github/pull_timeline'
require_relative '../lib/shaka/publication/timeline_steps'
require_relative '../lib/shaka/usage/agent_time_session'
require_relative '../lib/shaka/attention'
require_relative '../lib/shaka/ci_review_wait'
require_relative '../lib/shaka/configuration'
require_relative '../lib/shaka/configuration/feature_guard'
require_relative '../lib/shaka/configuration/personal_privacy'
require_relative '../lib/shaka/merge_handoff'
require_relative '../lib/shaka/merge_required_labels'
require_relative '../lib/shaka/task_qa'
require_relative '../lib/shaka/post_implementation/evidence'
require_relative '../lib/shaka/post_implementation/stale'
require_relative '../lib/shaka/handoff'
require_relative '../lib/shaka/hosts/codex_wake'
require_relative '../lib/shaka/hosts/codex_task_start'
require_relative '../lib/shaka/public_comments'
require_relative '../lib/shaka/closing_issues'
require_relative '../lib/shaka/decision_labels'
require_relative '../lib/shaka/publication/deployment_link'
require_relative '../lib/shaka/publication/checkpoint_recommendation'
require_relative '../lib/shaka/merge'
require_relative '../lib/shaka/merge_approval_label'
require_relative '../lib/shaka/merge_base_failures'
require_relative '../lib/shaka/merge_hold'
require_relative '../lib/shaka/merge_risk_gate'
require_relative '../lib/shaka/merge_limits'
require_relative '../lib/shaka/opening_publication'
require_relative '../lib/shaka/opening_prose'
require_relative '../lib/shaka/publication/squash_message'
require_relative '../lib/shaka/guidance'
require_relative '../lib/shaka/publication/publication'
require_relative '../lib/shaka/publication_settings'
require_relative '../lib/shaka/prose_limits'
require_relative '../lib/shaka/description_preflight'
require_relative '../lib/shaka/published_timing'
require_relative '../lib/shaka/publication/rendering_preview'
require_relative '../lib/shaka/repository_config/walkthrough_schema'
require_relative '../lib/shaka/review_focus'
require_relative '../lib/shaka/review_reply'
require_relative '../lib/shaka/reviewer_selection'
require_relative '../lib/shaka/local_review/path_guard'
require_relative '../lib/shaka/local_review/usage'
require_relative '../lib/shaka/task_start'
require_relative '../lib/shaka/status'
require_relative '../lib/shaka/trusted_config_source'
require_relative '../lib/shaka/ui_check/link'
require_relative '../lib/shaka/usage/publisher_attribution'
require_relative '../lib/shaka/usage/cursor_usage_refresh'
require_relative '../lib/shaka/walkthrough/code_links'
require_relative '../lib/shaka/walkthrough/notes'
require_relative '../lib/shaka/walkthrough/due'
require_relative '../lib/shaka/workflow_version'

COMMANDS = %w[pr comments description reply start resolve walkthrough merge attention squash-message
              handoff record-qa].freeze

def content(path)
  parsed = JSON.parse(File.read(path, encoding: 'UTF-8'))
  raise Shaka::Error, 'Content file must hold a JSON object.' unless parsed.is_a?(Hash)

  parsed
rescue JSON::ParserError => e
  raise Shaka::Error, "Content file is not valid JSON: #{e.message}"
end

# The human comment list is read from the `comments` result, never written into the content file.
def with_human_comments(described, path)
  if described.key?(Shaka::HumanComments::KEY)
    raise Shaka::Error, "#{Shaka::HumanComments::KEY} comes from --comments, not the content file."
  end

  path ? described.merge(Shaka::HumanComments::KEY => content(path)) : described
end

def merge_limits(options, seam)
  Shaka::MergeLimits.new(seam ? seam.merge.fetch('limits') : {}, confirmed_head: options[:confirmed_head])
end

# merge.auto_merge_max_risk limits what an agent may merge without a confirmed head to that risk level and
# below. Without trusted settings the packaged level and high-risk areas apply.
def auto_merge_gate(seam, checkpoint, confirmed_head)
  Shaka::MergeRiskGate.new(seam, checkpoint, confirmed_head:)
end

def require_merge_ref!(options)
  return if options[:ref].is_a?(String) && !options[:ref].strip.empty?

  raise Shaka::Error, 'merge requires --ref so policy comes from a trusted commit'
end

# Returns the merge policy seam and the hold labels that apply. Individual settings grant no policy, but their hold
# labels still stop a merge. A first-setup preview keeps Ask after adoption.
def merge_policy(options)
  root = options[:root] || Dir.pwd
  ref = options[:ref]
  seam, source, kind = Shaka::Configuration.resolve_source(root:, ref:)
  hold = Shaka::MergeHold.for_source(seam, kind)
  return [nil, hold] if kind == 'private/local'

  if options[:auto] && source[:first_setup]
    raise Shaka::Error, 'The first setup settings preview uses Ask. Use the Ask handoff to obtain a merge decision.'
  end

  [seam, hold]
end

# A preview can change the selected merge policy. Shaka still leaves a team's QA-named hold alone.
def qa_hold(hold, root:, ref:)
  return unless hold

  team = Shaka::MergeHold.new(Shaka::Configuration.team_hold_labels(root:, ref:))
  qa = Shaka::Attention::QA_LABEL
  team.label([qa]) ? Shaka::MergeHold.new(hold.labels | [qa]) : hold
end

# Whether Shaka manages awaiting-qa on this PR, read only when a label change needs to know.
def attention_qa(github, hold, root:, ref:)
  -> { Shaka::TaskQa.new(github).manages_attention?(hold: qa_hold(hold, root:, ref:)) }
end

def required_task_labels(github, root, ref, hold:)
  return unless Shaka::TaskQa.new(github).required?
  raise Shaka::Error, 'Pass --ref with the trusted default-branch commit for a task requiring QA.' if ref.to_s.empty?

  Shaka::MergeRequiredLabels.new(github, Shaka::TaskQa.approval_names(root:, ref:, hold:))
end

def description_qa_attention(github, root, ref, git:)
  return -> { false } unless git && ref

  managed = nil
  lambda do
    return managed unless managed.nil?

    seam, _source, kind = Shaka::Configuration.resolve_source(root:, ref:, candidate_commands: false)
    hold = Shaka::MergeHold.for_source(seam, kind)
    managed = Shaka::TaskQa.new(github).manages_attention?(hold: qa_hold(hold, root:, ref:))
  rescue Shaka::Error, SystemCallError
    managed = false
  end
end

# Reads effective limits through the opening check's guarded Git; unavailable settings are reported.
def description_prose_limits(root, ref)
  return [Shaka::ProseLimits.new, {}] unless ref

  limits = Shaka::OpeningPublication.with_safe_path(root:, select_gh: false) do |candidate_root|
    Shaka::ProseLimits.from_ref(root: candidate_root, ref:)
  end
  [limits, {}]
rescue Shaka::Error => e
  [Shaka::ProseLimits.new, { 'prose_limits' => "Default prose limits apply: #{e.message}" }]
end

# Returns the trusted PR evidence guide so the agent sees it at every publication. It is advisory:
# an unset guide adds nothing, and one that cannot be read is reported instead of refusing.
def description_pr_evidence(root, ref)
  return {} unless ref

  guide = Shaka::OpeningPublication.with_safe_path(root:, select_gh: false) do |candidate_root|
    Shaka::Guidance.new(name: 'pr_evidence', root: candidate_root, ref:).configured
  end
  guide ? { 'pr_evidence_guide' => guide } : {}
rescue Shaka::Error, SystemCallError => e
  { 'pr_evidence_guide' => "The PR evidence guide could not be read: #{e.message}" }
end

# The Git a description may run to read the helper's own commit, or nil when PATH offers
# only one that could load candidate code; the workflow version then shows no commit.
def vetted_git(candidate_root)
  Shaka::LocalReviewPathGuard.safe_executable(ENV.fetch('PATH'), 'git', candidate_root)
rescue Shaka::Error, SystemCallError
  nil
end

def publication_github(repository, number, github_cli, neutral)
  Shaka::GitHub.new(repository, number, runner: lambda do |argv, stdin_data:|
    Open3.capture3(github_cli, *argv.drop(1), stdin_data:, chdir: neutral)
  end)
end

def record_task_qa(repository, number, options)
  root = options[:root] || Dir.pwd
  current = Shaka::OpeningCheckout.root(Dir.pwd)
  if current && Shaka::OpeningCheckout.root(root) != current
    raise Shaka::Error, 'Run record-qa from the target checkout or from outside any checkout.'
  end

  Shaka::OpeningPublication.with_safe_path(root:, allow_directory: true) do |_root, gh, neutral|
    raise Shaka::Error, 'GitHub CLI is unavailable; install gh and authenticate.' unless gh

    github = publication_github(repository, number, gh, neutral)
    Shaka::TaskQa.new(github).record!(options[:head])
  end
end

# Returns the description body with the content and usage records it carried from the pull request.
def rendered_description(described, github, pull, workflow_version, options)
  root = options.fetch(:root)
  pull = with_timings_comment(pull, options[:timings], github)
  carried, usage_records = Shaka::UsageRecords.carry_from(described, pull)
  settings = publication_settings(root, pull, options, github)
  warned(settings.privacy)
  guard_description(github, carried, pull)
  timeline = description_timeline(options, carried, github, pull, settings)
  rendered = render_description(carried, workflow_version, pull, settings, timeline, options, github)
  guard_description(github, carried, pull)
  [rendered, carried, usage_records, settings.verdict&.key?('kept_line'), timeline]
end

# A description that links its timings comment carries the task start in that comment.
def published_timing(published, head, timeline, lookup_note, timings)
  Shaka::PublishedTiming.from_publication(published, head:, timeline:, lookup_note:, comment: timings.linked_text)
end

# Earlier updates' timings are carried in this account's timings comment, which is listed once for the whole update.
def with_timings_comment(pull, timings, github)
  body = timings&.lookup(github)&.fetch('body', nil)
  body ? pull.merge('shaka_timings_comment' => body) : pull
end

# These refusals run before the timings comment is edited, so a refused update leaves it alone, and again right
# before the write, as they did before the comment existed, so a label set meanwhile still refuses.
def guard_description(github, carried, pull)
  # An older preview renderer may recognize only the inner provider.
  Shaka::T3Code.check_wip!(carried['wip'], ENV)
  Shaka::DecisionLabels.guard(github, carried, pull['body'])
  Shaka::CheckpointRecommendation.require_decisions!(carried, pull, github.repository)
  Shaka::CheckpointRecommendation.refuse_decisions_under_merge!(carried, pull, github)
end

# Without results, the description still says which published review covers the head.
def publication_settings(root, pull, options, github)
  settings = Shaka::PublicationSettings.prepare(root:, ref: options[:ref], pull:, options:, github:)
                                       .with_missing_settings(root)
  return settings if settings.verdict

  settings.with_earlier_review(Shaka::EarlierReview.vetted_sentence(github, pull, root:))
end

def kept_notes(notes, evidence, recommendation)
  notes['evidence_kept'] = Shaka::VerificationLine::KEPT if evidence
  notes['recommendation_kept'] = Shaka::ProvenanceRecommendation.note(recommendation) if recommendation
  notes
end

def description_timeline(options, carried, github, pull, settings)
  timeline = Shaka::PullTimeline.with_decisions(options.fetch(:timeline), carried)
  timeline = Shaka::TimelineSteps.attach(timeline, github, pull)
  timeline = Shaka::TaskTiming.attach(timeline, carried, pull)
  timeline = Shaka::AgentTimeSession.for_preview(Shaka::AgentTimeSession.attach(timeline, pull),
                                                 options[:rendering_preview_root])
  Shaka::ReadyTime.attach(timeline, github, settings.ready_gate)
end

# Evidence is prepared first; a preview can only replace the rendering that follows it.
def render_description(carried, version, pull, settings, timeline, options, github) # rubocop:disable Metrics/ParameterLists
  pull = pull.merge('shaka_changed_files' => Shaka::FeaturePublication.files(github, pull))
  pull = pull.merge('shaka_review_focus' => Shaka::ReviewFocus.resolve(carried, github, pull))
  pull = pull.merge('shaka_risk' => described_risk(carried, github, pull, settings))
  # Inside the block, so a preview decides on the timings comment with the renderer that writes the body. The
  # description renders once before the comment is edited, so content the renderer refuses leaves the comment alone.
  Shaka::RenderingPreview.publish(options, pull, github) do
    render = ->(line) { Shaka::Publication.description(carried, version, pull, settings, line, environment: ENV) }
    unlinked = render.call(timeline)
    linked = options[:timings]&.prepare(github, carried, timeline, pull, settings.time_zone)
    linked ? render.call(linked) : unlinked
  end
end

# The risk level comes from this head's checkpoint and the trusted areas, as merge reads them. A description
# without a checkpoint shows no level, and a rated one without trusted settings applies Shaka's default areas.
def described_risk(carried, github, pull, settings)
  return unless carried['checkpoint'].is_a?(Hash)

  Shaka::PostImplementationPublishedRisk.assessment(settings.config, github, pull.dig('head', 'sha'),
                                                    Shaka::PostImplementationEvidence.new(github))
end

# Links and the recommendation come from GitHub evidence for the head, not from the agent.
def resolved_description(content, github, options)
  content = Shaka::LocalReviewUsage.attach(content, options[:review])
  content = Shaka::UiCheck::Link.resolve(Shaka::DeploymentLink.resolve(content, github), github)
  resolved = Shaka::CheckpointRecommendation.resolve(content, github)
  with_human_comments(resolved, options[:comments])
end

def description_input(content, github, pull, options)
  timeline = Shaka::PullTimeline.new(github).call
  timeline['fork'] = !Shaka::TimelineSteps.same_repository?(pull)
  Shaka::TaskTiming.attach_lifecycle(timeline, pull)
  timing_content, note = Shaka::CodexTaskStart.resolve(content, opened: timeline['opened'])
  [resolved_description(timing_content, github, options), note, timeline]
end

# The rendered review body and its inline notes; a prerendered body file carries no notes.
def walkthrough_parts(options, github)
  return [File.read(options.fetch(:body_file), encoding: 'UTF-8'), []] if options[:body_file]

  walkthrough, rendered = walkthrough_input(options, github.repository)
  body = Shaka::Walkthrough::CodeLinks.resolve(rendered, walkthrough, github)
  [body, Shaka::Walkthrough::Notes.resolve(walkthrough, github), walkthrough['summary']]
end

def walkthrough_input(options, repository)
  walkthrough = Shaka::PublisherAttribution.prepare(content(options.fetch(:content_file)))
  walkthrough = walkthrough.merge('head' => options.fetch(:head))
  [walkthrough, Shaka::Publication.walkthrough(walkthrough, repository)]
rescue Shaka::Error => e
  raise Shaka::Error, "#{e.message} See shaka walkthrough --help for the JSON format and example."
end

# The opening check runs after GitHub has the text, so its advice never blocks publication.
def opening_result(options, summary, prose: nil)
  Shaka::OpeningPublication.new(root: options[:root] || Dir.pwd, ref: options[:ref],
                                reviewer: options[:opening_reviewer], model: options[:opening_model],
                                effort: options[:opening_effort]).call(summary, prose:)
end

def described_opening(options, described)
  opening_result(options, described['summary'], prose: Shaka::OpeningProse.call(described))
end

# The user's privacy choice, after saying why a file Shaka could not read hides the path.
def warned(privacy)
  warn "shaka: #{privacy.warning}" if privacy.warning
  privacy
end

# The issue is as public as the repository, so the checkout path follows the same setting as WIP Details.
def start_redaction(options, repository, privacy)
  root = options[:root] || Dir.pwd
  current, = Shaka::PublicationSettings.current_settings(root:, ref: options[:ref], repository:, required: true)
  Shaka::PublicationSettings.new(current:, location_diagnostic: Shaka::PublicationSettings::UNAVAILABLE_SETTINGS,
                                 privacy:).path_redaction
end

# Only walkthrough adds its input contract; every other command shows just the shared options.
def help_flag(flags, command)
  flags.on('-h', '--help', 'Show usage') do
    flags.banner = usage_banner
    puts flags
    puts File.read(File.expand_path('../config/walkthrough-help.md', __dir__), encoding: 'UTF-8') if
      command == 'walkthrough'
    exit
  end
end

def usage_banner
  lines = ["shaka (#{COMMANDS.join('|')}) OWNER/REPO NUMBER [options]", 'shaka pr watch OWNER/REPO NUMBER [options]',
           'shaka pr stats OWNER/REPO NUMBER --ref SHA [--root DIR]',
           'shaka pr open OWNER/REPO --head BRANCH --base BRANCH --title TITLE [--draft]',
           'shaka repo view OWNER/REPO']
  lines += Shaka::Subcommands.usage_lines
  "Usage: #{lines.join("\n       ")}\n" \
    "Run a command with --help, after its operation when it takes one, for its options.\n" \
    "Options for the OWNER/REPO NUMBER commands:\n"
end

def merge_flags(flags, options)
  flags.on('--review-waiver REASON', 'Carry an authorized review waiver into merge or handoff') do |value|
    options[:review_waiver] = value
  end
  flags.on('--squash-message PATH', 'Squash commit title and body as JSON') { |path| options[:squash_message] = path }
  confirmation_flags(flags, options)
  auto_flags(flags, options)
  handoff_flags(flags, options)
end

def handoff_flags(flags, options)
  flags.on('--woken-by WHAT', 'For handoff: what will wake this session') { |value| options[:woken_by] = value }
  flags.on('--confirmed-merge-method METHOD', Shaka::HandoffMergeWait::MERGE_METHODS,
           'For REST handoff: merge method confirmed in GitHub') { |value| options[:confirmed_merge_method] = value }
  flags.on('--usage-gap REASON', 'For handoff: why no measured usage can be published') do |value|
    options[:usage_gap] = value
  end
  flags.on('--codex-wake PATH', 'For handoff: native Codex registration evidence as JSON') do |path|
    options[:codex_wake] = path
  end
end

def auto_flags(flags, options)
  flags.on('--auto', 'Merge under Auto: every head check but --base-failure ones must pass; label auto-merged') do
    options[:auto] = true
  end
  flags.on('--label-approval', "With --auto: a write-access maintainer's merge-approved label chose Auto") do
    options[:label_approval] = true
  end
  flags.on('--base-failure NAME', 'With --auto: a non-required check that fails on the base branch too') do |name|
    (options[:base_failures] ||= []) << name
  end
end

# Heads a user approved for merge although a gate would otherwise hand them back.
def confirmation_flags(flags, options)
  flags.on('--limits-confirmed-head SHA', 'Head confirmed past limits/risk') { |sha| options[:confirmed_head] = sha }
  flags.on('--empty-checks-confirmed-head SHA', 'Head the user told you to merge with no required checks') do |sha|
    options[:empty_checks_confirmed_head] = sha
  end
  flags.on('--adequacy-confirmed-head SHA', 'Head the user approved despite inadequate verification') do |sha|
    options[:adequacy_confirmed_head] = sha
  end
end

def opening_flags(flags, options)
  flags.on('--opening-reviewer ID', 'Configured provider/family, or CLI[/MODEL], for an opening check') do |value|
    options[:opening_reviewer] = value
  end
  flags.on('--opening-model MODEL', 'Model for the opening reviewer') { |value| options[:opening_model] = value }
  flags.on('--opening-effort LEVEL', 'Thinking effort for the opening reviewer') do |value|
    options[:opening_effort] = value
  end
end

def trust_flags(flags, options)
  flags.on('--root DIR', 'Repository root for trusted seam settings') { |value| options[:root] = value }
  flags.on('--ref REF', 'Trusted commit for seam settings') { |value| options[:ref] = value }
end

def settings_flags(flags, options)
  rendering_preview_flag(flags, options)
  flags.on('--base BRANCH', 'Base branch the change was validated against') { |value| options[:base] = value }
  %w[validation review].each do |kind|
    flags.on("--#{kind}-result PATH", 'Existing settings-bound result') { |path| (options[kind.to_sym] ||= []) << path }
  end
  flags.on('--comments PATH', 'For description: `comments` output to list') { |path| options[:comments] = path }
  flags.on('--publication-flow FLOW', Shaka::Configuration::FeatureGuard::FLOWS,
           'Separate setup/migration flow') do |flow|
    options[:publication_flow] = flow
  end
end

def rendering_preview_flag(flags, options)
  flags.on('--rendering-preview-root DIR', 'Preview reviewed Shaka description renderers') do |value|
    options[:rendering_preview_root] = value
  end
end

options = {}
invoked = ARGV.dup
parser = OptionParser.new do |flags|
  flags.on('--head SHA', 'Expected current PR head') { |value| options[:head] = value }
  flags.on('--content-file PATH', 'Publication content as JSON') { |value| options[:content_file] = value }
  flags.on('--body-file PATH', 'Rendered walkthrough Markdown; see walkthrough --help') { |v| options[:body_file] = v }
  flags.on('--key NAME', 'Stable reply key; reused instead of duplicating') { |value| options[:key] = value }
  flags.on('--comment ID', Integer, 'Root review comment for an inline-thread reply') do |value|
    options[:comment] = value
  end
  flags.on('--thread ID', 'Inline review thread to mark resolved') { |value| options[:thread] = value }
  flags.on('--walkthrough ID', 'Published COMMENT review ID') { |value| options[:walkthrough] = value }
  flags.on('--ci-review-wait MODE', Shaka::CiReviewWait::VALUES, 'CI reviews to await: none, one, all') do |value|
    options[:ci_review_wait] = value
  end
  merge_flags(flags, options)
  settings_flags(flags, options)
  trust_flags(flags, options)
  opening_flags(flags, options)
  flags.on('--qa-required', 'For handoff: confirm QA is recorded for this task') { options[:qa_required] = true }
  flags.on('--issue', 'Read issue comments instead of PR comments') { options[:issue_only] = true }
  flags.on('--merged', 'Read comments on a merged PR') { options[:merged] = true }
  flags.on('--state STATE', Shaka::Attention::STATES, "PR attention: #{Shaka::Attention::STATES.join(', ')}") do |value|
    options[:state] = value
  end
  help_flag(flags, invoked.first)
end

begin
  parser.parse!(ARGV)
  command, repository, number = ARGV
  unless ARGV.length == 3 && COMMANDS.include?(command)
    parser.banner = usage_banner
    raise OptionParser::InvalidArgument, parser.to_s
  end
  raise OptionParser::InvalidArgument, '--issue is only for comments' if options[:issue_only] && command != 'comments'
  raise OptionParser::InvalidArgument, '--merged is only for comments' if options[:merged] && command != 'comments'

  Shaka::CallLog.tag(repository:, number:, head: options[:head])

  if command == 'merge'
    options.fetch(:head)
    require_merge_ref!(options)
  end
  if options[:qa_required] && (command != 'handoff' || options[:head].to_s.empty?)
    raise OptionParser::InvalidArgument, '--qa-required is only for handoff with --head'
  end
  if options[:confirmed_merge_method] && (command != 'handoff' || options.values_at(:head, :base).any?(&:nil?))
    raise OptionParser::InvalidArgument, '--confirmed-merge-method is only for handoff with --head and --base'
  end

  attention_handoff = command == 'attention' && %w[merge qa].include?(options[:state])
  if options[:review_waiver] && !(%w[merge handoff].include?(command) || attention_handoff)
    raise OptionParser::InvalidArgument, '--review-waiver is only for merge, handoff and attention --state merge or qa'
  end
  if options[:review_waiver] && command == 'handoff' && options[:head].to_s.empty?
    raise OptionParser::InvalidArgument, 'handoff --review-waiver requires --head'
  end
  if options[:empty_checks_confirmed_head] && command != 'merge'
    raise OptionParser::InvalidArgument, '--empty-checks-confirmed-head is only for merge'
  end
  if options[:squash_message] && command != 'merge'
    raise OptionParser::InvalidArgument, '--squash-message is only for merge'
  end
  if options[:adequacy_confirmed_head] && command != 'merge'
    raise OptionParser::InvalidArgument, '--adequacy-confirmed-head is only for merge'
  end
  raise OptionParser::InvalidArgument, '--auto is only for merge' if options[:auto] && command != 'merge'
  if options[:label_approval] && !options[:auto]
    raise OptionParser::InvalidArgument, '--label-approval is only for merge --auto'
  end
  if options[:base_failures] && !options[:auto]
    raise OptionParser::InvalidArgument, '--base-failure is only for merge --auto'
  end
  if options[:auto] && options.values_at(:confirmed_head, :empty_checks_confirmed_head, :adequacy_confirmed_head).any?
    raise OptionParser::InvalidArgument, '--auto refuses user confirmations: a confirmed head is an Ask merge'
  end
  raise Shaka::Error, '--thread is only for resolve.' if options[:thread] && command != 'resolve'
  raise Shaka::Error, '--woken-by is only for handoff.' if options[:woken_by] && command != 'handoff'
  raise Shaka::Error, '--usage-gap is only for handoff.' if options[:usage_gap] && command != 'handoff'
  raise Shaka::Error, '--comments is only for description.' if options[:comments] && command != 'description'
  if options[:rendering_preview_root] && command != 'description'
    raise Shaka::Error, '--rendering-preview-root is only for description.'
  end
  if command == 'handoff' && options[:ref].to_s.strip.empty?
    raise Shaka::Error, 'handoff requires --ref so seam-required checks come from a trusted commit.'
  end
  if command == 'attention' && options[:state] == 'qa' && options[:ref].to_s.strip.empty?
    raise Shaka::Error, 'attention --state qa requires --ref to read the required labels.'
  end
  if command == 'start' && options[:ref].to_s.strip.empty?
    raise Shaka::Error, 'start requires --ref so the checkout-path setting comes from a trusted commit.'
  end
  if command == 'squash-message' && options[:ref].to_s.strip.empty?
    raise Shaka::Error, 'squash-message requires --ref so checkpoint opt-outs come from a trusted commit.'
  end
  raise Shaka::Error, 'resolve requires --thread THREAD_ID.' if command == 'resolve' && options[:thread].to_s.empty?
  if options[:opening_reviewer] && !%w[description walkthrough].include?(command)
    raise Shaka::Error, '--opening-reviewer is only for description and walkthrough.'
  end
  if options[:opening_model] && !options[:opening_reviewer]
    raise Shaka::Error, '--opening-model requires --opening-reviewer.'
  end

  if options[:opening_effort] && !options[:opening_reviewer]
    raise Shaka::Error, '--opening-effort requires --opening-reviewer.'
  end

  Shaka::OpeningPublication.reviewer_family(options[:opening_reviewer]) if options[:opening_reviewer]

  raise Shaka::Error, '--codex-wake is only for handoff.' if options[:codex_wake] && command != 'handoff'

  native_wake = Shaka::CodexWake.check(options, repository, number) if command == 'handoff'

  github = Shaka::GitHub.new(repository, number)
  if %w[pr walkthrough handoff squash-message attention].include?(command) && options[:ref]
    root = options[:root] || Dir.pwd
    ref = options[:ref]
    seam, _source, kind = Shaka::Configuration.resolve_source(root:, ref:)
    hold = Shaka::MergeHold.for_source(seam, kind)
  elsif command == 'merge'
    seam, hold = merge_policy(options)
  end
  seam_required_checks = seam.merge['required_checks'] if seam&.sha
  if command == 'merge' && !options[:squash_message]
    raise Shaka::Error, 'merge requires --squash-message with the commit title and body.'
  end

  checkpoint = { enabled: !seam&.sha || seam.review.dig('post_implementation', 'enabled') != false }
  merge_wait = { required: (seam.review['required'] if seam&.sha), root: options[:root] || Dir.pwd }
  # Private trial settings carry no trusted commit, so they cannot relax a walkthrough gate either.
  walkthrough_publish = Shaka::RepositoryConfig::WalkthroughSchema.gate((seam if seam&.sha))
  if %w[merge squash-message].include?(command)
    head = options.fetch(:head)
    Shaka::PostImplementationEvidence.new(github, **checkpoint).call(head)
  end
  task_labels = -> { required_task_labels(github, options[:root] || Dir.pwd, options[:ref], hold:) }

  result = case command
           when 'pr' then Shaka::Status.new(github, seam_required_checks:, rest_fallback: true, base_checks: true).call
           when 'comments'
             issue_only = options.fetch(:issue_only, false)
             raise OptionParser::InvalidArgument, '--head does not apply to issues' if issue_only && options[:head]

             Shaka::PublicComments::Reader.new(github).call(issue_only:,
                                                            expected_head: issue_only ? nil : options[:head],
                                                            merged: options.fetch(:merged, false))
           when 'description'
             root = options[:root] || Dir.pwd
             supplied = content(options.fetch(:content_file))
             description_content = Shaka::DescriptionPreflight.new(supplied).call
             prose, prose_note = description_prose_limits(root, options[:ref])
             notes = prose_note.merge(description_pr_evidence(root, options[:ref]))
             timings = Shaka::TimingsComment::Run.new(preview: !options[:rendering_preview_root].nil?)
             described = nil
             writer = -> { described && Shaka::PublicationText.identity(described['identity']) }
             Shaka::OpeningPublication.with_safe_path(root:) do |candidate_root, gh, neutral|
               raise Shaka::Error, 'GitHub CLI is unavailable; install gh and authenticate.' unless gh

               git = vetted_git(candidate_root)
               workflow_version = Shaka::WorkflowVersion.current(git:)

               github = publication_github(repository, number, gh, neutral)
               manage_qa = description_qa_attention(github, candidate_root, options[:ref], git:)
               described = lookup_note = usage_records = carried = kept = timeline = head = recommendation = nil
               published = timings.publish(github, prose:, deferred: true, writer:,
                                                   supplied: -> { described }) do |pull|
                 described, lookup_note, timeline = description_input(description_content, github, pull, options)
                 rendered, carried, usage_records, kept, timeline = rendered_description(
                   described, github, pull, workflow_version, options.merge(root:, timeline:, timings:)
                 )
                 head = pull.dig('head', 'sha')
                 recommendation = Shaka::ProvenanceRecommendation.resolve(pull, described['provenance']).kept
                 rendered
               end
               attention = timings.after_labels(published) { Shaka::DecisionLabels.sync(github, carried, manage_qa:) }
               opening = described_opening(options.merge(root:), described)
               refresh = Shaka::CursorUsageRefresh.bind(repository, number, carried['usage']) if carried.is_a?(Hash)
               notes = kept_notes(notes.merge(Shaka::ClosingIssues.note(described, github)), kept, recommendation)
               published.merge('opening' => opening, 'usage_records' => usage_records).merge(notes).tap do |result|
                 result['attention'] = attention if attention
                 result['stale_checkpoint'] = Shaka::PostImplementationStale.new(github).call
                 result['cursor_usage_refresh'] = refresh if refresh
               end.merge('timing' => published_timing(published, head, timeline, lookup_note, timings))
             end
           when 'reply'
             # A review lookup contacts GitHub, so a missing key fails before that lookup.
             key = options.fetch(:key)
             attributed = Shaka::PublisherAttribution.prepare(content(options.fetch(:content_file)))
             publisher_note = attributed.delete('publisher_note')
             github.reply(body: Shaka::ReviewReply.compose(attributed, github, publisher_note:),
                          key: key, comment: options[:comment])
           when 'start'
             started = Shaka::PublisherAttribution.prepare(content(options.fetch(:content_file)))
             privacy = warned(Shaka::Configuration::PersonalPrivacy.load)
             body = Shaka::TaskStart.compose(started, path_redaction: start_redaction(options, repository, privacy),
                                                      environment: ENV)
             github.start_comment(body:, key: Shaka::TaskStart.key(started))
           when 'resolve'
             github.resolve_thread(options.fetch(:thread))
           when 'walkthrough'
             body, notes, summary = walkthrough_parts(options, github)
             github.walkthrough(head: options.fetch(:head), body:, notes:, seam_required_checks:,
                                prose: Shaka::ProseLimits.from_ref(root: options[:root] || Dir.pwd, ref: options[:ref]))
                   .merge('opening' => opening_result(options, summary))
           when 'merge'
             head = options.fetch(:head)
             review = { required: seam&.review&.fetch('required'), waiver: options[:review_waiver],
                        root: options[:root] || Dir.pwd,
                        checkpoint: Shaka::PostImplementationEvidence.new(github, **checkpoint),
                        adequacy_confirmed_head: options[:adequacy_confirmed_head] }
             squash_message = options[:squash_message] &&
                              Shaka::SquashMessage.for(github, content(options[:squash_message]))
             merge = Shaka::Merge.new(github, ci_review_wait: options[:ci_review_wait],
                                              seam_wait: seam&.review&.fetch('ci_review_wait'), review:,
                                              seam_required_checks:)
             merge.empty_checks_confirmed_head = options[:empty_checks_confirmed_head]
             merge.auto = options[:auto]
             merge.base_failures = options[:base_failures] &&
                                   Shaka::MergeBaseFailures.new(github, options[:base_failures])
             merge.walkthrough_due = Shaka::WalkthroughDue.new(github, publish: walkthrough_publish)
             merge.risk_gate = auto_merge_gate(seam, review.fetch(:checkpoint), options[:confirmed_head])
             merge.hold = hold
             merge.required_label_policy = task_labels
             merge.label_approval = options[:label_approval] && Shaka::MergeApprovalLabel.new(github)
             merge.attention = Shaka::Attention.new(
               github, manage_qa: attention_qa(github, hold, root: options[:root] || Dir.pwd, ref: options[:ref]), hold:
             )
             merge.call(head:, base: options.fetch(:base), walkthrough: options[:walkthrough],
                        limits: merge_limits(options, seam), squash_message:)
           when 'attention'
             state = options.fetch(:state)
             if attention_handoff
               review = merge_wait.merge(waiver: options[:review_waiver])
               Shaka::MergeHandoff.new(github, seam_required_checks:, review:, required_label_policy: task_labels,
                                               hold:)
                                  .call(qa_only: state == 'qa', head: options[:head])
             else
               # Leaving the merge wait means the PR changes; a checkpoint for an older head must not look ready.
               attention = Shaka::Attention.new(github, manage_qa: attention_qa(github, hold, root:, ref:), hold:)
               labels = attention.call(state:)
               labels.merge('stale_checkpoint' => Shaka::PostImplementationStale.new(github).call)
             end
           when 'squash-message'
             message = Shaka::SquashMessage.for(github, content(options.fetch(:content_file)))
             github.squash_comment(head: options.fetch(:head), message:).merge(message.reference_check)
           when 'record-qa' then record_task_qa(repository, number, options)
           when 'handoff'
             Shaka::Handoff.new(github, seam_required_checks:, post_implementation: checkpoint,
                                        review: merge_wait.merge(waiver: options[:review_waiver]), walkthrough_publish:)
                           .tap do |handoff|
                             handoff.hold = hold
                             handoff.required_label_policy = task_labels
                             handoff.qa_expected = options[:qa_required]
                             handoff.usage_gap = options[:usage_gap]
                             if options[:confirmed_merge_method]
                               handoff.merge_method_confirmation = options.slice(:head, :base, :confirmed_merge_method)
                             end
                           end
                           .call(head: options[:head], woken_by: options[:woken_by])
           end
  if native_wake
    result['codexWake'] = { 'registrationId' => native_wake, 'registrationEvidence' => 'checked',
                            'liveResumption' => 'UNVERIFIED' }
  end
  puts JSON.pretty_generate(result)
  exit Shaka::Handoff.exit_status(result) if command == 'handoff'
rescue OptionParser::ParseError, KeyError, SystemCallError, Shaka::Error => e
  warn "shaka: #{e.message}"
  exit 1
end
