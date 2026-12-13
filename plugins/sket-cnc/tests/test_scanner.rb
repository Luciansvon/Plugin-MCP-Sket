# frozen_string_literal: true

require_relative 'test_sket_cnc'

class ScannerRegressionTest < Minitest::Test
  def test_scanner_preserves_local_frame_through_nested_rotated_mirror_and_edit_context
    fixture = SketCncTest.new('test_setup')
    model = fixture.build_sample_model
    panel = model.entities.to_a.first
    parent = model.entities.add_group
    parent.name = 'Nested_Mirror'
    c = Math.sqrt(0.5)
    parent.transformation = Geom::Transformation.new([
      -2.0 * c, -2.0 * c, 0, 0,
      -2.0 * c, 2.0 * c, 0, 0,
      0, 0, 2.0, 0,
      0, 0, 0, 1
    ])
    parent.entities.add(panel)
    model.selection = Sketchup::Selection.new([parent])
    model.define_singleton_method(:edit_transform) do
      Geom::Transformation.new([
        c, c, 0, 0,
        -c, c, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1
      ])
    end
    panel.set_attribute('bima_bom', 'grain', 'y')

    result = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'selection')
    part = result.fetch('parts').fetch(0)

    assert_equal 1, result.fetch('part_count')
    assert_in_delta 36.0, part.fetch('thickness_mm'), 0.05
    assert_in_delta 1200.0, part.fetch('width_mm'), 0.1
    assert_in_delta 800.0, part.fetch('height_mm'), 0.1
    assert_equal 'y', part.fetch('grain')
    assert_equal 1, part.fetch('drills').length
    assert_in_delta 16.0, part.fetch('drills').first.fetch('diameter_mm'), 0.2
    assert_equal 1, part.fetch('pockets').length
    assert_operator part.fetch('surface_triangles').length, :>=, 2
    assert_empty result.fetch('diagnostics')
  end

  def test_preview_never_erases_a_user_group_with_the_same_name
    model = Sketchup::Model.new
    original = model.entities.add_group
    original.name = BimaPlugin_sket_cnc::ViewportPreview::GROUP_NAME
    assert_equal 0, BimaPlugin_sket_cnc::ViewportPreview.clear(model).fetch('removed')
    assert original.valid?
  end

  def test_rebated_ends_do_not_shorten_stock_or_hide_holes
    model = Sketchup::Model.new
    group = model.entities.add_group
    face = lambda do |points, z, direction, holes = []|
      project = ->(ring) { ring.map { |x, y| [x / 25.4, y / 25.4, z / 25.4] } }
      group.entities.add(Sketchup::Face.new(normal: [0, 0, direction], outer_pts: project.call(points),
        inner_loops: holes.map { |h| project.call(h) }))
    end
    shape = [[10, 0], [90, 0], [90, 5], [100, 5], [100, 25], [90, 25],
             [90, 30], [10, 30], [10, 25], [0, 25], [0, 5], [10, 5]]
    face.call([[10, 0], [90, 0], [90, 30], [10, 30]], 18, 1)
    face.call(shape, 0, -1, [[[2, 10], [8, 10], [8, 20], [2, 20]]])
    face.call([[0, 5], [10, 5], [10, 25], [0, 25]], 9, 1)
    face.call([[90, 5], [100, 5], [100, 25], [90, 25]], 9, 1)
    model.selection = Sketchup::Selection.new([group])
    part = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'selection')['parts'].fetch(0)
    assert_equal shape, part['outline']
    assert_equal ['top', 'top'], part['pockets'].map { |f| f['side'] }
    assert_equal 1, part['through_holes'].size
  end

  def test_coplanar_boundary_preserves_reentrant_notch
    rings = [
      [[0, 0], [50, 0], [50, 30], [20, 30], [0, 30]],
      [[0, 30], [20, 30], [20, 80], [0, 80]]
    ]
    ring = BimaPlugin_sket_cnc::ModelScanner.joined_boundary(rings)
    assert_includes ring, [20, 30]
    assert_equal 2500, BimaPlugin_sket_cnc::ModelScanner.polygon_area(ring).abs
  end

  def test_hidden_selected_instance_is_reported_instead_of_silently_omitted
    fixture = SketCncTest.new('test_setup')
    model = fixture.build_sample_model
    panel = model.entities.to_a.first
    panel.define_singleton_method(:hidden?) { true }

    result = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'selection')

    assert_empty result.fetch('parts')
    assert_equal 'hidden_entity_skipped', result.fetch('diagnostics').first.fetch('code')
  end

  def test_singular_transform_is_reported
    fixture = SketCncTest.new('test_setup')
    model = fixture.build_sample_model
    panel = model.entities.to_a.first
    panel.transformation = Geom::Transformation.new(Array.new(16, 0.0))

    result = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'selection')

    assert_empty result.fetch('parts')
    assert_equal 'scan_failed', result.fetch('diagnostics').first.fetch('code')
    assert_match(/singular/, result.fetch('diagnostics').first.fetch('message'))
  end

  def test_oversized_surface_mesh_is_reported
    fixture = SketCncTest.new('test_setup')
    model = fixture.build_sample_model
    panel = model.entities.to_a.first
    panel.entities.to_a.last(2).each do |face|
      face.instance_variable_set(:@mesh_polys, Array.new(4_001) { [1, 2, 3] })
    end

    result = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'selection')

    assert_empty result.fetch('parts')
    assert_equal 'scan_failed', result.fetch('diagnostics').first.fetch('code')
    assert_match(/melampaui batas/, result.fetch('diagnostics').first.fetch('message'))
  end

  def test_viewport_preview_uses_measured_sheet_width_and_rejects_non_finite_coordinates
    model = Sketchup::Model.new
    passes = [
      { 'sheet_index' => 0, 'side' => 'top', 'segments' => [{ 'from' => [0, 0, 0], 'to' => [600, 0, 0] }] },
      { 'sheet_index' => 0, 'side' => 'bottom', 'segments' => [{ 'from' => [0, 0, 0], 'to' => [600, 0, 0] }] },
      { 'sheet_index' => 1, 'side' => 'top', 'segments' => [{ 'from' => [0, 0, 0], 'to' => [400, 0, 0] }] },
      { 'sheet_index' => 1, 'side' => 'bottom', 'segments' => [{ 'from' => [Float::NAN, 0, 0], 'to' => [400, 0, 0] }] }
    ]

    result = BimaPlugin_sket_cnc::ViewportPreview.show(model, passes)
    preview = model.entities.to_a.find { |entity| entity.is_a?(Sketchup::Group) && entity.name == BimaPlugin_sket_cnc::ViewportPreview::GROUP_NAME }
    lines = preview.entities.to_a

    assert_equal 3, result.fetch('segments_drawn')
    assert_equal 1, result.fetch('segments_skipped')
    assert result.fetch('simplified')
    assert_operator lines[1][:p0].x, :>, lines[0][:p0].x + lines[0][:p1].x - lines[0][:p0].x
    assert_operator lines[2][:p0].x, :>, lines[1][:p0].x
    assert_equal 1, BimaPlugin_sket_cnc::ViewportPreview.clear(model).fetch('removed')
    assert_equal [:start, :commit], model.operations.last(2).map(&:first)
  end

  def test_diagnostic_includes_size_mm_when_bounds_are_available
    bounds_class = Struct.new(:width, :depth, :height)
    group = Sketchup::Group.new('Group#11')
    group.define_singleton_method(:bounds) { bounds_class.new(13.0 / 25.4, 2.0 / 25.4, 13.0 / 25.4) }

    entry = BimaPlugin_sket_cnc::ModelScanner.diagnostic(group, 'scan_failed', 'Lebih dari satu kontur luar pada papan.')
    assert_equal 'Group#11', entry.fetch('entity')
    assert_equal 'scan_failed', entry.fetch('code')
    assert_equal [13.0, 13.0, 2.0], entry.fetch('size_mm')

    plain = Sketchup::Group.new('TanpaBounds')
    plain_entry = BimaPlugin_sket_cnc::ModelScanner.diagnostic(plain, 'no_board_geometry', 'Kosong')
    assert_equal 'TanpaBounds', plain_entry.fetch('entity')
    refute plain_entry.key?('size_mm')

    zero_group = Sketchup::Group.new('Nol')
    zero_group.define_singleton_method(:bounds) { bounds_class.new(0.0, 1.0, 1.0) }
    refute BimaPlugin_sket_cnc::ModelScanner.diagnostic(zero_group, 'scan_failed', 'Err').key?('size_mm')

    nan_group = Sketchup::Group.new('NaN')
    nan_group.define_singleton_method(:bounds) { bounds_class.new(Float::NAN, 1.0, 1.0) }
    refute BimaPlugin_sket_cnc::ModelScanner.diagnostic(nan_group, 'scan_failed', 'Err').key?('size_mm')

    rotated = Sketchup::Group.new('Miring45')
    rotated.definition.define_singleton_method(:bounds) { bounds_class.new(1200.0 / 25.4, 18.0 / 25.4, 800.0 / 25.4) }
    c = Math.sqrt(0.5)
    rotated.transformation = Geom::Transformation.new([
      c, c, 0, 0,
      -c, c, 0, 0,
      0, 0, 1, 0,
      0, 0, 0, 1
    ])
    rotated_entry = BimaPlugin_sket_cnc::ModelScanner.diagnostic(rotated, 'scan_failed', 'Err')
    assert_equal [1200.0, 800.0, 18.0], rotated_entry.fetch('size_mm')

    singular = Sketchup::Group.new('Singular')
    singular.definition.define_singleton_method(:bounds) { bounds_class.new(100.0 / 25.4, 18.0 / 25.4, 100.0 / 25.4) }
    singular.transformation = Geom::Transformation.new(Array.new(16, 0.0))
    refute BimaPlugin_sket_cnc::ModelScanner.diagnostic(singular, 'scan_failed', 'Err').key?('size_mm')
  end
end
