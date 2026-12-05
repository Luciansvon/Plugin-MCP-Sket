# frozen_string_literal: true

require 'json'
require 'minitest/autorun'
require 'tmpdir'

module Sketchup
  class << self
    attr_accessor :active_model, :registered, :app_observers, :register_count

    def version; '27.0'; end

    def register_extension(extension, enabled)
      @register_count = (@register_count || 0) + 1
      @registered = [extension, enabled]
    end

    def add_observer(observer)
      @app_observers ||= []
      @app_observers << observer unless @app_observers.include?(observer)
      true
    end

    def remove_observer(observer)
      @app_observers ||= []
      @app_observers.delete(observer)
      true
    end
  end
  ModelObserver = Class.new
  SelectionObserver = Class.new
  AppObserver = Class.new
  Face = Struct.new(:bounds, :normal, :area, :material, :back_material)
  ComponentInstance = Struct.new(:definition, :persistent_id, :name, :transformation, :layer, :material) do
    def valid?; true; end
    def hidden?; false; end

    def get_attribute(_dictionary, key)
      { 'edge_left' => 1, 'edge_right' => 1, 'grain' => 'y' }[key]
    end
  end
  Group = Class.new(ComponentInstance)
end

class SketchupExtension
  attr_accessor :version, :creator, :description
  attr_reader :name, :file

  def initialize(name, file)
    @name = name
    @file = file
  end
end

def file_loaded?(path)
  (@stub_loaded_files ||= []).include?(path)
end

def file_loaded(path)
  (@stub_loaded_files ||= []) << path
end

$LOADED_FEATURES.concat(%w[sketchup.rb extensions.rb])

module UI
  class << self
    attr_accessor :dialog, :menu_action, :export_path, :timers

    def menu(_name); self; end

    def add_item(item, &action)
      @menu_action = item.is_a?(Command) ? item.action : action
    end

    def savepanel(*); export_path; end

    def start_timer(_seconds, _repeat, &block)
      @timers ||= {}
      id = (@next_timer_id = (@next_timer_id || 0) + 1)
      @timers[id] = block
      id
    end

    def stop_timer(id)
      @timers&.delete(id)
    end

    def flush_timers!
      pending = (@timers || {}).dup
      @timers&.clear
      pending.each_value(&:call)
    end
  end

  class Command
    attr_accessor :tooltip, :small_icon, :large_icon
    attr_reader :label, :action

    def initialize(label, &action)
      @label = label
      @action = action
    end
  end

  class Toolbar
    def initialize(_name); @items = []; end
    def add_item(item); @items << item; end
    def get_last_state; 0; end
    def show; true; end
    def restore; true; end
  end

  class HtmlDialog
    STYLE_DIALOG = 0
    attr_reader :sent, :file_loads

    def initialize(**_options)
      @sent = []
      @file_loads = 0
      UI.dialog = self
    end

    def set_file(path)
      raise "Missing packaged panel at #{path}" unless File.file?(path)

      @file_loads += 1
    end

    def add_action_callback(_name, &listener); @listener = listener; end
    def set_on_closed(&listener); @closed = listener; end
    def show; @visible = true; end
    def visible?; @visible; end
    def execute_script(script); @sent << script; end

    def send_request(action, data = {})
      @listener.call(nil, JSON.generate({ 'id' => 10, 'action' => action, 'data' => data }))
      JSON.parse(@sent.last.delete_prefix('window.bomHost.reply(').delete_suffix(')'))
    end

    def close
      @visible = false
      @closed.call
    end
  end
end

TB_NEVER_SHOWN = 0
TB_VISIBLE = 1

class BomTestModel
  Definition = Struct.new(:name, :entities, :bounds)
  Material = Struct.new(:display_name)
  Point = Struct.new(:x, :y, :z)
  Box = Struct.new(:width, :height, :depth, :min, :max) do
    def valid?; true; end
  end

  class SelectionStub < Array
    attr_reader :observers

    def initialize(*args)
      super
      @observers = []
    end

    def valid?; true; end

    def add(*items)
      concat(items.flatten)
    end

    def add_observer(observer)
      @observers << observer unless @observers.include?(observer)
      true
    end

    def remove_observer(observer)
      @observers.delete(observer)
      true
    end
  end

  class ViewStub
    attr_reader :zoomed, :invalidated

    def initialize
      @zoomed = []
      @invalidated = 0
    end

    def zoom(targets)
      @zoomed << targets
      true
    end

    def invalidate
      @invalidated += 1
    end
  end

  attr_reader :entities, :selection, :observers, :commits
  attr_accessor :profile, :active_view, :active_entities, :active_path

  def valid?; true; end

  def initialize
    @observers = []
    @commits = 0
    w, h, d = [600, 720, 18].map { |size| size / 25.4 }
    box = Box.new(w, h, d, Point.new(0, 0, 0), Point.new(w, h, d))
    face_bounds = Box.new(w, h, 0, Point.new(0, 0, d), Point.new(w, h, d))
    face = Sketchup::Face.new(face_bounds, Point.new(0, 0, 1), w * h, nil, nil)
    definition = Definition.new('Panel kayu', [face], box)
    transform = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    panel = Sketchup::Group.new(definition, 15, 'Panel samping', transform, nil, Material.new('Multipleks'))
    @entities = [panel]
    @active_entities = @entities
    @selection = SelectionStub.new([panel])
    @active_view = nil
  end

  def title; 'Kabinet uji'; end
  def get_attribute(*); @profile; end
  def start_operation(*); true; end
  def abort_operation; true; end
  def add_observer(observer); @observers << observer; end
  def remove_observer(observer); @observers.delete(observer); end

  def set_attribute(_dictionary, _key, value)
    @profile = value
  end

  def commit_operation
    @commits += 1
    @observers.each { |observer| observer.onTransactionCommit(self) }
    true
  end
end

source = ENV.fetch('BIMA_BOM_INSTALL_ROOT', File.expand_path('../src', __dir__))
hub = File.expand_path('../../../extension/luciansvon_sketchup_mcp', __dir__)
load File.join(source, 'bima_furniture_bom.rb')
load File.join(source, Sketchup.registered.first.file + '.rb')
hub_present = File.file?(File.join(hub, 'registry.rb'))
if hub_present
  require File.join(hub, 'registry')
  require File.join(hub, 'commands')
end

class HostIntegrationTest < Minitest::Test
  def setup
    Sketchup.active_model = BomTestModel.new
  end

  def teardown
    UI.dialog.close if UI.dialog&.visible?
  end

  def test_loader_and_panel_use_packaged_assets
    extension, enabled = Sketchup.registered
    assert_equal ['BOM Workshop', '0.2.1', true], [extension.name, extension.version, enabled]
    UI.menu_action.call
    assert UI.dialog.visible?
    first = UI.dialog.send_request('scan', 'scope' => 'selection')
    assert_nil first.fetch('error')
    result = first.dig('result', 'report')
    part = result.fetch('parts').first
    assert_equal [600.0, 598.0], part.values_at('x', 'cut_x')
    focused = UI.dialog.send_request('focus', 'ids' => part.fetch('ids'))
    assert_nil focused.fetch('error')

    edited = UI.dialog.send_request('part', 'code' => part['code'], 'values' => { 'edges' => [2, 1, 0, 0] })
    assert_nil edited.fetch('error')
    assert_equal 597.0, edited.dig('result', 'report', 'parts', 0, 'cut_x')
    saved = UI.dialog.send_request('save')
    assert_equal false, saved.dig('result', 'dirty')
    model = Sketchup.active_model
    assert_equal 1, model.commits
    assert_equal [2, 1, 0, 0], BimaFurnitureBom::Profile.load(model).dig('overrides', '15', 'edges')
    Dir.mktmpdir do |folder|
      UI.export_path = File.join(folder, 'cutlist.csv')
      exported = UI.dialog.send_request('export', 'view' => 'cutlist')
      assert_nil exported.fetch('error')
      assert_includes File.read(UI.export_path, encoding: 'bom|utf-8'), '597'
    end

    UI.export_path = '   '
    cancelled = UI.dialog.send_request('export', 'view' => 'cutlist')
    assert_nil cancelled.fetch('error')
    assert_includes cancelled.dig('result', 'message'), 'dibatalkan'

    model.profile = nil
    model.observers.each { |observer| observer.onTransactionUndo(model) }
    assert_equal 'window.bomHost.stale()', UI.dialog.sent.last
    denied = UI.dialog.send_request('export', 'view' => 'cutlist')
    assert_includes denied.fetch('error'), 'Pindai ulang'
    refreshed = UI.dialog.send_request('scan', 'scope' => 'model')
    assert_equal 598.0, refreshed.dig('result', 'report', 'parts', 0, 'cut_x')

    target = ENV['BIMA_BOM_UI_FIXTURE_PATH']
    if target
      File.write(target, JSON.generate({
        'initial' => result,
        'edited' => edited.dig('result', 'report'),
        'costed' => BimaFurnitureBom::Calculator.calculate(
          BimaFurnitureBom::Scanner.scan(model),
          { 'prices' => { 'panel:Multipleks:18' => 285000, 'edge:1' => 3500 }, 'rates' => { 'cut' => 6500 } }
        )
      }), encoding: 'UTF-8')
    end
  end

  def test_mcp_lists_and_calls_bom_in_read_only_mode_in_both_load_orders
    skip 'Hub v0.6.0 tidak tersedia di folder saudara' unless defined?(Luciansvon::SketchUpMcp::Registry)

    registry = Luciansvon::SketchUpMcp::Registry
    commands = Luciansvon::SketchUpMcp::Commands.new
    commands.read_only = true
    model_id = commands.call('get_model_info', {}).fetch('model_id')
    request = { 'model_id' => model_id, 'plugin_id' => 'bima_bom',
                'tool_name' => 'scan_bom', 'arguments' => { 'scope' => 'selection' } }
    2.times do |order|
      if order == 1
        registry.reset!
        BimaFurnitureBom::EcosystemBridge.instance_variable_set(:@registered, false)
        BimaFurnitureBom::EcosystemBridge.register!
        assert_empty $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE
      end
      plugins = commands.call('list_ecosystem_plugins', { 'model_id' => model_id }).fetch('plugins')
      spec = plugins.find { |plugin| plugin['id'] == 'bima_bom' }
      scan_tool = spec.fetch('tools').find { |t| t['name'] == 'scan_bom' }
      update_tool = spec.fetch('tools').find { |t| t['name'] == 'update_settings' }
      assert_equal false, scan_tool.fetch('writes_model')
      assert update_tool.fetch('parameters').key?('scope')
      result = commands.call('call_plugin_tool', request).fetch('result')
      assert_equal true, result.fetch('ok')
      assert_equal 598.0, result.dig('parts', 0, 'cut_x')
      assert_equal 0, Sketchup.active_model.commits
    end
    commands.read_only = false
    updated = commands.call(
      'call_plugin_tool',
      {
        'model_id' => model_id,
        'plugin_id' => 'bima_bom',
        'tool_name' => 'update_settings',
        'arguments' => { 'margin_pct' => 20, 'extra_cost' => 50_000 }
      }
    ).fetch('result')
    assert_equal true, updated.fetch('ok')
    assert_equal 20.0, updated.dig('costs', 'margin_pct')
    assert_equal 50_000, updated.dig('costs', 'extra_cost')

    assert_raises(Luciansvon::SketchUpMcp::CommandError) do
      commands.call(
        'call_plugin_tool',
        {
          'model_id' => model_id,
          'plugin_id' => 'bima_bom',
          'tool_name' => 'update_settings',
          'arguments' => { 'prices' => 'bukan_hash' }
        }
      )
    end
    assert_raises(Luciansvon::SketchUpMcp::CommandError) do
      commands.call('call_plugin_tool', request.merge('arguments' => { 'scope' => 'bad' }))
    end
  end

  def test_loader_reload_selection_sync_and_focus_fallbacks
    source = File.expand_path('../src', __dir__)
    before_count = Sketchup.register_count
    load File.join(source, 'bima_furniture_bom.rb')
    assert_equal before_count, Sketchup.register_count

    model = Sketchup.active_model
    model.active_view = BomTestModel::ViewStub.new
    UI.menu_action.call
    initial_loads = UI.dialog.file_loads
    first = UI.dialog.send_request('scan', 'scope' => 'model')
    assert_nil first.fetch('error')

    assert_equal 1, model.observers.length
    assert_equal 1, model.selection.observers.length

    # Simulate SketchUp selection change in model scope -> highlights part in panel without marking stale
    sent_before = UI.dialog.sent.length
    model.selection.observers.first.onSelectionBulkChange(model.selection)
    UI.flush_timers!
    new_scripts = UI.dialog.sent[sent_before..]
    assert new_scripts.any? { |s| s.include?('window.bomHost.setSelection(') && s.include?('"15"') }
    refute new_scripts.any? { |s| s == 'window.bomHost.stale()' }

    # Switch to selection scope and simulate selection change -> highlights and marks stale
    UI.dialog.send_request('scan', 'scope' => 'selection')
    sent_before = UI.dialog.sent.length
    model.selection.observers.first.onSelectionBulkChange(model.selection)
    UI.flush_timers!
    new_scripts = UI.dialog.sent[sent_before..]
    assert new_scripts.any? { |s| s == 'window.bomHost.stale()' }

    # Re-scan in selection scope, focus_part should NOT mark panel stale even if SelectionObserver fires
    UI.dialog.send_request('scan', 'scope' => 'selection')
    sent_before = UI.dialog.sent.length
    focused_sel = UI.dialog.send_request('focus', 'ids' => ['15'])
    assert_nil focused_sel.fetch('error')
    model.selection.observers.first.onSelectionBulkChange(model.selection)
    UI.flush_timers!
    refute UI.dialog.sent[sent_before..].any? { |s| s == 'window.bomHost.stale()' }

    # Re-scan and test reload! via panel / ecosystem bridge
    UI.dialog.send_request('scan', 'scope' => 'model')
    panel = BimaFurnitureBom.instance_variable_get(:@panel)
    panel.reload!
    assert_equal initial_loads + 1, UI.dialog.file_loads
    assert_equal 1, model.observers.length
    assert_equal 1, model.selection.observers.length

    # Focus with fallback to active_view.zoom when PulginNamer returns { ok: false }
    Object.const_set(:PulginNamer, Module.new do
      def self.focus_model_path(_model, _path)
        { ok: false, error: 'empty_geometry', message: 'Kosong' }
      end
    end)
    begin
      zoomed_before = model.active_view.zoomed.length
      focused = UI.dialog.send_request('focus', 'ids' => ['15'])
      assert_nil focused.fetch('error')
      assert_equal zoomed_before + 1, model.active_view.zoomed.length
    ensure
      Object.send(:remove_const, :PulginNamer)
    end

    # Focus with empty active_entities returns honest error
    model.active_entities = []
    denied = UI.dialog.send_request('focus', 'ids' => ['15'])
    assert_includes denied.fetch('error'), 'konteks edit aktif'
  end
end
