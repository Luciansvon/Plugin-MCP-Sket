# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'support/sketchup_stub'
require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/api'

class CadOpsCoreTest < Minitest::Test
  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
  end

  def build_box_definition(name: 'Panel', w_mm: 600.0, d_mm: 400.0, h_mm: 18.0, material_name: 'HPL Oak')
    w = w_mm / 25.4
    d = d_mm / 25.4
    h = h_mm / 25.4
    defn = Sketchup::ComponentDefinition.new(name)
    mat = Sketchup::Material.new(material_name)

    p000 = Sketchup::Vertex.new(Geom::Point3d.new(0, 0, 0))
    p100 = Sketchup::Vertex.new(Geom::Point3d.new(w, 0, 0))
    p110 = Sketchup::Vertex.new(Geom::Point3d.new(w, d, 0))
    p010 = Sketchup::Vertex.new(Geom::Point3d.new(0, d, 0))
    p001 = Sketchup::Vertex.new(Geom::Point3d.new(0, 0, h))
    p101 = Sketchup::Vertex.new(Geom::Point3d.new(w, 0, h))
    p111 = Sketchup::Vertex.new(Geom::Point3d.new(w, d, h))
    p011 = Sketchup::Vertex.new(Geom::Point3d.new(0, d, h))

    edges = {
      b0: Sketchup::Edge.new(p000, p100),
      b1: Sketchup::Edge.new(p100, p110),
      b2: Sketchup::Edge.new(p110, p010),
      b3: Sketchup::Edge.new(p010, p000),
      t0: Sketchup::Edge.new(p001, p101),
      t1: Sketchup::Edge.new(p101, p111),
      t2: Sketchup::Edge.new(p111, p011),
      t3: Sketchup::Edge.new(p011, p001),
      v0: Sketchup::Edge.new(p000, p001),
      v1: Sketchup::Edge.new(p100, p101),
      v2: Sketchup::Edge.new(p110, p111),
      v3: Sketchup::Edge.new(p010, p011)
    }

    faces = [
      Sketchup::Face.new(vertices: [p000, p010, p110, p100], edges: [edges[:b3], edges[:b2], edges[:b1], edges[:b0]], normal: Geom::Vector3d.new(0, 0, -1), area: w * d),
      Sketchup::Face.new(vertices: [p001, p101, p111, p011], edges: [edges[:t0], edges[:t1], edges[:t2], edges[:t3]], normal: Geom::Vector3d.new(0, 0, 1), area: w * d),
      Sketchup::Face.new(vertices: [p000, p100, p101, p001], edges: [edges[:b0], edges[:v1], edges[:t0], edges[:v0]], normal: Geom::Vector3d.new(0, -1, 0), area: w * h),
      Sketchup::Face.new(vertices: [p100, p110, p111, p101], edges: [edges[:b1], edges[:v2], edges[:t1], edges[:v1]], normal: Geom::Vector3d.new(1, 0, 0), area: d * h),
      Sketchup::Face.new(vertices: [p110, p010, p011, p111], edges: [edges[:b2], edges[:v3], edges[:t2], edges[:v2]], normal: Geom::Vector3d.new(0, 1, 0), area: w * h),
      Sketchup::Face.new(vertices: [p010, p000, p001, p011], edges: [edges[:b3], edges[:v0], edges[:t3], edges[:v3]], normal: Geom::Vector3d.new(-1, 0, 0), area: d * h)
    ]

    faces.each do |face|
      face.material = mat
      face.edges.each { |e| e.faces << face }
      defn.entities.add_raw(face)
    end
    edges.each_value { |edge| defn.entities.add_raw(edge) }
    defn
  end

  def test_instance_resolver_supports_nested_paths_and_names
    outer_def = Sketchup::ComponentDefinition.new('Kabinet')
    inner_def = build_box_definition(name: 'Daun_Meja', w_mm: 800, d_mm: 500, h_mm: 18)
    inner_inst = Sketchup::Group.new(inner_def, Geom::Transformation.translation([10, 0, 0]), 'Daun_Meja')
    outer_def.entities.add_raw(inner_inst)
    outer_inst = Sketchup::Group.new(outer_def, Geom::Transformation.new, 'Kabinet_Utama')
    @model.entities.add_raw(outer_inst)

    by_name = Bima::CadOps::API.inspect_target(@model, target_name: 'Daun_Meja')
    assert_equal 'Daun_Meja', by_name.dig('target', 'name')
    assert_equal [800.0, 500.0, 18.0], by_name.dig('target', 'world_bounds_mm')
    assert_equal 'HPL Oak', by_name.dig('target', 'dominant_material')

    id_path = by_name.dig('target', 'persistent_id_path')
    by_path = Bima::CadOps::API.inspect_target(@model, target_path: id_path)
    assert_equal id_path, by_path.dig('target', 'persistent_id_path')
  end

  def test_semantic_selector_evaluates_local_predicates
    defn = build_box_definition(w_mm: 500, d_mm: 300, h_mm: 20)
    inst = Sketchup::Group.new(defn, Geom::Transformation.new, 'Papan')
    @model.entities.add_raw(inst)
    @model.selection.set([inst])

    top = Bima::CadOps::API.select_topology(@model, predicate: 'top_perimeter')
    assert_equal 4, top['count']

    bottom = Bima::CadOps::API.select_topology(@model, predicate: 'bottom_perimeter')
    assert_equal 4, bottom['count']

    vertical = Bima::CadOps::API.select_topology(@model, predicate: 'vertical_outer')
    assert_equal 4, vertical['count']

    convex = Bima::CadOps::API.select_topology(@model, predicate: 'convex_edges')
    assert_equal 12, convex['count']

    top_face = Bima::CadOps::API.select_topology(@model, predicate: 'axis_aligned_face', options: { 'axis' => '+Z' })
    assert_equal 1, top_face['count']
  end

  def test_preflight_detects_bevel_limit_shared_component_and_joinery_meta
    defn = build_box_definition(w_mm: 400, d_mm: 200, h_mm: 18)
    c1 = Sketchup::ComponentInstance.new(defn, Geom::Transformation.new, 'Kaki_1')
    c2 = Sketchup::ComponentInstance.new(defn, Geom::Transformation.translation([20, 0, 0]), 'Kaki_2')
    c1.set_attribute('JoineryStudio_Meta', 'joints_summary', '{"uuid-1":"mortise_tenon"}')
    @model.entities.add_raw(c1)
    @model.entities.add_raw(c2)
    @model.selection.set([c1])

    check = Bima::CadOps::API.preflight_check(
      @model,
      operation: 'bevel',
      params: { 'distance_mm' => 12.0 },
      component_mode: 'reject'
    )
    assert_equal 'critical', check['status']
    refute check['can_proceed']
    codes = check['issues'].map { |i| i['code'] }
    assert_includes codes, 'shared_component_policy_required'
    assert_includes codes, 'joinery_metadata_present'
    assert_includes codes, 'bevel_exceeds_safe_limit'
    assert_equal 8.1, check['max_safe_bevel_mm']
  end

  def test_metadata_locks_raw_stock_and_preserves_original_bounds
    defn = build_box_definition(w_mm: 700, d_mm: 350, h_mm: 18)
    inst = Sketchup::Group.new(defn, Geom::Transformation.new, 'Top')
    @model.entities.add_raw(inst)
    @model.selection.set([inst])

    first = Bima::CadOps::API.lock_raw_stock(@model)
    assert_equal [700.0, 350.0, 18.0], first.dig('metadata', 'raw_stock_bounds_mm')
    refute first.dig('metadata', 'already_locked')

    # Locking again without force keeps original stock bounds
    Bima::CadOps::MetadataManager.lock_raw_stock!(inst, bounds_mm: [650.0, 320.0, 18.0], force: false)
    meta = Bima::CadOps::MetadataManager.read_meta(inst)
    assert_equal [700.0, 350.0, 18.0], meta['raw_stock_bounds_mm']
  end

  def test_mesh_sanitizer_removes_stray_and_coplanar_edges_respecting_materials
    defn = build_box_definition(w_mm: 200, d_mm: 200, h_mm: 18, material_name: 'Oak')
    # Add stray edge
    stray = Sketchup::Edge.new(
      Sketchup::Vertex.new(Geom::Point3d.new(0, 0, 0)),
      Sketchup::Vertex.new(Geom::Point3d.new(1, 0, 0))
    )
    defn.entities.add_raw(stray)

    # Add two coplanar faces with same material sharing a redundant edge
    va = Sketchup::Vertex.new(Geom::Point3d.new(0, 0, 2))
    vb = Sketchup::Vertex.new(Geom::Point3d.new(2, 0, 2))
    vc = Sketchup::Vertex.new(Geom::Point3d.new(2, 2, 2))
    vd = Sketchup::Vertex.new(Geom::Point3d.new(0, 2, 2))
    shared_edge = Sketchup::Edge.new(va, vc)
    mat_oak = Sketchup::Material.new('Oak')
    f_a = Sketchup::Face.new(vertices: [va, vb, vc], edges: [shared_edge], normal: Geom::Vector3d.new(0, 0, 1))
    f_b = Sketchup::Face.new(vertices: [va, vc, vd], edges: [shared_edge], normal: Geom::Vector3d.new(0, 0, 1))
    f_a.material = mat_oak
    f_b.material = mat_oak
    shared_edge.faces.push(f_a, f_b)
    defn.entities.add_raw(f_a)
    defn.entities.add_raw(f_b)
    defn.entities.add_raw(shared_edge)

    # Add two coplanar faces with different materials sharing a seam (must be preserved!)
    mat_hpl = Sketchup::Material.new('HPL Putih')
    seam_edge = Sketchup::Edge.new(va, vd)
    f_c = Sketchup::Face.new(vertices: [va, vb, vd], edges: [seam_edge], normal: Geom::Vector3d.new(0, 0, 1))
    f_d = Sketchup::Face.new(vertices: [vb, vc, vd], edges: [seam_edge], normal: Geom::Vector3d.new(0, 0, 1))
    f_c.material = mat_oak
    f_d.material = mat_hpl
    seam_edge.faces.push(f_c, f_d)
    defn.entities.add_raw(f_c)
    defn.entities.add_raw(f_d)
    defn.entities.add_raw(seam_edge)

    inst = Sketchup::Group.new(defn, Geom::Transformation.new, 'Part_Kotor')
    @model.entities.add_raw(inst)
    @model.selection.set([inst])

    res = Bima::CadOps::API.sanitize_mesh(@model, manage_operation: false)
    assert res['ok']
    assert_equal 1, res['removed_stray_edges']
    assert_equal 1, res['removed_coplanar_edges']
    assert seam_edge.valid?, 'Seam between different materials must stay intact for palleteGen'
    assert_empty @model.operations
  end

  def test_mesh_sanitizer_makes_shared_group_unique_before_erasing
    defn = build_box_definition(w_mm: 200, d_mm: 200, h_mm: 18)
    stray = Sketchup::Edge.new(
      Sketchup::Vertex.new(Geom::Point3d.new(0, 0, 0)),
      Sketchup::Vertex.new(Geom::Point3d.new(1, 0, 0))
    )
    defn.entities.add_raw(stray)

    g1 = Sketchup::Group.new(defn, Geom::Transformation.new, 'Dudukan_1')
    g2 = Sketchup::Group.new(defn, Geom::Transformation.translation([30, 0, 0]), 'Dudukan_2')
    @model.entities.add_raw(g1)
    @model.entities.add_raw(g2)
    @model.selection.set([g1])

    res = Bima::CadOps::API.sanitize_mesh(@model, manage_operation: false)
    assert res['ok']
    assert res['made_unique']
    assert_equal 1, res['removed_stray_edges']
    refute_equal g1.definition, g2.definition
    assert_equal 1, Bima::CadOps::MeshSanitizer.inspect_mesh(g2.definition)['stray_edges']
  end

  def test_transaction_guard_and_scaled_sandbox_cleanup_on_error
    defn = build_box_definition
    assert_raises(RuntimeError) do
      Bima::CadOps::TransactionGuard.run(@model, 'Test Fail', manage_operation: true) do
        Bima::CadOps::TransactionGuard.with_scaled_sandbox(@model, defn, scale: 100.0) do |entities, factor|
          assert_equal 100.0, factor
          refute_empty entities.to_a
          raise 'Simulasi gagal di tengah sandbox'
        end
      end
    end

    assert_equal [[:start, 'Test Fail'], [:abort]], @model.operations
    sandbox_leftovers = @model.entities.select { |e| e.respond_to?(:name) && e.name == '__CadOps_Sandbox__' }
    assert_empty sandbox_leftovers
  end

  def test_geometry_writer_uses_entities_builder_and_fallback
    entities = Sketchup::Entities.new
    specs = [{ outer: [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]], soft_edges: true }]
    faces = Bima::CadOps::GeometryWriter.write_faces(entities, specs)
    assert_equal 1, faces.length
    assert entities.built_with_builder
    assert faces.first.edges.all?(&:soft)

    fallback_entities = Object.new
    def fallback_entities.add_face(pts)
      @added ||= []
      @added << pts
      Struct.new(:material, :back_material, :edges).new(nil, nil, [])
    end
    fallback_faces = Bima::CadOps::GeometryWriter.write_faces(fallback_entities, specs)
    assert_equal 1, fallback_faces.length
  end

  def test_geometry_writer_with_indices_preserves_spec_index_after_failed_face
    calls = 0
    face = Struct.new(:material, :back_material).new(nil, nil)
    builder = Object.new
    builder.define_singleton_method(:add_face) do |_outer, holes: nil|
      calls += 1
      calls == 1 ? nil : face
    end
    entities = Object.new
    entities.define_singleton_method(:build) { |&block| block.call(builder) }
    specs = [
      { outer: [[0, 0, 0], [1, 0, 0], [1, 1, 0]] },
      { outer: [[0, 0, 0], [2, 0, 0], [2, 2, 0]] }
    ]

    indexed = Bima::CadOps::GeometryWriter.write_faces(entities, specs, with_indices: true)
    assert_equal [[1, face]], indexed
  end
end
