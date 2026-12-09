# frozen_string_literal: true

require 'json'
require 'tmpdir'
require 'minitest/autorun'

# Provide minimal SketchUp host API doubles for headless unit testing.
module Sketchup
  Color = Struct.new(:r, :g, :b, :a) unless const_defined?(:Color, false)
  SelectionObserver = Class.new unless const_defined?(:SelectionObserver, false)
  ModelObserver = Class.new unless const_defined?(:ModelObserver, false)
  Overlay = Class.new unless const_defined?(:Overlay, false) unless const_defined?(:Overlay, false)
  ComponentInstance = Class.new unless const_defined?(:ComponentInstance, false)
  Face = Class.new unless const_defined?(:Face, false)
  Edge = Class.new unless const_defined?(:Edge, false)
  Group = Class.new unless const_defined?(:Group, false)

  unless const_defined?(:Point3d_TestDefined, false)
    Point3d_TestDefined = true
  end

  class << self
    attr_accessor :active_model unless method_defined?(:active_model)

    def platform
      :platform_win
    end unless method_defined?(:platform)

    def version
      '27.0.277'
    end unless method_defined?(:version)

    def register_extension(*); end unless method_defined?(:register_extension)
  end
end

module Geom
  unless const_defined?(:Point3d, false)
    Point3d = Struct.new(:x, :y, :z) do
      def transform(t)
        m = t.to_a
        px = x.to_f
        py = y.to_f
        pz = z.to_f
        w = m[3] * px + m[7] * py + m[11] * pz + m[15]
        w = 1.0 if w.zero?
        Point3d.new(
          (m[0] * px + m[4] * py + m[8] * pz + m[12]) / w,
          (m[1] * px + m[5] * py + m[9] * pz + m[13]) / w,
          (m[2] * px + m[6] * py + m[10] * pz + m[14]) / w
        )
      end

      def distance(other)
        Math.sqrt((x - other.x)**2 + (y - other.y)**2 + (z - other.z)**2)
      end

      def offset(vec, dist = 1.0)
        Point3d.new(x + vec.x * dist, y + vec.y * dist, z + vec.z * dist)
      end

      def to_a
        [x.to_f, y.to_f, z.to_f]
      end
    end
  end

  unless const_defined?(:Vector3d, false)
    Vector3d = Struct.new(:x, :y, :z) do
      def transform(t)
        m = t.to_a
        vx = x.to_f
        vy = y.to_f
        vz = z.to_f
        Vector3d.new(
          m[0] * vx + m[4] * vy + m[8] * vz,
          m[1] * vx + m[5] * vy + m[9] * vz,
          m[2] * vx + m[6] * vy + m[10] * vz
        )
      end

      def normalize
        len = Math.sqrt(x * x + y * y + z * z)
        return self if len.zero?

        Vector3d.new(x / len, y / len, z / len)
      end

      def to_a
        [x.to_f, y.to_f, z.to_f]
      end
    end
  end

  unless const_defined?(:BoundingBox, false)
    class BoundingBox
      attr_reader :min, :max

      def initialize
        @points = []
        @min = Point3d.new(0, 0, 0)
        @max = Point3d.new(0, 0, 0)
      end

      def empty?
        @points.empty?
      end

      def add(*items)
        items.flatten.each do |item|
          if item.is_a?(BoundingBox)
            next if item.empty?

            add(item.min, item.max)
          elsif item.respond_to?(:x)
            @points << item
          end
        end
        return self if @points.empty?

        @min = Point3d.new(@points.map(&:x).min, @points.map(&:y).min, @points.map(&:z).min)
        @max = Point3d.new(@points.map(&:x).max, @points.map(&:y).max, @points.map(&:z).max)
        self
      end

      def corner(index)
        Point3d.new(
          (index & 1).zero? ? min.x : max.x,
          (index & 2).zero? ? min.y : max.y,
          (index & 4).zero? ? min.z : max.z
        )
      end
    end
  end
end

IDENTITY = Struct.new(:matrix) do
  def *(other)
    other
  end

  def to_a
    matrix
  end
end.new([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]) unless defined?(IDENTITY)

Z_AXIS = Geom::Vector3d.new(0, 0, 1) unless defined?(Z_AXIS)
GL_POLYGON = 9 unless defined?(GL_POLYGON)
GL_LINE_LOOP = 2 unless defined?(GL_LINE_LOOP)
GL_LINES = 1 unless defined?(GL_LINES)
GL_TRIANGLES = 4 unless defined?(GL_TRIANGLES)

module UI
  class Command
    attr_accessor :tooltip, :status_bar_text, :menu_text, :small_icon, :large_icon

    def initialize(*); end
  end

  class Toolbar
    def initialize(*); end
    def add_item(*); end
    def show; end
    def restore; end

    def get_last_state
      -1
    end
  end

  def self.menu(_name)
    Object.new.tap do |m|
      m.define_singleton_method(:add_submenu) { |_| self }
      m.define_singleton_method(:add_item) { |_| nil }
    end
  end
end

$LOADED_FEATURES << 'sketchup.rb' unless $LOADED_FEATURES.include?('sketchup.rb')
$LOADED_FEATURES << 'extensions.rb' unless $LOADED_FEATURES.include?('extensions.rb')

unless defined?(file_loaded?)
  def file_loaded?(_path); false; end
  def file_loaded(_path); true; end
end

unless defined?(SketchupExtension)
  SketchupExtension = Struct.new(:name, :path) do
    attr_accessor :description, :version, :creator
  end
end

SRC_DIR = File.expand_path('../src/luciansvon_stress_test', __dir__)
require File.expand_path('../src/luciansvon_stress_test.rb', __dir__)
require File.join(SRC_DIR, 'board_dimensions')
require File.join(SRC_DIR, 'material_catalog')
require File.join(SRC_DIR, 'group_naming')
require File.join(SRC_DIR, 'solid_exporter')
require File.join(SRC_DIR, 'stl_reader')
require File.join(SRC_DIR, 'stress_overlay')
require File.join(SRC_DIR, 'video_store')
require File.join(SRC_DIR, 'report_store')
require File.join(SRC_DIR, 'solver_installer')
require File.join(SRC_DIR, 'backend')
require File.join(SRC_DIR, 'ecosystem_bridge')
require File.join(SRC_DIR, 'panel_dialog')

class StressCoreTests < Minitest::Test
  FakeVertex = Struct.new(:position)
  FakeLoop = Struct.new(:vertices) do
    def outer?
      true
    end
  end
  FakeMesh = Struct.new(:pts, :polys) do
    def count_points
      pts.length
    end

    def point_at(idx)
      pts[idx - 1]
    end

    def polygons
      polys
    end
  end

  class FakeFace < Sketchup::Face
    attr_reader :persistent_id, :outer_loop, :loops, :normal

    def initialize(pid, vertices, normal)
      @persistent_id = pid
      @outer_loop = FakeLoop.new(vertices.map { |pt| FakeVertex.new(pt) })
      @loops = [@outer_loop]
      @normal = normal
      @vertices = vertices
    end

    def mesh(_flags = 0)
      FakeMesh.new(@vertices, [[1, 2, 3], [1, 3, 4]])
    end
  end

  class FakeEdge < Sketchup::Edge
    attr_reader :persistent_id, :start, :end

    def initialize(pid, p0, p1)
      @persistent_id = pid
      @start = FakeVertex.new(p0)
      @end = FakeVertex.new(p1)
    end
  end

  FakeDefinition = Struct.new(:entities, :bounds, :name)

  class FakeGroup < Sketchup::Group
    attr_accessor :name
    attr_reader :definition, :transformation, :persistent_id

    def initialize(definition:, transformation:, name:, persistent_id:)
      @definition = definition
      @transformation = transformation
      @name = name
      @persistent_id = persistent_id
    end

    def valid?
      true
    end

    def deleted?
      false
    end

    def manifold?
      true
    end
  end

  class FakeModel
    attr_accessor :title, :selection, :active_entities, :edit_transform

    def initialize(title:, entities:, selection:)
      @title = title
      @active_entities = entities
      @selection = selection
      @edit_transform = IDENTITY
      @ops = []
    end

    def start_operation(name, _disable_ui = true)
      @ops << name
    end

    def commit_operation; end
    def abort_operation; end
  end

  def make_box_group(lx_mm:, ly_mm:, lz_mm:, pid: 101, name: 'papan-test', drop_last_face: false)
    lx = lx_mm / 25.4
    ly = ly_mm / 25.4
    lz = lz_mm / 25.4
    p = [
      Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(lx, 0, 0),
      Geom::Point3d.new(lx, ly, 0), Geom::Point3d.new(0, ly, 0),
      Geom::Point3d.new(0, 0, lz), Geom::Point3d.new(lx, 0, lz),
      Geom::Point3d.new(lx, ly, lz), Geom::Point3d.new(0, ly, lz)
    ]
    faces = [
      FakeFace.new(201, [p[0], p[3], p[2], p[1]], Geom::Vector3d.new(0, 0, -1)),
      FakeFace.new(202, [p[4], p[5], p[6], p[7]], Geom::Vector3d.new(0, 0, 1)),
      FakeFace.new(203, [p[0], p[1], p[5], p[4]], Geom::Vector3d.new(0, -1, 0)),
      FakeFace.new(204, [p[2], p[3], p[7], p[6]], Geom::Vector3d.new(0, 1, 0)),
      FakeFace.new(205, [p[0], p[4], p[7], p[3]], Geom::Vector3d.new(-1, 0, 0)), # X=0 fixed face
      FakeFace.new(206, [p[1], p[2], p[6], p[5]], Geom::Vector3d.new(1, 0, 0))   # X=L face
    ]
    faces.pop if drop_last_face
    top_free_edge = FakeEdge.new(301, p[5], p[6])
    bb = Geom::BoundingBox.new.add(p[0], p[6])
    defn = FakeDefinition.new(faces + [top_free_edge], bb, name)
    grp = FakeGroup.new(definition: defn, transformation: IDENTITY, name: name, persistent_id: pid)
    [grp, faces, top_free_edge]
  end

  def test_material_catalog_preserves_sub_unit_force_precision
    grp, faces, edge = make_box_group(lx_mm: 1381.0, ly_mm: 994.0, lz_mm: 20.0)
    entity_result = Luciansvon::StressTest::BoardDimensions.inspect_selection([grp])
    assert entity_result[:ok]

    res = Luciansvon::StressTest::MaterialCatalog.validate_setup(
      entity_result: entity_result,
      target_pid: grp.persistent_id,
      material_id: 'multipleks_20',
      support_type_id: 'fixed_end',
      force_n: '0.001',
      support_pick: { owner_pid: grp.persistent_id, entity_type: 'Face', entity_pid: faces[4].persistent_id, label: 'Bidang' },
      load_pick: { owner_pid: grp.persistent_id, entity_type: 'Edge', entity_pid: edge.persistent_id, label: 'Tepi' }
    )
    assert res[:valid], res[:errors].inspect
    assert_in_delta 0.001, res.dig(:draft_payload, :load, :force_n), 1e-9
  end

  def test_solid_exporter_extracts_watertight_mesh_and_rejects_open_shell
    grp, faces, edge = make_box_group(lx_mm: 1381.0, ly_mm: 994.0, lz_mm: 20.0)
    model = FakeModel.new(title: 'Test', entities: [grp], selection: [grp])
    exported = Luciansvon::StressTest::SolidExporter.extract(
      model: model,
      entity: grp,
      support_pick: { owner_pid: grp.persistent_id, entity_type: 'Face', entity_pid: faces[4].persistent_id },
      load_pick: { owner_pid: grp.persistent_id, entity_type: 'Edge', entity_pid: edge.persistent_id }
    )
    assert_equal 8, exported[:vertices_mm].length
    assert_equal 12, exported[:triangles].length
    assert_equal [-1.0, 0.0, 0.0], exported[:support][:plane_normal]
    assert_in_delta 1381.0, exported[:load][:segment_mm][0][0], 0.01

    open_grp, open_faces, open_edge = make_box_group(lx_mm: 100.0, ly_mm: 20.0, lz_mm: 10.0, drop_last_face: true)
    open_model = FakeModel.new(title: 'Open', entities: [open_grp], selection: [open_grp])
    err = assert_raises(Luciansvon::StressTest::SolidExporter::ExportError) do
      Luciansvon::StressTest::SolidExporter.extract(
        model: open_model,
        entity: open_grp,
        support_pick: { owner_pid: open_grp.persistent_id, entity_type: 'Face', entity_pid: open_faces[4].persistent_id },
        load_pick: { owner_pid: open_grp.persistent_id, entity_type: 'Edge', entity_pid: open_edge.persistent_id }
      )
    end
    assert_equal 'ERR_NON_WATERTIGHT_MESH', err.code
  end

  def test_stress_overlay_color_bins_and_linear_interpolation
    color_low = Luciansvon::StressTest::StressOverlay.color_for_ratio(0.0, invert: false)
    color_high = Luciansvon::StressTest::StressOverlay.color_for_ratio(1.0, invert: false)
    assert_equal [29, 78, 216], [color_low.r, color_low.g, color_low.b]
    assert_equal [220, 38, 38], [color_high.r, color_high.g, color_high.b]

    sf_safe = Luciansvon::StressTest::StressOverlay.color_for_ratio(1.0, invert: true)
    assert_equal [29, 78, 216], [sf_safe.r, sf_safe.g, sf_safe.b]

    p0 = [[0.0, 0.0, 0.0], [100.0, 0.0, 0.0]]
    u = [[0.0, 0.0, 0.0], [0.0, 0.0, -10.0]]
    pts_half = Luciansvon::StressTest::StressOverlay.interpolated_points(p0, u, load_factor: 0.5, scale: 2.0)
    assert_in_delta 0.0, pts_half[0].z, 1e-6
    assert_in_delta(-10.0 / 25.4, pts_half[1].z, 1e-6)
  end

  def test_end_to_end_cantilever_analysis_matches_reference_tolerances
    solver_status = Luciansvon::StressTest::SolverInstaller.status
    assert solver_status['available'], "Expected local Gmsh + CalculiX solver installed: #{solver_status}"

    grp, faces, edge = make_box_group(lx_mm: 1381.0, ly_mm: 994.0, lz_mm: 20.0)
    model = FakeModel.new(title: 'Papan', entities: [grp], selection: [grp])

    # Run synchronous solve helper using the real compiled Rust + Gmsh + CalculiX pipeline
    exported = Luciansvon::StressTest::SolidExporter.extract(
      model: model,
      entity: grp,
      support_pick: { owner_pid: grp.persistent_id, entity_type: 'Face', entity_pid: faces[4].persistent_id },
      load_pick: { owner_pid: grp.persistent_id, entity_type: 'Edge', entity_pid: edge.persistent_id }
    )
    material = Luciansvon::StressTest::MaterialCatalog.find_material('multipleks_20')
    cmd = Luciansvon::StressTest::MaterialCatalog.build_analysis_request(
      exported: exported,
      material: material,
      force_n: 150.0,
      load_direction: '-Z',
      case_id: 'KASUS-01-PAPAN-KANTILEVER'
    )

    backend_exe = File.expand_path('../native/backend/target/x86_64-pc-windows-msvc/release/sketchup_plugin_backend.exe', __dir__)
    skip 'Run build_rbz.py first to verify compiled release worker' unless File.file?(backend_exe)

    ENV['BIMA_STRESSTEST_BACKEND_BIN'] = backend_exe
    started = Luciansvon::StressTest::Backend.start(model, cmd, timeout_s: 120.0)
    assert_equal 'running', started['state']

    final = nil
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60.0
    loop do
      st = Luciansvon::StressTest::Backend.status(model, started['job_id'])
      if st['state'] != 'running'
        final = st
        break
      end
      raise 'Backend analysis timed out' if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end

    assert_equal 'succeeded', final['state'], final.inspect
    result = final.fetch('result')
    summary = result.fetch('summary')
    assert_in_delta 18.8534, summary['max_displacement_mm'], 18.8534 * 0.05
    assert_in_delta 3.06890, summary['max_von_mises_mpa'], 3.06890 * 0.10
    assert_equal 'AMAN', summary['status_aman']
    assert result.dig('equilibrium_check', 'valid')
  ensure
    ENV.delete('BIMA_STRESSTEST_BACKEND_BIN')
  end

  def make_binary_stl_box(lx, ly, lz)
    tris = [
      [[0, 0, 0], [0, ly, 0], [lx, ly, 0]], [[0, 0, 0], [lx, ly, 0], [lx, 0, 0]],
      [[0, 0, lz], [lx, 0, lz], [lx, ly, lz]], [[0, 0, lz], [lx, ly, lz], [0, ly, lz]],
      [[0, 0, 0], [lx, 0, 0], [lx, 0, lz]], [[0, 0, 0], [lx, 0, lz], [0, 0, lz]],
      [[0, ly, 0], [0, ly, lz], [lx, ly, lz]], [[0, ly, 0], [lx, ly, lz], [lx, ly, 0]],
      [[0, 0, 0], [0, 0, lz], [0, ly, lz]], [[0, 0, 0], [0, ly, lz], [0, ly, 0]],
      [[lx, 0, 0], [lx, ly, 0], [lx, ly, lz]], [[lx, 0, 0], [lx, ly, lz], [lx, 0, lz]]
    ]
    buf = +"StlBoxTest".ljust(80, "\0").b
    buf << [tris.length].pack('V')
    tris.each do |a, b, c|
      buf << [0.0, 0.0, 0.0, *a.map(&:to_f), *b.map(&:to_f), *c.map(&:to_f)].pack('e12')
      buf << [0].pack('v')
    end
    buf
  end

  def make_ascii_stl_box(lx, ly, lz)
    tris = [
      [[0, 0, 0], [0, ly, 0], [lx, ly, 0]], [[0, 0, 0], [lx, ly, 0], [lx, 0, 0]],
      [[0, 0, lz], [lx, 0, lz], [lx, ly, lz]], [[0, 0, lz], [lx, ly, lz], [0, ly, lz]],
      [[0, 0, 0], [lx, 0, 0], [lx, 0, lz]], [[0, 0, 0], [lx, 0, lz], [0, 0, lz]],
      [[0, ly, 0], [0, ly, lz], [lx, ly, lz]], [[0, ly, 0], [lx, ly, lz], [lx, ly, 0]],
      [[0, 0, 0], [0, 0, lz], [0, ly, lz]], [[0, 0, 0], [0, ly, lz], [0, ly, 0]],
      [[lx, 0, 0], [lx, ly, 0], [lx, ly, lz]], [[lx, 0, 0], [lx, ly, lz], [lx, 0, lz]]
    ]
    lines = ['solid box']
    tris.each do |a, b, c|
      lines << '  facet normal 0 0 0'
      lines << '    outer loop'
      lines << "      vertex #{a[0]} #{a[1]} #{a[2]}"
      lines << "      vertex #{b[0]} #{b[1]} #{b[2]}"
      lines << "      vertex #{c[0]} #{c[1]} #{c[2]}"
      lines << '    endloop'
      lines << '  endfacet'
    end
    lines << 'endsolid box'
    lines.join("\n")
  end

  def test_solid_exporter_extracts_studio_model_and_snapshot_roundtrip
    grp, faces, edge = make_box_group(lx_mm: 500.0, ly_mm: 200.0, lz_mm: 20.0, name: 'MejaUji')
    model = FakeModel.new(title: 'Studio', entities: [grp], selection: [grp])
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_model(model: model, entity: grp)

    assert_equal 'sketchup', studio[:source]
    assert_equal 'MejaUji', studio[:part_name]
    assert_equal 8, studio[:vertices_mm].length
    assert_equal 12, studio[:triangles].length
    assert_equal 6, studio[:pickable_faces].length
    assert studio[:pickable_edges].length >= 1
    assert_in_delta 500.0, studio.dig(:dimensions_mm, :panjang), 0.1

    support_pick = studio[:pickable_faces].find { |f| f[:plane_normal][0] < -0.9 }
    load_pick = studio[:pickable_edges].first
    exported = Luciansvon::StressTest::SolidExporter.extract_from_snapshot(
      snapshot: studio,
      support_pick: support_pick,
      load_pick: load_pick
    )
    assert_equal 'MejaUji', exported[:part_name]
    assert_equal 12, exported[:triangles].length
    assert_equal 'Face', exported[:support][:entity_type]
    assert_equal 'Edge', exported[:load][:entity_type]
  end

  def test_stl_reader_parses_binary_and_ascii_and_clusters_planar_regions
    require 'tmpdir'
    Dir.mktmpdir('stl-test-') do |dir|
      bin_path = File.join(dir, 'bracket_uji.stl')
      File.binwrite(bin_path, make_binary_stl_box(400, 120, 18))
      parsed_bin = Luciansvon::StressTest::StlReader.load(bin_path)

      assert_equal 'stl', parsed_bin[:source]
      assert_equal 'bracket_uji', parsed_bin[:part_name]
      assert_equal 8, parsed_bin[:vertices_mm].length
      assert_equal 12, parsed_bin[:triangles].length
      assert_equal 6, parsed_bin[:pickable_faces].length
      assert_equal 12, parsed_bin[:pickable_edges].length
      assert_in_delta 400.0, parsed_bin.dig(:dimensions_mm, :panjang), 0.01

      ascii_path = File.join(dir, 'ascii_board.stl')
      File.write(ascii_path, make_ascii_stl_box(300, 100, 15))
      parsed_ascii = Luciansvon::StressTest::StlReader.load(ascii_path)
      assert_equal 6, parsed_ascii[:pickable_faces].length
      assert_equal 12, parsed_ascii[:pickable_edges].length

      bad_path = File.join(dir, 'broken.stl')
      File.write(bad_path, "solid bad\nendsolid bad\n")
      err = assert_raises(Luciansvon::StressTest::SolidExporter::ExportError) do
        Luciansvon::StressTest::StlReader.load(bad_path)
      end
      assert_equal 'ERR_NON_WATERTIGHT_MESH', err.code
    end
  end

  def test_material_catalog_detects_overlapping_support_and_load_on_same_end
    grp, faces, _edge = make_box_group(lx_mm: 1381.0, ly_mm: 994.0, lz_mm: 20.0)
    entity_result = Luciansvon::StressTest::BoardDimensions.inspect_selection([grp])
    front_face = faces[4] # X = 0
    front_top_edge = {
      owner_pid: grp.persistent_id,
      entity_type: 'Edge',
      entity_pid: 999,
      label: 'Tepi Depan X=0',
      segment_mm: [[0.0, 0.0, 20.0], [0.0, 994.0, 20.0]],
      world_points_mm: [[0.0, 0.0, 20.0], [0.0, 994.0, 20.0]]
    }
    support_pick = {
      owner_pid: grp.persistent_id,
      entity_type: 'Face',
      entity_pid: front_face.persistent_id,
      label: 'Bidang X=0',
      plane_normal: [-1.0, 0.0, 0.0],
      polygon_mm: [[0.0, 0.0, 0.0], [0.0, 0.0, 20.0], [0.0, 994.0, 20.0], [0.0, 994.0, 0.0]]
    }

    res = Luciansvon::StressTest::MaterialCatalog.validate_setup(
      entity_result: entity_result,
      target_pid: grp.persistent_id,
      material_id: 'multipleks_20',
      support_type_id: 'fixed_end',
      force_n: '150',
      support_pick: support_pick,
      load_pick: front_top_edge
    )
    refute res[:valid], 'Edge sitting right on fixed support face should be rejected before solve'
    assert res[:errors].any? { |msg| msg.include?('tumpuan') }
  end

  def test_stress_overlay_defaults_to_hidden_until_enabled
    model = FakeModel.new(title: 'Vis', entities: [], selection: [])
    Luciansvon::StressTest::StressOverlay.clear!(model)
    Luciansvon::StressTest::StressOverlay.set_result(
      model: model,
      target_pid: 1,
      result: {
        'summary' => { 'max_von_mises_mpa' => 1.0, 'max_displacement_mm' => 2.0, 'markers' => {} },
        'surface_mesh' => { 'vertices_undeformed_mm' => [[0, 0, 0]], 'displacements_mm' => [[0, 0, 0]], 'triangles' => [], 'triangle_scalars' => {} },
        'legend' => { 'metrics' => {} }
      }
    )
    refute Luciansvon::StressTest::StressOverlay.state_snapshot[:visible], 'SketchUp viewport overlay must default OFF'

    snap_on = Luciansvon::StressTest::StressOverlay.set_options(visible: true)
    assert snap_on[:visible]
    Luciansvon::StressTest::StressOverlay.clear!(model)
  end

  def test_video_store_atomic_chunk_export_and_size_limit
    require 'base64'
    require 'tmpdir'
    store = Luciansvon::StressTest::VideoStore.new(max_bytes: 1024)
    Dir.mktmpdir('video-store-') do |dir|
      dest = File.join(dir, 'simulasi.webm')
      started = store.begin_export(meta: { 'preferred_ext' => 'webm', 'source_ext' => 'webm' }, path: dest)
      assert started[:ok]
      refute started[:cancelled]
      sid = started[:session_id]

      chunk1 = Base64.strict_encode64('VIDEOHDR-')
      chunk2 = Base64.strict_encode64('FRAMESDATA')
      ack1 = store.append_chunk(session_id: sid, index: 0, data_b64: chunk1)
      ack2 = store.append_chunk(session_id: sid, index: 1, data_b64: chunk2)
      assert ack1[:ok]
      assert ack2[:ok]

      done = store.finish_export(session_id: sid)
      assert done[:ok], done.inspect
      assert_equal 'webm', done[:format]
      assert_equal 'VIDEOHDR-FRAMESDATA', File.binread(dest)

      # Exceeding max_bytes must fail cleanly
      oversize_dest = File.join(dir, 'too_big.webm')
      started2 = store.begin_export(meta: { 'preferred_ext' => 'webm', 'source_ext' => 'webm' }, path: oversize_dest)
      over_ack = store.append_chunk(session_id: started2[:session_id], index: 0, data_b64: Base64.strict_encode64('A' * 1200))
      refute over_ack[:ok]
      store.cancel_export(session_id: started2[:session_id])
      refute File.exist?(oversize_dest)
    end
  end

  def make_minimal_jpeg_200x100
    # Valid baseline SOF0 JPEG markers for 200x100 3-channel image dimension extraction
    [
      "\xFF\xD8",
      "\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00",
      "\xFF\xC0\x00\x11\x08", [100, 200].pack('n2'), "\x03\x01\x11\x00\x02\x11\x00\x03\x11\x00",
      "\xFF\xDA\x00\x0C\x03\x01\x00\x02\x11\x03\x11\x00\x3F\x00",
      "\xFF\xD9"
    ].map(&:b).join
  end

  def test_report_store_exports_valid_pdf_html_and_csv
    require 'base64'
    require 'tmpdir'
    jpeg_b64 = Base64.strict_encode64(make_minimal_jpeg_200x100)
    sample_report = {
      'format' => 'pdf',
      'part_name' => 'Meja Kantilever',
      'source' => 'sketchup',
      'dimensions_mm' => { 'panjang' => 1381.0, 'lebar' => 994.0, 'tebal' => 20.0 },
      'material' => {
        'name' => 'Multipleks 20 mm',
        'elastic_modulus_mpa' => 9858.0,
        'bending_strength_mpa' => 35.0,
        'density_kg_m3' => 680.0
      },
      'support_label' => 'Bidang 994 x 20 mm (Jepit Satu Ujung)',
      'load_label' => 'Bidang 1381 x 994 mm',
      'force_n' => 4000.0,
      'load_direction' => '-Z',
      'summary' => {
        'max_von_mises_mpa' => 42.53,
        'max_displacement_mm' => 185.92,
        'min_displacement_z_mm' => -185.91,
        'min_safety_factor' => 0.82,
        'safety_factor_limit_mpa' => 35.0,
        'status_aman' => 'KRITIS'
      },
      'equilibrium_error_percent' => 0.26,
      'image_jpeg_b64' => jpeg_b64
    }

    Dir.mktmpdir('report-store-') do |dir|
      pdf_path = File.join(dir, 'laporan_meja.pdf')
      res_pdf = Luciansvon::StressTest::ReportStore.export(payload: sample_report, path: pdf_path)
      assert res_pdf[:ok], res_pdf.inspect
      assert_equal 'pdf', res_pdf[:format]
      pdf_bytes = File.binread(pdf_path)
      assert pdf_bytes.start_with?('%PDF-1.4'.b)
      assert pdf_bytes.include?('/DCTDecode'.b)
      assert pdf_bytes.include?('/Width 200'.b)
      assert pdf_bytes.include?('/Height 100'.b)
      assert pdf_bytes.include?('42.53 MPa'.b)
      assert pdf_bytes.rstrip.end_with?('%%EOF'.b)

      html_path = File.join(dir, 'laporan_meja.html')
      res_html = Luciansvon::StressTest::ReportStore.export(payload: sample_report.merge('format' => 'html'), path: html_path)
      assert res_html[:ok]
      html_text = File.read(html_path, encoding: 'UTF-8')
      assert_includes html_text, 'data:image/jpeg;base64,'
      assert_includes html_text, 'KRITIS'
      assert_includes html_text, '185.92'

      csv_path = File.join(dir, 'laporan_meja.csv')
      res_csv = Luciansvon::StressTest::ReportStore.export(payload: sample_report.merge('format' => 'csv'), path: csv_path)
      assert res_csv[:ok]
      csv_text = File.read(csv_path, encoding: 'UTF-8')
      assert_includes csv_text, 'Tegangan Maksimum (MPa),42.53'
      assert_includes csv_text, 'Status Kelayakan,KRITIS'
    end
  end

  def make_box_group_at(ox_mm:, oy_mm:, oz_mm:, lx_mm:, ly_mm:, lz_mm:, pid:, name:)
    ox = ox_mm / 25.4
    oy = oy_mm / 25.4
    oz = oz_mm / 25.4
    lx = lx_mm / 25.4
    ly = ly_mm / 25.4
    lz = lz_mm / 25.4
    p = [
      Geom::Point3d.new(ox, oy, oz), Geom::Point3d.new(ox + lx, oy, oz),
      Geom::Point3d.new(ox + lx, oy + ly, oz), Geom::Point3d.new(ox, oy + ly, oz),
      Geom::Point3d.new(ox, oy, oz + lz), Geom::Point3d.new(ox + lx, oy, oz + lz),
      Geom::Point3d.new(ox + lx, oy + ly, oz + lz), Geom::Point3d.new(ox, oy + ly, oz + lz)
    ]
    base_pid = pid * 100
    faces = [
      FakeFace.new(base_pid + 1, [p[0], p[3], p[2], p[1]], Geom::Vector3d.new(0, 0, -1)),
      FakeFace.new(base_pid + 2, [p[4], p[5], p[6], p[7]], Geom::Vector3d.new(0, 0, 1)),
      FakeFace.new(base_pid + 3, [p[0], p[1], p[5], p[4]], Geom::Vector3d.new(0, -1, 0)),
      FakeFace.new(base_pid + 4, [p[2], p[3], p[7], p[6]], Geom::Vector3d.new(0, 1, 0)),
      FakeFace.new(base_pid + 5, [p[0], p[4], p[7], p[3]], Geom::Vector3d.new(-1, 0, 0)),
      FakeFace.new(base_pid + 6, [p[1], p[2], p[6], p[5]], Geom::Vector3d.new(1, 0, 0))
    ]
    top_edge = FakeEdge.new(base_pid + 20, p[5], p[6])
    bb = Geom::BoundingBox.new.add(p[0], p[6])
    defn = FakeDefinition.new(faces + [top_edge], bb, name)
    FakeGroup.new(definition: defn, transformation: IDENTITY, name: name, persistent_id: pid)
  end

  def test_inc0001_studio_error_clears_on_dismiss_and_valid_actions
    st = Luciansvon::StressTest::PanelDialog.state
    st[:studio_error] = 'Pilih satu atau beberapa Grup/Komponen solid tertutup di SketchUp terlebih dahulu sebelum klik Impor.'
    Luciansvon::StressTest::PanelDialog.dismiss_studio_error
    assert_nil st[:studio_error]

    st[:studio_error] = 'Pesan galat impor sebelumnya.'
    Luciansvon::StressTest::PanelDialog.clear_studio_error!
    assert_nil st[:studio_error]
  end

  def test_assembly_extraction_joints_knockdown_and_connectivity
    refute_nil Luciansvon::StressTest::MaterialCatalog.find_material('besi_hollow_baja')
    refute_nil Luciansvon::StressTest::MaterialCatalog.find_material('aluminium_6063')

    top = make_box_group_at(ox_mm: 0.0, oy_mm: 0.0, oz_mm: 100.0, lx_mm: 300.0, ly_mm: 80.0, lz_mm: 20.0, pid: 401, name: 'Daun Meja')
    leg_l = make_box_group_at(ox_mm: 0.0, oy_mm: 0.0, oz_mm: 0.0, lx_mm: 40.0, ly_mm: 80.0, lz_mm: 100.0, pid: 402, name: 'Kaki Kiri')
    leg_r_gap = make_box_group_at(ox_mm: 260.0, oy_mm: 0.0, oz_mm: 0.0, lx_mm: 40.0, ly_mm: 80.0, lz_mm: 99.0, pid: 403, name: 'Kaki Kanan')
    decor = make_box_group_at(ox_mm: 500.0, oy_mm: 0.0, oz_mm: 120.0, lx_mm: 30.0, ly_mm: 30.0, lz_mm: 30.0, pid: 404, name: 'Hiasan')

    model = FakeModel.new(title: 'Meja', entities: [top, leg_l, leg_r_gap, decor], selection: [top, leg_l, leg_r_gap])
    sel_summary = Luciansvon::StressTest::BoardDimensions.inspect_selection_summary(model.selection, model: model)
    assert sel_summary[:ok]
    assert sel_summary[:is_assembly_selection]
    assert_equal 3, sel_summary[:selected_count]

    studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(model: model, entities: [top, leg_l, leg_r_gap])
    assert studio[:is_assembly]
    assert_equal 3, studio[:parts].length

    # Default tolerance 1.5 mm catches both Kaki Kiri (0 mm) and Kaki Kanan (1 mm gap)
    joints = Luciansvon::StressTest::SolidExporter.detect_assembly_joints(
      parts: studio[:parts],
      tolerance_mm: 1.5,
      joint_modes: { 'part-1|part-3' => 'knockdown' }
    )
    assert_equal 2, joints.length
    kd_joint = joints.find { |j| [j[:part_a_id], j[:part_b_id]].sort == %w[part-1 part-3] }
    refute_nil kd_joint
    assert_equal 'knockdown', kd_joint[:mode]
    assert kd_joint[:contact_points_mm].length >= 2

    # Tighten tolerance to 0.5 mm -> Kaki Kanan disconnects even though it has floor support!
    tight_joints = Luciansvon::StressTest::SolidExporter.detect_assembly_joints(parts: studio[:parts], tolerance_mm: 0.5)
    assert_equal 1, tight_joints.length
    sup_l = studio[:parts][1][:pickable_faces].find { |f| f[:plane_normal][2] < -0.9 }
    sup_r = studio[:parts][2][:pickable_faces].find { |f| f[:plane_normal][2] < -0.9 }
    top_load = studio[:parts][0][:pickable_faces].find { |f| f[:plane_normal][2] > 0.9 }
    conn = Luciansvon::StressTest::SolidExporter.check_assembly_connectivity(
      parts: studio[:parts],
      joints: tight_joints,
      support_picks: [sup_l, sup_r],
      load_picks: [top_load]
    )
    refute conn[:connected]
    assert_includes conn[:disconnected_part_ids], 'part-3'

    # Manual joint restores connectivity cleanly
    restored_joints = Luciansvon::StressTest::SolidExporter.detect_assembly_joints(
      parts: studio[:parts],
      tolerance_mm: 0.5,
      manual_joints: [{ id: 'mj-1', part_a_id: 'part-1', part_b_id: 'part-3' }]
    )
    conn_ok = Luciansvon::StressTest::SolidExporter.check_assembly_connectivity(
      parts: studio[:parts],
      joints: restored_joints,
      support_picks: [sup_l, sup_r],
      load_picks: [top_load]
    )
    assert conn_ok[:connected], conn_ok[:message]
  end

  def test_end_to_end_assembly_crack_and_lifetime_pipeline
    solver_status = Luciansvon::StressTest::SolverInstaller.status
    assert solver_status['available'], "Expected local Gmsh + CalculiX solver installed: #{solver_status}"

    backend_exe = File.expand_path('../native/backend/target/x86_64-pc-windows-msvc/release/sketchup_plugin_backend.exe', __dir__)
    skip 'Run build_rbz.py first to verify compiled release worker' unless File.file?(backend_exe)

    seg_a = make_box_group_at(ox_mm: 0.0, oy_mm: 0.0, oz_mm: 0.0, lx_mm: 100.0, ly_mm: 20.0, lz_mm: 20.0, pid: 501, name: 'Pangkal')
    seg_b = make_box_group_at(ox_mm: 100.0, oy_mm: 0.0, oz_mm: 0.0, lx_mm: 100.0, ly_mm: 20.0, lz_mm: 20.0, pid: 502, name: 'Ujung')
    model = FakeModel.new(title: 'Rakitan2', entities: [seg_a, seg_b], selection: [seg_a, seg_b])
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(model: model, entities: [seg_a, seg_b])

    sup = studio[:parts][0][:pickable_faces].find { |f| f[:plane_normal][0] < -0.9 }
    ld = studio[:parts][1][:pickable_faces].find { |f| f[:plane_normal][2] > 0.9 }

    exported = Luciansvon::StressTest::SolidExporter.extract_assembly_from_snapshot(
      snapshot: studio,
      support_picks: [sup],
      load_picks: [ld],
      part_materials: { 'part-1' => 'mdf_18', 'part-2' => 'besi_hollow_baja' },
      joint_modes: { 'part-1|part-2' => 'knockdown' }
    )
    cmd = Luciansvon::StressTest::MaterialCatalog.build_assembly_analysis_request(
      exported: exported,
      default_material_id: 'mdf_18',
      force_n: 1200.0,
      load_direction: '-Z',
      part_materials: { 'part-1' => 'mdf_18', 'part-2' => 'besi_hollow_baja' },
      lifetime_options: { 'usage_mode' => 'cyclic', 'cycles_per_day' => 25, 'environment' => 'humid_normal', 'horizon_years' => 10 }
    )

    ENV['BIMA_STRESSTEST_BACKEND_BIN'] = backend_exe
    started = Luciansvon::StressTest::Backend.start(model, cmd, timeout_s: 120.0)
    final = nil
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 60.0
    loop do
      st = Luciansvon::StressTest::Backend.status(model, started['job_id'])
      if st['state'] != 'running'
        final = st
        break
      end
      raise 'Assembly backend analysis timed out' if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end

    assert_equal 'succeeded', final['state'], final.inspect
    res = final.fetch('result')
    assert res.dig('equilibrium_check', 'valid')
    assert_equal 2, res.fetch('parts_summary').length
    assert_equal 'Ilustrasi retak', res.dig('fracture', 'label_required')
    assert res.dig('fracture', 'critical_load_percent') < 100.0
    assert res.dig('fracture', 'crack_segments_mm').length >= 1
    assert_equal 'Estimasi umur pakai', res.dig('lifetime', 'label_required')
    assert res.dig('lifetime', 'has_knockdown_penalty')
    assert_equal 6, res.dig('lifetime', 'timeline_points').length
  ensure
    ENV.delete('BIMA_STRESSTEST_BACKEND_BIN')
  end

  def test_report_store_assembly_parts_crack_and_lifetime
    require 'base64'
    require 'tmpdir'
    jpeg_b64 = Base64.strict_encode64(make_minimal_jpeg_200x100)
    payload = {
      'format' => 'pdf',
      'part_name' => 'Meja Makan 5 Bagian',
      'source' => 'sketchup',
      'dimensions_mm' => { 'panjang' => 1200.0, 'lebar' => 600.0, 'tebal' => 750.0 },
      'material' => { 'name' => 'Multipleks 20 mm', 'elastic_modulus_mpa' => 9858.0, 'bending_strength_mpa' => 35.0, 'density_kg_m3' => 680.0 },
      'support_label' => '4 kaki lantai (Jepit)',
      'load_label' => 'Daun Meja',
      'force_n' => 3500.0,
      'load_direction' => '-Z',
      'summary' => {
        'max_von_mises_mpa' => 46.2,
        'max_displacement_mm' => 32.1,
        'min_displacement_z_mm' => -32.1,
        'min_safety_factor' => 0.76,
        'safety_factor_limit_mpa' => 35.0,
        'status_aman' => 'KRITIS'
      },
      'parts_summary' => [
        { 'id' => 'part-1', 'name' => 'Daun Meja', 'material_name' => 'Multipleks 20 mm', 'max_von_mises_mpa' => 46.2, 'max_displacement_mm' => 32.1, 'min_safety_factor' => 0.76, 'status_aman' => 'KRITIS' },
        { 'id' => 'part-2', 'name' => 'Kaki Kiri', 'material_name' => 'Besi Kotak / Baja (S235)', 'max_von_mises_mpa' => 18.4, 'max_displacement_mm' => 1.2, 'min_safety_factor' => 12.77, 'status_aman' => 'AMAN' }
      ],
      'fracture' => { 'available' => true, 'is_illustrative' => true, 'critical_load_percent' => 76.0, 'label_required' => 'Ilustrasi retak', 'failure_zone_triangle_indices' => [1, 2] },
      'lifetime' => { 'label_required' => 'Estimasi umur pakai', 'estimated_safe_years_min' => 0.0, 'estimated_safe_years_max' => 0.5, 'estimated_safe_cycles' => 1, 'damage_at_horizon_percent' => 100.0, 'summary_text' => 'Beban melebihi kekuatan statis.' },
      'equilibrium_error_percent' => 0.12,
      'image_jpeg_b64' => jpeg_b64
    }

    Dir.mktmpdir('rep-asm-') do |dir|
      pdf_path = File.join(dir, 'asm.pdf')
      res_pdf = Luciansvon::StressTest::ReportStore.export(payload: payload, path: pdf_path)
      assert res_pdf[:ok], res_pdf.inspect
      pdf_bytes = File.binread(pdf_path)
      assert pdf_bytes.include?('Ilustrasi retak'.b)
      assert pdf_bytes.include?('Estimasi umur pakai'.b)
      assert pdf_bytes.include?('Daun Meja'.b)

      html_path = File.join(dir, 'asm.html')
      res_html = Luciansvon::StressTest::ReportStore.export(payload: payload.merge('format' => 'html'), path: html_path)
      assert res_html[:ok]
      html_txt = File.read(html_path, encoding: 'UTF-8')
      assert_includes html_txt, 'Ilustrasi retak'
      assert_includes html_txt, 'Estimasi umur pakai'
      assert_includes html_txt, 'Daun Meja'

      csv_path = File.join(dir, 'asm.csv')
      res_csv = Luciansvon::StressTest::ReportStore.export(payload: payload.merge('format' => 'csv'), path: csv_path)
      assert res_csv[:ok]
      csv_txt = File.read(csv_path, encoding: 'UTF-8')
      assert_includes csv_txt, 'Ilustrasi retak'
      assert_includes csv_txt, 'Estimasi umur pakai'
    end
  end

  def test_eighteen_builtin_materials_groups_and_rea_fields
    mats = Luciansvon::StressTest::MaterialCatalog::MATERIALS
    assert_equal 18, mats.length

    groups = mats.map { |m| m[:group_key] }.uniq
    assert_equal %w[papan_olahan kayu_utuh logam_rangka kaca_batu_akrilik], groups

    mats.each do |m|
      assert_equal true, m[:builtin], "#{m[:id]} must be builtin"
      assert_equal true, m[:locked], "#{m[:id]} must be locked"
      assert_equal 'isotropic', m[:model_type], "#{m[:id]} must be isotropic"
      expected_g = Luciansvon::StressTest::CustomMaterialStore.compute_shear_modulus(
        m[:elastic_modulus_mpa], m[:poisson_ratio]
      )
      assert_in_delta expected_g, m[:shear_modulus_mpa], 0.05
      assert_operator m[:yield_strength_mpa], :>, 0.0
      assert_operator m[:ultimate_strength_mpa], :>=, m[:yield_strength_mpa]
      assert_includes %w[bending_strength yield_strength ultimate_strength], m[:safety_criterion]
      refute_empty m[:source].to_s.strip
    end

    ply = Luciansvon::StressTest::MaterialCatalog.find_material('multipleks_20')
    assert_in_delta 9858.0, ply[:elastic_modulus_mpa], 0.01
    assert_in_delta 35.0, ply[:bending_strength_mpa], 0.01
    assert_in_delta 680.0, ply[:density_kg_m3], 0.01
  end

  def test_kg_newton_unit_conversions
    assert_in_delta 784.532, Luciansvon::StressTest::MaterialCatalog.kg_to_n(80.0), 0.01
    assert_in_delta 80.0, Luciansvon::StressTest::MaterialCatalog.n_to_kg(784.532), 0.01
    assert_in_delta 196.133, Luciansvon::StressTest::MaterialCatalog.parse_force_in_unit('20', 'kg'), 0.01
    assert_in_delta 150.0, Luciansvon::StressTest::MaterialCatalog.parse_force_in_unit('150', 'N'), 0.001
  end

  def test_custom_material_store_validation_crud_and_import_export
    prev_path = ENV['BIMA_STRESSTEST_CUSTOM_MATERIALS_PATH']
    Dir.mktmpdir do |dir|
      store_file = File.join(dir, 'custom_materials.json')
      ENV['BIMA_STRESSTEST_CUSTOM_MATERIALS_PATH'] = store_file
      store = Luciansvon::StressTest::CustomMaterialStore
      catalog = Luciansvon::StressTest::MaterialCatalog

      invalid_zero = store.validate_custom_material({
        'name' => 'Bahan Nol',
        'category' => 'engineered_wood',
        'source' => 'Uji Lab',
        'elastic_modulus_mpa' => 5000.0,
        'poisson_ratio' => 0.3,
        'density_kg_m3' => 600.0,
        'bending_strength_mpa' => 0.0
      })
      refute invalid_zero[:valid]
      assert invalid_zero[:errors].any? { |e| e.include?('0 MPa') }

      invalid_poisson = store.validate_custom_material({
        'name' => 'Poisson Salah',
        'category' => 'engineered_wood',
        'source' => 'Uji Lab',
        'elastic_modulus_mpa' => 5000.0,
        'poisson_ratio' => 0.55,
        'density_kg_m3' => 600.0,
        'bending_strength_mpa' => 25.0
      })
      refute invalid_poisson[:valid]

      missing_source = store.validate_custom_material({
        'name' => 'Tanpa Sumber',
        'category' => 'engineered_wood',
        'source' => '   ',
        'elastic_modulus_mpa' => 5000.0,
        'poisson_ratio' => 0.3,
        'density_kg_m3' => 600.0,
        'bending_strength_mpa' => 25.0
      })
      refute missing_source[:valid]

      bad_uts = store.validate_custom_material({
        'name' => 'UTS Kecil',
        'category' => 'steel',
        'source' => 'Brosur Baja',
        'elastic_modulus_mpa' => 200_000.0,
        'poisson_ratio' => 0.3,
        'density_kg_m3' => 7850.0,
        'bending_strength_mpa' => 250.0,
        'yield_strength_mpa' => 250.0,
        'ultimate_strength_mpa' => 200.0
      })
      refute bad_uts[:valid]

      plausibility = store.validate_custom_material({
        'name' => 'Plywood Ekstrem',
        'category' => 'engineered_wood',
        'source' => 'Lembar Data Khusus',
        'elastic_modulus_mpa' => 150_000.0,
        'poisson_ratio' => 0.3,
        'density_kg_m3' => 650.0,
        'bending_strength_mpa' => 30.0
      })
      assert plausibility[:valid]
      refute_empty plausibility[:warnings]

      saved = store.save(
        {
          'name' => 'Multipleks Toko Jaya 18mm',
          'category' => 'engineered_wood',
          'source' => 'Brosur Toko Jaya 2026',
          'elastic_modulus_mpa' => 9200.0,
          'poisson_ratio' => 0.33,
          'density_kg_m3' => 670.0,
          'bending_strength_mpa' => 34.0,
          'yield_strength_mpa' => 34.0,
          'ultimate_strength_mpa' => 42.0,
          'safety_criterion' => 'bending_strength'
        },
        all_existing: catalog.all_materials
      )
      assert saved[:ok], saved[:message]
      custom_id = saved[:material][:id]
      assert_equal false, saved[:material][:builtin]
      assert_equal false, saved[:material][:locked]
      assert_in_delta 9200.0 / (2.0 * (1.0 + 0.33)), saved[:material][:shear_modulus_mpa], 0.05

      found = catalog.find_material(custom_id)
      refute_nil found
      assert_equal 'Multipleks Toko Jaya 18mm', found[:name]

      updated = store.save(
        {
          'id' => custom_id,
          'name' => 'Multipleks Toko Jaya 18mm',
          'category' => 'engineered_wood',
          'source' => 'Revisi Brosur Toko Jaya',
          'elastic_modulus_mpa' => 9600.0,
          'poisson_ratio' => 0.33,
          'density_kg_m3' => 680.0,
          'bending_strength_mpa' => 36.0,
          'yield_strength_mpa' => 36.0,
          'ultimate_strength_mpa' => 45.0,
          'safety_criterion' => 'bending_strength'
        },
        all_existing: catalog.all_materials
      )
      assert updated[:ok], updated[:message]
      assert_in_delta 9600.0, catalog.find_material(custom_id)[:elastic_modulus_mpa], 0.01

      export_path = File.join(dir, 'exported_library.json')
      exp = store.export_to_file(export_path)
      assert exp[:ok]
      assert_equal 1, exp[:count]

      del_res = store.delete(custom_id)
      assert del_res[:ok]
      assert_empty store.load_all

      locked_del = store.delete('multipleks_20')
      refute locked_del[:ok]

      imp = store.import_from_file(export_path, builtin_materials: catalog::MATERIALS)
      assert imp[:ok], imp[:message]
      assert_equal 1, imp[:imported_count]
      assert_equal 1, store.load_all.length
    end
  ensure
    if prev_path.nil?
      ENV.delete('BIMA_STRESSTEST_CUSTOM_MATERIALS_PATH')
    else
      ENV['BIMA_STRESSTEST_CUSTOM_MATERIALS_PATH'] = prev_path
    end
  end

  def test_backend_run_sync_recompute_lifetime
    release_exe = File.expand_path('../native/backend/target/x86_64-pc-windows-msvc/release/sketchup_plugin_backend.exe', __dir__)
    skip 'Release backend binary belum dibangun' unless File.file?(release_exe)

    prev_bin = ENV['BIMA_STRESSTEST_BACKEND_BIN']
    ENV['BIMA_STRESSTEST_BACKEND_BIN'] = release_exe

    custom_mat = {
      id: 'custom_hdf_uji',
      name: 'HDF Padat Uji',
      category: 'fibreboard',
      elastic_modulus_mpa: 3800.0,
      poisson_ratio: 0.30,
      bending_strength_mpa: 28.0,
      yield_strength_mpa: 28.0,
      ultimate_strength_mpa: 34.0,
      density_kg_m3: 820.0,
      k_def_sc1: 2.25,
      k_def_sc2: 3.00
    }
    req = Luciansvon::StressTest::MaterialCatalog.build_recompute_lifetime_request(
      material: custom_mat,
      min_safety_factor: 1.85,
      max_displacement_mm: 2.4,
      lifetime_options: {
        'usage_mode' => 'constant',
        'environment' => 'humid',
        'horizon_years' => 10
      }
    )

    lt = Luciansvon::StressTest::Backend.run_sync(req, timeout_s: 5.0)
    assert_kind_of Hash, lt
    assert_equal 'Estimasi umur pakai', lt['label_required']
    assert_equal 'constant', lt['usage_mode']
    assert_equal 'humid', lt['environment']
    assert_operator lt['estimated_safe_years_max'].to_f, :>, 0.0
    assert_operator lt['creep_deflection_factor_at_horizon'].to_f, :>, 1.0
    refute_empty Array(lt['timeline_points'])
  ensure
    if prev_bin.nil?
      ENV.delete('BIMA_STRESSTEST_BACKEND_BIN')
    else
      ENV['BIMA_STRESSTEST_BACKEND_BIN'] = prev_bin
    end
  end

  def test_stress_overlay_overload_cap_and_live_load_color_scaling
    overlay = Luciansvon::StressTest::StressOverlay
    synthetic_result = {
      'summary' => {
        'min_safety_factor' => 0.032,
        'max_displacement_mm' => 6275.8,
        'recommended_deformation_scale' => 0.04,
        'markers' => {
          'max_stress_mm' => [0.0, 0.0, 0.0],
          'max_displacement_mm' => [100.0, 0.0, 0.0]
        }
      },
      'fracture' => {
        'critical_load_ratio' => 0.032,
        'recommended_visual_cap_scale' => 0.025
      },
      'legend' => {
        'color_bins' => 24,
        'metrics' => {
          'von_mises_mpa' => { 'min' => 0.0, 'max' => 1108.4 }
        }
      },
      'surface_mesh' => {
        'vertices_undeformed_mm' => [[0.0, 0.0, 0.0], [100.0, 0.0, 0.0], [0.0, 100.0, 0.0]],
        'displacements_mm' => [[0.0, 0.0, 0.0], [0.0, 0.0, -6275.8], [0.0, 0.0, -3100.0]],
        'triangles' => [[0, 1, 2]],
        'triangle_scalars' => {
          'von_mises_mpa' => [1050.0]
        }
      }
    }

    overlay.set_result(model: nil, target_pid: 'test-pid', result: synthetic_result, visible: true)
    assert_operator overlay.effective_scale, :<=, 0.025
    assert_in_delta 0.032, overlay.effective_visual_load_factor, 0.0001

    bins_zero = overlay.color_bins_for_metric('von_mises_mpa', 0.0)
    bins_full = overlay.color_bins_for_metric('von_mises_mpa', 1.0)
    refute_empty bins_zero
    refute_empty bins_full
    assert_operator bins_zero.first[:bin], :<, bins_full.first[:bin]
  ensure
    overlay.clear!(nil)
  end

  def test_single_part_unlimited_four_supports_pipeline
    board = make_box_group_at(ox_mm: 0.0, oy_mm: 0.0, oz_mm: 0.0, lx_mm: 600.0, ly_mm: 400.0, lz_mm: 20.0, pid: 701, name: 'Papan Tunggal')
    model = FakeModel.new(title: 'Tunggal4Tumpuan', entities: [board], selection: [board])
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(model: model, entities: [board])
    assert_equal 1, studio[:parts].length

    side_faces = studio[:parts][0][:pickable_faces].select { |f| f[:plane_normal][2].abs < 0.5 }
    top_face = studio[:parts][0][:pickable_faces].find { |f| f[:plane_normal][2] > 0.9 }
    assert_equal 4, side_faces.length
    refute_nil top_face

    val = Luciansvon::StressTest::MaterialCatalog.validate_assembly_setup(
      studio_model: studio,
      default_material_id: 'multipleks_20',
      force_n: '196.13',
      support_picks: side_faces,
      load_picks: [top_face],
      load_direction: '-Z'
    )
    assert val[:valid], val[:errors].join('; ')

    exported = Luciansvon::StressTest::SolidExporter.extract_assembly_from_snapshot(
      snapshot: studio,
      support_picks: side_faces,
      load_picks: [top_face]
    )
    req = Luciansvon::StressTest::MaterialCatalog.build_assembly_analysis_request(
      exported: exported,
      default_material_id: 'multipleks_20',
      force_n: 196.13,
      load_direction: '-Z'
    )
    assert_equal 4, req['constraints'].length
    assert_equal 1, req['loads'].length
  end

  def test_video_store_frames_mode_full_hd_mp4_with_ffmpeg
    store = Luciansvon::StressTest::VideoStore.new
    ffmpeg = store.ffmpeg_path
    skip 'FFmpeg tidak terpasang di lingkungan uji' unless ffmpeg

    Dir.mktmpdir do |dir|
      sample_pattern = File.join(dir, 'src_%03d.jpg')
      gen_ok = system(
        ffmpeg, '-y', '-v', 'error', '-f', 'lavfi',
        '-i', 'color=c=0x1d4ed8:s=1920x1080:d=0.5:r=30',
        '-frames:v', '15', '-q:v', '2', sample_pattern
      )
      assert gen_ok, 'Gagal membuat sample frame JPEG 1920x1080 untuk uji FFmpeg'

      out_mp4 = File.join(dir, 'hasil_1080p_jernih.mp4')
      started = store.begin_export(
        meta: { 'mode' => 'frames', 'preferred_ext' => 'mp4', 'fps' => 30, 'width' => 1920, 'height' => 1080 },
        path: out_mp4
      )
      assert started[:ok], started[:message]
      assert_equal 'frames', started[:mode]

      15.times do |idx|
        jpg_path = File.join(dir, format('src_%03d.jpg', idx + 1))
        b64 = Base64.strict_encode64(File.binread(jpg_path))
        ack = store.append_frame(session_id: started[:session_id], index: idx, data_b64: b64)
        assert ack[:ok], ack[:error]
      end

      finished = store.finish_export(session_id: started[:session_id])
      assert finished[:ok], finished[:message]
      assert_equal 'frames', finished[:mode]
      assert_equal 'mp4', finished[:format]
      assert File.file?(out_mp4)
      assert_operator File.size(out_mp4), :>, 2000
      assert_includes File.binread(out_mp4, 16), 'ftyp'

      ffprobe = File.join(File.dirname(ffmpeg), File.basename(ffmpeg).sub(/ffmpeg/i, 'ffprobe'))
      if File.file?(ffprobe)
        probe_out = IO.popen(
          [ffprobe, '-v', 'error', '-select_streams', 'v:0',
           '-show_entries', 'stream=codec_name,pix_fmt,width,height',
           '-of', 'default=noprint_wrappers=1', out_mp4],
          &:read
        )
        assert_includes probe_out, 'codec_name=h264'
        assert_includes probe_out, 'pix_fmt=yuv420p'
        assert_includes probe_out, 'width=1920'
        assert_includes probe_out, 'height=1080'
      end
    end
  end

  def test_solid_exporter_heals_holed_frame_with_collinear_slivers_and_reports_specific_defects
    mm = 25.4
    # Frame box [0..30] x [0..100] x [0..100] with outer split vertices (0..7) and through-hole vertices (8..15)
    # Build two valid closed prisms sharing internal partition? No, build a true hollow frame (genus 1)
    # with an extra collinear vertex mid_z=50 along edge x=0,y=0 + collinear sliver triangles on adjacent face.
    frame_pts_mm = [
      [0.0, 0.0, 0.0],     # 0
      [30.0, 0.0, 0.0],    # 1
      [30.0, 100.0, 0.0],  # 2
      [0.0, 100.0, 0.0],   # 3
      [0.0, 0.0, 100.0],   # 4
      [30.0, 0.0, 100.0],  # 5
      [30.0, 100.0, 100.0],# 6
      [0.0, 100.0, 100.0], # 7
      [0.0, 20.0, 20.0],   # 8
      [30.0, 20.0, 20.0],  # 9
      [30.0, 80.0, 20.0],  # 10
      [0.0, 80.0, 20.0],   # 11
      [0.0, 20.0, 80.0],   # 12
      [30.0, 20.0, 80.0],  # 13
      [30.0, 80.0, 80.0],  # 14
      [0.0, 80.0, 80.0],   # 15
      [0.0, 0.0, 50.0]     # 16: collinear midpoint on outer-left front edge (0 -> 4)
    ]
    pts_in = frame_pts_mm.map { |x, y, z| Geom::Point3d.new(x / mm, y / mm, z / mm) }

    # Outer front face (y=0) split at z=50 (vertex 16), plus an adjacent left face (x=0) whose outer quad
    # emits BOTH healthy hole-frame triangles AND a SketchUp-style collinear sliver [4, 16, 0].
    # First define all other closed faces cleanly:
    polys_by_face = [
      # Bottom yz outer & hole border (z=0): [0, 3, 2], [0, 2, 1]
      { normal: [0, 0, -1], pts: [pts_in[0], pts_in[3], pts_in[2], pts_in[1]], tris: [[0, 3, 2], [0, 2, 1]] },
      # Top (z=100): [4, 5, 6], [4, 6, 7]
      { normal: [0, 0, 1], pts: [pts_in[4], pts_in[5], pts_in[6], pts_in[7]], tris: [[4, 5, 6], [4, 6, 7]] },
      # Back outer (y=100): [2, 3, 7], [2, 7, 6]
      { normal: [0, 1, 0], pts: [pts_in[2], pts_in[3], pts_in[7], pts_in[6]], tris: [[2, 3, 7], [2, 7, 6]] },
      # Front outer (y=0) using collinear midpoint 16 on edge (0->4):
      { normal: [0, -1, 0], pts: [pts_in[0], pts_in[1], pts_in[5], pts_in[4]], tris: [[0, 1, 5], [0, 5, 16], [16, 5, 4]] },
      # Inner hole walls (normal into hole):
      { normal: [0, 0, 1], pts: [pts_in[8], pts_in[9], pts_in[10], pts_in[11]], tris: [[8, 9, 10], [8, 10, 11]] },
      { normal: [0, 1, 0], pts: [pts_in[8], pts_in[9], pts_in[13], pts_in[12]], tris: [[8, 9, 13], [8, 13, 12]] },
      { normal: [0, 0, -1], pts: [pts_in[12], pts_in[13], pts_in[14], pts_in[15]], tris: [[12, 13, 14], [12, 14, 15]] },
      { normal: [0, -1, 0], pts: [pts_in[11], pts_in[15], pts_in[14], pts_in[10]], tris: [[11, 15, 14], [11, 14, 10]] },
      # Right holed face (x=30):
      { normal: [1, 0, 0], pts: [pts_in[1], pts_in[2], pts_in[6], pts_in[5]], tris: [
        [1, 2, 10], [1, 10, 9],
        [2, 6, 14], [2, 14, 10],
        [6, 5, 13], [6, 13, 14],
        [5, 1, 9], [5, 9, 13]
      ] },
      # Left holed face (x=0) WITHOUT splitting edge (4->0), instead injecting collinear sliver [4, 16, 0]!
      { normal: [-1, 0, 0], pts: [pts_in[0], pts_in[4], pts_in[7], pts_in[3]], tris: [
        [0, 8, 11], [0, 11, 3],
        [3, 11, 15], [3, 15, 7],
        [7, 15, 12], [7, 12, 4],
        [4, 12, 8], [4, 8, 0],
        [4, 0, 16] # Exact zero-height collinear sliver bridging vertex 16 across edge (0, 4)!
      ] }
    ]
    # Note inner hole bottom normal fix: [8, 9, 10] has cross along -Z when hole is below:
    # Let's fix winding of the 4 inner hole tunnel walls cleanly:
    # Hole walls wrap CCW viewed from outside hole (solid side -> normal points INTO hole):
    # z=20 wall (bottom of hole, normal +Z): [8, 11, 10], [8, 10, 9]
    # y=20 wall (front of hole, normal +Y): [8, 9, 13], [8, 13, 12]
    # z=80 wall (top of hole, normal -Z): [12, 13, 14], [12, 14, 15]
    # y=80 wall (back of hole, normal -Y): [11, 15, 14], [11, 14, 10] -> cross(15-11, 14-11) = +Z x +X = +Y (Wait: needs -Y => [10, 14, 15], [10, 15, 11])
    # Wait edge on left x=0 bottom hole is [8 -> 11 -> 15 -> 12 -> 8], while left face uses [0->8->11, ... 8->0] (reverse directed edges!).
    # So inner walls MUST traverse [11,8], [15,11], [12,15], [8,12] on x=0 and [9,10], [10,14], [14,13], [13,9] on x=30:
    polys_by_face[4][:tris] = [[8, 9, 10], [8, 10, 11]]   # z=20 (+Z): edge (11->8) on x=0, (9->10) on x=30
    polys_by_face[7][:tris] = [[10, 14, 15], [10, 15, 11]] # y=80 (-Y): edge (15->11) on x=0, (10->14) on x=30
    # Top (z=80, -Z): edge (12->15) on x=0, (14->13) on x=30 => [12, 13, 14], [12, 14, 15] Wait (12->13) is +X, (14->15) is -X, (15->12) is -Y! Needs (12->15) i.e. [13, 12, 15], [13, 15, 14]!
    polys_by_face[6][:tris] = [[13, 12, 15], [13, 15, 14]]
    # Front hole wall (y=20, +Y): needs (8->12) on x=0, (13->9) on x=30 => [9, 8, 12], [9, 12, 13]
    polys_by_face[5][:tris] = [[9, 8, 12], [9, 12, 13]]

    # Also invert collinear sliver winding so its edge (4->0) matches front face (0->4? No, front uses [0,5,16],[16,5,4] => edges 0->16 and 16->4!).
    # So sliver on left face uses [4, 16, 0] (directed edges 4->16, 16->0, 0->4) matching 0->16, 16->4 on front, and twin 4->0 on left face [4, 12, 8], [4, 8, 0] (wait [4,8,0] has edge 0->4? No [4,8,0] has edge 0->4! Twin is 4->0!).
    # Yes! Sliver [0, 16, 4] has longest edge (4->0)! Opposite twin (0->4)? Wait:
    # Front face has edges (0->16) and (16->4). Wait left face [4, 8, 0] has edge (0->4).
    # For closed manifold: sliver bridging (0->16->4) against left face (0->4) MUST have edges (4->16), (16->0), (0->4) — Wait: if front has 0->16 and 16->4, twin in sliver MUST have 16->0 and 4->16, which is [0, 16, 4] -> (0->16)? No, [4, 16, 0] has edges 4->16, 16->0, and 0->4! Wait then BOTH left face [4,8,0] AND sliver [4,16,0] have edge 0->4! Instead sliver bridging left face [4,8,0] (edge 0->4) to front face (edges 0->16, 16->4) has directed edges 4->0 (opposite to 0->4), 0->16 (opposite to 16->0? No front is 0->16, so sliver is 16->0) Wait: [16, 0, 4] -> 16->0, 0->4? No, 4->0 -> [0, 4, 16] has edges 0->4? Wait:
    # Let's just trace the loop around (0, 16, 4):
    # Front triangles: (0 -> 16) and (16 -> 4).
    # Left triangle: (4 -> 0)? Wait left tri is [4, 8, 0]: edges (4->8), (8->0), (0->4). Left actually needs (4->0) or front needs (4->16), (16->0)!
    # Check outer box front [0, 1, 5], [0, 5, 4] in make_box_group: bottom [0,3,2,1], front [0,1,5,4]. Front has 4->0? Wait [0,1,5,4] = [0,1,5],[0,5,4] has edge 4->0! Wait bottom has [0,1], front has [0,1]?? Backwards! Right-hand normal of front (y=0, -Y): (1-0)x(5-0) = +X x +Z = -Y -> [0,1,5], [0,5,4] has directed edge 4->0 (normal -Y), while left face [0, 3, 7, 4] (x=0, normal -X): (4-0)x(7-0) = +Z x +Y = -X -> [0, 4, 7], [0, 7, 3] has directed edge 0->4!
    # PERFECT! Left face has 0->4! Front face has 4->16 and 16->0!
    # Therefore front face triangles are [0, 1, 5], [0, 5, 16], [16, 5, 4] -> edges on vertical left border are (4->16) and (16->0)?? Wait [0,5,16] has edge 16->0! [16,5,4] has edge 4->16! YES!
    # And left face [4, 8, 0] has edge 0->4!
    # So the sliver closing the gap between left (0->4) and front (4->16, 16->0) MUST have opposite edges: (4->0), (0->16), (16->4), i.e. triangle [0, 16, 4]!
    #WAIT check: [0, 16, 4] has directed edges (0->16), (16->4), (4->0)!!
    # Total around edge:
    #   front has (4->16) and (16->0)
    #   sliver [0, 16, 4] has (0->16) and (16->4) (cancels front!) PLUS (4->0)
    #   left [4, 8, 0] has (0->4) (cancels sliver's 4->0!)
    # Check sliver longest edge: l(4,0) = 100. In [0, 16, 4], l20 = 100 => u=0, w=16, v=4 => twin edge (u, v) = (0, 4) which IS in left face [4, 8, 0]!
    polys_by_face[3][:tris] = [[0, 1, 5], [0, 5, 16], [16, 5, 4]]
    polys_by_face[9][:tris][-1] = [0, 16, 4]

    face_objs = polys_by_face.each_with_index.map do |spec, idx|
      f = FakeFace.new(9000 + idx, spec[:pts], Geom::Vector3d.new(*spec[:normal]))
      poly_list = spec[:tris].map { |tri| tri.map { |vi| vi + 1 } }
      mesh_obj = FakeMesh.new(pts_in, poly_list)
      f.define_singleton_method(:mesh) { |_flags = 0| mesh_obj }
      f
    end
    stray = FakeEdge.new(9999, pts_in[0], pts_in[1])
    entities = face_objs + [stray]
    bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(4, 1, 4))
    defn = FakeDefinition.new(entities, bb, 'kaki kanan bolong')
    grp = FakeGroup.new(definition: defn, transformation: IDENTITY, name: 'kaki kanan bolong', persistent_id: 9500)
    model = FakeModel.new(title: 'Holed Frame', entities: entities, selection: [grp])

    studio = Luciansvon::StressTest::SolidExporter.extract_studio_model(model: model, entity: grp)
    assert_operator studio[:triangles].length, :>=, 24
    assert studio[:pickable_faces].all? { |f| f[:tri_count].to_i.positive? }

    open_grp, = make_box_group(lx_mm: 100.0, ly_mm: 20.0, lz_mm: 10.0, drop_last_face: true)
    open_err = assert_raises(Luciansvon::StressTest::SolidExporter::ExportError) do
      Luciansvon::StressTest::SolidExporter.extract_studio_model(model: model, entity: open_grp)
    end
    assert_equal 'ERR_NON_WATERTIGHT_MESH', open_err.code
    assert_includes open_err.message, 'tepi terbuka'
  end

  def test_solid_wood_grain_direction_payload_only_for_solid_wood
    exported = {
      part_name: 'kaki',
      vertices_mm: [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0], [0.0, 10.0, 0.0], [0.0, 0.0, 10.0]],
      triangles: [[0, 2, 1], [0, 1, 3], [1, 2, 3], [2, 0, 3]],
      support: { entity_type: 'Face', entity_pid: '1', polygon_mm: [[0, 0, 0], [10, 0, 0], [0, 10, 0]], holes_mm: [], plane_normal: [0, 0, -1] },
      load: { entity_type: 'Edge', entity_pid: '2', segment_mm: [[0, 0, 10], [10, 0, 10]] }
    }
    req_wood = Luciansvon::StressTest::MaterialCatalog.build_analysis_request(
      exported: exported, material: 'kayu_jati', force_n: 200.0, grain_direction: 'y'
    )
    assert_equal 'y', req_wood.dig('material', 'grain_direction')

    req_ply = Luciansvon::StressTest::MaterialCatalog.build_analysis_request(
      exported: exported, material: 'multipleks_20', force_n: 200.0, grain_direction: 'y'
    )
    assert_nil req_ply.dig('material', 'grain_direction')
  end

  def test_per_pick_load_direction_is_preserved_independently
    exported = {
      part_name: 'kaki',
      vertices_mm: [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0], [0.0, 10.0, 0.0], [0.0, 0.0, 10.0]],
      triangles: [[0, 2, 1], [0, 1, 3], [1, 2, 3], [2, 0, 3]],
      support: { entity_type: 'Face', entity_pid: '1', polygon_mm: [[0, 0, 0], [10, 0, 0], [0, 10, 0]], holes_mm: [], plane_normal: [0, 0, -1] },
      load: { entity_type: 'Edge', entity_pid: '2', segment_mm: [[0, 0, 10], [10, 0, 10]], load_direction: '+X' }
    }
    single_req = Luciansvon::StressTest::MaterialCatalog.build_analysis_request(
      exported: exported, material: 'multipleks_20', force_n: 200.0, load_direction: '+Y'
    )
    assert_equal [1.0, 0.0, 0.0], single_req.dig('loads', 0, 'direction_vector')

    box_a, faces_a, edge_a = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 7101, name: 'kaki')
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(
      model: FakeModel.new(title: 'Test', entities: [box_a], selection: [box_a]),
      entities: [box_a]
    )
    part_id = studio[:parts][0][:id]
    sup_pick = {
      id: 'sup-1', part_id: part_id, owner_pid: 7101,
      entity_type: 'Face', entity_pid: faces_a[4].persistent_id.to_s,
      polygon_mm: [[0, 0, 0], [0, 40, 0], [0, 40, 20], [0, 0, 20]], holes_mm: [], plane_normal: [-1, 0, 0]
    }
    load_picks = [
      {
        id: 'ld-1', part_id: part_id, owner_pid: 7101,
        entity_type: 'Edge', entity_pid: edge_a.persistent_id.to_s,
        segment_mm: [[100, 0, 20], [100, 40, 20]], load_direction: '-Z'
      },
      {
        id: 'ld-2', part_id: part_id, owner_pid: 7101,
        entity_type: 'Face', entity_pid: faces_a[5].persistent_id.to_s,
        polygon_mm: [[100, 0, 0], [100, 40, 0], [100, 40, 20], [100, 0, 20]], holes_mm: [], plane_normal: [1, 0, 0],
        load_direction: '+X'
      }
    ]
    asm_exported = Luciansvon::StressTest::SolidExporter.extract_assembly_from_snapshot(
      snapshot: studio, support_picks: [sup_pick], load_picks: load_picks
    )
    assert_equal '-Z', asm_exported[:loads][0][:load_direction]
    assert_equal '+X', asm_exported[:loads][1][:load_direction]

    asm_req = Luciansvon::StressTest::MaterialCatalog.build_assembly_analysis_request(
      exported: asm_exported, default_material_id: 'multipleks_20', force_n: 400.0, load_direction: '+Y'
    )
    assert_equal [0.0, 0.0, -1.0], asm_req.dig('loads', 0, 'direction_vector')
    assert_equal [1.0, 0.0, 0.0], asm_req.dig('loads', 1, 'direction_vector')
  end

  def test_tilted_face_normal_inverted_solid_pickables_face_label_and_bulk_apply
    # 1. Rotated X +15 deg: local (0, 1, 0) must rotate to (0, cos15, +sin15), NOT -sin15.
    ang = 15.0 * Math::PI / 180.0
    c = Math.cos(ang)
    s = Math.sin(ang)
    rot_x = IDENTITY.clone
    rot_x.matrix = [
      1.0, 0.0, 0.0, 0.0,
      0.0, c, s, 0.0,
      0.0, -s, c, 0.0,
      0.0, 0.0, 0.0, 1.0
    ]
    fake_face = Struct.new(:normal).new(Geom::Vector3d.new(0.0, 1.0, 0.0))
    n_world = Luciansvon::StressTest::SolidExporter.send(:transform_face_normal, fake_face, rot_x, nil)
    assert_in_delta 0.0, n_world[0], 1e-6
    assert_in_delta c, n_world[1], 1e-6
    assert_in_delta s, n_world[2], 1e-6

    # 2. Inverted solid winding (signed_vol6 < 0) must also flip pickable_faces plane_normal outward.
    inv_verts = [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0], [0.0, 10.0, 0.0], [0.0, 0.0, 10.0]]
    inv_tris = [[0, 1, 2], [0, 3, 1], [1, 3, 2], [2, 3, 0]]
    pickables = [{
      entity_type: 'Face',
      plane_normal: [0.0, 0.0, 1.0], # inward before flip
      polygon_mm: [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0], [0.0, 10.0, 0.0]]
    }]
    Luciansvon::StressTest::SolidExporter.send(:validate_closed_manifold!, inv_verts, inv_tris, pickable_faces: pickables)
    assert_equal [0.0, 0.0, -1.0], pickables[0][:plane_normal]
    assert_equal [[0.0, 10.0, 0.0], [10.0, 0.0, 0.0], [0.0, 0.0, 0.0]], pickables[0][:polygon_mm]

    # 3. Rounded-corner 500 x 400 mm face with 1.3 mm corner bevels must report 500 x 400 mm, not 500 x 1.3 mm.
    chamfered_poly = [
      [1.3, 0.0, 0.0],
      [498.7, 0.0, 0.0],
      [500.0, 1.3, 0.0],
      [500.0, 398.7, 0.0],
      [498.7, 400.0, 0.0],
      [1.3, 400.0, 0.0],
      [0.0, 398.7, 0.0],
      [0.0, 1.3, 0.0]
    ]
    lbl = Luciansvon::StressTest::SolidExporter.send(:format_face_label, chamfered_poly, [0.0, 0.0, 1.0])
    assert_equal 'Bidang 500 × 400 mm', lbl

    # 4. PanelDialog bulk material and bulk joint handlers update all active parts and joints in one step.
    st = Luciansvon::StressTest::PanelDialog.state
    prev_studio = st[:studio_model]
    prev_mat = st[:material_id]
    prev_pmats = st[:part_materials].dup
    prev_jmodes = st[:joint_modes].dup
    prev_ignored = st[:ignored_part_ids].dup
    begin
      box_a, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 8101, name: 'kaki')
      box_b, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 8102, name: 'palang')
      tx_b = IDENTITY.clone
      tx_b.matrix = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 100.0 / 25.4, 0.0, 0.0, 1.0]
      box_b.instance_variable_set(:@transformation, tx_b)
      studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(
        model: FakeModel.new(title: 'Bulk', entities: [box_a, box_b], selection: [box_a, box_b]),
        entities: [box_a, box_b]
      )
      st[:studio_model] = studio
      st[:part_materials] = {}
      st[:joint_modes] = {}
      st[:ignored_part_ids] = []

      Luciansvon::StressTest::PanelDialog.send(:handle_set_all_parts_material, 'kayu_mahoni')
      assert_equal 'kayu_mahoni', st[:material_id]
      studio[:parts].each do |pt|
        assert_equal 'kayu_mahoni', st[:part_materials][pt[:id].to_s]
      end

      Luciansvon::StressTest::PanelDialog.send(:handle_set_all_joints_mode, 'knockdown')
      joints = Luciansvon::StressTest::SolidExporter.detect_assembly_joints(parts: studio[:parts], tolerance_mm: 1.5)
      refute_empty joints
      joints.each do |j|
        assert_equal 'knockdown', st[:joint_modes][j[:id].to_s]
      end
    ensure
      st[:studio_model] = prev_studio
      st[:material_id] = prev_mat
      st[:part_materials] = prev_pmats
      st[:joint_modes] = prev_jmodes
      st[:ignored_part_ids] = prev_ignored
    end
  end

  def test_model_guid_change_keeps_imported_studio_model_and_marks_stale
    box, = make_box_group(lx_mm: 120.0, ly_mm: 60.0, lz_mm: 18.0, pid: 9301, name: 'rangka-kanan')
    model = FakeModel.new(title: 'GUID', entities: [box], selection: [box])
    model.define_singleton_method(:guid) { 'guid-sebelum' }
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_model(model: model, entity: box)
    st = Luciansvon::StressTest::PanelDialog.state
    prev = {
      studio: st[:studio_model], ver: st[:studio_model_version], guid: st[:studio_model_guid],
      stale: st[:studio_geometry_stale], source_entities: st[:studio_source_entities],
      support: st[:support_picks].dup, load: st[:load_picks].dup,
      result: st[:analysis_result], stale_result: st[:result_stale], reason: st[:result_stale_reason]
    }
    begin
      Luciansvon::StressTest::PanelDialog.send(:apply_imported_studio_model, studio, model: model, source_entities: [box])
      assert_equal 'guid-sebelum', st[:studio_model_guid]

      model.define_singleton_method(:guid) { 'guid-sesudah' }
      Luciansvon::StressTest::PanelDialog.send(:check_sketchup_model_consistency!, model)

      assert_equal studio, st[:studio_model], 'Model impor tidak boleh hilang hanya karena GUID dokumen berubah'
      assert_equal 'guid-sesudah', st[:studio_model_guid]
      assert st[:studio_geometry_stale], 'Jaring harus ditandai usang agar pengguna bisa mengimpor ulang'
      payload = Luciansvon::StressTest::PanelDialog.send(:build_studio_payload, include_mesh: false)
      assert payload[:has_model], 'Panel harus tetap menerima model yang sudah diimpor'
    ensure
      st[:studio_model] = prev[:studio]
      st[:studio_model_version] = prev[:ver]
      st[:studio_model_guid] = prev[:guid]
      st[:studio_geometry_stale] = prev[:stale]
      st[:studio_source_entities] = prev[:source_entities]
      st[:support_picks] = prev[:support]
      st[:load_picks] = prev[:load]
      st[:analysis_result] = prev[:result]
      st[:result_stale] = prev[:stale_result]
      st[:result_stale_reason] = prev[:reason]
    end
  end

  def test_ignored_joint_is_excluded_from_analysis_setup
    a, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 9401, name: 'depan')
    b, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 9402, name: 'belakang')
    tx = IDENTITY.clone
    tx.matrix = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 100.0 / 25.4, 0.0, 0.0, 1.0]
    b.instance_variable_set(:@transformation, tx)
    model = FakeModel.new(title: 'IgnoreJoint', entities: [a, b], selection: [a, b])
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(model: model, entities: [a, b])
    st = Luciansvon::StressTest::PanelDialog.state
    prev = {
      studio: st[:studio_model], ver: st[:studio_model_version], ck: st[:cached_joints_key],
      cj: st[:cached_joints], ignored: st[:ignored_joint_ids].dup, mj: st[:manual_joints].dup,
      jm: st[:joint_modes].dup, source: st[:studio_source_entities], guid: st[:studio_model_guid],
      stale: st[:studio_geometry_stale]
    }
    begin
      Luciansvon::StressTest::PanelDialog.send(:apply_imported_studio_model, studio, model: model, source_entities: [a, b])
      joints = Luciansvon::StressTest::PanelDialog.send(:cached_or_detect_joints, studio)
      refute_empty joints
      before_fp = Luciansvon::StressTest::PanelDialog.send(:setup_fingerprint)

      Luciansvon::StressTest::PanelDialog.send(:handle_remove_joint, joints.first[:id].to_s)

      assert_includes st[:ignored_joint_ids], joints.first[:id].to_s
      assert_empty Luciansvon::StressTest::PanelDialog.send(:cached_or_detect_joints, studio)
      refute_equal before_fp, Luciansvon::StressTest::PanelDialog.send(:setup_fingerprint)
      payload = Luciansvon::StressTest::PanelDialog.send(:build_studio_payload, include_mesh: false)
      assert_empty payload[:joints]
    ensure
      st[:studio_model] = prev[:studio]
      st[:studio_model_version] = prev[:ver]
      st[:cached_joints_key] = prev[:ck]
      st[:cached_joints] = prev[:cj]
      st[:ignored_joint_ids] = prev[:ignored]
      st[:manual_joints] = prev[:mj]
      st[:joint_modes] = prev[:jm]
      st[:studio_source_entities] = prev[:source]
      st[:studio_model_guid] = prev[:guid]
      st[:studio_geometry_stale] = prev[:stale]
    end
  end

  def test_chunked_export_joint_cache_and_per_pick_load_forces
    box_a, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 9101, name: 'kiri')
    box_b, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 9102, name: 'kanan')
    tx_b = IDENTITY.clone
    tx_b.matrix = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 100.0 / 25.4, 0.0, 0.0, 1.0]
    box_b.instance_variable_set(:@transformation, tx_b)
    model = FakeModel.new(title: 'ChunkCache', entities: [box_a, box_b], selection: [box_a, box_b])

    # 1. Chunked SolidExporter helpers match extract_studio_assembly
    sync_studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(model: model, entities: [box_a, box_b])
    leaves = Luciansvon::StressTest::SolidExporter.prepare_studio_assembly_leaves(model: model, entities: [box_a, box_b])
    assert_equal 2, leaves.length
    recs = leaves.each_with_index.map do |(ent, tx), idx|
      Luciansvon::StressTest::SolidExporter.extract_single_leaf_part(
        leaf_entity: ent, leaf_tx: tx, part_index: idx, multi_part: true
      )
    end
    parts_only = recs.map { |r| r[:part] }
    _active, part_by_id, cand_pairs = Luciansvon::StressTest::SolidExporter.collect_joint_candidate_pairs(parts: parts_only, tolerance_mm: 1.5)
    assert_equal 1, cand_pairs.length
    joints_by_pair = {}
    cand_pairs.each do |pa, pb|
      rec = Luciansvon::StressTest::SolidExporter.detect_pair_joint(part_a: pa, part_b: pb, tol: 1.5, modes_hash: {})
      joints_by_pair[[pa[:id], pb[:id]].sort] = rec if rec
    end
    joints = Luciansvon::StressTest::SolidExporter.finalize_assembly_joints(
      joints_by_pair: joints_by_pair, part_by_id: part_by_id, tol: 1.5, ignored_set: {}, modes_hash: {}, manual_joints: []
    )
    chunk_studio = Luciansvon::StressTest::SolidExporter.finalize_studio_assembly(part_records: recs, joints: joints)
    assert_equal sync_studio[:vertices_mm].length, chunk_studio[:vertices_mm].length
    assert_equal sync_studio[:triangles].length, chunk_studio[:triangles].length
    assert_equal sync_studio[:joints].length, chunk_studio[:joints].length
    assert_equal sync_studio[:joints][0][:gap_mm], chunk_studio[:joints][0][:gap_mm]

    # 2. PanelDialog joint cache avoids re-running detect_assembly_joints on mode/material/pick updates
    st = Luciansvon::StressTest::PanelDialog.state
    prev = {
      studio: st[:studio_model], ver: st[:studio_model_version], mat: st[:material_id],
      pmats: st[:part_materials].dup, jmodes: st[:joint_modes].dup, ign: st[:ignored_part_ids].dup,
      mjoints: st[:manual_joints].dup, l_picks: st[:load_picks].dup, s_picks: st[:support_picks].dup,
      fu: st[:force_unit], ft: st[:force_text], fdt: st[:force_display_text],
      ck: st[:cached_joints_key], cj: st[:cached_joints]
    }
    detect_calls = 0
    orig_detect = Luciansvon::StressTest::SolidExporter.method(:detect_assembly_joints)
    begin
      Luciansvon::StressTest::PanelDialog.send(:apply_imported_studio_model, chunk_studio, model: model)
      Luciansvon::StressTest::SolidExporter.define_singleton_method(:detect_assembly_joints) do |**kw|
        detect_calls += 1
        orig_detect.call(**kw)
      end

      Luciansvon::StressTest::PanelDialog.send(:build_studio_payload, include_mesh: false)
      Luciansvon::StressTest::PanelDialog.send(:handle_set_all_joints_mode, 'bracket')
      Luciansvon::StressTest::PanelDialog.send(:handle_set_all_parts_material, 'kayu_mahoni')
      assert_equal 0, detect_calls, 'Expected 0 detect_assembly_joints calls when joint cache is seeded'

      # 3. Per-pick load forces: 100 kg on pick 1 and 30 kg on pick 2 (not split 50/50!)
      face_a_sup = chunk_studio[:parts][0][:pickable_faces].min_by { |f| f[:centroid_mm][2] }
      face_a_top = chunk_studio[:parts][0][:pickable_faces].max_by { |f| f[:centroid_mm][2] }
      face_b_top = chunk_studio[:parts][1][:pickable_faces].max_by { |f| f[:centroid_mm][2] }
      Luciansvon::StressTest::PanelDialog.send(:handle_select_studio_region, JSON.generate({
        'mode' => 'support', 'pick' => face_a_sup.merge('part_id' => 'part-1')
      }))
      Luciansvon::StressTest::PanelDialog.send(:handle_select_studio_region, JSON.generate({
        'mode' => 'load', 'pick' => face_a_top.merge('id' => 'ld-1', 'entity_pid' => 'ld-1', 'part_id' => 'part-1')
      }))
      Luciansvon::StressTest::PanelDialog.send(:handle_select_studio_region, JSON.generate({
        'mode' => 'load', 'pick' => face_b_top.merge('id' => 'ld-2', 'entity_pid' => 'ld-2', 'part_id' => 'part-2')
      }))
      Luciansvon::StressTest::PanelDialog.send(:handle_set_load_pick_force, JSON.generate({
        'id' => 'ld-1', 'value' => '100', 'unit' => 'kg', 'sync_ui' => false
      }))
      Luciansvon::StressTest::PanelDialog.send(:handle_set_load_pick_force, JSON.generate({
        'id' => 'ld-2', 'value' => '30', 'unit' => 'kg', 'sync_ui' => false
      }))

      total_n = Luciansvon::StressTest::PanelDialog.send(:effective_total_force_n)
      assert_in_delta 130.0 * 9.80665, total_n, 0.1

      val = Luciansvon::StressTest::MaterialCatalog.validate_assembly_setup(
        studio_model: st[:studio_model],
        default_material_id: st[:material_id],
        force_n: st[:force_text],
        support_picks: st[:support_picks],
        load_picks: st[:load_picks],
        joints: Luciansvon::StressTest::PanelDialog.send(:cached_or_detect_joints, st[:studio_model])
      )
      assert val[:valid], "Expected assembly setup valid, got errors: #{val[:errors]}"
      assert_in_delta total_n, val.dig(:draft_payload, :force_n), 0.1

      exported = Luciansvon::StressTest::SolidExporter.extract_assembly_from_snapshot(
        snapshot: st[:studio_model],
        support_picks: st[:support_picks],
        load_picks: st[:load_picks],
        joints: Luciansvon::StressTest::PanelDialog.send(:cached_or_detect_joints, st[:studio_model]),
        skip_heal: true
      )
      req = Luciansvon::StressTest::MaterialCatalog.build_assembly_analysis_request(
        exported: exported,
        default_material_id: st[:material_id],
        force_n: total_n
      )
      assert_in_delta 100.0 * 9.80665, req.dig('loads', 0, 'force_n'), 0.1
      assert_in_delta 30.0 * 9.80665, req.dig('loads', 1, 'force_n'), 0.1

      # 4. Equalize all load picks to 50 kg
      st[:force_unit] = 'kg'
      Luciansvon::StressTest::PanelDialog.send(:handle_apply_force_to_all_load_picks, '50')
      assert_in_delta 100.0 * 9.80665, Luciansvon::StressTest::PanelDialog.send(:effective_total_force_n), 0.1
    ensure
      Luciansvon::StressTest::SolidExporter.define_singleton_method(:detect_assembly_joints, orig_detect)
      st[:studio_model] = prev[:studio]
      st[:studio_model_version] = prev[:ver]
      st[:material_id] = prev[:mat]
      st[:part_materials] = prev[:pmats]
      st[:joint_modes] = prev[:jmodes]
      st[:ignored_part_ids] = prev[:ign]
      st[:manual_joints] = prev[:mjoints]
      st[:load_picks] = prev[:l_picks]
      st[:support_picks] = prev[:s_picks]
      st[:force_unit] = prev[:fu]
      st[:force_text] = prev[:ft]
      st[:force_display_text] = prev[:fdt]
      st[:cached_joints_key] = prev[:ck]
      st[:cached_joints] = prev[:cj]
      Luciansvon::StressTest::PanelDialog.send(:sync_legacy_single_picks!)
    end
  end

  def test_backend_timeout_detail_and_solver_options_forwarding
    req = Luciansvon::StressTest::MaterialCatalog.build_assembly_analysis_request(
      exported: {
        parts: [
          {
            id: 'part-1',
            name: 'Papan',
            vertices_mm: [[0, 0, 0], [100, 0, 0], [100, 100, 0], [0, 100, 0]],
            triangles: [[0, 1, 2]]
          }
        ],
        supports: [
          { entity_type: 'Face', entity_pid: 's1', part_id: 'part-1', polygon_mm: [[0, 0, 0], [10, 0, 0], [10, 10, 0]], plane_normal: [0, 0, -1] }
        ],
        loads: [
          { entity_type: 'Face', entity_pid: 'l1', part_id: 'part-1', force_n: 200.0, polygon_mm: [[0, 0, 10], [10, 0, 10], [10, 10, 10]], plane_normal: [0, 0, 1] }
        ],
        joints: []
      },
      default_material_id: 'multipleks_20',
      force_n: 200.0,
      solver_options: { 'timeout_seconds' => 210 }
    )
    assert_equal 210, req.dig('solver_options', 'timeout_seconds')

    owner = Object.new
    job = Luciansvon::StressTest::Backend::Job.new(
      id: 'timeout-job-1',
      owner: owner,
      directory: Dir.tmpdir,
      pid: nil,
      deadline: 0.0,
      state: 'running'
    )
    orig_job = Luciansvon::StressTest::Backend.instance_variable_get(:@job)
    begin
      Luciansvon::StressTest::Backend.instance_variable_set(:@job, job)
      Luciansvon::StressTest::Backend.send(:request_stop, 'timed_out')
      assert_equal 'cancelling', job.state
      assert_equal 'timed_out', job.detail['code']
      refute_empty job.detail['message']

      Luciansvon::StressTest::Backend.send(:finish, false)
      assert_equal 'timed_out', job.state
      snap = Luciansvon::StressTest::Backend.status(owner, 'timeout-job-1')
      assert_equal 'timed_out', snap['state']
      assert_equal 'timed_out', snap.dig('error', 'code')
      assert_includes snap.dig('error', 'message'), 'batas waktu'
    ensure
      Luciansvon::StressTest::Backend.instance_variable_set(:@job, orig_job)
    end
  end

  def test_multi_load_force_isolation_and_no_split
    box_a, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 9201, name: 'kiri')
    box_b, = make_box_group(lx_mm: 100.0, ly_mm: 40.0, lz_mm: 20.0, pid: 9202, name: 'kanan')
    tx_b = IDENTITY.clone
    tx_b.matrix = [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 100.0 / 25.4, 0.0, 0.0, 1.0]
    box_b.instance_variable_set(:@transformation, tx_b)
    model = FakeModel.new(title: 'MultiLoadIsolation', entities: [box_a, box_b], selection: [box_a, box_b])
    studio = Luciansvon::StressTest::SolidExporter.extract_studio_assembly(model: model, entities: [box_a, box_b])

    st = Luciansvon::StressTest::PanelDialog.state
    prev = {
      studio: st[:studio_model], ver: st[:studio_model_version], mat: st[:material_id],
      pmats: st[:part_materials].dup, jmodes: st[:joint_modes].dup, ign: st[:ignored_part_ids].dup,
      mjoints: st[:manual_joints].dup, l_picks: st[:load_picks].dup, s_picks: st[:support_picks].dup,
      fu: st[:force_unit], ft: st[:force_text], fdt: st[:force_display_text],
      ck: st[:cached_joints_key], cj: st[:cached_joints]
    }
    begin
      Luciansvon::StressTest::PanelDialog.send(:apply_imported_studio_model, studio, model: model)
      st[:force_unit] = 'kg'
      st[:force_text] = '2451.6625'
      st[:force_display_text] = '250'

      face_a_sup = studio[:parts][0][:pickable_faces].min_by { |f| f[:centroid_mm][2] }
      face_a_top = studio[:parts][0][:pickable_faces].max_by { |f| f[:centroid_mm][2] }
      face_b_top = studio[:parts][1][:pickable_faces].max_by { |f| f[:centroid_mm][2] }

      Luciansvon::StressTest::PanelDialog.send(:handle_select_studio_region, JSON.generate({
        'mode' => 'support', 'pick' => face_a_sup.merge('part_id' => 'part-1')
      }))
      Luciansvon::StressTest::PanelDialog.send(:handle_select_studio_region, JSON.generate({
        'mode' => 'load', 'pick' => face_a_top.merge('id' => 'ld-1', 'entity_pid' => 'ld-1', 'part_id' => 'part-1')
      }))
      assert_equal 1, st[:load_picks].length
      assert_in_delta 2451.6625, st[:load_picks][0][:force_n], 0.05

      # Changing main force input with 1 pick must NOT overwrite existing load_picks[0]
      Luciansvon::StressTest::PanelDialog.send(:apply_force_input, '30')
      assert_in_delta 2451.6625, st[:load_picks][0][:force_n], 0.05

      # Picking load 2 uses the new main force (30 kg) while keeping load 1 at 250 kg
      Luciansvon::StressTest::PanelDialog.send(:handle_select_studio_region, JSON.generate({
        'mode' => 'load', 'pick' => face_b_top.merge('id' => 'ld-2', 'entity_pid' => 'ld-2', 'part_id' => 'part-2')
      }))
      assert_equal 2, st[:load_picks].length
      assert_in_delta 2451.6625, st[:load_picks][0][:force_n], 0.05
      assert_in_delta 30.0 * 9.80665, st[:load_picks][1][:force_n], 0.05

      # Updating a single chip force must NOT overwrite state[:force_text]
      force_text_before_chip = st[:force_text].dup
      Luciansvon::StressTest::PanelDialog.send(:handle_set_load_pick_force, JSON.generate({
        'id' => 'ld-2', 'value' => '75', 'unit' => 'kg', 'sync_ui' => false
      }))
      assert_in_delta 75.0 * 9.80665, st[:load_picks][1][:force_n], 0.05
      assert_in_delta 2451.6625, st[:load_picks][0][:force_n], 0.05
      assert_equal force_text_before_chip, st[:force_text]

      # Removing ld-2 leaves ld-1 isolated at ~2451.6625
      Luciansvon::StressTest::PanelDialog.send(:handle_remove_pick, :load, 'ld-2')
      assert_equal 1, st[:load_picks].length
      assert_equal 'ld-1', st[:load_picks][0][:id]
      assert_in_delta 2451.6625, st[:load_picks][0][:force_n], 0.05

      # Updating the single remaining chip must also NOT overwrite state[:force_text]
      Luciansvon::StressTest::PanelDialog.send(:handle_set_load_pick_force, JSON.generate({
        'id' => 'ld-1', 'value' => '180', 'unit' => 'kg', 'sync_ui' => false
      }))
      assert_in_delta 180.0 * 9.80665, st[:load_picks][0][:force_n], 0.05
      assert_equal force_text_before_chip, st[:force_text]

      # Explicit force on load 1 with missing force_n on load 2 must NOT split evenly
      req = Luciansvon::StressTest::MaterialCatalog.build_assembly_analysis_request(
        exported: {
          parts: [
            {
              id: 'part-1',
              name: 'Papan',
              vertices_mm: [[0, 0, 0], [100, 0, 0], [100, 100, 0], [0, 100, 0]],
              triangles: [[0, 1, 2]]
            }
          ],
          supports: [
            { entity_type: 'Face', entity_pid: 's1', part_id: 'part-1', polygon_mm: [[0, 0, 0], [10, 0, 0], [10, 10, 0]], plane_normal: [0, 0, -1] }
          ],
          loads: [
            { entity_type: 'Face', entity_pid: 'ld-1', part_id: 'part-1', force_n: 2451.6625, polygon_mm: [[0, 0, 10], [10, 0, 10], [10, 10, 10]], plane_normal: [0, 0, 1] },
            { entity_type: 'Face', entity_pid: 'ld-2', part_id: 'part-1', polygon_mm: [[20, 0, 10], [30, 0, 10], [30, 10, 10]], plane_normal: [0, 0, 1] }
          ],
          joints: []
        },
        default_material_id: 'multipleks_20',
        force_n: 2451.6625 + (30.0 * 9.80665)
      )
      assert_in_delta 2451.6625, req.dig('loads', 0, 'force_n'), 0.05
      assert_in_delta 30.0 * 9.80665, req.dig('loads', 1, 'force_n'), 0.05
    ensure
      st[:studio_model] = prev[:studio]
      st[:studio_model_version] = prev[:ver]
      st[:material_id] = prev[:mat]
      st[:part_materials] = prev[:pmats]
      st[:joint_modes] = prev[:jmodes]
      st[:ignored_part_ids] = prev[:ign]
      st[:manual_joints] = prev[:mjoints]
      st[:load_picks] = prev[:l_picks]
      st[:support_picks] = prev[:s_picks]
      st[:force_unit] = prev[:fu]
      st[:force_text] = prev[:ft]
      st[:force_display_text] = prev[:fdt]
      st[:cached_joints_key] = prev[:ck]
      st[:cached_joints] = prev[:cj]
      Luciansvon::StressTest::PanelDialog.send(:sync_legacy_single_picks!)
    end
  end

  def test_result_stale_invalidation_blocks_export_and_keeps_next_pick_isolated
    st = Luciansvon::StressTest::PanelDialog.state
    prev = st.transform_values { |v| v.is_a?(Array) || v.is_a?(Hash) ? Marshal.load(Marshal.dump(v)) : v }
    begin
      st[:studio_model] = {
        source: 'sketchup',
        is_assembly: false,
        part_name: 'Papan Rak',
        target_pid: 901,
        dimensions_mm: { panjang: 600.0, lebar: 300.0, tebal: 18.0 },
        parts: [
          {
            id: 'part-1',
            pid: 901,
            name: 'Papan Rak',
            dimensions_mm: { panjang: 600.0, lebar: 300.0, tebal: 18.0 },
            bbox_mm: { min: [0.0, 0.0, 0.0], max: [600.0, 300.0, 18.0] },
            vertices_mm: [[0, 0, 0], [600, 0, 0], [600, 300, 0], [0, 300, 0]],
            triangles: [[0, 1, 2]]
          }
        ],
        joints: []
      }
      st[:studio_model_version] = 42
      st[:material_id] = 'multipleks_20'
      st[:force_unit] = 'kg'
      st[:force_text] = '196.13'
      st[:force_display_text] = '20'
      st[:support_picks] = [
        { id: 'sup-1', part_id: 'part-1', entity_pid: 'sf-1', entity_type: 'Face', label: 'Tumpuan Kiri', polygon_mm: [[0, 0, 0], [0, 300, 0], [0, 300, 18]], plane_normal: [-1, 0, 0] }
      ]
      st[:load_picks] = [
        { id: 'ld-1', part_id: 'part-1', entity_pid: 'lf-1', entity_type: 'Face', label: 'Dudukan', force_n: 980.665, load_direction: '-Z', polygon_mm: [[100, 0, 18], [500, 0, 18], [500, 300, 18]], plane_normal: [0, 0, 1] }
      ]
      Luciansvon::StressTest::PanelDialog.send(:sync_legacy_single_picks!)

      fake_res = {
        'summary' => {
          'max_von_mises_mpa' => 14.0,
          'max_displacement_mm' => 3.5,
          'min_displacement_z_mm' => -3.5,
          'min_safety_factor' => 1.32,
          'safety_factor_limit_mpa' => 35.0,
          'status_aman' => 'AMAN'
        },
        'parts_summary' => [
          { 'id' => 'part-1', 'name' => 'Papan Rak', 'material_name' => 'Multipleks', 'max_von_mises_mpa' => 14.0, 'max_displacement_mm' => 3.5, 'min_safety_factor' => 1.32, 'status_aman' => 'AMAN' }
        ],
        'equilibrium_check' => { 'force_error_percent' => 0.01, 'valid' => true }
      }
      Luciansvon::StressTest::PanelDialog.sync_external_result(fake_res, 901)
      refute st[:result_stale], 'Fresh result must not be stale'
      assert_in_delta 980.665, st[:result_setup_snapshot][:total_force_n], 0.1

      # Typing next-pick force when load_picks is non-empty must NOT make existing result stale
      Luciansvon::StressTest::PanelDialog.send(:apply_force_input, '50')
      Luciansvon::StressTest::PanelDialog.send(:mark_result_stale_if_needed!, nil)
      refute st[:result_stale], 'Editing next-pick force field must not stale active multi/single pick result'

      # Changing active material MUST mark result stale and block lifetime recompute
      st[:material_id] = 'mdf_18'
      Luciansvon::StressTest::PanelDialog.send(:mark_result_stale_if_needed!, nil)
      assert st[:result_stale], 'Material change must invalidate previous result'
      assert_nil Luciansvon::StressTest::PanelDialog.send(:recompute_lifetime_for_active_result)
    ensure
      prev.each { |k, v| st[k] = v }
      Luciansvon::StressTest::PanelDialog.send(:sync_legacy_single_picks!)
    end
  end

  def test_report_yellow_caution_and_constitutive_model_labels
    Dir.mktmpdir do |dir|
      pdf_path = File.join(dir, 'caution_wood.pdf')
      html_path = File.join(dir, 'caution_wood.html')
      payload = {
        'part_name' => 'Ambalan Jati',
        'source' => 'sketchup',
        'dimensions_mm' => { 'panjang' => 800, 'lebar' => 250, 'tebal' => 20 },
        'material' => {
          'name' => 'Kayu Jati (Kering Udara)',
          'category' => 'solid_wood',
          'grain_direction' => 'x',
          'elastic_modulus_mpa' => 12_000.0,
          'bending_strength_mpa' => 90.0,
          'source' => 'Wood Handbook',
          'builtin' => true
        },
        'support_label' => 'Kanan-Kiri',
        'load_label' => 'Tengah',
        'force_n' => 980.67,
        'gravity_enabled' => true,
        'summary' => {
          'max_von_mises_mpa' => 22.5,
          'max_displacement_mm' => 4.2,
          'min_displacement_z_mm' => -4.2,
          'min_safety_factor' => 1.25,
          'safety_factor_limit_mpa' => 90.0,
          'status_aman' => 'AMAN',
          'buckling_factor' => 2.40,
          'min_joint_safety_factor' => 1.45
        },
        'parts_summary' => [
          {
            'id' => 'part-1',
            'name' => 'Ambalan Jati',
            'material_name' => 'Kayu Jati',
            'grain_axis_used' => 'Sumbu Lokal X',
            'max_von_mises_mpa' => 22.5,
            'max_displacement_mm' => 4.2,
            'min_safety_factor' => 1.25,
            'status_aman' => 'AMAN'
          },
          {
            'id' => 'part-2',
            'name' => 'Kaki Baja',
            'material_name' => 'Besi Kotak',
            'max_von_mises_mpa' => 12.0,
            'max_displacement_mm' => 0.4,
            'min_safety_factor' => 19.5,
            'status_aman' => 'AMAN'
          }
        ],
        'equilibrium_error_percent' => 0.02
      }

      pdf_res = Luciansvon::StressTest::ReportStore.export(payload: payload.merge('format' => 'pdf'), path: pdf_path)
      html_res = Luciansvon::StressTest::ReportStore.export(payload: payload.merge('format' => 'html'), path: html_path)
      assert pdf_res[:ok], pdf_res[:message]
      assert html_res[:ok], html_res[:message]

      pdf_txt = File.binread(pdf_path)
      html_txt = File.read(html_path, encoding: 'UTF-8')
      assert_includes pdf_txt, 'STATUS: HATI-HATI'
      assert_includes pdf_txt, 'Ortotropik Serat Kayu'
      assert_includes html_txt, 'class="status caution"'
      assert_includes html_txt, 'HATI-HATI'
      assert_includes html_txt, 'Ortotropik Serat Kayu'
      assert_includes html_txt, 'Sumbu Lokal X'
      assert_includes html_txt, 'Faktor Tekuk Elastis'
    end
  end

  def test_stl_extracts_outer_polygon_plus_holes_and_tiny_unit_hint
    Dir.mktmpdir do |dir|
      # Watertight frame 2x2x0.5 m exported in meters (tiny < 5 mm in STL units) + hollow cutout box check
      # First test tiny unit hint via simple 2x2x0.5 box STL
      stl_path = File.join(dir, 'tiny_meter_box.stl')
      v = [
        [0, 0, 0], [2, 0, 0], [2, 2, 0], [0, 2, 0],
        [0, 0, 0.5], [2, 0, 0.5], [2, 2, 0.5], [0, 2, 0.5]
      ]
      tris = [
        [0, 2, 1], [0, 3, 2],
        [4, 5, 6], [4, 6, 7],
        [0, 1, 5], [0, 5, 4],
        [1, 2, 6], [1, 6, 5],
        [2, 3, 7], [2, 7, 6],
        [3, 0, 4], [3, 4, 7]
      ]
      stl_lines = ["solid tiny"]
      tris.each do |a, b, c|
        stl_lines << "facet normal 0 0 0"
        stl_lines << "  outer loop"
        [v[a], v[b], v[c]].each { |px, py, pz| stl_lines << "    vertex #{px} #{py} #{pz}" }
        stl_lines << "  endloop"
        stl_lines << "endfacet"
      end
      stl_lines << "endsolid tiny"
      File.write(stl_path, stl_lines.join("\n"))

      loaded = Luciansvon::StressTest::StlReader.load(stl_path)
      refute_nil loaded[:unit_hint], 'Expected STL < 5mm warning hint'
      assert_includes loaded[:unit_hint], 'kecil'

      # Verify multi-loop hole extraction directly on an annular top face triangulated ring
      verts_ring = [
        [0.0, 0.0, 10.0], [100.0, 0.0, 10.0], [100.0, 100.0, 10.0], [0.0, 100.0, 10.0],
        [25.0, 25.0, 10.0], [75.0, 25.0, 10.0], [75.0, 75.0, 10.0], [25.0, 75.0, 10.0]
      ]
      tris_ring = [
        [0, 1, 5], [0, 5, 4],
        [1, 2, 6], [1, 6, 5],
        [2, 3, 7], [2, 7, 6],
        [3, 0, 4], [3, 4, 7]
      ]
      outer, holes = Luciansvon::StressTest::StlReader.send(
        :extract_cluster_boundary_loops,
        verts_ring,
        tris_ring,
        (0...tris_ring.length).to_a,
        [0.0, 0.0, 1.0]
      )
      assert_equal 4, outer.length
      assert_equal 1, holes.length
      _c, outer_a = Luciansvon::StressTest::SolidExporter.polygon_centroid_and_area(outer)
      _hc, hole_a = Luciansvon::StressTest::SolidExporter.polygon_centroid_and_area(holes[0])
      assert_in_delta 10_000.0, outer_a, 1.0
      assert_in_delta 2_500.0, hole_a, 1.0
    end
  end

  def test_rotated_local_axes_dimensions_and_twin_part_spatial_pick_resolution
    # 45-degree rotated 400 x 80 x 20 mm bar in XY plane
    ang = Math::PI / 4.0
    c = Math.cos(ang)
    s = Math.sin(ang)
    local_axes = [[c, s, 0.0], [-s, c, 0.0], [0.0, 0.0, 1.0]]
    verts = []
    [0.0, 400.0].each do |lx|
      [0.0, 80.0].each do |ly|
        [0.0, 20.0].each do |lz|
          verts << [lx * c - ly * s, lx * s + ly * c, lz]
        end
      end
    end
    dims = Luciansvon::StressTest::SolidExporter.compute_dimensions_mm(verts, local_axes: local_axes)
    assert_in_delta 400.0, dims[:panjang], 0.1
    assert_in_delta 80.0, dims[:lebar], 0.1
    assert_in_delta 20.0, dims[:tebal], 0.1

    # Two identical component instances sharing inner face entity_pid 'twin-face'
    parts = [
      {
        id: 'part-1',
        pid: 1001,
        name: 'Kaki Kiri',
        bbox_mm: { min: [0.0, 0.0, 0.0], max: [40.0, 40.0, 700.0] },
        pickable_faces: [{ id: 'part-1-f1', entity_pid: 'twin-face' }],
        pickable_edges: []
      },
      {
        id: 'part-2',
        pid: 1002,
        name: 'Kaki Kanan',
        bbox_mm: { min: [560.0, 0.0, 0.0], max: [600.0, 40.0, 700.0] },
        pickable_faces: [{ id: 'part-2-f1', entity_pid: 'twin-face' }],
        pickable_edges: []
      }
    ]
    pick_right = {
      owner_pid: 9000,
      entity_type: 'Face',
      entity_pid: 'twin-face',
      polygon_mm: [[560.0, 0.0, 0.0], [600.0, 0.0, 0.0], [600.0, 40.0, 0.0], [560.0, 40.0, 0.0]],
      plane_normal: [0.0, 0.0, -1.0]
    }
    resolved = Luciansvon::StressTest::SolidExporter.find_pick_part_id(pick_right, parts)
    assert_equal 'part-2', resolved, 'Twin component instances must resolve spatially by centroid to part-2'
  end
end
