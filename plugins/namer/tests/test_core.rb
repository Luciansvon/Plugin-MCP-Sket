# frozen_string_literal: true

# Headless unit tests for Sket Namer core modules and plug-and-play MCP ecosystem registration.
require 'minitest/autorun'

# Minimal SketchUp API stub for running core logic tests outside SketchUp Desktop.
unless defined?(Sketchup)
  module Geom
    class Vector3d
      attr_reader :x, :y, :z

      def initialize(x = 0.0, y = 0.0, z = 0.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def transform(tr)
        m = tr.to_a
        Vector3d.new(
          (m[0] * @x) + (m[4] * @y) + (m[8] * @z),
          (m[1] * @x) + (m[5] * @y) + (m[9] * @z),
          (m[2] * @x) + (m[6] * @y) + (m[10] * @z)
        )
      end
    end

    class Point3d
      attr_reader :x, :y, :z

      def initialize(x = 0.0, y = 0.0, z = 0.0)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def transform(tr)
        m = tr.to_a
        Point3d.new(
          (m[0] * @x) + (m[4] * @y) + (m[8] * @z) + m[12],
          (m[1] * @x) + (m[5] * @y) + (m[9] * @z) + m[13],
          (m[2] * @x) + (m[6] * @y) + (m[10] * @z) + m[14]
        )
      end

      def distance(other)
        Math.sqrt(((@x - other.x)**2) + ((@y - other.y)**2) + ((@z - other.z)**2))
      end

      def -(other)
        Point3d.new(@x - other.x, @y - other.y, @z - other.z)
      end

      def length
        Math.sqrt((@x**2) + (@y**2) + (@z**2))
      end

      def dot(other)
        (@x * other.x) + (@y * other.y) + (@z * other.z)
      end
    end

    class BoundingBox
      attr_reader :min, :max

      def initialize
        @points = []
      end

      def add(*pts)
        pts.flatten.each { |p| @points << p }
        recompute
        self
      end

      def empty?
        @points.empty?
      end

      def valid?
        !empty?
      end

      def corner(idx)
        return Point3d.new if empty?

        Point3d.new(
          (idx & 1).zero? ? @min.x : @max.x,
          (idx & 2).zero? ? @min.y : @max.y,
          (idx & 4).zero? ? @min.z : @max.z
        )
      end

      def center
        return Point3d.new if empty?

        Point3d.new((@min.x + @max.x) / 2.0, (@min.y + @max.y) / 2.0, (@min.z + @max.z) / 2.0)
      end

      def diagonal
        return 0.0 if empty?

        @min.distance(@max)
      end

      private

      def recompute
        return if @points.empty?

        xs = @points.map(&:x)
        ys = @points.map(&:y)
        zs = @points.map(&:z)
        @min = Point3d.new(xs.min, ys.min, zs.min)
        @max = Point3d.new(xs.max, ys.max, zs.max)
      end
    end

    class Transformation
      def initialize(matrix = nil)
        @m = (matrix || [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0]).map(&:to_f)
      end

      def to_a
        @m
      end

      def *(other)
        a = @m
        b = other.to_a
        out = Array.new(16, 0.0)
        4.times do |col|
          4.times do |row|
            sum = 0.0
            4.times { |k| sum += a[(k * 4) + row] * b[(col * 4) + k] }
            out[(col * 4) + row] = sum
          end
        end
        Transformation.new(out)
      end

      def inverse
        sx = @m[0].zero? ? 1.0 : 1.0 / @m[0]
        sy = @m[5].zero? ? 1.0 : 1.0 / @m[5]
        sz = @m[10].zero? ? 1.0 : 1.0 / @m[10]
        Transformation.new([
          sx, 0.0, 0.0, 0.0,
          0.0, sy, 0.0, 0.0,
          0.0, 0.0, sz, 0.0,
          -@m[12] * sx, -@m[13] * sy, -@m[14] * sz, 1.0
        ])
      end

      def self.scaling(sx, sy, sz)
        new([sx.to_f, 0.0, 0.0, 0.0, 0.0, sy.to_f, 0.0, 0.0, 0.0, 0.0, sz.to_f, 0.0, 0.0, 0.0, 0.0, 1.0])
      end

      def self.translation(vec)
        new([1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, vec.x, vec.y, vec.z, 1.0])
      end
    end
  end

  module Sketchup
    module ObservableStub
      def add_observer(obs)
        @observers ||= []
        @observers << obs unless @observers.include?(obs)
        true
      end

      def remove_observer(obs)
        @observers ||= []
        !!@observers.delete(obs)
      end

      def observers
        @observers || []
      end
    end

    class EntitiesObserver; end
    class ModelObserver; end
    class AppObserver; end
    class SelectionObserver; end

    class Overlay
      attr_accessor :enabled

      def initialize(_id = nil, _name = nil)
        @enabled = false
      end

      def overlay_id
        self.class::ID
      end
    end

    class ViewStub
      attr_reader :invalidate_count

      def initialize
        @invalidate_count = 0
      end

      def invalidate
        @invalidate_count += 1
      end

      def vpwidth
        1280
      end

      def vpheight
        720
      end
    end

    class << self
      attr_accessor :active_model
      attr_reader :registered_extensions

      def add_observer(obs)
        @app_observers ||= []
        @app_observers << obs unless @app_observers.include?(obs)
        true
      end

      def remove_observer(obs)
        @app_observers ||= []
        !!@app_observers.delete(obs)
      end

      def read_default(_section, _key, default = nil)
        default
      end

      def write_default(_section, _key, _val)
        true
      end

      def register_extension(ext, load_on_start = true)
        @registered_extensions ||= []
        @registered_extensions << [ext, load_on_start]
        true
      end
    end

    def self.format_length(inches)
      format('%.1f mm', inches.to_f * 25.4)
    end

    class Layer
      attr_accessor :name, :visible

      def initialize(name = 'Untagged', visible = true)
        @name = name
        @visible = visible
      end

      def visible?
        @visible
      end
    end

    class Entity
      attr_reader :entityID, :persistent_id, :model
      attr_accessor :visible, :layer

      @@next_id = 1

      def initialize(model, pid = nil)
        @model = model
        @entityID = @@next_id
        @@next_id += 1
        @persistent_id = pid || @entityID
        @visible = true
        @layer = Layer.new
        @attrs = {}
      end

      def visible?
        @visible
      end

      def valid?
        true
      end

      def get_attribute(dict, key, default = nil)
        (@attrs[dict] && @attrs[dict].key?(key)) ? @attrs[dict][key] : default
      end

      def set_attribute(dict, key, val)
        @attrs[dict] ||= {}
        @attrs[dict][key] = val
      end

      def attribute_dictionary(dict)
        @attrs[dict]
      end
    end

    class Edge < Entity
      attr_accessor :faces

      def initialize(model, pid = nil, reversed_map: {})
        super(model, pid)
        @faces = []
        @reversed_map = reversed_map
      end

      def reversed_in?(face)
        !!@reversed_map[face.entityID]
      end
    end

    class Face < Entity
      attr_accessor :material, :back_material, :area
    end

    class Layers
      def initialize
        @items = { 'Untagged' => Layer.new('Untagged', true) }
      end

      def [](name)
        @items[name]
      end

      def add(name)
        @items[name] ||= Layer.new(name, true)
      end
    end

    class Definition
      attr_reader :entityID, :entities, :instances, :bounds
      attr_accessor :name

      @@def_id = 100

      def initialize(name = '', bounds = nil)
        @entityID = @@def_id
        @@def_id += 1
        @name = name
        @entities = []
        @instances = []
        @bounds = bounds || Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(10, 5, 20))
      end
    end

    class Group < Entity
      attr_accessor :name, :transformation, :material, :locked
      attr_reader :definition

      def initialize(model, name: '', pid: nil, tr: Geom::Transformation.new, bounds: nil, locked: false)
        super(model, pid)
        @name = name
        @transformation = tr
        @locked = locked
        @definition = Definition.new('', bounds)
        @definition.instances << self
      end

      def entities
        @definition.entities
      end

      def locked?
        @locked
      end

      def transform!(tr)
        @transformation = tr * @transformation
        true
      end

      def to_component
        inst = ComponentInstance.new(@model, @definition, name: @name, pid: @persistent_id, tr: @transformation, locked: @locked)
        @model.entities.delete(self)
        @model.entities << inst
        inst
      end

      def erase!
        @model.entities.delete(self)
        true
      end
    end

    class ComponentInstance < Group
      def initialize(model, definition, name: '', pid: nil, tr: Geom::Transformation.new, locked: false)
        super(model, name: name, pid: pid, tr: tr, locked: locked)
        @definition = definition
        @definition.instances << self unless @definition.instances.include?(self)
      end
    end

    class InstancePath
      attr_reader :to_a

      def initialize(arr)
        @to_a = arr
      end

      def leaf
        @to_a.last
      end

      def valid?
        !@to_a.empty? && @to_a.all?(&:valid?)
      end

      def transformation
        @to_a.reduce(Geom::Transformation.new) { |acc, ent| acc * ent.transformation }
      end
    end

    class Selection < Array
      include ObservableStub

      def clear
        super
        observers.each { |obs| obs.onSelectionCleared(self) if obs.respond_to?(:onSelectionCleared) }
        self
      end

      def add(*items)
        added = []
        items.flatten.each do |i|
          next if include?(i)

          push(i)
          added << i
        end
        unless added.empty?
          observers.each { |obs| obs.onSelectionBulkChange(self) if obs.respond_to?(:onSelectionBulkChange) }
        end
        self
      end
    end

    class Entities < Array
      include ObservableStub

      def add_group(items)
        g = Group.new(nil, name: '')
        items.each do |it|
          delete(it)
          g.entities << it
        end
        push(g)
        g
      end

      def add_instance(defn, tr)
        inst = ComponentInstance.new(defn.instances.first&.model, defn, tr: tr)
        push(inst)
        inst
      end
    end

    class Overlays < Array
      def add(item)
        push(item) unless include?(item)
      end
    end

    class Model
      include ObservableStub

      attr_reader :entities, :title, :ops, :selection, :layers, :overlays, :active_view
      attr_accessor :active_path, :raytest_proc

      def initialize(title = 'Uji Model')
        @title = title
        @entities = Entities.new
        @selection = Selection.new
        @layers = Layers.new
        @overlays = Overlays.new
        @active_view = ViewStub.new
        @attrs = {}
        @ops = []
        @active_path = nil
        @raytest_proc = nil
      end

      def active_entities
        return @entities unless @active_path && !@active_path.empty?

        @active_path.last.entities
      end

      def valid?
        true
      end

      def get_attribute(dict, key, default = nil)
        (@attrs[dict] && @attrs[dict].key?(key)) ? @attrs[dict][key] : default
      end

      def set_attribute(dict, key, val)
        @attrs[dict] ||= {}
        @attrs[dict][key] = val
      end

      def attribute_dictionary(dict)
        @attrs[dict]
      end

      def start_operation(name, _disable_ui = true)
        @ops << [:start, name]
        true
      end

      def commit_operation
        @ops << [:commit]
        true
      end

      def abort_operation
        @ops << [:abort]
        true
      end

      def raytest(ray, wysiwyg = true)
        return @raytest_proc.call(ray, wysiwyg) if @raytest_proc

        nil
      end
    end
  end

  class SketchupExtension
    attr_accessor :description, :version, :creator
    attr_reader :name, :path

    def initialize(name, path)
      @name = name
      @path = path
    end
  end

  module UI
    class Command
      attr_accessor :tooltip, :small_icon, :large_icon

      def initialize(_label, &block)
        @block = block
      end

      def set_validation_proc(&block)
        @validation = block
      end
    end

    class Menu
      def add_submenu(_name)
        self
      end

      def add_item(_cmd)
        true
      end
    end

    class Toolbar
      def initialize(_name); end
      def add_item(_cmd); end
      def get_last_state; TB_NEVER_SHOWN; end
      def show; end
      def restore; end
    end

    class HtmlDialog
      STYLE_DIALOG = 0
      attr_reader :callbacks, :executed_scripts, :loaded_files

      def initialize(_opts = {})
        @callbacks = {}
        @executed_scripts = []
        @loaded_files = []
        @visible = false
      end

      def set_file(path)
        @loaded_files << path
      end

      def set_on_closed(&block)
        @on_closed = block
      end

      def add_action_callback(name, &block)
        @callbacks[name] = block
      end

      def show
        @visible = true
      end

      def close
        @visible = false
        @on_closed&.call
      end

      def visible?
        @visible
      end

      def bring_to_front; end

      def execute_script(script)
        @executed_scripts << script
      end
    end

    @next_timer_id = 0
    @timers = {}

    def self.menu(_name)
      Menu.new
    end

    def self.start_timer(_delay, _repeat = false, &block)
      @next_timer_id += 1
      @timers[@next_timer_id] = block
      @next_timer_id
    end

    def self.stop_timer(id)
      @timers.delete(id)
    end

    def self.flush_timers!
      pending = @timers.dup
      @timers.clear
      pending.each_value(&:call)
    end

    def self.pending_timer_count
      @timers.length
    end
  end

  TB_NEVER_SHOWN = 0 unless defined?(TB_NEVER_SHOWN)
  TB_VISIBLE = 1 unless defined?(TB_VISIBLE)
  MF_CHECKED = 8 unless defined?(MF_CHECKED)
  MF_UNCHECKED = 0 unless defined?(MF_UNCHECKED)

  $TEST_LOADED_FILES = {}

  def file_loaded?(path)
    !!$TEST_LOADED_FILES[File.expand_path(path)]
  end

  def file_loaded(path)
    $TEST_LOADED_FILES[File.expand_path(path)] = true
  end

  $LOADED_FEATURES << 'sketchup.rb' unless $LOADED_FEATURES.include?('sketchup.rb')
  $LOADED_FEATURES << 'extensions.rb' unless $LOADED_FEATURES.include?('extensions.rb')
end

require_relative '../src/pulgin_namer'
require_relative '../src/pulgin_namer/main'

class SketNamerCoreTests < Minitest::Test
  def setup
    @model = Sketchup::Model.new('Meja Kerja')
    bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(10, 20, 30))
    @g1 = Sketchup::Group.new(@model, name: '', pid: 101, bounds: bb)
    @g2 = Sketchup::Group.new(@model, name: 'Kaki_A', pid: 102, tr: Geom::Transformation.scaling(2, 1, 1), bounds: bb)
    @locked = Sketchup::Group.new(@model, name: 'Terkunci', pid: 103, bounds: bb, locked: true)
    @model.entities << @g1 << @g2 << @locked
  end

  def test_inspector_dimensions_nested_scale_and_odd_mm
    info1 = PulginNamer::Core::Inspector.inspect_entity(@g1)
    assert_equal 'Grup Tanpa Nama', info1[:name]
    assert info1[:unnamed]
    assert_in_delta 254.0, info1[:width_mm], 0.1
    assert_in_delta 508.0, info1[:depth_mm], 0.1
    assert_in_delta 762.0, info1[:height_mm], 0.1
    refute info1[:non_uniform_scale]

    refute PulginNamer::Core::Inspector.odd_mm?(12.5)
    refute PulginNamer::Core::Inspector.odd_mm?(18.5)
    assert PulginNamer::Core::Inspector.odd_mm?(120.13)

    parent = Sketchup::Group.new(@model, name: 'Induk', pid: 104, tr: Geom::Transformation.scaling(2, 2, 2))
    child_bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(5, 5, 5))
    child = Sketchup::Group.new(@model, name: 'Anak', pid: 105, bounds: child_bb)
    parent.entities << child
    @model.entities << parent

    items = PulginNamer::Core::Inspector.collect_hierarchy(@model)
    child_item = items.find { |i| i[:path] == '104.105' }
    refute_nil child_item
    assert_in_delta 254.0, child_item[:width_mm], 0.1
    assert_equal 1, child_item[:tree_depth]
    assert_kind_of String, child_item[:depth]
  end

  def test_namer_pattern_locked_and_drop_to_surface
    res_locked = PulginNamer::Core::Namer.rename_entity(@model, @locked, 'Baru')
    refute res_locked[:ok]
    assert_equal 'group_locked', res_locked[:error]

    res = PulginNamer::Core::Namer.apply_batch_rename(
      @model,
      [[@g1, Sketchup::InstancePath.new([@g1])], [@locked, Sketchup::InstancePath.new([@locked])]],
      pattern: '[Kategori]_[PxLxT]_[Urut]',
      category: 'DaunMeja',
      start_index: 1,
      digits: 2
    )
    assert res[:ok]
    assert_equal 1, res[:renamed_count]
    assert_equal 1, res[:skipped_locked_count]
    assert_equal 'DaunMeja_254x508x762_01', @g1.name

    floating_bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(4, 4, 4))
    floater = Sketchup::Group.new(
      @model,
      name: 'Melayang',
      pid: 106,
      tr: Geom::Transformation.translation(Geom::Vector3d.new(0, 0, 10)),
      bounds: floating_bb
    )
    @model.entities << floater
    drop_res = PulginNamer::Core::Namer.drop_to_surface(@model, floater)
    assert drop_res[:ok]
    assert drop_res[:moved]
    assert_in_delta 0.0, PulginNamer::Core::Inspector.world_bounds(floater).min.z, 0.01
  end

  def test_ghost_native_unhide_resurrection_fix_and_ab_options
    PulginNamer::Core::VisibilityManager.apply_state(@model, '101', 'ghost')
    assert_equal 'ghost', PulginNamer::Core::Inspector.read_vis_state(@g1)

    # User unhides natively in SketchUp, then hides natively in SketchUp
    @g1.visible = true
    assert_equal 'solid', PulginNamer::Core::Inspector.read_vis_state(@g1)
    @g1.visible = false
    assert_equal 'hidden', PulginNamer::Core::Inspector.read_vis_state(@g1)

    # A/B options
    opt_b = Sketchup::Group.new(@model, name: 'Kaki_B', pid: 107)
    @model.entities << opt_b
    ab = PulginNamer::Core::VisibilityManager.list_ab_options(@model)
    assert_equal 1, ab.length
    sw = PulginNamer::Core::VisibilityManager.switch_ab_option(@model, ab.first[:key], 'B')
    assert sw[:ok]
    assert opt_b.visible?
    refute @g2.visible?
  end

  def test_visibility_nested_isolation_presets_and_layers
    parent = Sketchup::Group.new(@model, name: 'Kabinet', pid: 201)
    sib1 = Sketchup::Group.new(@model, name: 'Pintu', pid: 202)
    sib2 = Sketchup::Group.new(@model, name: 'Laci', pid: 203)
    parent.entities << sib1 << sib2
    @model.entities << parent

    iso = PulginNamer::Core::VisibilityManager.isolate_targets(@model, ['201.202'])
    assert iso[:ok]
    assert parent.visible?
    assert sib1.visible?
    refute sib2.visible?
    refute @g1.visible?

    rest = PulginNamer::Core::VisibilityManager.restore_isolation(@model)
    assert rest[:ok]
    assert sib2.visible?
    assert @g1.visible?

    PulginNamer::Core::VisibilityManager.save_preset(@model, 1, 'Kerja')
    ren = PulginNamer::Core::VisibilityManager.rename_preset(@model, 1, 'Fokus Pintu')
    assert ren[:ok]
    assert_equal 'Fokus Pintu', PulginNamer::Core::VisibilityManager.list_presets(@model).first[:label]
    del = PulginNamer::Core::VisibilityManager.delete_preset(@model, 1)
    assert del[:ok]
    refute PulginNamer::Core::VisibilityManager.list_presets(@model).first[:saved]

    @g1.layer.visible = false
    unhide = PulginNamer::Core::VisibilityManager.unhide_all_deep(@model, include_layers: true)
    assert unhide[:ok]
    assert @g1.layer.visible?
  end

  def test_health_scanner_and_ecosystem_queue
    e = Sketchup::Edge.new(@model)
    @model.entities << e
    report = PulginNamer::Core::HealthScanner.scan(@model)
    assert report[:ok]
    assert_equal 1, report[:summary][:loose_geometry]
    assert_equal 1, report[:summary][:unnamed_objects]
    assert_equal 1, report[:summary][:non_uniform_scaled]

    grouped = PulginNamer::Core::HealthScanner.group_loose_geometry(@model, 'Rapi_Lepas')
    assert grouped[:ok]
    assert_equal 0, PulginNamer::Core::HealthScanner.scan(@model)[:summary][:loose_geometry]

    $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE = []
    PulginNamer::Core::EcosystemBridge.instance_variable_set(:@registered, false)
    assert PulginNamer::Core::EcosystemBridge.register!
    assert_equal 1, $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.length
    spec = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.first
    assert_equal 'pulgin_namer', spec[:id]
    assert_equal 15, spec[:tools].length
    assert spec[:open_panel].respond_to?(:call)
  end

  def test_geometry_tools_identical_merge_and_tag_sync
    bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(10, 20, 30))
    copy = Sketchup::Group.new(@model, name: 'Pintu_02', pid: 301, bounds: bb)
    @g1.name = 'Pintu_01'
    @model.entities << copy

    found = PulginNamer::Core::GeometryTools.find_identical_groups(@model, @g1)
    assert found[:ok]
    assert_equal 2, found[:match_count]
    assert_equal 2, found[:mergeable_count]

    merged = PulginNamer::Core::GeometryTools.merge_identical_groups(@model, @g1, component_name: 'PintuStandar')
    assert merged[:ok]
    assert_equal 2, merged[:merged_count]
    assert_equal 'PintuStandar', merged[:component_name]

    synced = PulginNamer::Core::GeometryTools.sync_names_to_tags(@model, scope: 'all')
    assert synced[:ok]
    assert_includes synced[:created_tags], 'Pintu'
    assert_includes synced[:created_tags], 'Kaki'
  end

  def test_drop_distance_info_on_table_and_nested_array_drop
    # Table top at z = 30.0, floor at z = 0.0
    @model.raytest_proc = lambda do |ray, _wysiwyg|
      origin, vec = ray
      next nil unless vec.z < 0

      if origin.z >= 30.0
        [Geom::Point3d.new(origin.x, origin.y, 30.0), []]
      elsif origin.z >= 0.0
        [Geom::Point3d.new(origin.x, origin.y, 0.0), []]
      end
    end

    cup_bb = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(3, 3, 4))
    cup = Sketchup::Group.new(
      @model,
      name: 'Cangkir',
      pid: 401,
      tr: Geom::Transformation.translation(Geom::Vector3d.new(0, 0, 30.0)),
      bounds: cup_bb
    )
    @model.entities << cup

    info = PulginNamer::Core::Inspector.drop_distance_info(@model, cup)
    assert_equal :grounded, info[:status]
    assert_in_delta 30.0, info[:target_z], 0.001

    # Ray hits target entity itself first at z = 31.5 before hitting table at z = 30.0
    hit_self_first = true
    @model.raytest_proc = lambda do |ray, _wysiwyg|
      origin, _vec = ray
      if origin.z >= 31.5 && hit_self_first
        [Geom::Point3d.new(origin.x, origin.y, 31.5), [cup]]
      elsif origin.z >= 30.0
        [Geom::Point3d.new(origin.x, origin.y, 30.0), []]
      else
        [Geom::Point3d.new(origin.x, origin.y, 0.0), []]
      end
    end
    info_self = PulginNamer::Core::Inspector.drop_distance_info(@model, cup)
    assert_equal :grounded, info_self[:status]

    # Embedded 0.25 in into table top at z = 30.0 -> :below_ground and lifted flush
    @model.raytest_proc = lambda do |ray, _wysiwyg|
      origin, _vec = ray
      origin.z >= 30.0 ? [Geom::Point3d.new(origin.x, origin.y, 30.0), []] : nil
    end
    sunk = Sketchup::Group.new(
      @model,
      name: 'Tertanam',
      pid: 402,
      tr: Geom::Transformation.translation(Geom::Vector3d.new(0, 0, 29.75)),
      bounds: cup_bb
    )
    @model.entities << sunk
    sunk_info = PulginNamer::Core::Inspector.drop_distance_info(@model, sunk)
    assert_equal :below_ground, sunk_info[:status]
    assert_in_delta 30.0, sunk_info[:target_z], 0.001

    lift_res = PulginNamer::Core::Namer.drop_to_surface(@model, sunk)
    assert lift_res[:ok]
    assert lift_res[:moved]
    assert_in_delta 30.0, PulginNamer::Core::Inspector.world_bounds(sunk).min.z, 0.01

    # Array fallback path in drop_to_surface + singular parent transform guard
    @model.raytest_proc = nil
    parent = Sketchup::Group.new(@model, name: 'IndukSkala', pid: 403, tr: Geom::Transformation.scaling(1, 1, 2))
    child = Sketchup::Group.new(
      @model,
      name: 'AnakMelayang',
      pid: 404,
      tr: Geom::Transformation.translation(Geom::Vector3d.new(0, 0, 5.0)),
      bounds: cup_bb
    )
    parent.entities << child
    @model.entities << parent
    res_arr = PulginNamer::Core::Namer.drop_to_surface(@model, child, instance_path: [parent, child])
    assert res_arr[:ok]
    assert res_arr[:moved]
    assert_in_delta 0.0, PulginNamer::Core::Inspector.world_bounds(child, instance_path: [parent, child]).min.z, 0.01

    flat_parent = Sketchup::Group.new(@model, name: 'IndukNol', pid: 405, tr: Geom::Transformation.scaling(0, 1, 1))
    flat_child = Sketchup::Group.new(
      @model,
      name: 'AnakNol',
      pid: 406,
      tr: Geom::Transformation.translation(Geom::Vector3d.new(0, 0, 5.0)),
      bounds: cup_bb
    )
    flat_parent.entities << flat_child
    @model.entities << flat_parent
    res_sing = PulginNamer::Core::Namer.drop_to_surface(@model, flat_child, instance_path: [flat_parent, flat_child])
    refute res_sing[:ok]
    assert_equal 'invalid_target', res_sing[:error]
  end

  def test_health_scanner_blocks_loose_geometry_ops_in_edit_mode
    @model.entities << Sketchup::Edge.new(@model)
    @model.active_path = [@g1]

    sel_res = PulginNamer::Core::HealthScanner.select_loose_geometry(@model)
    refute sel_res[:ok]
    assert_equal 'editing_group', sel_res[:error]

    grp_res = PulginNamer::Core::HealthScanner.group_loose_geometry(@model, 'Rapi')
    refute grp_res[:ok]
    assert_equal 'editing_group', grp_res[:error]
  end

  def test_double_isolate_preserves_snapshot_and_unhide_skips_locked
    ghost_grp = Sketchup::Group.new(@model, name: 'Dinding', pid: 501)
    @model.entities << ghost_grp
    PulginNamer::Core::VisibilityManager.apply_state(@model, '501', 'ghost')
    PulginNamer::Core::VisibilityManager.apply_state(@model, '102', 'solid')

    first = PulginNamer::Core::VisibilityManager.isolate_targets(@model, ['101'])
    assert first[:ok]
    refute ghost_grp.visible?

    # Second isolation while isolation is already active must not overwrite original ghost snapshot
    second = PulginNamer::Core::VisibilityManager.isolate_targets(@model, ['102'])
    assert second[:ok]
    assert @g2.visible?
    refute @g1.visible?

    restored = PulginNamer::Core::VisibilityManager.restore_isolation(@model)
    assert restored[:ok]
    assert @g1.visible?
    assert @g2.visible?
    assert_equal 'ghost', PulginNamer::Core::Inspector.read_vis_state(ghost_grp)

    @locked.visible = false
    PulginNamer::Core::VisibilityManager.unhide_all_deep(@model)
    refute @locked.visible?
  end

  def test_merge_identical_groups_origin_offset_and_ghost_preservation
    bb_a = Geom::BoundingBox.new.add(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(8, 12, 2))
    bb_b = Geom::BoundingBox.new.add(Geom::Point3d.new(5, 10, 0), Geom::Point3d.new(13, 22, 2))
    grp_a = Sketchup::Group.new(@model, name: 'Papan_A', pid: 601, bounds: bb_a)
    grp_b = Sketchup::Group.new(@model, name: 'Papan_B', pid: 602, bounds: bb_b)
    @model.entities << grp_a << grp_b
    PulginNamer::Core::VisibilityManager.apply_state(@model, '602', 'ghost')

    expected_wb = PulginNamer::Core::Inspector.world_bounds(grp_b)
    merged = PulginNamer::Core::GeometryTools.merge_identical_groups(@model, grp_a, component_name: 'PapanStd')
    assert merged[:ok]
    assert_equal 2, merged[:merged_count]

    inst_b = @model.entities.find { |e| e.is_a?(Sketchup::ComponentInstance) && e.name == 'Papan_B' }
    refute_nil inst_b
    refute inst_b.visible?
    assert_equal 'ghost', PulginNamer::Core::Inspector.read_vis_state(inst_b)
    actual_wb = PulginNamer::Core::Inspector.world_bounds(inst_b)
    assert_in_delta expected_wb.min.x, actual_wb.min.x, 0.001
    assert_in_delta expected_wb.min.y, actual_wb.min.y, 0.001
    assert_in_delta expected_wb.min.z, actual_wb.min.z, 0.001
  end

  def test_ecosystem_bridge_responses_and_no_double_refresh
    opt_b = Sketchup::Group.new(@model, name: 'Kaki_B', pid: 701)
    @model.entities << opt_b

    list_res = PulginNamer::Core::EcosystemBridge.tool_inspect_object(@model, {})
    assert_equal true, list_res['ok']
    assert list_res['items'].all? { |item| item['entity_path'] == item['path'] }

    one_res = PulginNamer::Core::EcosystemBridge.tool_inspect_object(@model, { 'entity_path' => '101' })
    assert_equal true, one_res['ok']
    assert_equal '101', one_res['entity_path']
    assert_equal '101', one_res['path']

    clear_res = PulginNamer::Core::EcosystemBridge.tool_focus_object(@model, { 'clear' => true })
    assert_equal({ 'ok' => true, 'cleared' => true }, clear_res)

    ab_list = PulginNamer::Core::EcosystemBridge.tool_switch_ab_option(@model, {})
    assert_equal true, ab_list['ok']
    assert_equal 1, ab_list['options'].length

    @model.selection.add(@g1)
    err = assert_raises(StandardError) do
      PulginNamer::Core::EcosystemBridge.tool_isolate_objects(@model, { 'entity_paths' => ['99999'] })
    end
    assert_match(/not_found/, err.message)

    PulginNamer.instance_variable_set(:@thickness_heatmap, false)
    hm_res = PulginNamer::Core::EcosystemBridge.tool_toggle_thickness_heatmap(@model, { 'enabled' => nil })
    assert_equal true, hm_res['thickness_heatmap_active']

    PulginNamer.instance_variable_set(:@hover_card_enabled, true)
    hc_res = PulginNamer::Core::EcosystemBridge.tool_toggle_hover_card(@model, { 'enabled' => nil })
    assert_equal false, hc_res['hover_card_enabled']
    PulginNamer.instance_variable_set(:@hover_card_enabled, true)

    calls = 0
    orig_handler = PulginNamer.method(:handle_external_model_change)
    PulginNamer.define_singleton_method(:handle_external_model_change) { calls += 1 }
    PulginNamer::Core::EcosystemBridge.tool_rename_sequence(@model, { 'entity_path' => '101', 'name' => 'Panel_01' })
    PulginNamer::Core::EcosystemBridge.tool_set_visibility(@model, { 'entity_path' => '101', 'state' => 'ghost' })
    assert_equal 0, calls
  ensure
    PulginNamer.define_singleton_method(:handle_external_model_change, orig_handler) if orig_handler
  end

  def test_selection_sync_clear_focus_and_hot_reload
    Sketchup.active_model = @model
    PulginNamer.attach_model_observers(@model)

    parent = Sketchup::Group.new(@model, name: 'Kabinet', pid: 801)
    child = Sketchup::Group.new(@model, name: 'Pintu', pid: 802)
    edge = Sketchup::Edge.new(@model)
    parent.entities << child << edge
    @model.entities << parent

    @model.selection.add(@g1)
    assert_equal ['101'], PulginNamer.current_selected_paths(@model)

    @model.active_path = [parent]
    @model.selection.clear
    @model.selection.add(child)
    assert_equal ['801.802'], PulginNamer.current_selected_paths(@model)

    # Fallback to active_path when only loose geometry is selected inside an edited group
    @model.selection.clear
    @model.selection.add(edge)
    assert_equal ['801'], PulginNamer.current_selected_paths(@model)

    @model.selection.clear
    assert_equal [], PulginNamer.current_selected_paths(@model)
    @model.active_path = nil

    # SelectionObserver & ModelObserver debounce -> setSelection
    PulginNamer.shutdown_callout_ui
    UI.flush_timers!
    dlg = UI::HtmlDialog.new
    dlg.show
    PulginNamer.instance_variable_set(:@dialog, dlg)

    sel_obs = @model.selection.observers.find { |o| o.is_a?(PulginNamer::SelectionObserver) }
    mod_obs = @model.observers.find { |o| o.is_a?(PulginNamer::ModelObserver) }
    refute_nil sel_obs
    refute_nil mod_obs

    @model.selection.add(@g1)
    assert_equal 1, UI.pending_timer_count
    UI.flush_timers!
    assert dlg.executed_scripts.any? { |s| s.include?('setSelection({"paths":["101"]})') }

    dlg.executed_scripts.clear
    @model.selection.clear
    @model.selection.add(edge)
    @model.active_path = [parent]
    mod_obs.onActivePathChanged(@model)
    UI.flush_timers!
    assert dlg.executed_scripts.any? { |s| s.include?('setSelection({"paths":["801"]})') }
    @model.active_path = nil

    # @syncing_selection guard prevents panel -> SketchUp bounce-back scroll
    dlg.executed_scripts.clear
    PulginNamer.send(:select_paths_in_viewport, @model, ['101'])
    assert_equal ['101'], PulginNamer.current_selected_paths(@model)
    assert_equal 0, UI.pending_timer_count

    # Switching models detaches selection observer from old model
    model2 = Sketchup::Model.new('Model Kedua')
    Sketchup.active_model = model2
    PulginNamer.attach_model_observers(model2)
    assert_empty @model.selection.observers
    assert_equal 1, model2.selection.observers.length

    # clear_focus_callout invalidates active_model even when @panel_model is nil
    PulginNamer.instance_variable_set(:@panel_model, nil)
    PulginNamer.ensure_overlay(model2)
    before_inv = model2.active_view.invalidate_count
    PulginNamer.clear_focus_callout
    assert_operator model2.active_view.invalidate_count, :>, before_inv

    # Hot-reload re-attaches observers and reloads visible dialog via set_file
    PulginNamer.handle_hot_reload
    assert_equal 1, dlg.loaded_files.length
    assert_match(/eye_panel\.html\z/, dlg.loaded_files.first)

    # Reloading src/pulgin_namer.rb preserves single extension registration and emits no constant warnings
    ext_count_before = Sketchup.registered_extensions.length
    prev_verbose = $VERBOSE
    $VERBOSE = true
    warnings = []
    Warning.stub(:warn, ->(msg) { warnings << msg }) do
      load File.expand_path('../src/pulgin_namer.rb', __dir__)
    end
    $VERBOSE = prev_verbose
    assert_equal ext_count_before, Sketchup.registered_extensions.length
    assert_empty warnings
  ensure
    PulginNamer.shutdown_callout_ui
    PulginNamer.instance_variable_set(:@dialog, nil)
    PulginNamer.instance_variable_set(:@panel_model, nil)
    Sketchup.active_model = nil
    UI.flush_timers!
  end
end
