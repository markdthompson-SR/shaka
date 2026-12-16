# frozen_string_literal: true

require 'securerandom'

module Shaka
  # Posts a comment with files attached, such as a UI check's captures.
  #
  # Workaround: GitHub's attachment upload endpoint refuses GitHub App installation tokens
  # (cli/cli#14309), so `gh --attach` cannot work for an agent acting as an App bot. Until GitHub
  # accepts those tokens, the files for one are committed to the repository under a ref outside
  # refs/heads, so no branch or pull request changes, and the body links each file at that commit.
  # GitHub renders those links for anyone who can read the repository. Once uploads accept
  # installation tokens, delete this path and let every token use `--attach`.
  module CommentAttachments
    LIMIT = 65_536 # GitHub's limit on a comment body, in characters.
    REF = 'refs/shaka/ui-checks'
    FOLDER = 'ui-check' # The committed captures' folder, which tells their links from other file links.
    IMAGE = /\.(?:png|jpe?g|gif|webp|svg)\z/i
    UPLOAD_REFUSED = 'attaching files requires write access' # gh's report of GitHub's refusal, as of gh 2.105.

    # gh uploads each "PATH#ALT TEXT" attachment, rewriting a body reference to the file;
    # the REST API alone cannot upload images. gh uploads before it creates the comment, so a refused
    # upload posts nothing; only then, and only for an installation token, are the captures committed
    # and linked instead. Once GitHub accepts those uploads, --attach succeeds and this path goes idle.
    def post_comment(body, attachments: [])
      argv = %W[gh pr comment #{@number} --repo #{@repository} --body-file -]
      return capture(argv, input: publishable(body)) if attachments.empty?

      stdout, stderr, status = attach(argv, attachments, body)
      return utf8(stdout) if status.exitstatus.zero?
      unless stderr.include?(UPLOAD_REFUSED) && installation_token?
        raise Error.from_gh("gh pr comment failed (exit #{status.exitstatus}): #{stderr.strip}", stderr)
      end

      capture(argv, input: committed_body(body, attachments))
    end

    private

    # Run directly, not through capture, because only gh's own words tell a refused upload from
    # any other failure, after which nothing may be written.
    def attach(argv, attachments, body)
      @runner.call(argv + attachments.flat_map { |attachment| ['--attach', attachment] }, stdin_data: publishable(body))
    rescue Errno::ENOENT
      raise Error, 'GitHub CLI is unavailable; install gh and authenticate.'
    end

    # GitHub answers this listing only for an installation token, so the token itself is never read.
    # Any other answer leaves the upload's own error to explain the failure.
    def installation_token?
      api('installation/repositories')
      true
    rescue Error
      false
    end

    def committed_body(body, attachments)
      captures = attachments.each_with_index.map { |attachment, index| capture_file(attachment, index) }
      check_committable(body, captures)
      commit = capture_commit(captures)
      git_write { git_data('refs', ref: "#{REF}/#{@number}/#{commit}", sha: commit, key: 'ref') }
      publishable(link_captures(body, captures, commit))
    end

    # Everything is checked before any write. A commit SHA is always 40 characters, so a placeholder
    # measures the linked body.
    def check_committable(body, captures)
      placed = captures.find { |capture| !capture[:path].match?(IMAGE) && body.include?("](#{capture[:path]})") }
      raise Error, "Leave the recording #{placed[:path]} out of the body; it is appended as a link." if placed

      length = publishable(link_captures(body, captures, '0' * 40)).length
      return if length <= LIMIT

      raise Error,
            "The comment with its captures linked would be #{length} characters, over GitHub's limit of #{LIMIT}."
    end

    # Mirrors gh's --attach: a body reference to a capture's path becomes its link, and a capture
    # the body does not reference is appended with its alt text. GitHub plays only uploaded videos
    # inline, so an appended recording is a link to its file; leave recordings unplaced.
    def link_captures(body, captures, commit)
      captures.reduce(body) do |text, capture|
        url = "https://github.com/#{@repository}/blob/#{commit}/#{capture[:name]}?raw=true"
        reference = "](#{capture[:path]})"
        next text.gsub(reference, "](#{url})") if text.include?(reference)

        "#{text}\n#{'!' if capture[:path].match?(IMAGE)}[#{escaped(capture[:alt])}](#{url})\n"
      end
    end

    # A label goes into Markdown as one line of text, so it can neither end the link nor hold an HTML
    # comment, such as a UI check's own markers.
    def escaped(label)
      label.gsub(/[\[\]\\]/) { |char| "\\#{char}" }.gsub('<', '&lt;').gsub(/\s*[\r\n]+\s*/, ' ')
    end

    def capture_file(attachment, index)
      path, alt = attachment.split('#', 2)
      { path:, alt: alt || File.basename(path), name: "#{FOLDER}/#{index}-#{File.basename(path).gsub(/[^\w.-]/, '-')}" }
    end

    # The message is unique, so two checks with the same captures never contend for one ref.
    def capture_commit(captures)
      git_write do
        tree = captures.map do |capture|
          content = [File.binread(capture[:path])].pack('m0')
          { path: capture[:name], mode: '100644', type: 'blob', sha: git_data('blobs', content:, encoding: 'base64') }
        end
        message = "UI captures for pull request ##{@number} (#{SecureRandom.hex(4)})"
        git_data('commits', message:, tree: git_data('trees', tree:), parents: [])
      end
    end

    def git_data(kind, key: 'sha', **fields)
      api("repos/#{@repository}/git/#{kind}", method: 'POST', fields:).fetch(key)
    end

    # GitHub answers a missing permission with 403, or with 404 where it hides the repository.
    def git_write
      yield
    rescue Error => e
      raise unless [403, 404].include?(e.http_status)

      raise Error, "Committing the captures under #{REF} failed; the GitHub App needs the Contents: write " \
                   "permission on #{@repository}. #{e.message}"
    end
  end
end
