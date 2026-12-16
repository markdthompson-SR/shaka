# frozen_string_literal: true

require_relative 'install_line_ending_support'

# A Git template and the files it or the account's config include decide which file the refusal names.
class InstallLineEndingTemplateTest < Minitest::Test
  include InstallLineEndingSupport

  # A value the new repository copies from the Git template outranks every user file, so the step names it.
  # Setting the template's value, not removing it, keeps an account-wide true from taking over on the rerun.
  def test_a_template_setting_points_at_the_template
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    add_setting(gitconfig, 'true')
    add_setting(File.join(template, 'config'), 'true')
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    output = assert_clone_refused(*install_release)
    assert_includes output, 'set core.autocrlf to input or false in config in your Git template'
    git('config', '--file', File.join(template, 'config'), '--replace-all', 'core.autocrlf', 'input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # A template file the template's config includes is copied too, and the step names that file.
  def test_a_template_file_the_template_config_includes_is_named
    template = template_with('config' => "[core]\n\tautocrlf = false\n[include]\n\tpath = conversion.gitconfig\n",
                             'conversion.gitconfig' => "[core]\n\tautocrlf = true\n")
    output = assert_clone_refused(*install_release)
    assert_includes output, 'in conversion.gitconfig in your Git template'
    git('config', '--file', File.join(template, 'conversion.gitconfig'), '--replace-all', 'core.autocrlf', 'input')
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # Git reports a relative include that climbs out of .git through .git itself; the refusal names the real file.
  def test_a_relative_template_include_outside_git_is_named
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    File.write(File.join(template, 'config'), "[include]\n\tpath = ../../shared.gitconfig\n")
    add_setting(File.join(@directory, 'shared.gitconfig'), 'true')
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    output = assert_clone_refused(*install_release)
    assert_includes output, "in #{File.realpath(File.join(@directory, 'shared.gitconfig'))}, then rerun"
    turn_off_named_file(output)
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # A file the template includes outlives the removed .git, so the refusal names it instead of the template.
  def test_a_file_the_template_includes_is_named
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    add_setting(conversion = File.join(@home, 'conversion.gitconfig'), 'true')
    File.write(File.join(template, 'config'), "[include]\n\tpath = #{conversion}\n")
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    turn_off_named_file(assert_clone_refused(*install_release))
    output, status = install_release
    assert_predicate status, :success?, output
  end

  # Git follows the symlink before .., so the named path must keep Git's spelling to reach the same file.
  def test_an_include_through_a_symlink_keeps_gits_path
    FileUtils.mkdir_p(File.join(@home, 'real', 'sub'))
    File.symlink(File.join(@home, 'real', 'sub'), File.join(@home, 'link'))
    add_setting(File.join(@home, 'real', 'conversion.gitconfig'), 'true')
    File.write(gitconfig, "[include]\n\tpath = #{File.join(@home, 'link', '..', 'conversion.gitconfig')}\n")
    turn_off_named_file(assert_clone_refused(*install_release))
    output, status = install_release
    assert_predicate status, :success?, output
  end

  private

  # A Git template directory holding these files, named by the fixture home's init.templateDir.
  def template_with(files)
    template = File.join(@home, 'template')
    FileUtils.mkdir_p(template)
    files.each { |name, text| File.write(File.join(template, name), text) }
    File.write(gitconfig, "[init]\n\ttemplateDir = #{template}\n", mode: 'a')
    template
  end
end
