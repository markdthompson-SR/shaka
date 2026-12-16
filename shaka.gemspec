# frozen_string_literal: true

require_relative 'skills/shaka/lib/shaka/version'

Gem::Specification.new do |spec|
  spec.name = 'shaka'
  spec.version = Shaka::VERSION
  spec.summary = 'Give your agent a task. Get a verified, explained pull request.'
  spec.description = 'Install the Shaka skill for your coding agent and run its pull request workflow. ' \
                     'Shaka helps your agent test changes, get an independent review, and explain the result.'
  spec.authors = ['ShakaCode']
  spec.license = 'MIT'
  spec.homepage = 'https://github.com/shakacode/shaka'
  spec.required_ruby_version = '>= 3.4'
  spec.metadata['source_code_uri'] = spec.homepage
  spec.metadata['rubygems_mfa_required'] = 'true'
  spec.metadata['documentation_uri'] = 'https://shaka.shakacode.com/docs/getting-started'
  spec.files = Dir['skills/mct/SKILL.md', 'skills/rct/SKILL.md', 'skills/mct-claude/SKILL.md',
                   'skills/rct-claude/SKILL.md', 'skills/mct-antigravity/SKILL.md',
                   'skills/rct-antigravity/SKILL.md', 'skills/mct-t3/SKILL.md', 'skills/rct-t3/SKILL.md',
                   'skills/shaka/SKILL.md', 'skills/shaka/THIRD_PARTY_NOTICES',
                   'skills/shaka/references/*.md', 'skills/shaka/references/*.html',
                   'skills/shaka/config/*.yml', 'skills/shaka/config/*.md', 'skills/shaka/lib/**/*.rb',
                   'skills/shaka/scripts/*', 'bin/install', 'exe/*', 'README.gem.md', 'CHANGELOG.md', 'LICENSE']
  spec.extra_rdoc_files = ['README.gem.md']
  spec.rdoc_options = %w[--main README.gem.md]
  spec.bindir = 'exe'
  spec.executables = %w[shaka shaka-install]
  spec.require_paths = ['skills/shaka/lib']
end
