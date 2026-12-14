# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'json'

# Minimal SketchUp API stub for headless Ruby unit tests
module Geom
  class Point3d
    attr_reader :x, :y, :z

    def initialize(x = 0.0, y = 0.0, z = 0.0)
      @x = x.to_f
      @y = y.to_f
      @z = z.to_f
    end

    def to_a
      [@x, @y, @z]
    end

    def distance(other)
      Math.sqrt((@x - other.x)**2 + (@y - other.y)**2 + (@z - other.z)**2)
    end
  end

  class Vector3d
    def initialize(x, y, z)
      @arr = [x.to_f, y.to_f, z.to_f]
    end

    def to_a
      @arr
    end
  end

  class Transformation
    def initialize(arr = nil)
      @arr = arr || [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    end

    def to_a
      @arr
    end

    # Column-major 4x4 composition: parent * child.
    def *(other)
      a = to_a
      b = other.to_a
      out = Array.new(16, 0.0)
      4.times do |row|
        4.times do |col|
          sum = 0.0
          4.times { |k| sum += a[row + 4 * k] * b[k + 4 * col] }
          out[row + 4 * col] = sum
        end
      end
      Transformation.new(out)
    end

    # SketchUp homogeneous scaling: t[15] is the reciprocal of the scale.
    def self.scaling(factor)
      new([1.0, 0.0, 0.0, 0.0,
           0.0, 1.0, 0.0, 0.0,
           0.0, 0.0, 1.0, 0.0,
           0.0, 0.0, 0.0, 1.0 / factor.to_f])
    end
  end
end

class Numeric
  def mm
    self / 25.4
  end
end

module Sketchup
  StubVertex = Struct.new(:position)
  StubLoop = Struct.new(:vertices, :is_outer) do
    def outer?
      is_outer
    end
  end

  class StubPolygonMesh
    attr_reader :polygons

    def initialize(pts, polys)
      @pts = pts
      @polygons = polys
    end

    def point_at(idx)
      @pts[idx - 1]
    end
  end

  class Face
    attr_reader :normal, :outer_loop, :loops

    def initialize(normal:, outer_pts:, inner_loops: [], mesh_pts: nil, mesh_polys: nil)
      @normal = Geom::Vector3d.new(*normal)
      @outer_loop = StubLoop.new(outer_pts.map { |p| StubVertex.new(Geom::Point3d.new(*p)) }, true)
      @loops = [@outer_loop] + inner_loops.map do |pts|
        StubLoop.new(pts.map { |p| StubVertex.new(Geom::Point3d.new(*p)) }, false)
      end
      @mesh_pts = mesh_pts
      @mesh_polys = mesh_polys
    end

    def vertices
      @outer_loop.vertices
    end

    def mesh(_flags = 0)
      pts = (@mesh_pts || vertices.map(&:position))
      polys = @mesh_polys || [[1, 2, 3]]
      StubPolygonMesh.new(pts, polys)
    end
  end

  class Entities
    include Enumerable

    def initialize
      @items = []
    end

    def each(&block)
      @items.each(&block)
    end

    def add(item)
      @items << item
      item
    end

    def add_group
      g = Group.new('Group')
      @items << g
      g
    end

    def add_line(p0, p1)
      edge = { kind: :line, p0: p0, p1: p1 }
      @items << edge
      edge
    end

    def add_cline(p0, p1)
      cline = { kind: :cline, p0: p0, p1: p1 }
      @items << cline
      cline
    end

    def erase(item)
      @items.delete(item)
    end
  end

  class Definition
    attr_reader :name, :entities

    def initialize(name)
      @name = name
      @entities = Entities.new
    end
  end

  class Group
    attr_accessor :name, :layer, :transformation, :parent_entities
    attr_reader :definition

    def initialize(name = 'Panel')
      @name = name
      @definition = Definition.new(name)
      @transformation = Geom::Transformation.new
      @attrs = {}
      @valid = true
    end

    def entities
      @definition.entities
    end

    def valid?
      @valid
    end

    def erase!
      @valid = false
      @parent_entities&.erase(self)
    end

    def get_attribute(dict, key, default = nil)
      @attrs.dig(dict, key) || default
    end

    def set_attribute(dict, key, val)
      (@attrs[dict] ||= {})[key] = val
    end
  end

  class ComponentInstance < Group; end

  class Layers
    def add(name)
      name
    end
  end

  class SelectionObserver; end

  class Selection
    def initialize(items = [])
      @items = items
    end

    def to_a
      @items
    end

    def length
      @items.length
    end

    def add_observer(_obs); end
    def remove_observer(_obs); end
  end

  class Model
    attr_accessor :title, :path, :selection
    attr_reader :entities, :layers, :operations

    def initialize(title: 'Meja CNC Uji')
      @title = title
      @path = ''
      @entities = Entities.new
      @layers = Layers.new
      @selection = Selection.new
      @attrs = {}
      @operations = []
    end

    def active_entities
      @entities
    end

    def valid?
      true
    end

    def start_operation(name, _disable_ui = true)
      @operations << [:start, name]
    end

    def commit_operation
      @operations << [:commit]
    end

    def abort_operation
      @operations << [:abort]
    end

    def get_attribute(dict, key, default = nil)
      @attrs.dig(dict, key) || default
    end

    def set_attribute(dict, key, val)
      (@attrs[dict] ||= {})[key] = val
    end
  end

  def self.register_extension(_ext, _load = true); end
  def self.active_model; @active_model; end
  def self.active_model=(m); @active_model = m; end
end

module UI
  class Command
    attr_accessor :tooltip, :status_bar_text, :small_icon, :large_icon
    def initialize(_name, &block); @block = block; end
  end

  class Toolbar
    def initialize(_name); end
    def add_item(_cmd); end
    def restore; end
  end

  class Menu
    def add_item(_cmd); end
  end

  def self.menu(_name); Menu.new; end
  def self.messagebox(_msg); end

  class << self
    attr_accessor :savepanel_result
    attr_reader :savepanel_last_name

    def savepanel(_title, _directory, default_name = '')
      @savepanel_last_name = default_name
      savepanel_result
    end
  end
end

class SketchupExtension
  attr_accessor :description, :version, :creator
  def initialize(_name, _path); end
end

$LOADED_FEATURES << 'sketchup.rb' << 'extensions.rb'
$file_loaded_registry = []
def file_loaded?(path); $file_loaded_registry.include?(path); end
def file_loaded(path); $file_loaded_registry << path unless file_loaded?(path); end

SRC_DIR = File.expand_path('../src', __dir__)
$LOAD_PATH.unshift(SRC_DIR) unless $LOAD_PATH.include?(SRC_DIR)
require File.join(SRC_DIR, 'sket_cnc.rb')
require File.join(SRC_DIR, 'sket_cnc', 'main.rb')

class SketCncTest < Minitest::Test
  def setup
    UI.savepanel_result = nil
    BimaPlugin_sket_cnc::DialogController.instance_variable_set(:@last_nest, nil)
    BimaPlugin_sket_cnc::DialogController.instance_variable_set(:@last_cam, nil)
  end

  def build_box_model(inner_ring: false, floor_z: nil, floor_normal: [0, 0, 1], scale: nil)
    model = Sketchup::Model.new(title: 'Kotak Uji')
    leaf = model.entities.add_group
    leaf.name = 'Papan_Uji'

    w = 100.0 / 25.4
    h = 80.0 / 25.4
    t = 18.0 / 25.4
    ring = [[20.0 / 25.4, 20.0 / 25.4], [60.0 / 25.4, 20.0 / 25.4],
            [60.0 / 25.4, 50.0 / 25.4], [20.0 / 25.4, 50.0 / 25.4]]

    leaf.entities.add(Sketchup::Face.new(
      normal: [0, 0, 1],
      outer_pts: [[0, 0, t], [w, 0, t], [w, h, t], [0, h, t]],
      inner_loops: inner_ring ? [ring.map { |x, y| [x, y, t] }] : []
    ))
    leaf.entities.add(Sketchup::Face.new(
      normal: [0, 0, -1],
      outer_pts: [[0, 0, 0], [w, 0, 0], [w, h, 0], [0, h, 0]]
    ))
    # Empat dinding vertikal: nz = 0, harus diabaikan sebagai permukaan 3D.
    leaf.entities.add(Sketchup::Face.new(normal: [1, 0, 0], outer_pts: [[w, 0, 0], [w, h, 0], [w, h, t], [w, 0, t]]))
    leaf.entities.add(Sketchup::Face.new(normal: [-1, 0, 0], outer_pts: [[0, 0, 0], [0, 0, t], [0, h, t], [0, h, 0]]))
    leaf.entities.add(Sketchup::Face.new(normal: [0, 1, 0], outer_pts: [[0, h, 0], [w, h, 0], [w, h, t], [0, h, t]]))
    leaf.entities.add(Sketchup::Face.new(normal: [0, -1, 0], outer_pts: [[0, 0, 0], [0, 0, t], [w, 0, t], [w, 0, 0]]))
    if floor_z
      z = floor_z / 25.4
      leaf.entities.add(Sketchup::Face.new(normal: floor_normal, outer_pts: ring.map { |x, y| [x, y, z] }))
    end

    if scale
      parent = model.entities.add_group
      parent.transformation = Geom::Transformation.scaling(scale)
      parent.entities.add(leaf)
      model.selection = Sketchup::Selection.new([parent])
    else
      model.selection = Sketchup::Selection.new([leaf])
    end
    model
  end

  def build_sample_model
    model = Sketchup::Model.new(title: 'Lemari Uji')
    panel = model.entities.add_group
    panel.name = 'Daun_Meja'
    panel.parent_entities = model.entities
    panel.set_attribute('bima_bom', 'grain', 'x')

    # 600mm x 400mm x 18mm in inches
    w = 600.0 / 25.4
    h = 400.0 / 25.4
    t = 18.0 / 25.4
    d = 10.0 / 25.4 # pocket depth 8mm (z = t - 8/25.4)

    circle_hole = (0...16).map do |i|
      a = 2.0 * Math::PI * i / 16.0
      [(300.0 + 4.0 * Math.cos(a)) / 25.4, (200.0 + 4.0 * Math.sin(a)) / 25.4, t]
    end

    panel.entities.add(Sketchup::Face.new(
      normal: [0, 0, 1],
      outer_pts: [[0, 0, t], [w, 0, t], [w, h, t], [0, h, t]],
      inner_loops: [circle_hole]
    ))
    panel.entities.add(Sketchup::Face.new(
      normal: [0, 0, -1],
      outer_pts: [[0, 0, 0], [w, 0, 0], [w, h, 0], [0, h, 0]]
    ))
    panel.entities.add(Sketchup::Face.new(
      normal: [0, 0, 1],
      outer_pts: [[50.0 / 25.4, 50.0 / 25.4, d], [150.0 / 25.4, 50.0 / 25.4, d],
                  [150.0 / 25.4, 120.0 / 25.4, d], [50.0 / 25.4, 120.0 / 25.4, d]]
    ))
    # Sloped 3D faces to trigger Phase 4 triangle extraction
    p0 = Geom::Point3d.new(0, 0, t)
    p1 = Geom::Point3d.new(w, 0, d)
    p2 = Geom::Point3d.new(w, h, d)
    panel.entities.add(Sketchup::Face.new(
      normal: [0.3, 0.2, 0.7],
      outer_pts: [[0, 0, t], [w, 0, d], [w, h, d]],
      mesh_pts: [p0, p1, p2],
      mesh_polys: [[1, 2, 3]]
    ))
    panel.entities.add(Sketchup::Face.new(
      normal: [-0.2, 0.4, 0.7],
      outer_pts: [[0, 0, t], [w, h, d], [0, h, t]],
      mesh_pts: [p0, p2, Geom::Point3d.new(0, h, t)],
      mesh_polys: [[1, 2, 3]]
    ))

    model.selection = Sketchup::Selection.new([panel])
    model
  end

  def test_reload_safe_and_ecosystem_registration
    load File.join(SRC_DIR, 'sket_cnc.rb')
    load File.join(SRC_DIR, 'sket_cnc', 'main.rb')

    spec = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.find { |item| item[:id] == 'sket_cnc' }
    refute_nil spec
    assert_equal 'Sket CNC', spec[:name]
    tool_names = spec[:tools].map { |t| t[:name] }
    %w[backend_status scan_parts list_tools save_tools nest_and_dxf generate_cam export_files toggle_preview].each do |name|
      assert_includes tool_names, name
    end
    %w[save_tools generate_cam].each do |name|
      material = spec[:tools].find { |tool| tool[:name] == name }[:parameters][:material]
      assert_includes material, 'plywood_hpl'
    end
  end

  def test_model_scanner_extracts_panel_pocket_drill_and_3d_triangles
    model = build_sample_model
    scanned = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'auto')
    assert_equal 1, scanned['part_count']
    part = scanned['parts'].first
    assert_equal 'Daun_Meja', part['name']
    assert_equal 'x', part['grain']
    assert_in_delta 18.0, part['thickness_mm'], 0.05
    assert_equal 1, part['pockets'].length
    assert_equal 1, part['drills'].length
    assert_in_delta 8.0, part['drills'].first['diameter_mm'], 0.2
    assert part['has_3d_surface']
    refute_empty part['surface_triangles']
  end

  def test_tool_library_load_and_save_respects_undo_flag
    model = build_sample_model
    lib = BimaPlugin_sket_cnc::ToolLibrary.load(model)
    assert_equal 17, lib['tools'].length

    saved = BimaPlugin_sket_cnc::ToolLibrary.save(
      model,
      tools: lib['tools'],
      material: 'hardwood',
      manage_operation: false
    )
    assert_equal 'hardwood', saved['material']
    assert_empty model.operations

    reloaded = BimaPlugin_sket_cnc::ToolLibrary.load(model)
    assert_equal 'hardwood', reloaded['material']

    hpl = BimaPlugin_sket_cnc::ToolLibrary.save(
      model,
      tools: lib['tools'],
      material: 'plywood_hpl',
      manage_operation: false
    )
    assert_equal 'plywood_hpl', hpl['material']
    assert_equal 'plywood_hpl', BimaPlugin_sket_cnc::ToolLibrary.load(model)['material']
  end

  def test_default_tool_library_has_seventeen_furniture_bits
    tools = BimaPlugin_sket_cnc::ToolLibrary.fallback_tools
    expected = %w[endmill_3 endmill_6 endmill_8 comp_6 comp_8 downcut_6 drill_5 drill_8
                  forstner_15 forstner_35 ball_6 taper_ball_r1 vbit_90_12 vbit_60_12
                  surfacing_25 roundover_r3 keyhole_10]
    assert_equal expected, tools.map { |t| t['id'] }
    assert_equal 3.175, tools.first['shank_diameter_mm']
    assert_equal 'compression', tools[3]['cut_direction']
    assert_equal 3.0, tools[10]['tip_radius_mm']
    assert_equal 3.175, tools[15]['tip_radius_mm']

    ply = BimaPlugin_sket_cnc::ToolLibrary.fallback_materials.find { |m| m['id'] == 'plywood_hpl' }
    refute_nil ply
    assert_equal 'Plywood / Multiplex + HPL', ply['name']
    assert_in_delta 0.85, ply['feed_multiplier'], 1e-9
    assert_in_delta 0.8, ply['pass_depth_multiplier'], 1e-9
    assert_in_delta 1.0, ply['rpm_multiplier'], 1e-9
  end

  def test_merge_missing_defaults_is_non_destructive
    custom = { 'id' => 'custom_r8', 'name' => 'Pisau Custom', 'tool_type' => 'end_mill',
               'diameter_mm' => 8.0, 'pass_depth_mm' => 2.0, 'feed_rate_mm_min' => 1000.0,
               'plunge_rate_mm_min' => 300.0, 'spindle_rpm' => 15000 }
    saved = [custom, BimaPlugin_sket_cnc::ToolLibrary.fallback_tools.first.dup]
    merged = BimaPlugin_sket_cnc::ToolLibrary.merge_missing_defaults(saved)

    assert_equal 2, saved.length
    assert_same custom, merged.first
    assert_equal 18, merged.length
    assert_equal 18, merged.map { |t| t['id'] }.uniq.length
    assert_includes merged.map { |t| t['id'] }, 'keyhole_10'

    model = Sketchup::Model.new
    dict = BimaPlugin_sket_cnc::ToolLibrary::DICT
    model.set_attribute(dict, 'tools_json', JSON.generate([custom]))
    loaded = BimaPlugin_sket_cnc::ToolLibrary.load(model)
    assert_equal 18, loaded['tools'].length
    assert_equal 'custom_r8', loaded['tools'].first['id']
  end

  def test_viewport_preview_and_exporters
    model = build_sample_model
    passes = [
      {
        'sheet_index' => 0,
        'side' => 'top',
        'segments' => [
          { 'from' => [0.0, 0.0, 5.0], 'to' => [0.0, 0.0, -3.0], 'move_kind' => 'plunge' },
          { 'from' => [0.0, 0.0, -3.0], 'to' => [100.0, 0.0, -3.0], 'move_kind' => 'cut' }
        ]
      }
    ]
    shown = BimaPlugin_sket_cnc::ViewportPreview.show(model, passes, manage_operation: true)
    assert shown['visible']
    assert_equal 2, shown['segments_drawn']

    cleared = BimaPlugin_sket_cnc::ViewportPreview.clear(model, manage_operation: true)
    assert_equal 1, cleared['removed']

    Dir.mktmpdir('sket-cnc-export-') do |dir|
      dxf_res = BimaPlugin_sket_cnc::Exporter.export_dxf(
        path: File.join(dir, 'test.dxf'),
        dxf_content: "0\r\nSECTION\r\n0\r\nEOF\r\n"
      )
      assert File.file?(dxf_res['path'])

      gcode_res = BimaPlugin_sket_cnc::Exporter.export_gcode(
        base_path: File.join(dir, 'meja.nc'),
        gcode_files: [
          { 'side' => 'top', 'filename_hint' => 'meja_sisi_atas.nc', 'line_count' => 2, 'content' => "G21\nM2\n" },
          { 'side' => 'bottom', 'filename_hint' => 'meja_sisi_bawah.nc', 'line_count' => 2, 'content' => "G21\nM2\n" }
        ]
      )
      assert_equal 2, gcode_res['files'].length
      assert File.file?(File.join(dir, 'meja_sisi_atas.nc'))
      assert File.file?(File.join(dir, 'meja_sisi_bawah.nc'))
    end
  end

  def test_exporter_rejects_arbitrary_extensions_and_empty_content
    Dir.mktmpdir('sket-cnc-security-') do |dir|
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_gcode(
          base_path: File.join(dir, 'evil.rb'),
          gcode_files: [{ 'side' => 'top', 'content' => "G21\n" }]
        )
      end
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_dxf(
          path: File.join(dir, 'evil.bat'), dxf_content: "0\nEOF\n"
        )
      end
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_gcode(
          base_path: File.join(dir, 'empty.nc'),
          gcode_files: [{ 'side' => 'top', 'content' => '' }]
        )
      end
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_gcode(
          base_path: File.join(dir, '..', 'evil.nc'),
          gcode_files: [{ 'side' => 'top', 'content' => "G21\n" }]
        )
      end
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_dxf(
          path: File.join(dir, "bad\0name.dxf"), dxf_content: "0\nEOF\n"
        )
      end
    end
  end

  def test_exporter_rejects_symlink_target_and_parent
    Dir.mktmpdir('sket-cnc-symlink-') do |dir|
      link = File.join(dir, 'link.nc')
      File.stub(:symlink?, ->(path) { path == link }) do
        assert_raises(ArgumentError) do
          BimaPlugin_sket_cnc::Exporter.export_gcode(
            base_path: link,
            gcode_files: [{ 'side' => 'top', 'content' => "G21\n" }]
          )
        end
      end

      parent_link = File.join(dir, 'linked_dir')
      File.stub(:symlink?, ->(path) { path == parent_link }) do
        assert_raises(ArgumentError) do
          BimaPlugin_sket_cnc::Exporter.export_dxf(
            path: File.join(parent_link, 'sheet.dxf'), dxf_content: "0\nEOF\n"
          )
        end
      end

      # Uji nyata bila sistem mengizinkan pembuatan symlink.
      real = File.join(dir, 'real.nc')
      File.binwrite(real, "G21\n")
      begin
        File.symlink(real, link)
      rescue NotImplementedError, SystemCallError
        return
      end
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_gcode(
          base_path: link,
          gcode_files: [{ 'side' => 'top', 'content' => "G21\n" }]
        )
      end
    end
  end

  def test_exporter_rejects_windows_devices_ads_and_device_prefixes
    Dir.mktmpdir('sket-cnc-windows-path-') do |dir|
      invalid_paths = [
        File.join(dir, 'CON.txt'), File.join(dir, 'PRN.nc'), File.join(dir, 'AUX.tap'),
        File.join(dir, 'NUL.ngc'), File.join(dir, 'COM1.nc'), File.join(dir, 'COM9.nc'),
        File.join(dir, 'LPT1.nc'), File.join(dir, 'LPT9.nc'), File.join(dir, 'part.nc:stream'),
        '//?/C:/temp/part.nc', '//./C:/temp/part.nc'
      ]

      invalid_paths.each do |path|
        error = assert_raises(ArgumentError, path) do
          BimaPlugin_sket_cnc::Exporter.validate_target!(path, BimaPlugin_sket_cnc::Exporter::GCODE_EXTENSIONS)
        end
        assert_match(/Windows|perangkat|ADS|khusus/i, error.message)
      end
    end
  end

  def test_exporter_checks_symlink_ancestors_before_creating_directories
    Dir.mktmpdir('sket-cnc-symlink-order-') do |dir|
      parent_link = File.join(dir, 'linked_dir')
      target = File.join(parent_link, 'new_folder', 'sheet.dxf')
      mkdir_called = false

      File.stub(:symlink?, ->(path) { path == parent_link }) do
        FileUtils.stub(:mkdir_p, ->(*) { mkdir_called = true }) do
          assert_raises(ArgumentError) do
            BimaPlugin_sket_cnc::Exporter.validate_target!(target, BimaPlugin_sket_cnc::Exporter::DXF_EXTENSIONS)
          end
        end
      end

      refute mkdir_called
    end
  end

  def test_exporter_writes_every_rust_sheet_and_side_to_a_distinct_hint_name
    Dir.mktmpdir('sket-cnc-multisheet-') do |dir|
      files = [
        { 'sheet_index' => 0, 'side' => 'top', 'filename_hint' => 'lemari_lembar1_sisi_atas.nc', 'line_count' => 1, 'content' => "TOP 1\n" },
        { 'sheet_index' => 0, 'side' => 'bottom', 'filename_hint' => 'lemari_lembar1_sisi_bawah.nc', 'line_count' => 1, 'content' => "BOTTOM 1\n" },
        { 'sheet_index' => 1, 'side' => 'top', 'filename_hint' => 'lemari_lembar2_sisi_atas.nc', 'line_count' => 1, 'content' => "TOP 2\n" },
        { 'sheet_index' => 1, 'side' => 'bottom', 'filename_hint' => 'lemari_lembar2_sisi_bawah.nc', 'line_count' => 1, 'content' => "BOTTOM 2\n" }
      ]

      result = BimaPlugin_sket_cnc::Exporter.export_gcode(
        base_path: File.join(dir, 'lemari_lembar1_sisi_atas.nc'), gcode_files: files
      )

      expected = %w[
        lemari_lembar1_sisi_atas.nc lemari_lembar1_sisi_bawah.nc
        lemari_lembar2_sisi_atas.nc lemari_lembar2_sisi_bawah.nc
      ]
      assert_equal expected, result['files'].map { |item| File.basename(item['path']) }
      assert_equal ["TOP 1\n", "BOTTOM 1\n", "TOP 2\n", "BOTTOM 2\n"], result['files'].map { |item| File.binread(item['path']) }

      custom = BimaPlugin_sket_cnc::Exporter.export_gcode(
        base_path: File.join(dir, 'potong.nc'), gcode_files: files.first(2)
      )
      assert_equal %w[potong_lembar1_sisi_atas.nc potong_lembar1_sisi_bawah.nc],
                   custom['files'].map { |item| File.basename(item['path']) }
    end
  end

  def test_exporter_rejects_duplicate_filename_hints_before_writing
    Dir.mktmpdir('sket-cnc-duplicate-hint-') do |dir|
      base = File.join(dir, 'lemari_lembar1_sisi_atas.nc')
      files = [
        { 'side' => 'top', 'filename_hint' => 'lemari_lembar1_sisi_atas.nc', 'content' => "TOP\n" },
        { 'side' => 'bottom', 'filename_hint' => 'lemari_lembar1_sisi_atas.nc', 'content' => "BOTTOM\n" }
      ]

      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::Exporter.export_gcode(base_path: base, gcode_files: files)
      end
      refute File.exist?(base)
    end
  end

  def test_dialog_cam_runs_async_and_transfers_bounded_preview_chunks
    controller = BimaPlugin_sket_cnc::DialogController
    backend = BimaPlugin_sket_cnc::Backend
    full = {
      'dxf_content' => 'private-dxf',
      'gcode_files' => [{ 'filename_hint' => 'test.nc', 'content' => ("G0 Z5\n" * 100_000) }],
      'toolpaths' => [{ 'label' => "Relief Ø" * 40_000 }],
      'sim_reports' => [{ 'sheet_index' => 0, 'side' => 'top', 'grid' => [0, 0], 'collisions' => [] }]
    }
    start = ->(owner, command) {
      assert_match(/sket_cnc_panel/, owner)
      assert_equal 'generate_cam', command['operation']
      { 'job_id' => 'test', 'state' => 'running' }
    }
    backend.stub(:run_sync, ->(*) { flunk 'panel should start an asynchronous job' }) do
      backend.stub(:start, start) do
        assert_equal 'running', controller.dispatch(nil, 'generate_cam', {})['state']
      end
    end
    status = { 'job_id' => 'test', 'state' => 'succeeded', 'result' => full }
    backend.stub(:status, status) do
      info = controller.dispatch(nil, 'cnc_job_status', { 'job_id' => 'test' })
      assert_operator info.fetch('chunk_count'), :>, 1
      chunks = info['chunk_count'].times.map do |index|
        chunk = controller.dispatch(nil, 'cnc_job_chunk', { 'job_id' => 'test', 'index' => index }).fetch('chunk')
        assert_operator chunk.bytesize, :<=, controller::PREVIEW_CHUNK_BYTES
        chunk
      end
      preview = JSON.parse(chunks.join)
      assert_equal full['toolpaths'], preview['toolpaths']
      assert_equal 45, preview['gcode_sample'].lines.size
      assert_equal true, preview['has_dxf']
      refute preview.key?('dxf_content')
      refute preview['gcode_files'][0].key?('content')
      refute preview['sim_reports'][0].key?('grid')
      assert_same full, controller.last_cam
    end
  ensure
    controller&.instance_variable_set(:@panel_job, nil)
    controller&.remember_cam(nil)
  end

  def test_panel_discards_completed_job_after_revision_changes
    controller = BimaPlugin_sket_cnc::DialogController
    backend = BimaPlugin_sket_cnc::Backend
    model = Sketchup::Model.new(title: 'Job Usang')
    key = controller.model_key(model)
    controller.instance_variable_set(:@panel_revisions, {})
    backend.stub(:start, ->(_owner, _command) { { 'job_id' => 'late-job', 'state' => 'running' } }) do
      started = controller.dispatch(model, 'generate_cam', { 'revision' => 4, 'model_key' => key })
      assert_equal 'running', started['state']
    end
    backend.stub(:status, ->(*) { flunk 'stale job result must not be read or cached' }) do
      stale = controller.dispatch(model, 'cnc_job_status', { 'job_id' => 'late-job', 'revision' => 5, 'model_key' => key })
      assert_equal 'cancelled', stale['state']
      assert_nil controller.last_cam
      assert_raises(ArgumentError) do
        controller.dispatch(model, 'cnc_job_chunk', { 'job_id' => 'late-job', 'index' => 0, 'revision' => 5, 'model_key' => key })
      end
    end
    assert_raises(ArgumentError) do
      controller.dispatch(model, 'cnc_job_status', { 'job_id' => 'late-job', 'revision' => 3, 'model_key' => key })
    end
  ensure
    controller&.instance_variable_set(:@panel_job, nil)
    controller&.instance_variable_set(:@panel_revisions, {})
    controller&.remember_cam(nil)
  end

  def test_panel_cancel_uses_owned_job_when_active_model_changes
    controller = BimaPlugin_sket_cnc::DialogController
    backend = BimaPlugin_sket_cnc::Backend
    model_a = Sketchup::Model.new(title: 'Model Job')
    model_b = Sketchup::Model.new(title: 'Model Baru')
    owner_seen = nil
    controller.instance_variable_set(:@panel_revisions, {})
    backend.stub(:start, ->(_owner, _command) { { 'job_id' => 'cross-model-job', 'state' => 'running' } }) do
      controller.dispatch(model_a, 'generate_cam', { 'revision' => 1, 'model_key' => controller.model_key(model_a) })
    end
    backend.stub(:cancel, ->(owner, id) { owner_seen = [owner, id]; { 'job_id' => id, 'state' => 'cancelled' } }) do
      result = controller.dispatch(model_b, 'cnc_job_cancel', {
        'job_id' => 'cross-model-job', 'revision' => 0, 'model_key' => controller.model_key(model_a)
      })
      assert_equal 'cancelled', result['state']
    end
    assert_equal [controller.panel_owner(model_a), 'cross-model-job'], owner_seen
  ensure
    controller&.instance_variable_set(:@panel_job, nil)
    controller&.instance_variable_set(:@panel_revisions, {})
    controller&.remember_cam(nil)
  end

  def test_dialog_export_ignores_html_input_and_honors_safety_gate
    Dir.mktmpdir('sket-cnc-dialog-') do |dir|
      chosen = File.join(dir, 'from_dialog.nc')
      UI.savepanel_result = chosen
      cam = {
        'gcode_files' => [{ 'side' => 'top', 'filename_hint' => 'from_dialog.nc',
                            'line_count' => 1, 'content' => "G21\nM30\n" }],
        'safety_checks' => [{ 'level' => 'warning', 'message' => 'ok' }]
      }
      BimaPlugin_sket_cnc::DialogController.remember_cam(cam, model: nil, revision: 0, source: 'panel', job_id: 'fixture-cam')

      result = BimaPlugin_sket_cnc::DialogController.dispatch(nil, 'export_gcode', {
        'revision' => 0, 'model_key' => BimaPlugin_sket_cnc::DialogController.model_key(nil),
        'source' => 'panel', 'job_id' => 'fixture-cam',
        'path' => File.join(dir, 'evil.rb'),
        'gcode_files' => [{ 'side' => 'top', 'content' => 'MALICIOUS' }]
      })
      assert File.file?(chosen)
      assert_includes File.binread(chosen), 'G21'
      refute_includes File.binread(chosen), 'MALICIOUS'
      assert_equal chosen, result['files'].first['path']

      cam['safety_checks'] << { 'level' => 'error', 'message' => 'parts_exceed_sheet' }
      blocked = File.join(dir, 'blocked.nc')
      error = assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::DialogController.dispatch(nil, 'export_gcode', {
          'revision' => 0, 'model_key' => BimaPlugin_sket_cnc::DialogController.model_key(nil),
          'source' => 'panel', 'job_id' => 'fixture-cam', 'path' => blocked
        })
      end
      assert_match(/keamanan/, error.message)
      assert_match(/parts_exceed_sheet/, error.message)
      refute File.exist?(blocked)

      # DXF: path dan konten dari HtmlDialog juga diabaikan.
      nest = { 'dxf_content' => "0\nREAL_DXF\n" }
      BimaPlugin_sket_cnc::DialogController.remember_nest(nest, model: nil, revision: 0, source: 'panel', job_id: 'fixture-nest')
      UI.savepanel_result = File.join(dir, 'from_dialog.dxf')
      BimaPlugin_sket_cnc::DialogController.dispatch(nil, 'export_dxf', {
        'revision' => 0, 'model_key' => BimaPlugin_sket_cnc::DialogController.model_key(nil),
        'source' => 'panel', 'result_source' => 'nest', 'job_id' => 'fixture-nest',
        'path' => File.join(dir, 'evil.dxf'), 'dxf_content' => 'FAKE_DXF'
      })
      assert_includes File.binread(File.join(dir, 'from_dialog.dxf')), 'REAL_DXF'
    end
  end

  def test_export_requires_current_model_revision_and_uses_requested_dxf_source
    controller = BimaPlugin_sket_cnc::DialogController
    model_a = Sketchup::Model.new(title: 'Model A')
    model_b = Sketchup::Model.new(title: 'Model B')
    nest_a = { 'dxf_content' => "0\nNEST_A\n" }
    cam_a = { 'dxf_content' => "0\nCAM_A\n", 'gcode_files' => [{ 'content' => "G21\n" }], 'safety_checks' => [] }
    controller.remember_nest(nest_a, model: model_a, revision: 4, source: 'panel', job_id: 'nest-a')
    controller.remember_cam(cam_a, model: model_a, revision: 4, source: 'panel', job_id: 'cam-a')

    assert controller.result_eligible?(:nest, model: model_a, revision: 4, source: 'panel', job_id: 'nest-a')
    refute controller.result_eligible?(:cam, model: model_a, revision: 5, source: 'panel', job_id: 'cam-a')
    refute controller.result_eligible?(:cam, model: model_b, revision: 4, source: 'panel', job_id: 'cam-a')
    refute controller.result_eligible?(:cam, model: model_a, revision: 4, source: 'panel', job_id: 'different-job')

    Dir.mktmpdir('sket-cnc-fresh-dxf-') do |dir|
      path = File.join(dir, 'fresh.dxf')
      UI.savepanel_result = path
      controller.dispatch(model_a, 'export_dxf', { 'revision' => 4, 'model_key' => controller.model_key(model_a), 'result_source' => 'nest', 'job_id' => 'nest-a' })
      assert_includes File.binread(path), 'NEST_A'
      refute_includes File.binread(path), 'CAM_A'
      assert_raises(ArgumentError) do
        controller.dispatch(model_a, 'export_gcode', { 'revision' => 5, 'model_key' => controller.model_key(model_a), 'job_id' => 'cam-a' })
      end
    end
  ensure
    controller&.remember_cam(nil)
    controller&.remember_nest(nil)
  end

  def test_ecosystem_bridge_export_ignores_args_and_honors_safety_gate
    Dir.mktmpdir('sket-cnc-bridge-') do |dir|
      chosen = File.join(dir, 'bridge.nc')
      UI.savepanel_result = chosen
      cam = {
        'gcode_files' => [{ 'side' => 'top', 'filename_hint' => 'bridge.nc', 'content' => "G21\n" }],
        'safety_checks' => []
      }
      cam['result_id'] = 'mcp-cam-fixture'
      BimaPlugin_sket_cnc::DialogController.remember_cam(cam, model: nil, source: 'mcp')
      BimaPlugin_sket_cnc::EcosystemBridge.export_files({
        'kind' => 'gcode', 'path' => File.join(dir, 'evil.rb'),
        'result_id' => 'mcp-cam-fixture',
        'gcode_files' => [{ 'content' => 'MALICIOUS' }]
      })
      assert File.file?(chosen)
      assert_includes File.binread(chosen), 'G21'
      refute_includes File.binread(chosen), 'MALICIOUS'

      cam['safety_checks'] = [{ 'level' => 'error', 'message' => 'collision' }]
      assert_raises(ArgumentError) do
        BimaPlugin_sket_cnc::EcosystemBridge.export_files({ 'kind' => 'gcode', 'result_id' => 'mcp-cam-fixture' })
      end
    end
  end

  def test_ecosystem_bridge_caches_nest_and_cam_results_for_export
    BimaPlugin_sket_cnc::EcosystemBridge.register!
    spec = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.find { |item| item[:id] == 'sket_cnc' }
    nest_tool = spec[:tools].find { |tool| tool[:name] == 'nest_and_dxf' }
    cam_tool = spec[:tools].find { |tool| tool[:name] == 'generate_cam' }
    nest = { 'dxf_content' => "0\nNEST\n" }
    cam = { 'gcode_files' => [{ 'side' => 'top', 'filename_hint' => 'bridge.nc', 'content' => "G21\n" }], 'safety_checks' => [] }
    tools = BimaPlugin_sket_cnc::ToolLibrary.fallback_tools
    materials = BimaPlugin_sket_cnc::ToolLibrary.fallback_materials
    model = Sketchup::Model.new

    BimaPlugin_sket_cnc::Backend.stub(:run_sync, lambda { |command|
      case command['operation']
      when 'default_tool_library'
        { 'tools' => tools, 'materials' => materials }
      when 'nest_and_dxf'
        nest
      when 'generate_cam'
        cam
      else
        flunk "unexpected backend operation #{command['operation']}"
      end
    }) do
      nest_tool[:handler].call(model, { 'parts' => [{ 'id' => 'part_1' }] })
      assert_same nest, BimaPlugin_sket_cnc::DialogController.last_nest

      cam_tool[:handler].call(model, { 'parts' => [{ 'id' => 'part_1' }] })
      assert_same cam, BimaPlugin_sket_cnc::DialogController.last_cam
    end
  end

  def test_save_tools_and_scan_parts_invalidate_cached_results
    controller = BimaPlugin_sket_cnc::DialogController
    model = Sketchup::Model.new(title: 'Cache Uji')
    tools = BimaPlugin_sket_cnc::ToolLibrary.fallback_tools
    cached_cam = { 'gcode_files' => [] }
    cached_nest = { 'dxf_content' => "0\nNEST\n" }

    controller.remember_cam(cached_cam)
    controller.remember_nest(cached_nest)
    controller.dispatch(model, 'save_tools', { 'tools' => tools })
    assert_nil controller.last_cam
    assert_nil controller.last_nest

    controller.remember_cam(cached_cam)
    controller.remember_nest(cached_nest)
    controller.dispatch(model, 'scan_parts', {})
    assert_nil controller.last_cam
    assert_nil controller.last_nest

    BimaPlugin_sket_cnc::EcosystemBridge.register!
    spec = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.find { |item| item[:id] == 'sket_cnc' }
    %w[save_tools scan_parts].each do |name|
      handler = spec[:tools].find { |tool| tool[:name] == name }[:handler]
      controller.remember_cam(cached_cam)
      controller.remember_nest(cached_nest)
      args = name == 'save_tools' ? { 'tools' => tools } : {}
      handler.call(model, args)
      assert_nil controller.last_cam, name
      assert_nil controller.last_nest, name
    end
  ensure
    controller&.remember_cam(nil)
    controller&.remember_nest(nil)
  end

  def test_scanner_blind_pocket_is_not_through_cut_and_walls_are_flat
    model = build_box_model(inner_ring: true, floor_z: 10.0, floor_normal: [0, 0, 1])
    part = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'auto').fetch('parts').first

    refute part['has_3d_surface']
    assert_empty part['surface_triangles']
    assert_empty part['through_holes']
    assert_empty part['drills']
    assert_equal 1, part['pockets'].length
    assert_equal 'top', part['pockets'].first['side']
    assert_in_delta 8.0, part['pockets'].first['depth_mm'], 0.05
  end

  def test_scanner_bottom_pocket_side_and_depth
    model = build_box_model(floor_z: 8.0, floor_normal: [0, 0, -1])
    part = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'auto').fetch('parts').first

    assert_equal 1, part['pockets'].length
    assert_equal 'bottom', part['pockets'].first['side']
    assert_in_delta 8.0, part['pockets'].first['depth_mm'], 0.05
  end

  def test_scanner_accumulates_parent_scaling
    model = build_box_model(scale: 2.0)
    part = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'auto').fetch('parts').first

    assert_in_delta 200.0, part['width_mm'], 0.1
    assert_in_delta 160.0, part['height_mm'], 0.1
    assert_in_delta 36.0, part['thickness_mm'], 0.1
  end

  def test_scanner_transforms_face_normals_into_world_axes
    model = build_box_model(inner_ring: true, floor_z: 10.0)
    panel = model.entities.to_a.first
    panel.transformation = Geom::Transformation.new([
      1, 0, 0, 0,
      0, 0, 1, 0,
      0, -1, 0, 0,
      0, 0, 0, 1
    ])

    part = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'auto').fetch('parts').first

    assert_equal 1, part['pockets'].length
    assert_equal 'bottom', part['pockets'].first['side']
    assert_in_delta 8.0, part['pockets'].first['depth_mm'], 0.05
  end

  def test_scanner_transforms_normals_with_inverse_transpose_for_nonuniform_scale
    matrix = Geom::Transformation.new([
      2, 0, 0, 0,
      0, 1, 0, 0,
      0, 0, 1, 0,
      0, 0, 0, 1
    ]).to_a

    normal = BimaPlugin_sket_cnc::ModelScanner.transform_normal(matrix, [1, 0, 1])

    assert_in_delta 1.0 / Math.sqrt(5.0), normal[0], 1e-9
    assert_in_delta 0.0, normal[1], 1e-9
    assert_in_delta 2.0 / Math.sqrt(5.0), normal[2], 1e-9
  end

  def test_merge_missing_defaults_assigns_unique_numbers
    custom = (1..6).map do |i|
      { 'id' => "custom_#{i}", 'number' => i, 'name' => "Custom #{i}", 'tool_type' => 'end_mill',
        'diameter_mm' => 6.0, 'pass_depth_mm' => 2.0, 'feed_rate_mm_min' => 1000.0,
        'plunge_rate_mm_min' => 300.0, 'spindle_rpm' => 15000 }
    end
    merged = BimaPlugin_sket_cnc::ToolLibrary.merge_missing_defaults(custom)

    assert_equal 23, merged.length
    assert_equal 23, merged.map { |t| t['number'] }.uniq.length
    assert_equal (1..6).to_a, merged.first(6).map { |t| t['number'] }
  end

  def test_validate_tools_rejects_non_finite_dimensions
    base = { 'id' => 'bad', 'diameter_mm' => 6.0, 'pass_depth_mm' => 2.0,
             'feed_rate_mm_min' => 1000.0, 'plunge_rate_mm_min' => 300.0 }
    [['diameter_mm', Float::NAN], ['shank_diameter_mm', Float::INFINITY],
     ['flute_length_mm', -1.0]].each do |key, value|
      assert_raises(ArgumentError, key) do
        BimaPlugin_sket_cnc::ToolLibrary.validate_tools!([base.merge(key => value)])
      end
    end
  end

  def test_tool_library_uses_strict_float_parsing_and_rejects_duplicate_ids_and_numbers
    base = BimaPlugin_sket_cnc::ToolLibrary.fallback_tools.take(2).map(&:dup)
    malformed = base.first.merge('diameter_mm' => '6mm')
    assert_raises(ArgumentError) do
      BimaPlugin_sket_cnc::ToolLibrary.validate_tools!([malformed])
    end

    duplicate_ids = base.map(&:dup)
    duplicate_ids[1]['id'] = duplicate_ids[0]['id']
    assert_raises(ArgumentError) do
      BimaPlugin_sket_cnc::ToolLibrary.validate_tools!(duplicate_ids)
    end

    duplicate_numbers = base.map(&:dup)
    duplicate_numbers[1]['number'] = duplicate_numbers[0]['number']
    assert_raises(ArgumentError) do
      BimaPlugin_sket_cnc::ToolLibrary.validate_tools!(duplicate_numbers)
    end
  end

  def test_backend_checks_response_file_size_before_reading
    error = File.stub(:size, ->(_path) { BimaPlugin_sket_cnc::Backend::MESSAGE_LIMIT + 1 }) do
      File.stub(:binread, ->(*) { flunk 'oversized response must not be read' }) do
        assert_raises(BimaPlugin_sket_cnc::Backend::Error) do
          BimaPlugin_sket_cnc::Backend.read_response_file('response.json')
        end
      end
    end
    assert_equal 'response_too_large', error.code
  end

  def test_backend_reports_oversized_async_response_without_reading_it
    Dir.mktmpdir('sket-cnc-large-response-') do |dir|
      job_dir = File.join(dir, 'job')
      Dir.mkdir(job_dir)
      job = BimaPlugin_sket_cnc::Backend::Job.new(
        id: 'large-response', directory: job_dir, pid: 4242, state: 'running'
      )
      BimaPlugin_sket_cnc::Backend.instance_variable_set(:@job, job)

      File.stub(:size, ->(_path) { BimaPlugin_sket_cnc::Backend::MESSAGE_LIMIT + 1 }) do
        File.stub(:binread, ->(*) { flunk 'oversized response must not be read' }) do
          BimaPlugin_sket_cnc::Backend.finish(true)
        end
      end

      assert_equal 'failed', job.state
      assert_equal 'response_too_large', job.detail['code']
    end
  end

  def test_backend_reap_is_nonblocking_and_bounded
    waited = []
    Process.stub(:waitpid2, ->(pid, flags) { waited << [pid, flags]; [pid, nil] }) do
      assert_equal 4242, BimaPlugin_sket_cnc::Backend.reap(4242)
    end
    assert_equal [[4242, Process::WNOHANG]], waited

    detached = []
    Process.stub(:waitpid2, ->(_pid, _flags) { nil }) do
      Process.stub(:detach, ->(pid) { detached << pid }) do
        assert_nil BimaPlugin_sket_cnc::Backend.reap(9898, timeout_seconds: 0)
      end
    end
    assert_equal [9898], detached
  end

  def test_backend_cleanup_attempts_other_files_after_a_locked_file
    Dir.mktmpdir('sket-cnc-cleanup-') do |dir|
      BimaPlugin_sket_cnc::Backend::JOB_FILES.each do |name|
        File.binwrite(File.join(dir, name), name)
      end
      original_unlink = File.method(:unlink)
      attempted = []

      File.stub(:unlink, lambda { |path|
        name = File.basename(path)
        attempted << name
        raise Errno::EACCES if name == 'worker.exe'

        original_unlink.call(path)
      }) do
        BimaPlugin_sket_cnc::Backend.cleanup(dir)
      end

      assert_equal BimaPlugin_sket_cnc::Backend::JOB_FILES, attempted
      assert File.file?(File.join(dir, 'worker.exe'))
      assert_equal ['worker.exe'], Dir.children(dir)
      original_unlink.call(File.join(dir, 'worker.exe'))
    end
  end

  def test_backend_reaps_killed_worker
    waited = []
    Process.stub(:waitpid2, ->(pid, flags) { waited << [pid, flags]; [pid, nil] }) do
      assert_equal 4242, BimaPlugin_sket_cnc::Backend.reap(4242)
    end
    assert_equal [[4242, Process::WNOHANG]], waited
  end

  def test_live_backend_roundtrip_when_binary_built
    caps = BimaPlugin_sket_cnc::Backend.capabilities
    skip('Binary backend belum dibangun; dilewati sampai build_rbz.') unless caps['available']

    model = build_sample_model
    parts = BimaPlugin_sket_cnc::ModelScanner.scan(model, scope: 'auto').fetch('parts')
    parts.first['v_carve_contours'] = [[[180, 70], [260, 70], [260, 95], [180, 95]]]
    res = BimaPlugin_sket_cnc::Backend.run_sync({
      'operation' => 'generate_cam',
      'parts' => parts,
      'material' => 'softwood',
      'machine' => 'grbl',
      'v_carve' => { 'enabled' => true, 'tool_id' => 'vbit_90_12', 'flat_depth_mm' => 3.0 },
      'double_sided' => { 'enabled' => true, 'flip_axis' => 'x', 'pin_diameter_mm' => 5.0, 'pin_depth_mm' => 10.0 },
      'surface_3d' => { 'enabled' => true, 'roughing_tool_id' => 'endmill_6', 'finishing_tool_id' => 'ball_6' }
    })
    assert res['sheets'].length >= 1
    assert_equal 2, res['gcode_files'].length, res['safety_checks'].inspect
    assert_includes res['toolpaths'].map { |pass| pass['operation'] }, 'v_carve'
    assert res['registration_pins'].length == 3
  end

  def test_live_panel_async_roundtrip_when_binary_built
    controller = BimaPlugin_sket_cnc::DialogController
    skip('Binary backend belum dibangun.') unless BimaPlugin_sket_cnc::Backend.capabilities['available']

    parts = [{ 'id' => 'panel', 'name' => 'Panel', 'thickness_mm' => 12,
               'outline' => [[0, 0], [300, 0], [300, 200], [0, 200]] }]
    start = controller.dispatch(nil, 'generate_cam', { 'parts' => parts })
    assert_equal 'running', start['state']
    id = start.fetch('job_id')
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
    loop do
      status = controller.dispatch(nil, 'cnc_job_status', { 'job_id' => id })
      if status['state'] == 'succeeded'
        assert_operator status['chunk_count'], :>, 1
        chunks = status['chunk_count'].times.map do |index|
          controller.dispatch(nil, 'cnc_job_chunk', { 'job_id' => id, 'index' => index }).fetch('chunk')
        end
        preview = JSON.parse(chunks.join)
        assert_equal 1, preview['summary']['total_parts']
        assert preview['has_dxf']
        assert_match(/M30/, controller.last_cam['gcode_files'].first['content'])
        refute preview['gcode_files'].first.key?('content')
        break
      end
      flunk(status.inspect) unless status['state'] == 'running' && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline

      sleep(0.02)
    end
  ensure
    controller&.cancel_panel_job
    controller&.remember_cam(nil)
  end

  def test_invalidate_results_cancels_panel_job_and_epoch_fences_s50k_20
    controller = BimaPlugin_sket_cnc::DialogController
    backend = BimaPlugin_sket_cnc::Backend
    model = Sketchup::Model.new(title: 'Epoch')
    cancelled = []
    backend.stub(:start, ->(_owner, _cmd) { { 'job_id' => 'ep-1', 'state' => 'running' } }) do
      controller.dispatch(model, 'generate_cam', {})
    end
    backend.stub(:cancel, ->(_owner, id) { cancelled << id; { 'job_id' => id, 'state' => 'cancelled' } }) do
      controller.invalidate_results!
    end
    assert_equal ['ep-1'], cancelled
    assert_raises(ArgumentError) { controller.dispatch(model, 'cnc_job_status', { 'job_id' => 'ep-1' }) }
  ensure
    controller&.instance_variable_set(:@panel_job, nil)
    controller&.remember_cam(nil)
    controller&.remember_nest(nil)
  end

  def test_panel_ready_zero_does_not_downgrade_revision_and_validation_keeps_cache_s100k_82_108
    controller = BimaPlugin_sket_cnc::DialogController
    model = Sketchup::Model.new(title: 'Revisi')
    key = controller.model_key(model)
    controller.instance_variable_set(:@panel_revisions, { key => 5 })
    controller.dispatch(model, 'panel_ready', { 'revision' => 0, 'model_key' => key })
    assert_equal 5, controller.instance_variable_get(:@panel_revisions)[key]
    assert_raises(ArgumentError) do
      controller.dispatch(model, 'save_tools', { 'revision' => 2, 'model_key' => key, 'tools' => [] })
    end

    cam = { 'gcode_files' => [] }
    nest = { 'dxf_content' => "0\nNEST\n" }
    controller.remember_cam(cam, model: model, revision: 5, source: 'panel')
    controller.remember_nest(nest, model: model, revision: 5, source: 'panel')
    BimaPlugin_sket_cnc::Backend.stub(:start, ->(*) { raise BimaPlugin_sket_cnc::Backend::Error.new('backend_busy', 'busy') }) do
      assert_raises(BimaPlugin_sket_cnc::Backend::Error) do
        controller.dispatch(model, 'generate_cam', { 'revision' => 5, 'model_key' => key })
      end
    end
    assert_same cam, controller.last_cam
    assert_same nest, controller.last_nest
  ensure
    controller&.instance_variable_set(:@panel_revisions, {})
    controller&.remember_cam(nil)
    controller&.remember_nest(nil)
  end

  def test_model_key_uses_guid_and_path_when_available_s100k_83
    controller = BimaPlugin_sket_cnc::DialogController
    model = Sketchup::Model.new(title: 'SDI')
    model.path = 'C:/tmp/a.skp'
    key_a = controller.model_key(model)
    model.path = 'C:/tmp/b.skp'
    key_b = controller.model_key(model)
    refute_equal key_a, key_b

    model.define_singleton_method(:guid) { @test_guid }
    model.instance_variable_set(:@test_guid, 'guid-1')
    key_g1 = controller.model_key(model)
    model.instance_variable_set(:@test_guid, 'guid-2')
    key_g2 = controller.model_key(model)
    refute_equal key_g1, key_g2
  end

  def test_ecosystem_bridge_dxf_autoresolve_cancel_job_keyerror_and_tools_schema_s100k_80_81_107_110
    unless defined?(Luciansvon::SketchUpMcp::CommandError)
      eval <<~RUBY, TOPLEVEL_BINDING, __FILE__, __LINE__ + 1
        module ::Luciansvon
          module SketchUpMcp
            class CommandError < StandardError
              attr_reader :code
              def initialize(code, message)
                super(message)
                @code = code
              end
            end
          end
        end
      RUBY
    end

    BimaPlugin_sket_cnc::EcosystemBridge.register!
    spec = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.find { |item| item[:id] == 'sket_cnc' }
    export_tool = spec[:tools].find { |t| t[:name] == 'export_files' }
    cam_tool = spec[:tools].find { |t| t[:name] == 'generate_cam' }
    save_tool = spec[:tools].find { |t| t[:name] == 'save_tools' }
    assert export_tool[:parameters].key?(:result_kind)
    assert cam_tool[:parameters].key?(:tools)

    model = Sketchup::Model.new
    err_key = assert_raises(Luciansvon::SketchUpMcp::CommandError) { save_tool[:handler].call(model, {}) }
    assert_equal 'invalid_arguments', err_key.code

    err_tools = assert_raises(Luciansvon::SketchUpMcp::CommandError) do
      cam_tool[:handler].call(model, { 'tools' => 'not-an-array' })
    end
    assert_equal 'invalid_arguments', err_tools.code

    controller = BimaPlugin_sket_cnc::DialogController
    cancelled = []
    BimaPlugin_sket_cnc::Backend.stub(:start, ->(_owner, _cmd) { { 'job_id' => 'ui-job', 'state' => 'running' } }) do
      controller.dispatch(model, 'generate_cam', {})
    end
    BimaPlugin_sket_cnc::Backend.stub(:cancel, ->(_owner, id) { cancelled << id; { 'job_id' => id, 'state' => 'cancelled' } }) do
      BimaPlugin_sket_cnc::Backend.stub(:run_sync, ->(cmd) {
        cmd['operation'] == 'default_tool_library' ? { 'tools' => BimaPlugin_sket_cnc::ToolLibrary.fallback_tools, 'materials' => BimaPlugin_sket_cnc::ToolLibrary.fallback_materials } : { 'dxf_content' => "0\nCAM_DXF\n", 'gcode_files' => [{ 'content' => "G21\n" }], 'safety_checks' => [] }
      }) do
        cam_res = cam_tool[:handler].call(model, { 'parts' => [{ 'id' => 'p1' }] })
        assert_equal ['ui-job'], cancelled
        Dir.mktmpdir('sket-cnc-autoresolve-') do |dir|
          out = File.join(dir, 'cam.dxf')
          UI.savepanel_result = out
          BimaPlugin_sket_cnc::EcosystemBridge.export_files({ 'kind' => 'dxf', 'result_id' => cam_res['result_id'] }, model: model)
          assert_includes File.binread(out), 'CAM_DXF'
        end
      end
    end
  ensure
    controller&.instance_variable_set(:@panel_job, nil)
    controller&.remember_cam(nil)
    controller&.remember_nest(nil)
  end

  def test_main_reload_guard_skips_duplicate_ui_registration_s100k_125
    toolbar_calls = 0
    UI::Toolbar.stub(:new, ->(*args) { toolbar_calls += 1; UI::Toolbar.allocate.tap { |t| t.send(:initialize, *args) } }) do
      load File.join(SRC_DIR, 'sket_cnc', 'main.rb')
    end
    assert_equal 0, toolbar_calls
  end

  def test_backend_utf8_error_validation_and_cleanup_hardening_s100k_96_123_124_s50k_64
    Dir.mktmpdir('sket-cnc-backend-hardening-') do |dir|
      bad_utf8 = File.join(dir, 'bad.json')
      File.binwrite(bad_utf8, "{\"ok\": \"\xFF\xFE\"}".b)
      err = assert_raises(BimaPlugin_sket_cnc::Backend::Error) do
        BimaPlugin_sket_cnc::Backend.read_response_file(bad_utf8)
      end
      assert_equal 'invalid_response', err.code

      # S100K-123: malformed failed error hash must be rejected as invalid_response.
      job_dir = File.join(dir, 'job')
      Dir.mkdir(job_dir)
      resp = File.join(job_dir, 'response.json')
      File.binwrite(resp, JSON.generate({ 'schema_version' => 1, 'job_id' => 'j1', 'state' => 'failed', 'error' => { 'code' => '', 'message' => 'x' } }))
      job = BimaPlugin_sket_cnc::Backend::Job.new(id: 'j1', directory: job_dir, response_path: resp, pid: 1234, state: 'running')
      BimaPlugin_sket_cnc::Backend.instance_variable_set(:@job, job)
      BimaPlugin_sket_cnc::Backend.finish(true)
      assert_equal 'invalid_response', job.detail['code']

      # S100K-123 (run_sync): malformed error hash must raise invalid_response.
      BimaPlugin_sket_cnc::Backend.stub(:worker_image!, 'MZ') do
        SecureRandom.stub(:hex, ->(n) { n == 16 ? 'deadbeef' * 4 : '0011223344556677' }) do
          Process.stub(:spawn, 99_999) do
            Process.stub(:waitpid2, ->(_pid, _flags) { [99_999, Struct.new(:success?).new(true)] }) do
              BimaPlugin_sket_cnc::Backend.stub(:read_response_file, JSON.generate({
                'schema_version' => 1, 'job_id' => 'deadbeef' * 4, 'state' => 'failed',
                'error' => { 'code' => '', 'message' => 'x' }
              })) do
                sync_err = assert_raises(BimaPlugin_sket_cnc::Backend::Error) do
                  BimaPlugin_sket_cnc::Backend.run_sync({ 'operation' => 'default_tool_library' })
                end
                assert_equal 'invalid_response', sync_err.code
              end
            end
          end
        end
      end

      # S50K-64: symlink directory rejected & dashed non-hex temp file ignored.
      clean_dir = File.join(dir, 'clean')
      Dir.mkdir(clean_dir)
      File.stub(:symlink?, ->(p) { p == clean_dir }) do
        assert_equal false, BimaPlugin_sket_cnc::Backend.cleanup(clean_dir)
      end
      dashed = File.join(clean_dir, 'response.json.abc-def.tmp')
      hex_tmp = File.join(clean_dir, 'response.json.0123abcd.tmp')
      File.binwrite(dashed, 'keep')
      File.binwrite(hex_tmp, 'remove')
      BimaPlugin_sket_cnc::Backend.cleanup(clean_dir)
      assert File.exist?(dashed)
      refute File.exist?(hex_tmp)

      # S100K-124: missing directory returns true; exhausted cleanup keys evicted.
      assert_equal true, BimaPlugin_sket_cnc::Backend.cleanup(File.join(dir, 'missing'))
      BimaPlugin_sket_cnc::Backend.instance_variable_set(:@cleanup_attempts, { 'exhausted' => BimaPlugin_sket_cnc::Backend::CLEANUP_ATTEMPTS - 1 })
      BimaPlugin_sket_cnc::Backend.stub(:cleanup, ->(*) { false }) do
        BimaPlugin_sket_cnc::Backend.send(:retry_cleanup_unlocked)
      end
      assert_empty BimaPlugin_sket_cnc::Backend.instance_variable_get(:@cleanup_attempts)
    end
  end

  def test_panel_ready_exposes_server_revision_after_reopen_r08
    controller = BimaPlugin_sket_cnc::DialogController
    model = build_sample_model
    controller.instance_variable_set(:@panel_revisions, {})
    controller.dispatch(model, 'scan_parts', { 'scope' => 'auto', 'revision' => 5 })
    reopened = controller.dispatch(model, 'panel_ready', { 'revision' => 0 })
    assert_equal 5, reopened['panel_revision']
    scanned = controller.dispatch(model, 'scan_parts', { 'scope' => 'auto', 'revision' => 6 })
    assert_equal 1, scanned['parts'].length
  ensure
    controller.instance_variable_set(:@panel_revisions, {})
  end
end
