# frozen_string_literal: true

require_relative 'doctor_companion_skills_support'

# Links across Antigravity's two personal skill folders that resolve to one directory count
# once; plugin aliases and distinct skill directories still report as duplicates.
class DoctorAntigravityDedupTest < Minitest::Test
  include CompanionSkillsSupport

  HEALTHY = '[HEALTHY] Companion skills — no duplicate names or broken links'

  def test_links_to_one_skill_folder_count_once
    skill('shared/shaka')
    link('shared/shaka', '.gemini/config/skills/shaka')
    link('shared/shaka', '.agents/skills/shaka')
    assert_includes report, "#{HEALTHY} in 2 skill folder(s)"
  end

  def test_a_personal_link_to_an_enabled_plugin_skill_still_warns
    antigravity_plugin('shaka', skills: %w[shaka])
    link('.gemini/config/plugins/shaka/skills/shaka', '.agents/skills/shaka')
    assert_includes report, 'Antigravity loads 1 skill name(s) twice: shaka (~/.agents/skills, shaka plugin)'
  end

  def test_a_distinct_copy_beside_linked_copies_is_reported
    skill('shared/review')
    link('shared/review', '.gemini/config/skills/review')
    link('shared/review', '.agents/skills/review')
    antigravity_plugin('pack', skills: %w[review])
    broken_link('.agents/skills/gone')
    text = report
    assert_includes text, 'Antigravity loads 1 skill name(s) twice: review (~/.gemini/config/skills, pack plugin)'
    assert_includes text, '1 skill link(s) point nowhere: ~/.agents/skills/gone'
  end

  def test_unresolvable_path_stays_distinct_from_a_resolved_link
    @home = File.realpath(@home)
    skill('.gemini/config/skills/shaka')
    link('.gemini/config/skills/shaka', '.agents/skills/shaka')
    assert_includes report, "#{HEALTHY} in 2 skill folder(s)"

    failing = File.join(@home, '.gemini/config/skills/shaka')
    assert_equal failing, File.realpath(File.join(@home, '.agents/skills/shaka'))
    with_realpath_error_for(failing) do
      assert_includes report,
                      'Antigravity loads 1 skill name(s) twice: shaka (~/.gemini/config/skills, ~/.agents/skills)'
    end
  end

  private

  def link(target, relative)
    path = File.join(@home, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.symlink(File.join(@home, target), path)
  end

  def with_realpath_error_for(target)
    original = File.method(:realpath)
    File.define_singleton_method(:realpath) do |path|
      raise Errno::EACCES, 'denied' if path == target

      original.call(path)
    end
    yield
  ensure
    File.define_singleton_method(:realpath, original)
  end
end
