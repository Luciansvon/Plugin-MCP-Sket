# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'zlib'
require_relative '../../extension/luciansvon_sketchup_mcp/commands'

module Sketchup
  class << self
    attr_accessor :active_model, :undo_result, :next_new_model

    def version
      '23.0'
    end

    def undo
      active_model&.record_undo
      undo_result.nil? ? true : undo_result
    end

    def file_new
      created = next_new_model
      self.next_new_model = nil
      return false if created.equal?(false)

      @active_model = created
      true
    end
  end

  Bounds = Struct.new(:min, :max) do
    def valid?
      true
    end

    def center
      [
        (min[0] + max[0]) / 2.0,
        (min[1] + max[1]) / 2.0,
        (min[2] + max[2]) / 2.0
      ]
    end
  end

  Texture = Struct.new(:name, :size)
  Material = Struct.new(:name, :color, :alpha, :texture, :workflow, :roughness_texture, :roughness_enabled, :normal_texture, :normal_enabled, :normal_style, :ao_texture, :ao_enabled, :metallic_texture, :metalness_enabled) do
    def texture=(path)
      self[:texture] = path ? Texture.new(path, nil) : nil
    end
  end
  Color = Struct.new(:red, :green, :blue)

  class Selection
    attr_reader :items

    def initialize
      @items = []
    end

    def clear
      @items.clear
    end

    def add(item)
      @items << item unless @items.include?(item)
    end

    def include?(item)
      @items.include?(item)
    end

    def length
      @items.length
    end
  end

  class Group
    attr_reader :persistent_id, :material, :bounds
    attr_accessor :name, :reject_material, :locked, :before_material, :erased

    def initialize(id, name)
      @persistent_id = id
      @name = name
      @bounds = Bounds.new([0, 0, 0], [1, 2, 3])
      @erased = false
    end

    def locked?
      !!locked
    end

    def material=(material)
      before_material&.call
      raise 'material setter failed' if reject_material == :exception
      return false if reject_material

      @material = material
    end

    def copy
      clone_group = Group.new(@persistent_id + 100, @name)
      Sketchup.active_model.entities << clone_group
      clone_group
    end

    def erase!
      @erased = true
      Sketchup.active_model.entities.delete(self)
      true
    end
  end

  class ImageRep
    attr_reader :width, :height

    def load_file(path)
      @width, @height = File.binread(path, 8, 16).unpack('NN')
    end
  end
end

module Geom
  Point3d = Struct.new(:x, :y, :z) do
    def to_a
      [x, y, z]
    end
  end
  Vector3d = Struct.new(:x, :y, :z) do
    def initialize(coords = [0, 0, 0])
      if coords.is_a?(Array)
        super(coords[0], coords[1], coords[2])
      else
        super(coords, 0, 0)
      end
    end
  end

  module Transformation
    def self.new
      :identity
    end

    def self.translation(vector)
      [:translation, vector]
    end

    def self.rotation(pivot, axis, angle)
      [:rotation, pivot, axis, angle]
    end

    def self.scaling(pivot, sx, sy, sz)
      [:scaling, pivot, sx, sy, sz]
    end
  end
end

class CommandsTest < Minitest::Test
  MCP = Luciansvon::SketchUpMcp

  class Entities < Array
    undef_method :empty?
    attr_reader :transforms

    def initialize
      super
      @transforms = []
    end

    def transform_entities(transform, targets)
      @transforms << [transform, targets]
      true
    end

    def clear!
      clear
      true
    end
  end

  class DefinitionList
    attr_reader :loaded, :imported

    def initialize
      @loaded = []
      @imported = []
    end

    def load(path)
      @loaded << path
      :skp_def
    end

    def import(path, **_opts)
      @imported << path
      :imported_def
    end
  end

  class Model
    attr_reader :operations, :entities, :materials, :selection, :definitions
    attr_accessor :active_path, :active_view, :fail_commit, :export_handler, :path, :closed

    def initialize(title: 'Desk', path: '', previous_model: nil)
      @title = title
      @path = path
      @previous_model = previous_model
      @closed = false
      @operations = []
      @entities = Entities.new
      @materials = { 'Oak' => Sketchup::Material.new('Oak', Sketchup::Color.new(160, 100, 60), 1.0) }
      @materials.define_singleton_method(:add) do |name|
        self[name] = Sketchup::Material.new(name, Sketchup::Color.new(255, 255, 255), 1.0)
      end
      @selection = Sketchup::Selection.new
      @definitions = DefinitionList.new
    end

    def close(_ignore_changes = false)
      @closed = true
      Sketchup.active_model = @previous_model if @previous_model
      true
    end

    def export(path, **_opts)
      return false unless export_handler

      export_handler.call(path)
    end

    def title
      @title
    end

    def start_operation(name, disable_ui)
      @operations << [name, disable_ui]
      true
    end

    def commit_operation
      @operations << :commit
      !fail_commit
    end

    def abort_operation
      @operations << :abort
      true
    end

    def record_undo
      @operations << :undo
    end
  end

  def setup
    Sketchup.undo_result = true
    @model = Sketchup.active_model = Model.new
    @commands = MCP::Commands.new
    @id = @commands.call('get_model_info', {}).fetch('model_id')
    @group = Sketchup::Group.new(7, 'Seat')
    @model.entities << @group
  end

  def test_model_token_is_stable_and_invalidated_when_document_changes
    info = @commands.call('get_model_info', {})
    assert_match(/\A[0-9a-f]{32}\z/, @id)
    assert_equal [@id, 'Desk', '23.0', 'mm', false, false],
                 info.values_at('model_id', 'title', 'sketchup_version', 'units', 'editing_group', 'read_only')
    Sketchup.active_model = Model.new
    assert_error('model_changed', 'list_groups')
    refute_equal @id, @commands.call('get_model_info', {}).fetch('model_id')
  end

  def test_model_token_is_invalidated_when_no_model_is_open
    Sketchup.active_model = nil
    assert_error('no_active_model', 'list_groups')
    Sketchup.active_model = @model
    assert_error('model_changed', 'list_groups')
  end

  def test_read_only_mode_blocks_writes_and_allows_reads
    @commands.read_only = true
    assert @commands.call('get_model_info', {}).fetch('read_only')
    assert_equal 1, call('list_groups').fetch('groups').length
    assert_error('read_only_mode', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    assert_error('read_only_mode', 'delete_group', 'group_id' => '7')
    assert_empty @model.operations
  end

  def test_active_edit_context_and_locked_groups_stop_mutations
    @model.active_path = [@group]
    assert @commands.call('get_model_info', {}).fetch('editing_group')
    assert_error('editing_group', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    @model.active_path = nil
    @group.locked = true
    assert_error('group_locked', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    assert_error('not_found', 'apply_material', 'group_id' => '17', 'material_name' => 'Oak')
    assert_empty @model.operations
  end

  def test_only_top_level_groups_return_paginated_bounds_in_mm
    @model.entities.concat([Object.new, Sketchup::Group.new(8, 'Base')])
    result = call('list_groups', 'limit' => 1)
    assert_equal 1, result.fetch('next_offset')
    assert_equal ['7', 'Seat', nil], result.fetch('groups').first.values_at('id', 'name', 'material')
    assert_in_delta 76.2, result.fetch('groups').first.fetch('bounds_mm').fetch('max').last, 0.0001
    assert_nil call('list_groups', 'offset' => 1).fetch('next_offset')
    assert_empty call('list_groups', 'offset' => 10**50).fetch('groups')
  end

  def test_validation_leaves_model_untouched
    assert_error('invalid_arguments', 'create_box', 'name' => 'Seat', 'width_mm' => Float::NAN,
                 'depth_mm' => 200, 'height_mm' => 20)
    assert_error('invalid_arguments', 'create_polygon', 'name' => 'Collinear',
                 'points_mm' => [[0, 0], [10, 0], [20, 0]], 'height_mm' => 10)
    assert_error('invalid_arguments', 'set_camera', 'view' => 'bottom')
    assert_error('invalid_arguments', 'render_view', 'filename' => 'seat.png')
    assert_error('invalid_arguments', 'render_view', 'transparent' => 'true')
    assert_error('already_exists', 'create_material', 'name' => 'Oak', 'color_hex' => '#996633')
    assert_empty @model.operations
  end

  def test_new_group_and_material_and_selection_commands
    materials = call('list_materials')
    assert_equal [{ 'name' => 'Oak', 'color_hex' => '#A0643C', 'opacity' => 1.0 }], materials.fetch('materials')

    renamed = call('rename_group', 'group_id' => '7', 'name' => 'Top')
    assert_equal 'Top', renamed.fetch('name')

    selected = call('select_group', 'group_id' => '7')
    assert_equal '7', selected.fetch('id')
    assert_equal 1, call('get_selection').fetch('total_selected')

    rotated = call('rotate_group', 'group_id' => '7', 'axis' => 'z', 'angle_deg' => 90)
    assert_equal '7', rotated.fetch('id')
    scaled = call('scale_group', 'group_id' => '7', 'factors' => [1.0, 2.0, 1.0])
    assert_equal '7', scaled.fetch('id')

    dupes = call('duplicate_group', 'group_id' => '7', 'delta_mm' => [50, 0, 0], 'count' => 2, 'name_prefix' => 'Leg')
    assert_equal ['Leg 1', 'Leg 2'], dupes.fetch('groups').map { |item| item.fetch('name') }

    deleted = call('delete_group', 'group_id' => '7')
    assert_equal({ 'id' => '7', 'deleted' => true }, deleted)
    assert @group.erased

    undone = call('undo')
    assert_equal({ 'model_id' => @id, 'undone' => true }, undone)
  end

  def test_import_asset_and_textured_material
    Dir.mktmpdir do |directory|
      glb = File.join(directory, 'lamp.glb')
      skp = File.join(directory, 'chair.skp')
      diff = File.join(directory, 'oak_diff.jpg')
      rough = File.join(directory, 'oak_rough.jpg')
      File.binwrite(glb, 'glTFmock')
      File.binwrite(skp, 'SKPmock')
      File.binwrite(diff, 'JPGmock')
      File.binwrite(rough, 'JPGmock')

      @model.entities.define_singleton_method(:add_group) do
        group = Sketchup::Group.new(90, 'Tmp')
        group.define_singleton_method(:entities) do
          holder = Object.new
          holder.define_singleton_method(:add_instance) { |_d, _t| :inst }
          holder
        end
        self << group
        group
      end

      imported = call('import_asset', 'file_path' => glb, 'name' => 'Lampu', 'origin_mm' => [100, 0, 50], 'target_height_mm' => 500, 'rotation_z_deg' => 90)
      assert_equal 'Lampu', imported.fetch('name')
      assert_equal [File.realpath(glb)], @model.definitions.imported

      call('import_asset', 'file_path' => skp, 'name' => 'Kursi')
      assert_equal [File.realpath(skp)], @model.definitions.loaded

      tex = call('create_textured_material', 'name' => 'OakPBR', 'diffuse_path' => diff, 'roughness_path' => rough, 'width_mm' => 800, 'height_mm' => 800)
      assert_equal ['OakPBR', true, true], tex.values_at('name', 'textured', 'pbr')

      assert_error('already_exists', 'create_textured_material', 'name' => 'OakPBR', 'diffuse_path' => diff)
      overwritten = call('create_textured_material', 'name' => 'OakPBR', 'diffuse_path' => diff, 'overwrite' => true)
      assert_equal ['OakPBR', true], overwritten.values_at('name', 'textured')

      assert_error('file_not_found', 'import_asset', 'file_path' => File.join(directory, 'missing.glb'), 'name' => 'X')
      assert_error('unsupported_format', 'import_asset', 'file_path' => diff, 'name' => 'X')

      @model.export_handler = lambda do |path|
        File.binwrite(path, 'USDZmock')
        true
      end
      exported = @commands.call('export_model', { 'model_id' => @id, 'format' => 'usdz' }, render_directory: directory)
      assert_equal 'usdz', exported.fetch('format')
      assert_equal 8, exported.fetch('bytes')

      stream_png = File.join(directory, 'draft.png')
      File.binwrite(stream_png, png(128, 128))
      preview_ack = @commands.call(
        'push_render_preview',
        { 'model_id' => @id, 'stage' => 'rendering', 'progress' => 35, 'label' => 'Sudut 1', 'path' => stream_png },
        render_directory: directory
      )
      assert_equal true, preview_ack.fetch('shown')
      assert_equal 35, preview_ack.fetch('progress')
    end
  end

  def test_run_batch_runs_in_single_undo_operation_and_resolves_step_references
    @model.operations.clear
    batch = call(
      'run_batch',
      'name' => 'Batch Paint',
      'steps' => [
        { 'command' => 'duplicate_group', 'arguments' => { 'group_id' => '7', 'name_prefix' => 'Copy' } },
        { 'command' => 'rename_group', 'arguments' => { 'group_id' => '7', 'name' => 'Renamed' } },
        { 'command' => 'apply_material', 'arguments' => { 'group_id' => '7', 'material_name' => 'Oak' } }
      ]
    )
    assert_equal 3, batch.fetch('results').length
    assert_equal 'Oak', batch.fetch('results').last.fetch('material')
    assert_equal [['Batch Paint', true], :commit], @model.operations
  end

  def test_material_assignment_commits_one_undo_operation
    result = call('apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    assert_equal 'Oak', result.fetch('material')
    assert_equal [['MCP Apply Material', true], :commit], @model.operations
  end

  def test_failed_api_or_commit_aborts_the_operation
    @group.reject_material = true
    assert_error('operation_failed', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    assert_equal [['MCP Apply Material', true], :abort], @model.operations

    @model.operations.clear
    @group.reject_material = false
    @model.fail_commit = true
    assert_error('operation_failed', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    assert_equal [['MCP Apply Material', true], :commit, :abort], @model.operations

    @model.operations.clear
    @model.fail_commit = false
    @group.reject_material = :exception
    _, output = capture_io do
      assert_error('operation_failed', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    end
    assert_includes output, 'material setter failed'
    assert_equal [['MCP Apply Material', true], :abort], @model.operations
  end

  def test_reentrant_call_cannot_start_another_model_operation
    @group.before_material = lambda do
      assert_error('command_busy', 'apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    end
    call('apply_material', 'group_id' => '7', 'material_name' => 'Oak')
    assert_equal [['MCP Apply Material', true], :commit], @model.operations
  end

  def test_render_creates_distinct_pngs_prunes_old_files_and_cleans_failed_dimensions
    @model.active_view = Object.new
    test_case = self
    override_size = nil
    @model.active_view.define_singleton_method(:write_image) do |filename:, width:, height:, **|
      File.binwrite(filename, test_case.png(*(override_size || [width, height])))
      true
    end
    Dir.mktmpdir do |directory|
      arguments = { 'model_id' => @id, 'width_px' => 128, 'height_px' => 256 }
      first = @commands.call('render_view', arguments, render_directory: directory)
      second = @commands.call('render_view', arguments, render_directory: directory)
      assert_equal [128, 256], first.values_at('width_px', 'height_px')
      assert_equal File.realpath(directory), File.dirname(first.fetch('path'))
      refute_equal first.fetch('path'), second.fetch('path')
      assert_equal png(128, 256), File.binread(first.fetch('path'))

      21.times do
        @commands.call('render_view', arguments, render_directory: directory)
      end
      assert_equal 20, Dir.children(directory).length

      override_size = [128, 128]
      error = assert_raises(MCP::CommandError) do
        @commands.call('render_view', arguments, render_directory: directory)
      end
      assert_equal 'operation_failed', error.code
      assert_equal 20, Dir.children(directory).length
    end
  end

  def test_select_groups_selects_multiple_groups_and_clears_when_empty
    second = Sketchup::Group.new(8, 'Leg')
    @model.entities << second

    selected = call('select_groups', 'group_ids' => %w[7 8])
    assert_equal 2, selected.fetch('total_selected')
    assert_equal %w[7 8], selected.fetch('groups').map { |item| item.fetch('id') }
    assert_equal [@group, second], @model.selection.items

    cleared = call('select_groups', 'group_ids' => [])
    assert_equal 0, cleared.fetch('total_selected')
    assert_empty @model.selection.items
  end

  def test_new_model_and_close_model_sandbox_lifecycle_and_safety_guards
    @model.path = 'C:/work/produk-TA.skp'
    assert_error('protected_model', 'close_model', 'ignore_changes' => true)

    @model.path = ''
    assert_error('protected_model', 'close_model', 'ignore_changes' => true)

    @model.path = 'C:/work/produk-TA.skp'
    sandbox = Model.new(title: '', path: '', previous_model: @model)
    sandbox.entities << Sketchup::Group.new(99, 'ScaleFigure')
    Sketchup.next_new_model = sandbox

    opened = call('new_model', 'clear_template' => true)
    assert_equal true, opened.fetch('created')
    assert_equal 1, opened.fetch('cleared_entities')
    assert_equal 0, sandbox.entities.length
    sandbox_id = opened.fetch('model_id')
    refute_equal @id, sandbox_id

    @commands.reset_model(sandbox)
    assert_equal sandbox_id, @commands.call('get_model_info', {}).fetch('model_id')

    closed = @commands.call('close_model', { 'model_id' => sandbox_id, 'ignore_changes' => true })
    assert_equal true, closed.fetch('closed')
    assert_equal true, sandbox.closed
    assert_same @model, Sketchup.active_model
    assert_equal 'Desk', closed.fetch('active_title')
    refute_equal sandbox_id, closed.fetch('active_model_id')
  ensure
    Sketchup.next_new_model = nil
  end

  def test_open_plugin_panel_delegates_to_registry
    require_relative '../../extension/luciansvon_sketchup_mcp/registry'
    opened = false
    MCP::Registry.register(
      id: 'palette_craft_su',
      name: 'plugin-palleteGen',
      version: '1.0.0',
      description: 'Test',
      open_panel: -> { opened = true },
      tools: []
    )
    res = call('open_plugin_panel', 'plugin_id' => 'palette_craft_su')
    assert_equal true, res.fetch('opened')
    assert_equal 'palette_craft_su', res.fetch('plugin_id')
    assert opened
  ensure
    MCP::Registry.reset! if defined?(MCP::Registry)
  end

  def png(width, height)
    header = [width, height, 8, 2, 0, 0, 0].pack('NNCCCCC')
    scanline = "\0" * (width * 3 + 1)
    MCP::Commands::PNG_SIGNATURE + png_chunk('IHDR', header) +
      png_chunk('IDAT', Zlib.deflate(scanline * height)) + png_chunk('IEND', '')
  end

  private

  def call(command, arguments = {})
    @commands.call(command, arguments.merge('model_id' => @id))
  end

  def assert_error(code, command, arguments = {})
    error = assert_raises(MCP::CommandError) { call(command, arguments) }
    assert_equal code, error.code
  end

  def png_chunk(type, data)
    payload = type + data
    [data.bytesize].pack('N') + payload + [Zlib.crc32(payload)].pack('N')
  end
end
