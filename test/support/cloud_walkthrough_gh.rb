# frozen_string_literal: true

require 'json'

# Answers as a Claude Code cloud session does: GraphQL and `POST /markdown` are refused with HTTP 403,
# and REST works. GitHub stores `html` as the rendering of whatever review or note is written.
path = File.join(Dir.home, 'pull.json')
pull = JSON.parse(File.read(path))
raw = $stdin.read
request = raw.strip.empty? ? {} : JSON.parse(raw)
File.open(File.join(Dir.home, 'calls.jsonl'), 'a') { |log| log.puts(JSON.generate(ARGV + [request])) }

def refuse(message)
  warn message
  exit 1
end

refuse('HTTP 403: GitHub GraphQL is not available (https://api.github.com/graphql)') if ARGV.first == 'pr'
head = pull.fetch('head')
method = %w[POST DELETE PATCH].find { |name| ARGV.include?(name) } || 'GET'
full = ARGV.include?('Accept: application/vnd.github.full+json')
review = pull['review']
with_html = ->(item) { full ? item.merge('body_html' => pull.fetch('html')) : item }

result = case ARGV[1].to_s
         when 'graphql' then refuse('gh: GitHub GraphQL is not available (HTTP 403)')
         when 'markdown' then refuse('gh: This GitHub API path is not available (HTTP 403)')
         when 'user' then { 'login' => 'shaka-agent' }
         when 'repos/owner/repo/pulls/1'
           repo = { 'full_name' => 'owner/repo' }
           { 'number' => 1, 'state' => 'open', 'draft' => false, 'merged' => false, 'node_id' => 'PR_1',
             'html_url' => 'https://github.com/owner/repo/pull/1', 'user' => { 'login' => 'shaka-agent' },
             # `moved_head` names a commit the PR moves to once a review exists.
             'head' => { 'sha' => (review && pull['moved_head']) || head, 'repo' => repo },
             # `moved_base` names a base the PR is retargeted to once a review exists.
             'base' => { 'ref' => (review && pull['moved_base']) || 'main', 'repo' => repo },
             'labels' => [], 'changed_files' => 1, 'additions' => 1, 'deletions' => 0, 'commits' => 1 }
         when %r{/pulls/1/files} then [{ 'filename' => 'feature' }]
         when %r{/contents\?ref=} then [{ 'name' => 'feature', 'type' => 'file' }]
         when %r{/contents/feature\?ref=}
           { 'type' => 'file', 'encoding' => 'base64', 'content' => ['feature'].pack('m') }
         when %r{/check-runs}
           run = { 'name' => 'validate', 'status' => 'completed', 'conclusion' => 'success', 'head_sha' => head }
           { 'total_count' => 1, 'check_runs' => [run] }
         when %r{/status\?} then { 'sha' => head, 'total_count' => 0, 'statuses' => [] }
         when %r{/branches/main\z}
           { 'protected' => false }
         when %r{/rules/branches/} then []
         when %r{/reviews/7/events\z}
           refuse('gh: Server Error (HTTP 502)') if pull['submit_fails']
           review.merge!('state' => 'COMMENTED', 'submitted_at' => '2026-12-01T00:00:00Z')
         when %r{/reviews/7\z}
           if method == 'DELETE'
             refuse('gh: Server Error (HTTP 502)') if pull['delete_fails']
             pull['review'] = nil
             pull['deleted'] = true
           end
           with_html.call(review)
         when %r{/reviews}
           if method == 'POST'
             # GitHub allows one pending review per person.
             refuse('gh: Unprocessable Entity (HTTP 422)') if review&.fetch('state') == 'PENDING'
             pull['review'] = request.except('event').merge(
               'id' => 7, 'state' => request['event'] ? 'COMMENTED' : 'PENDING',
               'user' => { 'login' => 'shaka-agent' }
             )
           else
             [review].compact
           end
         else refuse("Unexpected request #{ARGV.inspect}")
         end
File.write(path, JSON.generate(pull))
puts JSON.generate(result)
