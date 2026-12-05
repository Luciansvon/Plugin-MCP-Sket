# frozen_string_literal: true

require 'minitest/autorun'
require 'json'

module Sketchup
  class ModelObserver; end

  class << self
    attr_accessor :active_model
    attr_reader :extensions

    def register_extension(extension, enabled)
      (@extensions ||= []) << [extension, enabled]
    end

    def set_status_text(_value); end

    def read_default(_section, _key, default)
      default
    end
  end
end

class SketchupExtension
  attr_accessor :creator, :description, :version

  def initialize(name, entry)
    @name = name
    @entry = entry
  end
end

module UI
  class << self
    def menu(_name)
      @menu ||= Toolbar.new('Extensions')
    end
  end

  class Command
    attr_accessor :tooltip, :status_bar_text, :small_icon, :large_icon

    def initialize(_name); end
  end

  class Toolbar
    attr_reader :items

    def initialize(_name)
      @items = []
    end

    def add_item(command)
      @items << command
    end

    def get_last_state
      TB_NEVER_SHOWN
    end

    def show; end
  end

  class HtmlDialog
    STYLE_DIALOG = 0
    attr_reader :callbacks, :scripts, :file, :loads

    class << self
      attr_accessor :last
    end

    def initialize(**_options)
      @callbacks = {}
      @scripts = []
      @loads = 0
      self.class.last = self
    end

    def add_action_callback(name, &block)
      @callbacks[name] = block
    end

    def set_on_closed(&block)
      @on_closed = block
    end

    def set_file(path)
      @file = path
      @loads += 1
    end

    def show
      @visible = true
    end

    def bring_to_front; end

    def visible?
      @visible
    end

    def execute_script(script)
      @scripts << script
    end

    def close
      @visible = false
      @on_closed.call
    end

    def action(name, *arguments)
      @callbacks.fetch(name).call(nil, *arguments)
    end

    def state
      JSON.parse(@scripts.last.delete_prefix('window.joineryStudio.render(').delete_suffix(');'))
    end
  end
end

TB_NEVER_SHOWN = -1
TB_VISIBLE = 1
$LOADED_FEATURES.push('sketchup.rb', 'extensions.rb')

def file_loaded?(path)
  (@loaded_extension_paths ||= []).include?(path)
end

def file_loaded(path)
  (@loaded_extension_paths ||= []) << path
end

require_relative '../src/joinery_studio'
require_relative '../src/joinery_studio/main'

class ExtensionTest < Minitest::Test
  class View
    def invalidate; end
  end

  class Model
    attr_reader :active_view, :tool

    def initialize
      @active_view = View.new
    end

    def valid?
      true
    end

    def active_path
      nil
    end

    def attribute_dictionary(_key)
      nil
    end

    def options
      { 'UnitsOptions' => { 'LengthUnit' => 2 } }
    end

    def add_observer(_observer); end

    def remove_observer(_observer); end

    def select_tool(tool)
      @tool&.deactivate(@active_view)
      @tool = tool
      tool&.activate
    end
  end

  def setup
    Sketchup.active_model = Model.new
  end

  def teardown
    dialog = UI::HtmlDialog.last
    dialog.close if dialog&.visible?
    Sketchup.active_model = nil
  end

  def test_loader_reload_keeps_one_registered_command_and_read_only_tool
    source_dir = File.expand_path('../src', __dir__)
    load File.join(source_dir, 'joinery_studio.rb')
    load File.join(source_dir, 'joinery_studio', 'main.rb')

    assert_equal 1, Sketchup.extensions.size
    assert_equal Bima::JoineryStudio::VERSION, Sketchup.extensions[0][0].version
    assert_equal true, Sketchup.extensions[0][1]
    assert_equal 1, UI.menu('Extensions').items.size
    registrations = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.select { |spec| spec[:id] == 'joinery_studio' }
    assert_equal 1, registrations.size
    tools = registrations[0][:tools].to_h { |tool| [tool.fetch(:name), tool] }
    assert_equal false, tools.fetch('analyze_selection')[:writes_model]
    assert_equal true, tools.fetch('analyze_selection')[:allow_in_edit_mode]
    assert_equal true, tools.fetch('apply_joint')[:writes_model]
    assert_equal true, tools.fetch('apply_joint')[:auto_undo]
  end

  def test_panel_callbacks_activate_tool_publish_state_and_close_cleanly
    dialog = open_panel
    assert_equal 'idle', dialog.state.fetch('phase')
    assert File.file?(dialog.file)

    dialog.action('set_gap_tolerance_mm', 0.5)
    assert_equal 0.5, dialog.state.fetch('tolerance_mm')
    dialog.action('start_pick')
    assert Sketchup.active_model.tool.active?
    assert_equal 'pick_host', dialog.state.fetch('phase')
    assert_equal 0.5, dialog.state.fetch('tolerance_mm')

    dialog.action('set_gap_tolerance_mm', 1.1)
    assert_equal 'unsupported', dialog.state.fetch('status')
    assert_equal 0.5, dialog.state.fetch('tolerance_mm')
    dialog.close
    assert_nil Sketchup.active_model.tool
    assert_equal 'idle', open_panel.state.fetch('phase')
  end

  def test_reload_waits_for_panel_ready_and_releases_tool
    dialog = open_panel
    dialog.action('start_pick')
    before = dialog.scripts.length
    Bima::JoineryStudio.reload_panel
    assert_nil Sketchup.active_model.tool
    refute dialog.visible?
    replacement = UI::HtmlDialog.last
    refute_same dialog, replacement
    assert_equal before, dialog.scripts.length
    assert_empty replacement.scripts
    replacement.action('panel_ready')
    assert_equal 'idle', replacement.state.fetch('phase')
  end

  private

  def open_panel
    Bima::JoineryStudio.open_panel
    UI::HtmlDialog.last.tap { |dialog| dialog.action('panel_ready') }
  end
end
