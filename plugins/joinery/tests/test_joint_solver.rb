# frozen_string_literal: true

require 'minitest/autorun'

require_relative '../src/joinery_studio/joints/catalog'

class JoineryJointSolverTest < Minitest::Test
  IDENTITY = [[1, 0, 0], [0, 1, 0], [0, 0, 1]].freeze
  MM_PER_INCH = 25.4
  BASE_PARAMS = { 'width_mm' => 10, 'height_mm' => 25, 'depth_mm' => 20,
                  'cheek_clearance_mm' => 0, 'edge_clearance_mm' => 0, 'end_clearance_mm' => 0, 'chamfer_mm' => 0 }.freeze

  def test_blind_tenon_matches_the_real_flush_fixture
    result = mortise
    assert_equal 'mortise_tenon', result.fetch(:kind)
    assert_equal 'blind', result.fetch(:variant)
    assert_equal 20.0, result.fetch(:params).fetch('depth_mm')
    assert_empty result.fetch(:warnings)
    assert_equal [[:host, :cut], [:guest, :add]], result.fetch(:operations).map { |op| op.values_at(:target, :action) }

    result.fetch(:operations).each do |operation|
      assert_equal [[45, 17.5, 195], [45, 17.5, 220], [45, 27.5, 195], [45, 27.5, 220]],
                   operation.fetch(:profile).map { |point| mm(point) }.sort
      assert_equal [-20, 0, 0], mm(operation.fetch(:extrusion))
    end
  end

  def test_rotated_and_mirrored_stock_preserves_world_extrusion_and_size
    angle = Math::PI * 17.5 / 180
    u = [Math.cos(angle), Math.sin(angle), 0]
    v = [Math.sin(angle), -Math.cos(angle), 0]
    axes = [u, v, [0, 0, 1]]
    origin = [300, -150, 200]
    result = mortise(host: fixture_host(axes: axes, origin: origin), guest: fixture_guest(axes: axes, origin: origin))

    operation = result.fetch(:operations).first
    assert_equal mm(inches(u.map { |component| -20 * component })), mm(operation.fetch(:extrusion))
    coordinates = operation.fetch(:profile).map do |point|
      offset = vector.subtract(point, inches(origin))
      mm(axes.map { |axis| vector.dot(offset, axis) })
    end
    assert_equal [[45, 17.5, 195], [45, 17.5, 220], [45, 27.5, 195], [45, 27.5, 220]], coordinates.sort
  end

  def test_blind_clearances_affect_only_the_pocket
    result = mortise(params: BASE_PARAMS.merge('cheek_clearance_mm' => '0.15', 'edge_clearance_mm' => 0.2,
                                               'end_clearance_mm' => 2))
    pocket, tongue = result.fetch(:operations)
    assert_equal [10.3, 25.4], transverse_size(pocket)
    assert_equal [10, 25], transverse_size(tongue)
    assert_equal [-22, 0, 0], mm(pocket.fetch(:extrusion))
    assert_equal [-20, 0, 0], mm(tongue.fetch(:extrusion))
  end

  def test_blind_depth_and_oversized_profile_are_rejected
    assert_raises(ArgumentError) { mortise(params: BASE_PARAMS.merge('width_mm' => 28)) }
    assert_raises(ArgumentError) { mortise(params: BASE_PARAMS.merge('depth_mm' => 45)) }
    assert_raises(ArgumentError) { mortise(params: BASE_PARAMS.merge('offset_mm' => Float::INFINITY)) }
    assert_raises(ArgumentError) { mortise(guest: box([45.1, 10, 180], [345.1, 35, 235])) }
    assert_raises(ArgumentError) { mortise(guest: box([44.9, 10, 180], [344.9, 35, 235])) }
    assert_raises(ArgumentError) { mortise(variant: 'nonexistent') }
  end

  def test_structural_guard_checks_back_cheek_end_and_ratio_separately
    result = mortise(params: BASE_PARAMS.merge('width_mm' => 14, 'depth_mm' => 41),
                     guest: box([45, 0, 240], [345, 25, 295]))
    assert_equal %w[tenon_ratio mortise_cheek grain_end blind_back], result.fetch(:warnings).map { |warning| warning[:code] }
    assert_equal %w[warning critical warning critical], result.fetch(:warnings).map { |warning| warning[:severity] }
    assert_in_delta 4, result.fetch(:warnings).last.fetch(:value_mm), 1e-6
  end

  def test_overlapping_prior_mortise_is_found_but_touching_boundary_is_allowed
    pocket = mortise.fetch(:operations).first
    overlapping = translated(pocket, [0, 0, 5])
    touching = translated(pocket, [0, 0, 25])
    spec = { operations: [pocket] }
    findings = validator.check(spec: spec, existing: [{ uuid: 'prior', operations: [overlapping] }])
    assert_equal ['mortise_collision'], findings.map { |warning| warning[:code] }
    assert_equal 'prior', findings.first.fetch(:joint_uuid)
    assert_empty validator.check(spec: spec, existing: [{ operations: [touching] }])
    refute validator.intersects?(pocket, translated(pocket, [0, 0, 26]))
  end

  def test_through_tenon_opens_the_far_side_and_supports_protrusion
    through = mortise(variant: 'through', params: BASE_PARAMS.merge('depth_mm' => 48))
    pocket, tongue = through.fetch(:operations)
    assert_equal [-45, 0, 0], mm(pocket.fetch(:extrusion))
    assert_equal [-48, 0, 0], mm(tongue.fetch(:extrusion))
    assert_raises(ArgumentError) { mortise(variant: 'through', params: BASE_PARAMS) }
  end

  def test_offset_tenon_steps_toward_the_selected_guest_edge
    result = mortise(variant: 'offset', params: BASE_PARAMS.merge('alignment' => 'flush_back'))
    profile = result.fetch(:operations).first.fetch(:profile)
    assert_equal [25, 35], mm(profile.map { |point| point[1] }.minmax)
    assert_empty result.fetch(:warnings)
  end

  def test_haunch_reaches_upper_shoulder_and_uses_shallower_second_pocket
    result = mortise(variant: 'haunched', params: BASE_PARAMS.merge('haunch_height_mm' => 7, 'haunch_depth_mm' => 6))
    pockets = result.fetch(:operations).select { |operation| operation[:target] == :host }
    assert_equal [[203, 228], [228, 235]], pockets.map { |op| mm(op.fetch(:profile).map { |point| point[2] }.minmax) }
    assert_equal [[-20, 0, 0], [-6, 0, 0]], pockets.map { |op| mm(op.fetch(:extrusion)) }
  end

  def test_mitred_tip_follows_a_physical_45_degree_cut
    result = mortise(variant: 'mitred')
    profile = result.fetch(:operations).last.fetch(:profile).map { |point| mm(point) }
    assert_equal [[25, 27.5, 195], [35, 17.5, 195], [45, 17.5, 195], [45, 27.5, 195]], profile.sort
    assert_equal [0, 0, 25], mm(result.fetch(:operations).last.fetch(:extrusion))
  end

  def test_twin_tenons_keep_independent_ligaments_and_mortise_spacing
    result = mortise(variant: 'twin', params: BASE_PARAMS.merge('height_mm' => 12, 'spacing_mm' => 30))
    pockets = result.fetch(:operations).select { |operation| operation[:target] == :host }
    assert_equal [[186.5, 198.5], [216.5, 228.5]], pockets.map { |op| mm(op.fetch(:profile).map { |point| point[2] }.minmax) }
    assert_raises(ArgumentError) { mortise(variant: 'twin', params: BASE_PARAMS.merge('spacing_mm' => 20)) }
  end

  def test_drawbore_offsets_guest_peg_toward_shoulder
    result = mortise(variant: 'drawbore', params: BASE_PARAMS.merge('tool_diameter_mm' => 6, 'drawbore_offset_mm' => 0.8))
    host_hole, guest_hole = result.fetch(:operations).last(2)
    assert_equal [[:host, :cut], [:guest, :cut]], [host_hole, guest_hole].map { |op| op.values_at(:target, :action) }
    assert_equal [35, 35.8], [host_hole, guest_hole].map { |op| mm([op.fetch(:profile).sum { |p| p[0] } / op.fetch(:profile).size]).first }
    assert_equal [0, 45, 0], mm(host_hole.fetch(:extrusion))
    assert_equal [0, 10, 0], mm(guest_hole.fetch(:extrusion))
  end

  def test_tip_chamfer_removes_the_four_edges_after_the_tenon_is_added
    result = mortise(params: BASE_PARAMS.merge('chamfer_mm' => 1.5))
    additions, chamfers = result.fetch(:operations).partition { |operation| operation.values_at(:target, :action) != [:guest, :cut] }
    assert_equal 2, additions.size
    assert_equal 4, chamfers.size
    chamfers.each do |operation|
      assert_equal 3, operation.fetch(:profile).size
      assert_equal [25, 26.5], mm(operation.fetch(:profile).map { |point| point[0] }.minmax)
    end
  end

  def test_new_square_blind_tenon_defaults_to_one_and_a_half_mm_chamfer
    new_params = BASE_PARAMS.reject { |name, _value| name == 'chamfer_mm' }
    square = mortise(params: new_params)
    assert_equal 1.5, square.fetch(:params).fetch('chamfer_mm')
    assert_equal 4, square.fetch(:operations).count { |operation| operation.values_at(:target, :action) == [:guest, :cut] }

    stored_zero = mortise(params: BASE_PARAMS)
    assert_equal 0, stored_zero.fetch(:params).fetch('chamfer_mm')
    assert_equal 2, stored_zero.fetch(:operations).length
  end

  def test_default_chamfer_leaves_rounded_tips_and_small_stock_untouched
    new_params = BASE_PARAMS.reject { |name, _value| name == 'chamfer_mm' }
    rounded = mortise(params: new_params.merge('corner_profile' => 'rounded_tenon'))
    thin = mortise(params: new_params.merge('width_mm' => 3))
    through = mortise(params: new_params.merge('depth_mm' => 45), variant: 'through')

    [rounded, thin, through].each do |result|
      assert_equal 0, result.fetch(:params).fetch('chamfer_mm')
      assert_equal 2, result.fetch(:operations).length
    end
  end

  def test_default_drawbore_chamfer_reserves_room_between_the_peg_and_tip
    params = BASE_PARAMS.reject { |name, _value| name == 'chamfer_mm' }
    ordinary = mortise(params: params, variant: 'drawbore')
    near_tip = mortise(params: params.merge('drawbore_depth_mm' => 16.8), variant: 'drawbore')
    assert_equal 1.5, ordinary.fetch(:params).fetch('chamfer_mm')
    assert_equal 0, near_tip.fetch(:params).fetch('chamfer_mm')
  end

  def test_rounded_and_relief_profiles_include_the_configured_cutter_radius
    rounded = mortise(params: BASE_PARAMS.merge('corner_profile' => 'rounded', 'tool_diameter_mm' => 5))
    assert_operator rounded.fetch(:operations).first.fetch(:profile).size, :>, 12
    assert_equal [10, 25], transverse_size(rounded.fetch(:operations).first)

    %w[dogbone t_bone].each do |corner|
      result = mortise(params: BASE_PARAMS.merge('corner_profile' => corner, 'tool_diameter_mm' => 4))
      reliefs = result.fetch(:operations).select { |op| op.values_at(:target, :action) == [:host, :cut] }.drop(1)
      assert_equal 4, reliefs.size
      reliefs.each { |operation| assert_equal [4.2, 4.2], transverse_size(operation) }
    end
  end

  def test_wedged_through_has_a_flared_exit_and_two_tip_kerfs
    result = mortise(variant: 'wedged', params: BASE_PARAMS.merge('depth_mm' => 48, 'kerf_mm' => 1,
                                                                'wedge_depth_mm' => 12, 'wedge_flare_mm' => 1))
    flares = result.fetch(:operations).select { |op| op.values_at(:target, :action) == [:host, :cut] }.drop(1)
    kerfs = result.fetch(:operations).select { |op| op.values_at(:target, :action) == [:guest, :cut] }
    assert_equal 2, flares.size
    assert_equal [3, 3], flares.map { |op| op.fetch(:profile).size }
    assert_equal [[-3, 12], [-3, 12]], kerfs.map { |op| mm([op.fetch(:profile).first[0], op.fetch(:extrusion)[0]]) }
    assert_empty result.fetch(:warnings)
  end

  def test_three_half_lap_layouts_share_one_seating_plane
    {
      'corner' => [box([0, 0, 0], [200, 50, 24]), box([150, 0, 0], [200, 200, 24])],
      't_lap' => [box([0, 0, 0], [200, 50, 24]), box([75, 0, 0], [125, 200, 24])],
      'cross_lap' => [box([0, 0, 0], [200, 50, 24]), box([75, -75, 0], [125, 125, 24])]
    }.each do |variant, (host, guest)|
      result = solve('half_lap', variant, host, guest, { 'depth_mm' => '12' })
      host_cut, guest_cut = result.fetch(:operations)
      assert_equal [[:host, :cut], [:guest, :cut]], [host_cut, guest_cut].map { |op| op.values_at(:target, :action) }
      assert_equal [-12, 12], [host_cut, guest_cut].map { |op| mm(op.fetch(:extrusion)).last }
      assert_equal [24, 0], [host_cut, guest_cut].map { |op| mm(op.fetch(:profile).first).last }
      refute validator.intersects?(host_cut, guest_cut)
    end
  end

  def test_half_lap_clearance_and_chamfer_preserve_connected_shoulders
    result = solve('half_lap', 'cross_lap', box([0, 0, 0], [200, 50, 24]),
                   box([75, -75, 0], [125, 125, 24]),
                   { 'cheek_clearance_mm' => 1, 'edge_clearance_mm' => 0.5, 'end_clearance_mm' => 0.2, 'chamfer_mm' => 1 })
    first, second, *chamfers = result.fetch(:operations)
    assert_equal [[74, 126], [0, 50], [24, 24]], first.fetch(:profile).transpose.map { |coordinates| mm(coordinates.minmax) }
    assert_equal [0, 0, 12.2], mm(second.fetch(:extrusion))
    assert_equal 4, chamfers.length
    assert chamfers.all? { |op| op.fetch(:profile).length == 3 }
  end

  def test_half_lap_rejects_unflush_stock_and_wrong_position_category
    host = box([0, 0, 0], [200, 50, 24])
    middle = box([75, -75, 0], [125, 125, 24])
    assert_raises(ArgumentError) { solve('half_lap', 'corner', host, middle) }
    assert_raises(ArgumentError) do
      solve('half_lap', 'cross_lap', host, box([75, -75, 1], [125, 125, 25]))
    end
    assert_raises(ArgumentError) { solve('half_lap', 'cross_lap', host, middle, { 'depth_mm' => 24 }) }
  end

  def test_through_and_stopped_dados_fit_the_shelf_lip_to_the_channel
    host = box([0, 0, 0], [300, 250, 18])
    guest = box([100, 0, 18], [118, 250, 150])
    params = { 'depth_mm' => 6, 'cheek_clearance_mm' => 0, 'edge_clearance_mm' => 0 }
    through = solve('dado_rabbet', 'through', host, guest, params)
    stopped = solve('dado_rabbet', 'stopped', host, guest, params.merge('stop_mm' => 12))

    [[through, [0, 250]], [stopped, [12, 250]]].each do |result, length|
      pocket, lip = result.fetch(:operations)
      assert_equal [[:host, :cut], [:guest, :add]], [pocket, lip].map { |op| op.values_at(:target, :action) }
      [pocket, lip].each do |op|
        assert_equal [[100, 118], length, [18, 18]], op.fetch(:profile).transpose.map { |coordinates| mm(coordinates.minmax) }
        assert_equal [0, 0, -6], mm(op.fetch(:extrusion))
      end
    end
    assert_raises(ArgumentError) { solve('dado_rabbet', 'through', host, box([100, 20, 18], [118, 230, 150]), params) }
  end

  def test_rabbet_opens_along_outer_edge_of_the_host
    host = box([0, 0, 0], [300, 250, 18])
    guest = box([0, 0, 18], [18, 250, 150])
    result = solve('dado_rabbet', 'rabbet', host, guest, { 'depth_mm' => 6, 'cheek_clearance_mm' => 0.2 })
    pocket = result.fetch(:operations).first
    assert_equal [[0, 18.2], [0, 250], [18, 18]], pocket.fetch(:profile).transpose.map { |coordinates| mm(coordinates.minmax) }
    assert_equal 'flush_front', result.fetch(:params).fetch('alignment')
    assert_raises(ArgumentError) { solve('dado_rabbet', 'rabbet', host, box([100, 0, 18], [118, 250, 150])) }
  end

  def test_corner_bridle_leaves_both_host_cheeks_and_one_guest_tongue
    result = solve('bridle_joint', 'corner', box([0, 0, 0], [200, 50, 24]),
                   box([150, 0, 0], [200, 200, 24]),
                   { 'width_mm' => 8, 'cheek_clearance_mm' => 0 })
    fork, lower, upper = result.fetch(:operations)
    assert_equal [[:host, :cut], [:guest, :cut], [:guest, :cut]], result.fetch(:operations).map { |op| op.values_at(:target, :action) }
    assert_equal [[150, 200], [0, 50], [8, 8]], fork.fetch(:profile).transpose.map { |coordinates| mm(coordinates.minmax) }
    assert_equal [0, 0, 8], mm(fork.fetch(:extrusion))
    assert_equal [[0, 0, 8], [0, 0, -8]], [lower, upper].map { |op| mm(op.fetch(:extrusion)) }
    [lower, upper].each { |cheek| refute validator.intersects?(fork, cheek) }
  end

  def test_t_bridle_uses_the_fork_on_the_terminating_stock
    host = box([0, 0, 0], [200, 50, 24])
    guest = box([150, -75, 0], [200, 125, 24])
    result = solve('bridle_joint', 't_bridle', host, guest, { 'width_mm' => '9.5', 'cheek_clearance_mm' => 0.25 })
    assert_equal [0, 0, 10], mm(result.fetch(:operations).first.fetch(:extrusion))
    assert_raises(ArgumentError) { solve('bridle_joint', 't_bridle', guest, host) }
    assert_raises(ArgumentError) { solve('bridle_joint', 't_bridle', host, guest, { 'width_mm' => 24 }) }
  end

  def test_dowel_array_drills_opposite_faces_at_the_same_positions
    result = solve('dowel_domino', 'dowel', fixture_host, fixture_guest,
                   { 'tool_diameter_mm' => 8, 'count' => 2, 'spacing_mm' => 24, 'depth_mm' => 14, 'guest_depth_mm' => 17 })
    operations = result.fetch(:operations)
    assert_equal %i[host guest host guest], operations.map { |operation| operation.fetch(:target) }
    assert_equal [[-14, 0, 0], [17, 0, 0]] * 2, operations.map { |operation| mm(operation.fetch(:extrusion)) }
    assert_equal [[45, 22.5, 195.5], [45, 22.5, 195.5], [45, 22.5, 219.5], [45, 22.5, 219.5]],
                 operations.map { |operation| profile_center_mm(operation) }
    operations.each { |operation| assert_equal [8, 8], transverse_size(operation) }
  end

  def test_loose_tenon_routes_matching_rounded_slots_and_rejects_an_overfilled_array
    parameters = { 'width_mm' => 8, 'height_mm' => 18, 'tool_diameter_mm' => 6, 'count' => 2, 'spacing_mm' => 23 }
    result = solve('dowel_domino', 'loose_tenon', fixture_host, fixture_guest, parameters)
    assert_equal 4, result.fetch(:operations).size
    result.fetch(:operations).each do |operation|
      assert_operator operation.fetch(:profile).size, :>, 12
      assert_equal [8, 18], transverse_size(operation)
    end
    [{ 'spacing_mm' => 15 }, { 'count' => 2.25 }, { 'count' => 4 }, { 'depth_mm' => 45 }, { 'tool_diameter_mm' => 9 }].each do |changes|
      assert_raises(ArgumentError) do
        solve('dowel_domino', 'loose_tenon', fixture_host, fixture_guest, parameters.merge(changes))
      end
    end
  end

  def test_finger_joint_alternates_full_depth_slots_across_the_seam
    host, guest = box_corner_fixture
    result = solve('finger_joint', 'box', host, guest, { 'count' => 2 })
    operations = result.fetch(:operations)
    assert_equal %i[host guest host guest], operations.map { |op| op.fetch(:target) }
    assert_equal [[0, 25], [25, 50], [50, 75], [75, 100]], operations.map { |op| mm(op.fetch(:profile).map(&:last).minmax) }
    assert_equal [[-18, 0, 0], [0, 18, 0]] * 2, operations.map { |op| mm(op.fetch(:extrusion)) }
    assert_in_delta 18 * 18 * 100, total_cut_volume_mm(operations), 1e-5
    assert_raises(ArgumentError) do
      solve('finger_joint', 'box', host, box([100, 0, 0], [118, 150, 100]))
    end
  end

  def test_through_dovetail_has_matching_tapered_tails_and_socket_pairs
    host, guest = box_corner_fixture
    result = solve('dovetail', 'through', host, guest, { 'count' => 2, 'width_mm' => 20 })
    operations = result.fetch(:operations)
    assert_equal %i[host host guest guest guest], operations.map { |op| op.fetch(:target) }
    first = operations.first.fetch(:profile).map { |p| mm(p) }.sort
    assert_equal [[200, 0, 12], [200, 0, 38], [200, 18, 15], [200, 18, 35]], first
    assert_in_delta 18 * 18 * 100, total_cut_volume_mm(operations), 1e-5
  end

  def test_half_blind_dovetail_leaves_full_unbroken_face_on_pin_board
    host, guest = box_corner_fixture
    result = solve('dovetail', 'half_blind', host, guest, { 'count' => 2, 'blind_back_mm' => 5 })
    operations = result.fetch(:operations)
    host_cuts = operations.select { |op| op.fetch(:target) == :host }
    host_cuts.each { |op| assert_equal [5, 18], mm(op.fetch(:profile).map { |p| p[1] }.minmax) }
    guest_trim = operations.find { |op| op.fetch(:target) == :guest }
    assert_equal [0, 5, 0], mm(guest_trim.fetch(:extrusion))
    assert_in_delta 18 * 18 * 100, total_cut_volume_mm(operations), 1e-5
    assert_raises(ArgumentError) { solve('dovetail', 'half_blind', host, guest, { 'blind_back_mm' => 18 }) }
    assert_raises(ArgumentError) { solve('dovetail', 'through', host, guest, { 'count' => 10, 'width_mm' => 7 }) }
  end

  def test_minifix_18_mm_pattern_uses_three_intersecting_hardware_bores
    host, shelf = cabinet_shelf_fixture
    result = solve('cam_lock', 'cam_lock', host, shelf, { 'count' => 1 })
    pilot, recess, passage = result.fetch(:operations)
    assert_equal %i[host guest guest], result.fetch(:operations).map { |op| op.fetch(:target) }
    assert_equal [[-12, 0, 0], [0, 0, 13.5], [24, 0, 0]], [pilot, recess, passage].map { |op| mm(op.fetch(:extrusion)) }
    assert_equal [[18, 150, 169], [42, 150, 160], [18, 150, 169]], [pilot, recess, passage].map { |op| profile_center_mm(op) }
    assert_equal [5, 5], transverse_size(pilot)
    assert_equal [8, 8], transverse_size(passage)
    assert_equal [15, 15, 0], mm(recess.fetch(:profile).transpose.map { |axis| axis.max - axis.min })
    assert validator.intersects?(recess, passage)
    assert_equal '262.26.034', result.fetch(:params).fetch('cam_sku')
    assert_equal '262.27.921', result.fetch(:params).fetch('bolt_sku')
    assert_raises(ArgumentError) { solve('cam_lock', 'cam_lock', host, shelf, { 'bolt_setback_mm' => 30 }) }
    assert_raises(ArgumentError) do
      solve('cam_lock', 'cam_lock', host, box([18, 0, 160], [400, 300, 170]), { 'count' => 1 })
    end
  end

  def test_shelf_pins_drill_only_the_cabinet_side_at_two_37_mm_setbacks
    host, shelf = cabinet_shelf_fixture
    result = solve('cam_lock', 'shelf_pin', host, shelf)
    operations = result.fetch(:operations)
    assert_equal 6, operations.size
    assert operations.all? { |op| op.values_at(:target, :action) == [:host, :cut] }
    assert_equal [37, 263].product([125.5, 157.5, 189.5]).map { |y, z| [18, y, z] },
                 operations.map { |op| profile_center_mm(op) }
    operations.each do |op|
      assert_equal [5, 5], transverse_size(op)
      assert_equal [-8, 0, 0], mm(op.fetch(:extrusion))
    end
    assert_raises(ArgumentError) { solve('cam_lock', 'shelf_pin', host, shelf, { 'setback_mm' => 160 }) }
    assert_raises(ArgumentError) { solve('cam_lock', 'shelf_pin', host, shelf, { 'depth_mm' => 18 }) }
  end

  def test_angled_tenon_trims_the_precise_miter_and_follows_rail_grain
    host, guest = angled_rail_fixture
    result = mortise(host: host, guest: guest, variant: 'angled')
    pocket, trim, tongue = result.fetch(:operations)
    assert_equal [[:host, :cut], [:guest, :cut], [:guest, :add]], result.fetch(:operations).map { |op| op.values_at(:target, :action) }
    assert_in_delta 30, result.fetch(:params).fetch('angle_deg'), 1e-7
    assert_equal [-17.320508, -10, 0], mm(pocket.fetch(:extrusion))
    assert_equal mm(pocket.fetch(:extrusion)), mm(tongue.fetch(:extrusion))
    assert_equal [[45, 39.226497, 57.5], [45, 39.226497, 82.5], [45, 50.773503, 57.5], [45, 50.773503, 82.5]],
                 tongue.fetch(:profile).map { |point| mm(point) }.sort
    assert_in_delta 30 * 20 * 50, total_cut_volume_mm([trim]), 1e-5
    assert_equal [0, 0, 50], mm(trim.fetch(:extrusion))
    assert_empty result.fetch(:warnings)
  end

  def test_angled_tenon_rejects_insufficient_stock_and_compound_miter
    host, guest = angled_rail_fixture
    assert_raises(ArgumentError) { mortise(host: host, guest: guest, variant: 'angled', params: BASE_PARAMS.merge('depth_mm' => 31)) }
    host, compound_guest = angled_rail_fixture(pitch: Math::PI / 18)
    assert_raises(ArgumentError) { mortise(host: host, guest: compound_guest, variant: 'angled') }
    assert_raises(ArgumentError) { mortise(variant: 'angled') }
  end

  private

  def mortise(params: BASE_PARAMS, variant: 'blind', host: fixture_host, guest: fixture_guest)
    solve('mortise_tenon', variant, host, guest, params)
  end

  def solve(kind, variant, host, guest, params = {})
    catalog.solve(host_box: host, guest_box: guest, kind: kind, variant: variant, params: params)
  end

  def catalog
    Bima::JoineryStudio::Joints::Catalog
  end

  def vector
    Bima::JoineryStudio::Math3D::Vector3
  end

  def validator
    Bima::JoineryStudio::StructuralValidator
  end

  def translated(operation, offset)
    operation.merge(profile: operation.fetch(:profile).map { |point| vector.add(point, inches(offset)) })
  end

  def transverse_size(operation)
    limits = operation.fetch(:profile).transpose.drop(1).map(&:minmax)
    mm(limits.map { |low, high| high - low })
  end

  def profile_center_mm(operation)
    mm(operation.fetch(:profile).transpose.map { |coordinates| coordinates.sum / coordinates.length })
  end

  def box_corner_fixture
    [box([0, 0, 0], [200, 18, 100]), box([182, 0, 0], [200, 150, 100])]
  end

  def cabinet_shelf_fixture
    [box([0, 0, 0], [18, 300, 500]), box([18, 0, 160], [400, 300, 178])]
  end

  def angled_rail_fixture(pitch: 0)
    turn = Math::PI / 6
    cosine = Math.cos(turn)
    sine = Math.sin(turn)
    axes = [[cosine * Math.cos(pitch), sine * Math.cos(pitch), Math.sin(pitch)], [-sine, cosine, 0],
            [-cosine * Math.sin(pitch), -sine * Math.sin(pitch), Math.cos(pitch)]]
    [box([0, 0, 0], [45, 90, 140]), box([-30, -10, -25], [130, 10, 25], axes: axes, origin: [45, 45, 70])]
  end

  def total_cut_volume_mm(operations)
    operations.sum do |operation|
      first, *points = operation.fetch(:profile)
      offsets = points.map { |point| vector.subtract(point, first) }
      area_offset = offsets.each_cons(2).sum do |a, b|
        vector.dot(vector.cross(a, b), operation.fetch(:extrusion)).abs * 0.5
      end
      area_offset * MM_PER_INCH**3
    end
  end

  def fixture_host(axes: IDENTITY, origin: [0, 0, 0])
    box([0, 0, 0], [45, 45, 280], axes: axes, origin: origin)
  end

  def fixture_guest(axes: IDENTITY, origin: [0, 0, 0])
    box([45, 10, 180], [345, 35, 235], axes: axes, origin: origin)
  end

  def box(minimum, maximum, axes: IDENTITY, origin: [0, 0, 0])
    matrix = axes.flat_map { |axis| [*axis, 0] } + [*inches(origin), 1]
    Bima::JoineryStudio::Math3D::OrientedBox.from_bounds(inches(minimum), inches(maximum), matrix)
  end

  def inches(values)
    values.map { |value| value / MM_PER_INCH }
  end

  def mm(values)
    values.map { |value| (value * MM_PER_INCH).round(6) }
  end
end
