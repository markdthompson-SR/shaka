# frozen_string_literal: true

require_relative 'handoff_helper'
require 'shaka/stalls/command'

# PRs shaped like #1528: the agent's last edit at 08:15 UTC, then nothing from the agent for 18 hours
# while people and bots kept posting.
module StallsHelper
  LAST_EDIT = '2026-12-08T08:15:07Z'
  NOW = Time.utc(2026, 12, 9, 2, 15)
  RUNNING = HandoffFixtures::WIP.merge('stopped_because' => 'running',
                                       'unfinished_work' => 'Review repairs and base integration are local.',
                                       'state' => 'Verifying the review fixes in the same PR.')
  PULL = { number: 1528, wip: RUNNING, body: nil, edited: LAST_EDIT, editor: 'User', committed: '2026-12-07T23:09:18Z',
           checks: 'FAILURE', comments: [], cross_repository: false }.freeze

  private

  def scan(pulls, now: NOW, quiet_hours: 2, poster: nil, permissions: nil)
    activity = Shaka::Stalls::Activity.new(permissions:)
    Shaka::Stalls.new(now:, quiet_hours:, check_wait_hours: 6, activity:).call(pulls, poster:)
  end

  def numbers(result, field = 'number') = result.fetch('stalled').map { it[field] }

  def pull(**overrides)
    spec = PULL.merge(overrides)
    { 'number' => spec[:number], 'url' => "https://github.com/shakacode/shaka/pull/#{spec[:number]}",
      'isCrossRepository' => spec[:cross_repository], 'body' => spec[:body] || HandoffFixtures.description(spec[:wip]),
      'createdAt' => '2026-12-07T01:35:10Z', 'lastEditedAt' => spec[:edited],
      'editor' => { '__typename' => spec[:editor] },
      'commits' => { 'nodes' => [{ 'commit' => { 'committedDate' => spec[:committed],
                                                 'statusCheckRollup' => { 'state' => spec[:checks] } } }] },
      'comments' => { 'nodes' => spec[:comments] } }
  end

  def comment(body, created, login: 'justin808', association: 'OWNER', type: 'User')
    { 'body' => body, 'createdAt' => created, 'lastEditedAt' => nil, 'authorAssociation' => association,
      'author' => { '__typename' => type, 'login' => login } }
  end

  def marker = [alert_comment('Stalled.', '2026-12-08T12:00:00Z')]

  def posts(pulls, now: NOW)
    posted = []
    scan(pulls, now:, poster: ->(*args) { posted << args })
    posted
  end

  def alert_comment(text, created, **author)
    comment("#{Shaka::Stalls::ALERT_MARK}\n#{text}", created, **author).merge('viewerDidAuthor' => true)
  end
end
