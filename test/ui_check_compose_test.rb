# frozen_string_literal: true

require_relative 'test_helper'
require 'json'
require 'tmpdir'
require 'zlib'
require 'shaka/ui_check'

module UiCheckComposeFixture
  def self.png_chunk(type, data)
    body = type.b + data.b
    [data.bytesize].pack('N') + body + [Zlib.crc32(body)].pack('N')
  end

  def self.fake_png(width = 390, height = 620, tag = '')
    ihdr = png_chunk('IHDR', [width, height, 8, 2, 0, 0, 0].pack('NNCCCCC'))
    extra = tag.empty? ? ''.b : png_chunk('tEXt', tag)
    "\x89PNG\r\n\x1A\n".b + ihdr + extra + png_chunk('IDAT', Zlib::Deflate.deflate("\x00".b)) + png_chunk('IEND', '')
  end

  def fake_png(width = 390, height = 620, tag = '') = UiCheckComposeFixture.fake_png(width, height, tag)

  PNG_BYTES = fake_png(390, 620, 'fake').freeze

  def with_workspace
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, 'before.png'), PNG_BYTES)
      File.binwrite(File.join(dir, 'after.png'), "#{PNG_BYTES}2")
      yield dir
    end
  end

  def callouts
    [
      { 'title' => 'Added tour', 'detail' => 'Below preview',
        'after' => { 'x' => 20, 'y' => 140, 'width' => 350, 'height' => 180 } },
      { 'title' => 'Surf shifted', 'label_position' => 'above',
        'before' => { 'x' => 20, 'y' => 200, 'width' => 350, 'height' => 120 },
        'after' => { 'x' => 20, 'y' => 420, 'width' => 350, 'height' => 120 } }
    ]
  end

  def box(x_pos, y_pos, width, height)
    { 'x' => x_pos, 'y' => y_pos, 'width' => width, 'height' => height }
  end

  def base_spec(before: 'before.png', after: 'after.png')
    { 'viewport' => '/videos · 390px mobile', 'shot_width' => 390, 'shot_height' => 620,
      'before' => { 'image' => before, 'label' => 'abc1234 (main)', 'caption' => 'Before state' },
      'after' => { 'image' => after, 'label' => 'def5678 (PR #1)', 'caption' => 'After state' },
      'callouts' => callouts }
  end

  def compose(dir, spec, name = 'comparison.html')
    output = File.join(dir, 'out', name)
    [Shaka::UiCheck::Composer.call(spec:, output:, base_dir: dir), File.read(output, encoding: 'UTF-8')]
  end
end

class UiCheckComposerTest < Minitest::Test
  include UiCheckComposeFixture

  def test_composes_standalone_html_with_inline_images_and_callouts
    with_workspace do |dir|
      result, html = compose(dir, base_spec)
      assert_equal 1052, result['stage_width']
      assert_equal 2, result['callouts']
      refute_match(/\{\{[A-Z0-9_]+\}\}/, html)
      assert_includes html, 'src="data:image/png;base64,'
      assert_includes html, '<text class="num" x="510" y="230">1</text>'
      assert_includes html, '<rect class="mark" x="650" y="140" width="350" height="180" rx="6"/>'
      assert_includes html, '<line x1="494" y1="370" x2="374" y2="260" marker-end="url(#arrow)"/>'
    end
  end

  def test_supports_custom_crops_and_html_escaping
    with_workspace do |dir|
      spec = base_spec.merge('shot_width' => 420, 'shot_height' => 560, 'viewport' => '/docs <beta> & "m"')
      spec['before'].merge!('image_width' => 840, 'crop_x' => 100, 'crop_y' => 50, 'caption' => 'Old <tag>')
      result, html = compose(dir, spec)
      assert_equal 1112, result['stage_width']
      assert_includes html, 'style="width: 840px; margin: -50px 0 0 -100px"'
      assert_includes html, '/docs &lt;beta&gt; &amp; &quot;m&quot;'
      assert_includes html, 'Old &lt;tag&gt;'
    end
  end

  def test_escapes_above_label_text_and_preserves_literal_template_tokens
    with_workspace do |dir|
      callout = { 'title' => 'A & {{UNKNOWN_TOKEN}}', 'detail' => '{{BEFORE_CAPTION}}', 'label_position' => 'above',
                  'before' => { 'x' => 10, 'y' => 60, 'width' => 100, 'height' => 40 } }
      spec = base_spec.merge('shot_width' => 420, 'callouts' => [callout])
      spec['before'].merge!('label' => '{{AFTER_CAPTION}}', 'alt' => 'Shot {{ALT_TOKEN}}')
      _result, html = compose(dir, spec)
      assert_includes html, '<text x="540" y="38">A &amp; {{UNKNOWN_TOKEN}}</text>'
      assert_includes html, '<text class="sub" x="540" y="60">{{BEFORE_CAPTION}}</text>'
      assert_includes html, 'alt="Before: Shot {{ALT_TOKEN}}"'
    end
  end

  def test_refuses_unreadable_stage_width_and_invalid_callouts
    with_workspace do |dir|
      assert_raises(Shaka::Error) { compose(dir, base_spec.merge('shot_width' => 800)) }
      assert_raises(Shaka::Error) { compose(dir, base_spec.merge('callouts' => [{ 'title' => 'Orphan' }])) }
      overflow = [{ 'title' => 'Wide', 'after' => { 'x' => 300, 'y' => 10, 'width' => 120, 'height' => 40 } }]
      assert_raises(Shaka::Error) { compose(dir, base_spec.merge('callouts' => overflow)) }
    end
  end

  def test_refuses_unsupported_or_missing_images
    with_workspace do |dir|
      File.write(File.join(dir, 'shot.svg'), '<svg/>')
      assert_raises(Shaka::Error) { compose(dir, base_spec(before: 'shot.svg')) }
      assert_raises(Shaka::Error) { compose(dir, base_spec(after: 'missing.png')) }
    end
  end
end

class UiCheckComposerLayoutTest < Minitest::Test
  include UiCheckComposeFixture

  def test_spaces_same_row_callouts_vertically
    with_workspace do |dir|
      same_row = [
        { 'title' => 'Left tweak', 'detail' => 'Header', 'before' => box(10, 180, 120, 40) },
        { 'title' => 'Right tweak', 'detail' => 'Badge', 'after' => box(240, 180, 120, 40) }
      ]
      _result, html = compose(dir, base_spec.merge('callouts' => same_row))
      assert_equal [200.0, 288.0], html.scan(/<text class="num" x="\d+" y="([0-9.]+)">/).flatten.map(&:to_f)
    end
  end

  def test_keeps_edge_callout_labels_inside_stage_bounds
    with_workspace do |dir|
      edges = [
        { 'title' => 'Top edge', 'detail' => 'Sub', 'label_position' => 'above', 'before' => box(10, 0, 80, 20) },
        { 'title' => 'Bottom edge', 'detail' => 'Sub', 'label_position' => 'below', 'after' => box(10, 590, 80, 30) }
      ]
      _result, html = compose(dir, base_spec.merge('callouts' => edges))
      assert_includes html, '<text x="510" y="16">Top edge</text>'
      assert_includes html, '<text class="sub" x="510" y="614">Sub</text>'
    end
  end

  def test_refuses_overlapping_and_overflowing_callouts
    with_workspace do |dir|
      overlap = [{ 'title' => 'One', 'y' => 200, 'before' => box(10, 180, 80, 40) },
                 { 'title' => 'Two', 'y' => 220, 'after' => box(10, 180, 80, 40) }]
      assert_includes assert_raises(Shaka::Error) { compose(dir, base_spec.merge('callouts' => overlap)) }.message,
                      'overlap vertically'
      tight = [{ 'title' => 'One', 'detail' => 'A', 'before' => box(10, 20, 80, 40) },
               { 'title' => 'Two', 'detail' => 'B', 'after' => box(10, 20, 80, 40) }]
      assert_raises(Shaka::Error) { compose(dir, base_spec.merge('shot_height' => 120, 'callouts' => tight)) }
    end
  end

  def test_refuses_mixed_explicit_and_automatic_callout_y
    with_workspace do |dir|
      mixed = [{ 'title' => 'One', 'y' => 120, 'before' => box(10, 100, 80, 40) },
               { 'title' => 'Two', 'after' => box(10, 300, 80, 40) }]
      error = assert_raises(Shaka::Error) { compose(dir, base_spec.merge('callouts' => mixed)) }
      assert_includes error.message, 'omit y on all callouts'
    end
  end

  def test_supports_explicit_y_on_all_callouts
    with_workspace do |dir|
      explicit = [{ 'title' => 'One', 'y' => 100, 'before' => box(10, 180, 80, 40) },
                  { 'title' => 'Two', 'y' => 300, 'after' => box(10, 180, 80, 40) }]
      _result, html = compose(dir, base_spec.merge('callouts' => explicit))
      assert_equal [100.0, 300.0], html.scan(/<text class="num" x="\d+" y="([0-9.]+)">/).flatten.map(&:to_f)
    end
  end
end

class UiCheckComposerCropTest < Minitest::Test
  include UiCheckComposeFixture

  BLANK_CASES = [
    [{ 'crop_x' => 390 }, 'before.crop_x must be < before.image_width'],
    [{ 'crop_x' => 389.999 }, 'before.crop_x must be < before.image_width'],
    [{ 'image_width' => 10_000.01, 'crop_x' => 10_000.014 }, 'before.crop_x must be < before.image_width'],
    [{ 'crop_y' => 620 }, 'before.crop_y must be < displayed height'],
    [{ 'crop_y' => 619.999 }, 'before.crop_y must be < displayed height'],
    [{ 'image_width' => 0.001 }, 'before.image_width must round to > 0px']
  ].freeze

  def test_cli_compose_rejects_crops_hiding_entire_image_and_preserves_large_decimal_px
    with_workspace do |dir|
      BLANK_CASES.each_with_index { |(patch, expected), idx| assert_blank_crop_rejected(dir, patch, expected, idx) }
      ok = base_spec.merge('before' => base_spec['before'].merge('image_width' => 10_000.02, 'crop_x' => 10_000.01))
      assert_includes compose(dir, ok, 'precise.html').last, 'width: 10000.02px; margin: 0 0 0 -10000.01px'
    end
  end

  def test_composer_rejects_non_png_and_malformed_png_containers
    with_workspace do |dir|
      write_png_fixtures(dir)
      %w[bad.png truncated.png empty-idat.png photo.jpg].each do |file|
        assert_raises(Shaka::Error) { compose(dir, base_spec(before: file)) }
      end
    end
  end

  def test_composer_validates_retina_png_displayed_height
    with_workspace do |dir|
      File.binwrite(File.join(dir, 'retina.png'), fake_png(780, 1240))
      assert_raises(Shaka::Error) { compose(dir, retina_spec('crop_y' => 620)) }
      assert_includes compose(dir, retina_spec('crop_x' => 389, 'crop_y' => 619), 'ok.html').last,
                      'margin: -619px 0 0 -389px'
    end
  end

  def test_cli_compose_rejects_zero_rounding_box_dimensions
    with_workspace do |dir|
      %w[width height].each { |dim| assert_tiny_box_rejected(dir, dim) }
    end
  end

  def test_after_pane_translation_keeps_rounded_right_edge_within_pane
    with_workspace do |dir|
      callout = { 'title' => 'Edge', 'after' => box(0.014999999999999998, 10, 389.985, 20) }
      _result, html = compose(dir, base_spec.merge('callouts' => [callout]), 'after-edge.html')
      assert_includes html, '<rect class="mark" x="630.01" y="10" width="389.99" height="20" rx="6"/>'
    end
  end

  def assert_tiny_box_rejected(dir, dim)
    spec = base_spec.merge('callouts' => [{ 'title' => 'Tiny', 'after' => box(10, 10, 20, 20).merge(dim => 0.004) }])
    File.write(path = File.join(dir, "tiny-#{dim}.json"), JSON.generate(spec))
    out = File.join(dir, "tiny-#{dim}.html")
    _o, err = capture_io { assert_equal 1, Shaka::UiCheck.run(['compose', '--spec', path, '--output', out]) }
    assert_includes err, "callouts[0].after.#{dim} must round to > 0px"
    refute_path_exists out
  end

  def retina_spec(patch) = base_spec(before: 'retina.png').tap { |spec| spec['before'].merge!(patch) }

  def assert_blank_crop_rejected(dir, patch, expected, idx)
    bad = base_spec.merge('before' => base_spec['before'].merge(patch))
    File.write(spec = File.join(dir, "bad-#{idx}.json"), JSON.generate(bad))
    out = File.join(dir, "out-#{idx}.html")
    _o, err = capture_io { assert_equal 1, Shaka::UiCheck.run(['compose', '--spec', spec, '--output', out]) }
    assert_includes err, expected
    refute_path_exists out
  end

  def write_png_fixtures(dir)
    ihdr = UiCheckComposeFixture.png_chunk('IHDR', [390, 620, 8, 2, 0, 0, 0].pack('NNCCCCC'))
    empty_idat = "\x89PNG\r\n\x1A\n".b + ihdr + UiCheckComposeFixture.png_chunk('IDAT', '') +
                 UiCheckComposeFixture.png_chunk('IEND', '')
    { 'retina.png' => fake_png(780, 1240), 'bad.png' => 'not-a-png', 'photo.jpg' => "\xFF\xD8\xFF\xD9".b,
      'truncated.png' => fake_png(390, 620)[0, 24], 'empty-idat.png' => empty_idat }.each do |name, bytes|
      File.binwrite(File.join(dir, name), bytes)
    end
  end
end

class UiCheckComposeCliTest < Minitest::Test
  include UiCheckComposeFixture

  def test_cli_compose_writes_html_and_prints_json_summary
    with_workspace do |dir|
      spec_path = File.join(dir, 'spec.json')
      output_path = File.join(dir, 'stage.html')
      File.write(spec_path, JSON.generate(base_spec))
      stdout, stderr = capture_io { assert_equal 0, Shaka::UiCheck.run(['compose', '--spec', spec_path, '--output', output_path]) }
      assert_empty stderr
      assert_equal File.realpath(output_path), JSON.parse(stdout)['html']
      assert_path_exists output_path
    end
  end

  def test_cli_compose_help_and_missing_flags
    stdout, stderr = capture_io { assert_equal 0, Shaka::UiCheck.run(['compose', '--help']) }
    assert_empty stderr
    assert_includes stdout, 'shaka ui-check compose --spec PATH --output PATH'
    _out, err = capture_io { assert_equal 1, Shaka::UiCheck.run(['compose']) }
    assert_includes err, '--spec'
  end

  def test_cli_compose_refuses_input_overwrites
    with_workspace do |dir|
      File.write(spec = File.join(dir, 'spec.json'), spec_json = JSON.generate(base_spec))
      before = File.join(dir, 'before.png')
      File.link(before, hard = File.join(dir, 'before-hard.png'))
      [before, hard, spec, Shaka::UiCheck::Composer::TEMPLATE].each { |out| assert_output_refused(spec, out) }
      assert_equal [PNG_BYTES, spec_json], [File.binread(before), File.read(spec)]
    end
  end

  def test_cli_compose_refuses_symlinks_to_existing_or_missing_targets
    with_workspace do |dir|
      File.write(spec = File.join(dir, 'spec.json'), JSON.generate(base_spec))
      File.write(other = File.join(dir, 'other.txt'), 'keep')
      missing = File.join(dir, 'missing.html')
      [File.join(dir, 'before.png'), other, missing].each_with_index { |d, i| assert_symlink_refused(spec, dir, d, i) }
      assert_equal ['keep', false], [File.read(other), File.exist?(missing)]
    end
  end

  def test_cli_compose_refuses_missing_parent_traversal_to_input_or_symlink
    with_workspace do |dir|
      File.write(spec = File.join(dir, 'spec.json'), JSON.generate(base_spec))
      File.write(other = File.join(dir, 'other.txt'), 'keep')
      File.symlink(other, File.join(dir, 'sym.html'))
      %w[new-a/../before.png new-b/../sym.html].each { |rel| assert_output_refused(spec, File.join(dir, rel)) }
      assert_equal [PNG_BYTES, 'keep'], [File.binread(File.join(dir, 'before.png')), File.read(other)]
    end
  end

  def test_cli_compose_resolves_spec_images_and_output_through_directory_symlinks
    Dir.mktmpdir do |dir|
      spec_arg, link = build_symlink_fixture(dir)
      File.write(outer_out = File.join(dir, 'stage.html'), 'stale-outer')
      stdout, err = capture_io do
        assert_equal 0, Shaka::UiCheck.run(['compose', '--spec', spec_arg, '--output', "#{link}/../stage.html"])
      end
      assert_empty err
      assert_symlink_output(JSON.parse(stdout)['html'], outer_out, File.join(dir, 'real', 'stage.html'))
      assert_output_refused(spec_arg, "#{link}/../before.png")
    end
  end

  def assert_symlink_output(reported, outer_out, real_out)
    assert_equal File.realpath(real_out), reported
    assert_equal 'stale-outer', File.read(outer_out)
    assert_embedded_real_bytes(File.read(reported))
  end

  def build_symlink_fixture(dir)
    FileUtils.mkdir_p(sub = File.join(dir, 'real', 'sub'))
    File.symlink(sub, link = File.join(dir, 'link'))
    write_symlink_images(dir, real = File.join(dir, 'real'))
    spec = base_spec.merge('before' => base_spec['before'].merge('image' => "#{link}/../before.png"))
    File.write(File.join(real, 'spec.json'), JSON.generate(spec))
    ["#{link}/../spec.json", link]
  end

  def write_symlink_images(dir, real)
    File.binwrite(File.join(dir, 'before.png'), fake_png(390, 620, 'outer-before'))
    File.binwrite(File.join(dir, 'after.png'), fake_png(390, 620, 'outer-after'))
    File.binwrite(File.join(real, 'before.png'), fake_png(390, 620, 'real-before'))
    File.binwrite(File.join(real, 'after.png'), fake_png(390, 620, 'real-after'))
  end

  def assert_embedded_real_bytes(html)
    assert_includes html, [fake_png(390, 620, 'real-before')].pack('m0')
    assert_includes html, [fake_png(390, 620, 'real-after')].pack('m0')
    refute_includes html, [fake_png(390, 620, 'outer-before')].pack('m0')
    refute_includes html, [fake_png(390, 620, 'outer-after')].pack('m0')
  end

  def assert_symlink_refused(spec, dir, dest, index)
    File.symlink(dest, link = File.join(dir, "link-#{index}.html"))
    assert_output_refused(spec, link)
  end

  def assert_output_refused(spec_path, output)
    _out, err = capture_io { assert_equal 1, Shaka::UiCheck.run(['compose', '--spec', spec_path, '--output', output]) }
    assert_match(/must not (?:overwrite|be a symlink)/, err)
  end
end
