# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'support/sketchup_stub'
require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/api'

class CadOpsEnginesTest < Minitest::Test
  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
  end

  def make_part(name: 'Balok', w_mm: 200.0, d_mm: 100.0, h_mm: 18.0)
    w = w_mm / 25.4
    d = d_mm / 25.4
    h = h_mm / 25.4
    defn = Sketchup::ComponentDefinition.new(name)
    defn.entities.add_face([0, 0, 0], [w, 0, 0], [w, d, 0], [0, d, 0])
    defn.entities.add_face([0, 0, h], [w, 0, h], [w, d, h], [0, d, h])
    grp = Sketchup::Group.new(defn, Geom::Transformation.new, name)
    @model.entities.add_raw(grp)
    grp
  end

  def test_bevel_profiles_generate_expected_points
    profiles = Bima::CadOps::Engines::BevelProfiles.all_profiles
    assert_equal 7, profiles.length

    chamfer = Bima::CadOps::Engines::BevelProfiles.points_for('chamfer')
    assert_equal [[1.0, 0.0], [0.0, 1.0]], chamfer

    fillet = Bima::CadOps::Engines::BevelProfiles.points_for('fillet', segments: 4)
    assert_equal 5, fillet.length
    assert_equal [1.0, 0.0], fillet.first
    assert_equal [0.0, 1.0], fillet.last

    flipped = Bima::CadOps::Engines::BevelProfiles.points_for('step', flip: true)
    assert_equal [[1.0, 0.0], [1.0, 1.0], [0.0, 1.0]], flipped

    inverted = Bima::CadOps::Engines::BevelProfiles.points_for('fillet', segments: 2, invert: true)
    assert_equal 3, inverted.length
  end

  def test_deform_point_math_for_all_five_modes
    bmin = [0.0, 0.0, 0.0]
    bmax = [4.0, 4.0, 10.0]

    # Taper shrinks top width while keeping base fixed
    top_taper = Bima::CadOps::Engines::DeformEngine.deform_point([4.0, 4.0, 10.0], bmin, bmax, mode: 'taper', axis: 'Z', amount: 10.0)
    base_taper = Bima::CadOps::Engines::DeformEngine.deform_point([4.0, 4.0, 0.0], bmin, bmax, mode: 'taper', axis: 'Z', amount: 10.0)
    assert_operator top_taper[0], :<, 4.0
    assert_in_delta 4.0, base_taper[0], 1e-6

    # Bend curves Z tip forward along X
    top_bend = Bima::CadOps::Engines::DeformEngine.deform_point([2.0, 2.0, 10.0], bmin, bmax, mode: 'bend', axis: 'Z', amount: 45.0)
    assert_operator top_bend[0], :>, 2.0
    assert_operator top_bend[2], :<, 10.0

    # Twist rotates top 90 deg around Z center (2, 2)
    top_twist = Bima::CadOps::Engines::DeformEngine.deform_point([4.0, 2.0, 10.0], bmin, bmax, mode: 'twist', axis: 'Z', amount: 90.0)
    assert_in_delta 2.0, top_twist[0], 1e-5
    assert_in_delta 4.0, top_twist[1], 1e-5

    # Shear shifts top along X
    top_shear = Bima::CadOps::Engines::DeformEngine.deform_point([2.0, 2.0, 10.0], bmin, bmax, mode: 'shear', axis: 'Z', amount: 15.0)
    assert_operator top_shear[0], :>, 2.0

    # Stretch moves outer ends symmetrically without distorting end features
    end_hi = Bima::CadOps::Engines::DeformEngine.deform_point([2.0, 2.0, 9.0], bmin, bmax, mode: 'stretch', axis: 'Z', stretch_mm: 50.8)
    end_lo = Bima::CadOps::Engines::DeformEngine.deform_point([2.0, 2.0, 1.0], bmin, bmax, mode: 'stretch', axis: 'Z', stretch_mm: 50.8)
    assert_in_delta 10.0, end_hi[2], 1e-6
    assert_in_delta 0.0, end_lo[2], 1e-6
  end

  def test_mirror_engine_reflection_transform_and_keep_original
    part = make_part(name: 'Papan_Kiri')
    @model.selection.set([part])

    res = Bima::CadOps::API.apply_mirror(@model, axis: 'X', keep_original: true, manage_operation: false)
    assert res['ok']
    assert_equal 'X', res['axis']
    assert_equal 'Papan_Kiri_Mirror_X', res['created_name']
    assert_equal 2, part.definition.instances.length
    assert_empty @model.operations
  end

  def test_boolean_engine_validates_two_distinct_objects_and_shared_guard
    a = make_part(name: 'Target')
    defn_shared = a.definition
    c1 = Sketchup::ComponentInstance.new(defn_shared, Geom::Transformation.new, 'C1')
    c2 = Sketchup::ComponentInstance.new(defn_shared, Geom::Transformation.translation([20, 0, 0]), 'C2')
    @model.entities.add_raw(c1)
    @model.entities.add_raw(c2)
    @model.selection.set([c1, a])

    err = assert_raises(ArgumentError) do
      Bima::CadOps::API.apply_boolean(@model, operation: 'subtract', component_mode: 'reject')
    end
    assert_match(/Shared component/i, err.message)

    @model.selection.set([a])
    err2 = assert_raises(ArgumentError) do
      Bima::CadOps::API.apply_boolean(@model, operation: 'subtract')
    end
    assert_match(/Select 2 objects/i, err2.message)
  end

  def test_bevel_corner_math_and_sketchup_length_tolerance_guard
    be = Bima::CadOps::Engines::BevelEngine

    # 1. Three orthogonal planes intersecting at (10 - r, r, 18 - r)
    r = 0.2
    center = be.send(
      :solve_three_planes,
      Geom::Vector3d.new(-1, 0, 0), Geom::Point3d.new(10.0 - r, 0.0, 18.0),
      Geom::Vector3d.new(0, 1, 0), Geom::Point3d.new(10.0, r, 18.0),
      Geom::Vector3d.new(0, 0, -1), Geom::Point3d.new(10.0, 0.0, 18.0 - r)
    )
    refute_nil center
    assert_in_delta 10.0 - r, center.x, 1e-6
    assert_in_delta r, center.y, 1e-6
    assert_in_delta 18.0 - r, center.z, 1e-6

    # 2. Triangular Coons interpolation on a 3-way rounded corner (centered at O=(0,0,0)):
    # At i=1, j=1 with m=4, k=2 so point is closer to c0=(r,0,0) than to c1/c2,
    # and strictly symmetric in (y, z) because j == k? No, i=1, j=1, k=2 -> symmetric in (x=r*w, ?):
    # Actually test at i=1, j=1, k=2 (symmetry between y and z? No: u=i/m=1/4 -> c1(0,r,0), v=j/m=1/4 -> c2(0,0,r), w=k/m=2/4 -> c0(r,0,0)):
    # Since u == v (i == j == 1), Y and Z must be identical! And since s0 starts at c0->c1 and s2 starts at c2->c0:
    segs = 4
    c0 = Geom::Point3d.new(r, 0.0, 0.0)
    c1 = Geom::Point3d.new(0.0, r, 0.0)
    c2 = Geom::Point3d.new(0.0, 0.0, r)
    s0 = (0..segs).map { |idx| t = (Math::PI * 0.5 * idx) / segs; Geom::Point3d.new(r * Math.cos(t), r * Math.sin(t), 0.0) }
    s1 = (0..segs).map { |idx| t = (Math::PI * 0.5 * idx) / segs; Geom::Point3d.new(0.0, r * Math.cos(t), r * Math.sin(t)) }
    s2 = (0..segs).map { |idx| t = (Math::PI * 0.5 * idx) / segs; Geom::Point3d.new(r * Math.sin(t), 0.0, r * Math.cos(t)) }
    mid = be.send(:triangular_coons_point, s0, s1, s2, c0, c1, c2, 1, 1, segs)
    assert_operator mid.x, :>, 0.0
    assert_operator mid.y, :>, 0.0
    assert_operator mid.z, :>, 0.0
    assert_in_delta mid.y, mid.z, 1e-6

    # 3. Ensure point_distance returns plain Float even when .distance mimics SketchUp Length#< (1e-3 tol)
    fake_length = Object.new
    def fake_length.to_f; 0.0; end
    def fake_length.<(_other); false; end
    p_a = Object.new
    p_a.define_singleton_method(:distance) { |_other| fake_length }
    dist = be.send(:point_distance, p_a, Geom::Point3d.new(0, 0, 0))
    assert_kind_of Float, dist
    assert_operator dist, :<, be::TOL
  end

  def test_boolean_overlap_and_ray_triangle_classification
    bool = Bima::CadOps::Engines::BooleanEngine

    bb1 = Geom::BoundingBox.new.add([0, 0, 0]).add([10, 10, 10])
    bb2 = Geom::BoundingBox.new.add([5, 5, 5]).add([15, 15, 15])
    bb3 = Geom::BoundingBox.new.add([12, 0, 0]).add([20, 10, 10])
    assert bool.bounds_overlap?(bb1, bb2)
    refute bool.bounds_overlap?(bb1, bb3)

    # Build unit cube [0,1]^3 as 12 triangles (outward facing)
    p = [
      Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(1, 0, 0),
      Geom::Point3d.new(1, 1, 0), Geom::Point3d.new(0, 1, 0),
      Geom::Point3d.new(0, 0, 1), Geom::Point3d.new(1, 0, 1),
      Geom::Point3d.new(1, 1, 1), Geom::Point3d.new(0, 1, 1)
    ]
    tris = [
      [p[0], p[2], p[1]], [p[0], p[3], p[2]], # z=0
      [p[4], p[5], p[6]], [p[4], p[6], p[7]], # z=1
      [p[0], p[1], p[5]], [p[0], p[5], p[4]], # y=0
      [p[2], p[3], p[7]], [p[2], p[7], p[6]], # y=1
      [p[0], p[4], p[7]], [p[0], p[7], p[3]], # x=0
      [p[1], p[2], p[6]], [p[1], p[6], p[5]]  # x=1
    ]
    cube_bb = Geom::BoundingBox.new.add([0, 0, 0], [1, 1, 1])

    assert bool.point_in_triangles?(Geom::Point3d.new(0.5, 0.5, 0.5), tris, cube_bb)
    refute bool.point_in_triangles?(Geom::Point3d.new(1.5, 0.5, 0.5), tris, cube_bb)
    refute bool.point_in_triangles?(Geom::Point3d.new(-0.2, 0.2, 0.5), tris, cube_bb)
  end

  def test_wave1_engines_pure_math_helpers
    # Slice cut coordinate clamping
    slice = Bima::CadOps::Engines::SliceEngine
    assert_in_delta 15.0, slice.compute_cut_coord(10.0, 20.0, position_pct: 50.0), 1e-6
    assert_in_delta 10.2, slice.compute_cut_coord(10.0, 20.0, position_pct: 0.0), 1e-6

    # Shell thickness safety clamp
    shell = Bima::CadOps::Engines::ShellEngine
    eff, clamped = shell.clamp_wall_thickness(1.0, 1.0)
    assert clamped
    assert_in_delta 0.45, eff, 1e-6

    # Thicken miter compensation at 90-degree corner (+Z and +X -> (1, 0, 1))
    thicken = Bima::CadOps::Engines::ThickenEngine
    mvec = thicken.miter_offset_vector([Geom::Vector3d.new(0, 0, 1), Geom::Vector3d.new(1, 0, 0)])
    assert_in_delta 1.0, mvec.x, 1e-5
    assert_in_delta 1.0, mvec.z, 1e-5

    # Loft uniform resampling & anti-twist seam alignment
    loft = Bima::CadOps::Engines::LoftEngine
    sq = [
      Geom::Point3d.new(-1, -1, 0), Geom::Point3d.new(1, -1, 0),
      Geom::Point3d.new(1, 1, 0), Geom::Point3d.new(-1, 1, 0)
    ]
    res = loft.resample_closed_loop(sq, 8)
    assert_equal 8, res.length
    shifted = res.rotate(3)
    aligned = loft.align_loop_seam(res, shifted)
    assert_in_delta 0.0, res.first.distance(aligned.first), 1e-6

    # MeshSanitizer close_holes! non-planar loop trace
    v0 = Sketchup::Vertex.new(Geom::Point3d.new(0, 0, 0))
    v1 = Sketchup::Vertex.new(Geom::Point3d.new(1, 0, 0))
    v2 = Sketchup::Vertex.new(Geom::Point3d.new(1, 1, 0))
    e0 = Sketchup::Edge.new(v0, v1)
    e1 = Sketchup::Edge.new(v1, v2)
    e2 = Sketchup::Edge.new(v2, v0)
    loops = Bima::CadOps::MeshSanitizer.trace_open_loops([e0, e1, e2])
    assert_equal 1, loops.length
    assert_equal 3, loops.first.length
  end
end
