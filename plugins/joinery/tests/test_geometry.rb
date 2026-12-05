# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../src/joinery_studio/core/math/contact_analyzer'

class JoineryGeometryTest < Minitest::Test
  Math3D = Bima::JoineryStudio::Math3D
  IDENTITY_AXES = [[1, 0, 0], [0, 1, 0], [0, 0, 1]].map(&:freeze).freeze

  def test_decomposes_composed_column_major_transform_with_mirror_and_scale
    # Parent Z rotation and translation, multiplied by the mirrored/scaled child.
    world = matrix([[0, -2, 0], [-3, 0, 0], [0, 0, 4]], [6, 2, 6]).freeze
    analysis = Math3D::MatrixDecomposer.analyze(world)

    assert_equal [[0, -1, 0], [-1, 0, 0], [0, 0, 1]], analysis.axes
    assert_equal [2, 3, 4], analysis.scale
    assert_equal [6, 2, 6], analysis.origin
    assert_predicate analysis, :mirrored?
    assert_predicate analysis, :non_uniform?
    refute_predicate analysis, :sheared?
    refute_predicate analysis, :degenerate?

    bounds = Math3D::OrientedBox.from_bounds([1, 2, 3].freeze, [3, 4, 5].freeze, world)
    assert_equal [-3, -2, 22], bounds.center
    assert_equal [2, 3, 4], bounds.half_sizes
    assert_equal [0, 0, 18], bounds.corners[0]
    assert_equal [0, -4, 18], bounds.corners[1]
    assert_equal [-6, 0, 18], bounds.corners[2]
    assert_equal [0, 0, 26], bounds.corners[4]
    assert_equal [-6, -4, 26], bounds.corners[7]
  end

  def test_canonicalizes_affine_homogeneous_uniform_scale
    scaled = matrix(IDENTITY_AXES, [4, 6, 8])
    scaled[15] = 0.5
    analysis = Math3D::MatrixDecomposer.analyze(scaled)

    assert_equal [2, 2, 2], analysis.scale
    assert_equal [8, 12, 16], analysis.origin
    refute_predicate analysis, :non_uniform?
    refute_predicate analysis, :mirrored?
  end

  def test_rejects_shear_from_rotating_a_child_under_nonuniform_parent_scale
    diagonal = ::Math.sqrt(0.5)
    skew = matrix([[2 * diagonal, diagonal, 0], [-2 * diagonal, diagonal, 0], [0, 0, 1]])

    assert_predicate Math3D::MatrixDecomposer.analyze(skew), :sheared?
    assert_raises(ArgumentError) { bounds_from_matrix(skew) }
  end

  def test_detects_zero_and_linearly_dependent_axes
    [matrix([[0, 0, 0], [0, 1, 0], [0, 0, 1]]), matrix([[1, 0, 0], [1, 0, 0], [0, 0, 1]])].each do |invalid|
      assert_predicate Math3D::MatrixDecomposer.analyze(invalid), :degenerate?
      assert_raises(ArgumentError) { bounds_from_matrix(invalid) }
    end
  end

  def test_rejects_non_affine_and_non_finite_matrices
    perspective = matrix
    perspective[3] = 0.25
    invalid_number = matrix
    invalid_number[12] = Float::NAN

    [perspective, invalid_number, matrix.first(15)].each do |invalid|
      assert_raises(ArgumentError) { Math3D::MatrixDecomposer.analyze(invalid) }
    end
  end

  def test_rejects_zero_volume_and_reversed_bounds
    assert_raises(ArgumentError) { Math3D::OrientedBox.from_bounds([0, 0, 0], [1, 1, 0], matrix) }
    assert_raises(ArgumentError) { Math3D::OrientedBox.from_bounds([0, 2, 0], [1, 1, 1], matrix) }
  end

  def test_sat_uses_normalized_edge_cross_product_axes
    root3 = ::Math.sqrt(3.0)
    axes = [[1, 1, 1].map { |value| value / root3 },
            [2, -1 + root3, -1 - root3].map { |value| value / (2 * root3) },
            [-2, 1 + root3, 1 - root3].map { |value| value / (2 * root3) }]
    a = box(half_sizes: [2, 0.2, 0.2])
    b = box([0, -0.61 / ::Math.sqrt(2), 0.61 / ::Math.sqrt(2)], axes: axes, half_sizes: [2, 0.2, 0.2])

    # The six face normals overlap. Only the cross product of the two long axes separates them.
    assert_in_delta 0.61 - 0.4 * ::Math.sqrt(2), Math3D::ObbCollider.separation(a, b), 1e-9
    assert_equal :separated, analyze(a, b).status
  end

  def test_flush_rectangles_clip_to_their_shared_face
    result = analyze(box, box([2, 0.5, 0.25]))

    assert_equal :contact, result.status
    assert_equal 0.0, result.gap
    assert_equal :first, result.host
    assert_equal [[1, -0.5, -0.75], [1, -0.5, 1], [1, 1, -0.75], [1, 1, 1]], result.polygon.sort
  end

  def test_rotated_faces_clip_into_an_octagon_with_outward_winding_on_a_mirror
    diagonal = ::Math.sqrt(0.5)
    mirror = [[1, 0, 0], [0, 1, 0], [0, 0, -1]]
    twist = [[1, 0, 0], [0, diagonal, diagonal], [0, -diagonal, diagonal]]
    result = analyze(box(axes: mirror), box([2, 0, 0], axes: twist))

    assert_equal :contact, result.status
    assert_equal 8, result.polygon.length
    assert result.polygon.all? { |point| point[0] == 1.0 }
    assert_in_delta 8 * (::Math.sqrt(2) - 1), yz_area(result.polygon), 1e-9
  end

  def test_rotates_contact_plane_in_world_coordinates
    angle = 17.5 * ::Math::PI / 180
    cosine = ::Math.cos(angle)
    sine = ::Math.sin(angle)
    axes = [[cosine, sine, 0], [-sine, cosine, 0], [0, 0, 1]]
    world_center = [3, -2, 4]
    neighbor = [3 + 2 * cosine, -2 + 2 * sine, 4]
    result = analyze(box(world_center, axes: axes), box(neighbor, axes: axes))

    assert_equal :contact, result.status
    assert_equal 4, result.polygon.length
    result.polygon.each do |x, y, z|
      assert_in_delta 1, (x - 3) * cosine + (y + 2) * sine, 1e-9
      assert_in_delta 1, (-(x - 3) * sine + (y + 2) * cosine).abs, 1e-9
      assert_in_delta 1, (z - 4).abs, 1e-9
    end
  end

  def test_gap_snaps_at_one_millimeter_in_world_inches
    millimeter = 1.0 / 25.4
    result = analyze(box, box([2 + millimeter, 0, 0]))

    assert_equal :gap, result.status
    assert_in_delta millimeter, result.gap, 1e-9
    assert_equal 4, result.polygon.length
    assert_equal :separated, analyze(box, box([2 + 1.01 * millimeter, 0, 0])).status
    assert_equal :separated, analyze(box, box([2.01, 0, 0]), gap_tolerance: 0).status
  end

  def test_end_grain_guest_targets_side_grain_host_face_across_a_gap
    guest = box(half_sizes: [2, 1, 1])
    host = box([3.02, 0, 0], half_sizes: [1, 3, 0.5])

    result = analyze(guest, host)
    assert_equal :second, result.host
    assert_equal :gap, result.status
    assert_in_delta 0.02, result.gap, 1e-9
    assert_equal 4, result.polygon.length
    assert result.polygon.all? { |point| (point[0] - 2.02).abs < 1e-9 }
    assert_in_delta(-2, yz_area(result.polygon), 1e-9)
    assert_equal :first, analyze(host, guest).host
  end

  def test_edge_and_corner_contacts_have_no_planar_patch
    [[2, 2, 0], [2, 2, 2]].each do |center|
      result = analyze(box, box(center))
      assert_equal :edge_contact, result.status
      assert_empty result.polygon
      assert_nil result.gap
    end
  end

  def test_tilted_box_touching_along_an_edge_has_no_planar_patch
    angle = 17.5 * ::Math::PI / 180
    cosine = ::Math.cos(angle)
    sine = ::Math.sin(angle)
    tilt = [[cosine, sine, 0], [-sine, cosine, 0], [0, 0, 1]]
    result = analyze(box, box([1 + cosine + sine, 0, 0], axes: tilt))

    assert_equal :edge_contact, result.status
    assert_empty result.polygon
  end

  def test_volume_overlap_never_produces_a_face_patch
    result = analyze(box, box([1.98, 0, 0]))

    assert_equal :overlap, result.status
    assert_empty result.polygon
    assert_nil result.gap
  end

  def test_close_boxes_without_a_shared_face_are_separated
    result = analyze(box, box([2.005, 2.005, 0]))

    assert_equal :separated, result.status
    assert_empty result.polygon
    assert_nil result.gap
  end

  private

  def matrix(axes = IDENTITY_AXES, origin = [0, 0, 0])
    axes.flat_map { |axis| [*axis, 0] } + [*origin, 1]
  end

  def bounds_from_matrix(transform)
    Math3D::OrientedBox.from_bounds([-1, -1, -1], [1, 1, 1], transform)
  end

  def box(center = [0, 0, 0], axes: IDENTITY_AXES, half_sizes: [1, 1, 1])
    Math3D::OrientedBox.from_bounds(half_sizes.map { |size| -size }, half_sizes, matrix(axes, center))
  end

  def analyze(first, second, **options)
    Math3D::ContactAnalyzer.analyze(first, second, **options)
  end

  def yz_area(polygon)
    twice_area = polygon.each_with_index.sum do |point, index|
      following = polygon[(index + 1) % polygon.length]
      point[1] * following[2] - point[2] * following[1]
    end
    twice_area / 2.0
  end
end
