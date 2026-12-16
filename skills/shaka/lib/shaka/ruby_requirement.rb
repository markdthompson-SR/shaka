# frozen_string_literal: true

# Loading this file checks the running Ruby, so an older Ruby stops with a fix before it
# parses code written for Ruby 3.4. Keep it parseable by any Ruby. The launcher preloads
# it with -r, and a symlinked skill path can load it twice, so a second load does nothing.
return if defined?(Shaka::RubyRequirement)

module Shaka
  # Names the Ruby Shaka needs and stops an older one.
  module RubyRequirement
    MINIMUM = '3.4'
    GUIDE = 'https://github.com/shakacode/shaka/blob/main/docs/getting-started.md#1-install-shaka'
    # The package around this skill: an installed one has its record, and a source checkout has
    # Shaka's bin/install. A copy inside another project may sit beside that project's bin/install.
    PACKAGE = File.expand_path('../../../..', __dir__)
    RECORDS = ['.shaka-install.json', '.git/shaka-install.json'].freeze

    # Stands for the Ruby the person installs; nothing here can know where it will live.
    RUBY = '/path/to/ruby-3.4/bin/ruby'
    WINDOWS = RUBY_PLATFORM =~ /mswin|mingw/

    def self.check!(version = RUBY_VERSION)
      return if (version.split('.').map(&:to_i) <=> MINIMUM.split('.').map(&:to_i)) >= 0

      advice = begin
        installer = installer_path
        installer ? rerun(installer) : remedy
      rescue StandardError
        "Install Ruby #{MINIMUM} with a version manager such as mise or rbenv, then rerun with it."
      end
      # Kernel#warn is silent under -W0, and this message is the only guidance an old Ruby gets.
      $stderr.write "Shaka needs Ruby #{MINIMUM} or newer; this Ruby is #{version}. #{advice}\n"
      exit 1
    end

    # The installers start with `#!/usr/bin/env ruby`, so PATH chose this Ruby and SHAKA_RUBY,
    # which only the helper's launcher reads, cannot help. The path stays as invoked, because
    # bin/install tells a checkout from its links by that path, unless collapsing `..` after a
    # symlink would name another file.
    def self.installer_path
      invoked = File.realpath($PROGRAM_NAME)
      installers = ['bin/install', 'exe/shaka-install'].map { |path| File.join(PACKAGE, path) }
      return unless installers.include?(invoked)

      shown = File.expand_path($PROGRAM_NAME)
      File.exist?(shown) && File.realpath(shown) == invoked ? shown : invoked
    rescue SystemCallError
      nil
    end

    def self.rerun(installer)
      require 'shellwords'
      start = "If Ruby #{MINIMUM} is installed under $HOME, a terminal sandbox may be blocking it; " \
              "retry outside the sandbox, or install Ruby #{MINIMUM} with a version manager such as mise or rbenv, " \
              "then rerun the installer with it, replacing #{RUBY} with that Ruby's path"
      return "#{start}: #{Shellwords.join([RUBY, installer, *ARGV])}" if !WINDOWS && ARGV.all? { |word| plain?(word) }

      start += ' and adding your original arguments' unless ARGV.empty?
      WINDOWS ? windows_rerun(installer, start) : "#{start}: #{RUBY} #{Shellwords.escape(installer)}"
    end

    # PowerShell and Git Bash read single quotes alike only for plain path text: PowerShell also
    # ends a quote at typographic apostrophes.
    def self.windows_rerun(installer, start)
      return "#{start}: #{RUBY} '#{installer}'" if installer.valid_encoding? && installer =~ %r{\A[\w.\\/: ()-]*\z}

      "Install Ruby #{MINIMUM} with a version manager such as mise or rbenv, then run the installer at " \
        "#{installer} with it and your original arguments."
    end

    # Arguments are repeated only when each is plain option, path, or name text. Refusals are
    # pasted into PRs, and a URL, which needs a colon, can carry a secret, so anything else is left
    # for the reader to add. Leaving one out only costs retyping.
    def self.plain?(word)
      word.valid_encoding? && word =~ %r{\A[\w./ ,=+~-]*\z}
    end

    def self.installed?
      return true if RECORDS.any? { |path| File.exist?(File.join(PACKAGE, path)) }

      installer = File.join(PACKAGE, 'bin/install')
      File.file?(installer) && File.read(installer).include?('skills/shaka/lib/shaka')
    rescue SystemCallError
      false
    end

    # A skill copied without the installer has no installer to rerun, and its launcher used PATH.
    def self.remedy
      if installed?
        return "Install Ruby #{MINIMUM} with a version manager such as mise or rbenv, then rerun bin/install " \
               "with it, or set SHAKA_RUBY to a Ruby #{MINIMUM} interpreter. If Ruby #{MINIMUM} is installed " \
               'under $HOME, a terminal sandbox may be blocking it; run outside the sandbox or allow that path.'
      end

      'This copy of Shaka was not set up by its installer, so it ran the first ruby on PATH, which the ' \
        "current project or system selects. Install Shaka with the official installer (#{GUIDE}), " \
        "which records its own Ruby, or set SHAKA_RUBY to a Ruby #{MINIMUM} interpreter. For a copy made by " \
        '`npx skills add`, export SHAKA_RUBY where your coding agent inherits it, such as your shell profile.'
    end
  end
end

Shaka::RubyRequirement.check!
