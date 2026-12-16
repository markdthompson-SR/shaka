# frozen_string_literal: true

module Shaka
  class GitHub
    # Writes ask `gh api --include` for the response headers, because a 403 names the permission
    # it wanted only in X-Accepted-GitHub-Permissions, such as `issues=write; pull_requests=write`.
    module IncludedResponse
      FLAG = '--include'
      GRANT = /[a-z_]+=[a-z]+/i
      PERMISSIONS = /^x-accepted-github-permissions:[ \t]*(#{GRANT}(?:[ \t]*[;,][ \t]*#{GRANT})*)[ \t]*\r?$/i

      # GraphQL is a POST that reads, and it reports errors in the body, not in headers.
      def self.flags(method, path) = method == 'GET' || path == 'graphql' ? [] : [FLAG]

      # Names the failed command without its body or stderr, adding the permissions a 403 asked for.
      def self.failure(argv, exitstatus, output)
        detail = argv[1] == 'api' ? argv.drop(2).find { |arg| !arg.start_with?('-') } : argv[2]
        "gh #{argv[1]} #{detail} failed (exit #{exitstatus}).#{permission_note(output)}"
      end

      # Only output that opens with a status line carries headers; anything else is the body alone.
      def self.body(output)
        output.start_with?('HTTP/') ? output.split(/\r?\n\r?\n/, 2)[1].to_s : output
      end

      def self.permission_note(output)
        output = output.to_s.b
        headers = output.start_with?('HTTP/') ? output.split(/\r?\n\r?\n/, 2).first : ''
        accepted = headers[PERMISSIONS, 1]
        accepted ? " GitHub accepts these token permissions for this write: #{accepted}." : ''
      end
    end
  end
end
