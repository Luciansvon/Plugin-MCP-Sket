# frozen_string_literal: true

require 'json'
require 'minitest/autorun'
require 'tmpdir'

module Kernel
  unless method_defined?(:file_loaded?)
    def file_loaded?(_path)
      false
    end

    def file_loaded(_path)
      true
    end
  end
end

MF_CHECKED = 8 unless defined?(MF_CHECKED)
MF_UNCHECKED = 0 unless defined?(MF_UNCHECKED)

module Sketchup
  class AppObserver; end

  class << self
    attr_accessor :active_model
    attr_reader :defaults, :observers, :status_texts

    def reset_stub!
      @defaults = {}
      @observers = []
      @status_texts = []
      @active_model = nil
    end

    def version
      '27.0.277'
    end

    def read_default(section, key, default = nil)
      (@defaults ||= {}).fetch([section, key], default)
    end

    def write_default(section, key, value)
      (@defaults ||= {})[[section, key]] = value
    end

    def add_observer(observer)
      (@observers ||= []) << observer
      true
    end

    def set_status_text(text)
      (@status_texts ||= []) << text
    end
  end
end

module UI
  class StubMenu
    attr_reader :items, :validations

    def initialize(name)
      @name = name
      @items = {}
      @validations = {}
    end

    def add_submenu(name)
      (@submenus ||= {})[name] ||= StubMenu.new(name)
    end

    def add_item(label, &block)
      id = label
      @items[id] = block
      id
    end

    def set_validation_proc(id, &block)
      @validations[id] = block
    end
  end

  class << self
    attr_reader :menus, :timers, :messages

    def reset_stub!
      @menus = {}
      @timers = {}
      @messages = []
      @next_timer_id = 0
    end

    def menu(name = 'Plugins')
      (@menus ||= {})[name] ||= StubMenu.new(name)
    end

    def start_timer(interval, repeat, &block)
      @next_timer_id = (@next_timer_id || 0) + 1
      (@timers ||= {})[@next_timer_id] = {
        interval: interval,
        repeat: repeat,
        block: block
      }
      @next_timer_id
    end

    def stop_timer(id)
      (@timers ||= {}).delete(id)
      true
    end

    def messagebox(text)
      (@messages ||= []) << text
    end
  end
end

Sketchup.reset_stub!
UI.reset_stub!

AUTOSTART_TEST_TMP = Dir.mktmpdir('sketchup-mcp-autostart-')
ENV['BIMA_SKETCHUP_MCP_DIR'] = AUTOSTART_TEST_TMP

Minitest.after_run do
  Luciansvon::SketchUpMcp.stop_bridge if defined?(Luciansvon::SketchUpMcp)
  FileUtils.rm_rf(AUTOSTART_TEST_TMP)
end

require_relative '../../extension/luciansvon_sketchup_mcp/main'

class MainAutostartTest < Minitest::Test
  MCP = Luciansvon::SketchUpMcp

  def setup
    @state_dir = Dir.mktmpdir('sketchup-mcp-autostart-case-')
    @prev_dir = ENV['BIMA_SKETCHUP_MCP_DIR']
    ENV['BIMA_SKETCHUP_MCP_DIR'] = @state_dir
    MCP.stop_bridge
    Sketchup.defaults.clear
    Sketchup.status_texts.clear
    UI.messages.clear
  end

  def teardown
    MCP.stop_bridge
    ENV['BIMA_SKETCHUP_MCP_DIR'] = @prev_dir
    FileUtils.rm_rf(@state_dir)
  end

  def test_default_load_registers_checked_menu_and_schedules_autostart_timer
    submenu = UI.menu('Extensions').add_submenu('SketchUp MCP')
    assert_equal true, MCP.auto_start_enabled?
    assert submenu.items.key?('Buka panel')
    assert submenu.items.key?('Aktifkan MCP')
    assert submenu.items.key?('Matikan MCP')
    assert_equal MF_CHECKED, submenu.validations.fetch('Mulai MCP otomatis').call

    startup_timers = UI.timers.values.select { |entry| entry[:interval] == 0.5 && entry[:repeat] == false }
    refute_empty startup_timers

    startup_timers.first[:block].call
    assert_equal true, MCP.bridge_running?
    session_file = File.join(@state_dir, 'bridge.json')
    assert File.file?(session_file)
    parsed = JSON.parse(File.read(session_file))
    assert parsed.fetch('port').positive?
    assert_empty UI.messages

    MCP.stop_bridge
    assert_equal false, MCP.bridge_running?
    refute File.exist?(session_file)
  end

  def test_autostart_handles_existing_bridge_lock_without_messagebox
    lock_holder = MCP::Bridge.new { |_cmd, _args, **_opts| {} }
    lock_holder.start
    begin
      result = MCP.auto_start_bridge!
      assert_equal false, result
      assert_equal false, MCP.bridge_running?
      assert_empty UI.messages

      UI.menu('Extensions').add_submenu('SketchUp MCP').items.fetch('Aktifkan MCP').call
      assert_equal ['MCP aktif di jendela SketchUp lain. Matikan MCP di jendela itu.'], UI.messages
    ensure
      lock_holder.stop
    end
  end

  def test_disabling_autostart_persists_preference_and_skips_startup
    submenu = UI.menu('Extensions').add_submenu('SketchUp MCP')
    submenu.items.fetch('Mulai MCP otomatis').call
    assert_equal false, MCP.auto_start_enabled?
    assert_equal false, Sketchup.read_default(MCP::PREF_SECTION, MCP::PREF_AUTO_START, true)
    assert_equal MF_UNCHECKED, submenu.validations.fetch('Mulai MCP otomatis').call

    assert_equal false, MCP.auto_start_bridge!
    assert_equal false, MCP.bridge_running?
    refute File.exist?(File.join(@state_dir, 'bridge.json'))

    submenu.items.fetch('Mulai MCP otomatis').call
    assert_equal true, MCP.auto_start_enabled?
    assert_equal true, MCP.bridge_running?
  end
end
