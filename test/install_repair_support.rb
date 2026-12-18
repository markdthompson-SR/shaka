# frozen_string_literal: true

require_relative 'install_scenario_support'

# Checks one `install --repair` run: the state it reaches, the files it leaves, and a second run.
module InstallRepairSupport
  private

  def local_install(*)
    root = clone_to(default_path)
    run_install(root, '--directory', root, '--repository', @remote, *)
    root
  end

  def host_link = File.join(@home, '.agents/skills/shaka')

  def repair(root, extra = {}) = bin_install(root, '--repair', env: extra)

  # Repair reaches the expected state, deletes nothing but the records it renames, and a second run
  # changes nothing.
  def assert_repaired(root, state, final: nil, retired: [])
    assert_equal state, status(root)['state']
    before = files
    output, process = repair(root)
    assert_equal final.nil?, process.success?, output
    assert_includes output, "Repairing #{state}"
    report = status(root)
    final ? assert_equal(final, report['state']) : assert_equal('ok', report['severity'], output)
    assert_nothing_deleted(before, retired)
    assert_second_run_changes_nothing(root)
  end

  def assert_nothing_deleted(before, retired)
    records = retired.map { |root| File.join(root, '.git/shaka-install.json') }
    assert_equal records.sort, (before - files).sort
    records.each { |record| refute_empty Dir.glob(File.join(File.dirname(record), 'shaka-install.retired-*.json')) }
  end

  def assert_second_run_changes_nothing(root)
    before = snapshot
    output, = repair(root)
    refute_includes output, 'Repairing'
    assert_equal before, snapshot
  end

  # Every file outside Git's own storage, plus the install records inside it, in HOME and the fixture.
  def files
    [@home, @root].flat_map { |base| Dir.glob('**/*', File::FNM_DOTMATCH, base:).map { |entry| File.join(base, entry) } }
                  .reject { |path| path.include?('/.git/') && !path.end_with?('/.git/shaka-install.json') }
  end
end
