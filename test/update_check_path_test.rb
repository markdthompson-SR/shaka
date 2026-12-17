# frozen_string_literal: true

require_relative 'test_helper'
require 'fileutils'
require 'rbconfig'
require 'shaka/update_check'

# Which PATH entries the update check searches. The Windows check on pull requests runs this file too.
class UpdateCheckPathTest < Minitest::Test
  RUBY = File.basename(RbConfig.ruby)

  def test_entries_that_depend_on_the_starting_folder_are_never_searched
    with_planted_ruby do |directory|
      starting_folder_entries(directory).each { |entry| assert_equal 'ran', run_ruby_after(entry), entry.inspect }
    end
  end

  def test_an_absolute_entry_inside_the_checkout_is_never_searched
    with_planted_ruby do |directory|
      File.write(File.join(directory, '.git'), 'gitdir: /registered/worktree/metadata')

      assert_equal 'ran', run_ruby_after(File.join(directory, 'bin'))
    end
  end

  def test_the_installed_git_is_found
    assert_includes capture(folder_holding('git'), 'git', '--version'), 'git version'
  end

  def test_the_installed_gh_is_found
    skip 'gh is not installed' unless (folder = folder_holding('gh'))

    assert_includes capture(folder, 'gh', '--version'), 'gh version'
  end

  private

  # Starts in a folder whose bin holds a file named like Ruby that cannot run, so choosing it fails the test.
  def with_planted_ruby
    Dir.mktmpdir('shaka-update-path') do |created|
      directory = File.realpath(created)
      planted = File.join(directory, 'bin', RUBY)
      FileUtils.mkdir_p(File.dirname(planted))
      File.write(planted, 'planted')
      File.chmod(0o755, planted)
      Dir.chdir(directory) { yield directory }
    end
  end

  # Every spelling here reaches that bin. Windows adds one without a slash after the drive, and one without a drive.
  def starting_folder_entries(directory)
    return ['bin', './bin'] unless Gem.win_platform?

    ['bin', '.\\bin', "#{directory[0, 2]}bin", "#{directory[2..]}/bin"]
  end

  def run_ruby_after(entry)
    path = [entry, '', File.dirname(RbConfig.ruby)].join(File::PATH_SEPARATOR)
    capture(path, RUBY, '--disable-gems', '-e', 'print "ran"')
  end

  # PATH holds only what a test needs: listing every folder of a Windows runner's PATH can crash Ruby 3.4.6
  # (see test/windows_local_review_test.rb).
  def capture(path, *command)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    output, error, success = Shaka::UpdateCheck::Launch.capture(command, Dir.tmpdir)
    assert success, error
    output
  ensure
    ENV['PATH'] = original
  end

  def folder_holding(name)
    file = Gem.win_platform? ? "#{name}.exe" : name
    ENV.fetch('PATH').split(File::PATH_SEPARATOR).find { |folder| File.file?(File.join(folder, file)) }
  end
end
