# frozen_string_literal: true

require_relative 'install_line_ending_support'

# Outside Windows the installer's clone keeps the user's Git settings, so core.autocrlf=true would check the
# helper launcher out with a carriage return. The installer refuses before its checkout writes files and names
# the file Git read the setting from; turning it off there lets the rerun succeed.
class InstallLineEndingRefusalTest < Minitest::Test
  include InstallLineEndingSupport

  def test_a_branch_install_is_refused_until_the_named_file_turns_it_off
    add_setting(gitconfig, 'true')
    install = ['--directory', @installed, '--repository', @remote, '--skills-dir', @skills_dir]
    turn_off_named_file(assert_clone_refused(*invoke(*install)))
    output, status = invoke(*install)
    assert_predicate status, :success?, output
  end

  # The included file that set the value is the one named, not the file that includes it.
  def test_a_release_install_names_the_included_file_that_wins
    add_setting(gitconfig, 'false')
    File.write(gitconfig, "[include]\n\tpath = conversion.gitconfig\n", mode: 'a')
    add_setting(File.join(@home, 'conversion.gitconfig'), 'yes')
    output = assert_clone_refused(*install_release)
    turn_off_named_file(output)
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # The setting is read inside the new repository, where an include for that repository applies.
  def test_an_include_for_the_new_repository_is_read_and_cleared
    add_setting(gitconfig, 'false')
    repository = File.join(File.realpath(@directory), 'released/')
    File.write(gitconfig, "[includeIf \"gitdir:#{repository}\"]\n\tpath = conversion.gitconfig\n", mode: 'a')
    File.write(File.join(@home, 'conversion.gitconfig'), "[core]\n\tautocrlf = false\n\tautocrlf = true\n")
    turn_off_named_file(assert_clone_refused(*install_release))
    output, status = install_release
    assert_predicate status, :success?, output
  end

  def test_input_converts_only_on_commit_and_installs
    add_setting(gitconfig, 'input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # The update reads the checkout's own settings, as its merge does.
  def test_an_update_is_refused_until_the_checkout_turns_conversion_off
    official_install
    installed = git('-C', @root, 'rev-parse', 'HEAD').strip
    push_new_commit
    add_setting(gitconfig, 'true')
    output = refused_update
    assert_equal installed, git('-C', @root, 'rev-parse', 'HEAD').strip
    turn_off_named_file(output)
    output, status = invoke('--update')
    assert_predicate status, :success?, output
  end
end
