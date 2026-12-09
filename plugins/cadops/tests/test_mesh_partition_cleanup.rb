# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'support/sketchup_stub'
require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/api'

class MeshPartitionCleanupTest < Minitest::Test
  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
  end

  # Kotak dengan satu sekat internal: 4 tepi dipakai 3 face (kulit kiri/kanan + sekat).
  def build_divided_box
    w = 4.0
    d = 2.0
    h = 1.0
    x = w / 2
    defn = Sketchup::ComponentDefinition.new('Sekat_Test')
    pt = ->(px, py, pz) { Sketchup::Vertex.new(Geom::Point3d.new(px, py, pz)) }

    p000 = pt.call(0, 0, 0)
    pm0 = pt.call(x, 0, 0)
    p100 = pt.call(w, 0, 0)
    p010 = pt.call(0, d, 0)
    pm1 = pt.call(x, d, 0)
    p110 = pt.call(w, d, 0)
    p001 = pt.call(0, 0, h)
    pm2 = pt.call(x, 0, h)
    p101 = pt.call(w, 0, h)
    p011 = pt.call(0, d, h)
    pm3 = pt.call(x, d, h)
    p111 = pt.call(w, d, h)

    edges = {
      b0a: [p000, pm0], b0b: [pm0, p100], b1: [p100, p110], b2b: [p110, pm1],
      b3: [p010, p000], bm: [p010, pm1],
      t0a: [p001, pm2], t0b: [pm2, p101], t1: [p101, p111], t2b: [p111, pm3],
      t3: [p011, p001], tm: [p011, pm3],
      v0: [p000, p001], v1: [p100, p101], v2: [p110, p111], v3: [p010, p011],
      vm_b: [pm0, pm1], vm_t: [pm2, pm3], vm_f: [pm0, pm2], vm_bk: [pm1, pm3]
    }.each_with_object({}) { |(key, pair), acc| acc[key] = Sketchup::Edge.new(pair[0], pair[1]) }

    specs = [
      [[p000, p010, pm1, pm0], %i[b3 bm vm_b b0a], [0, 0, -1]],
      [[pm0, pm1, p110, p100], %i[vm_b b2b b1 b0b], [0, 0, -1]],
      [[p001, pm2, pm3, p011], %i[t0a vm_t tm t3], [0, 0, 1]],
      [[pm2, p101, p111, pm3], %i[t0b t1 t2b vm_t], [0, 0, 1]],
      [[p000, pm0, pm2, p001], %i[b0a vm_f t0a v0], [0, -1, 0]],
      [[pm0, p100, p101, pm2], %i[b0b v1 t0b vm_f], [0, -1, 0]],
      [[p010, p011, pm3, pm1], %i[bm vm_bk tm v3], [0, 1, 0]],
      [[pm1, pm3, p111, p110], %i[vm_bk t2b v2 b2b], [0, 1, 0]],
      [[p000, p001, p011, p010], %i[v0 t3 v3 b3], [-1, 0, 0]],
      [[p100, p110, p111, p101], %i[b1 v2 t1 v1], [1, 0, 0]],
      [[pm0, pm1, pm3, pm2], %i[vm_b vm_bk vm_t vm_f], [1, 0, 0]]
    ]

    specs.each do |vertices, edge_keys, normal|
      face = Sketchup::Face.new(
        vertices: vertices,
        edges: edge_keys.map { |key| edges[key] },
        normal: Geom::Vector3d.new(*normal)
      )
      face.edges.each { |edge| edge.faces << face }
      defn.entities.add_raw(face)
    end
    edges.each_value { |edge| defn.entities.add_raw(edge) }

    inst = Sketchup::Group.new(defn, Geom::Transformation.new, 'Part_Sekat')
    @model.entities.add_raw(inst)
    @model.selection.set([inst])
    defn
  end

  def test_sanitize_removes_internal_partition_face
    defn = build_divided_box
    divider = defn.entities.to_a.grep(Sketchup::Face).last
    before = Bima::CadOps::MeshSanitizer.inspect_mesh(defn)
    assert_equal 4, before['internal_partition_edges']

    res = Bima::CadOps::API.sanitize_mesh(@model, manage_operation: false, remove_coplanar: false)

    assert res['ok']
    assert_equal 1, res['removed_partition_faces']
    assert_equal 0, res.dig('after', 'internal_partition_edges')
    refute divider.valid?, 'Sekat internal harus ikut terhapus'
    assert_equal 10, res.dig('after', 'face_count')
    assert_empty @model.operations
  end

  def test_sanitize_keeps_shell_when_no_partition_face
    defn = build_divided_box
    divider = defn.entities.to_a.grep(Sketchup::Face).last
    divider.erase!
    assert_equal 0, Bima::CadOps::MeshSanitizer.inspect_mesh(defn)['internal_partition_edges']

    res = Bima::CadOps::API.sanitize_mesh(@model, manage_operation: false, remove_coplanar: false)

    assert res['ok']
    assert_equal 0, res['removed_partition_faces']
    assert_equal 10, res.dig('after', 'face_count')
  end
end
