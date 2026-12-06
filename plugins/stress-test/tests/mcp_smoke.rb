# frozen_string_literal: true

require 'json'

# Doubles for the host API. Registry, command dispatch, Ruby worker runner, and
# the packaged Rust executable are loaded from the installer output.
$smoke_plugins = File.realpath(ARGV.fetch(0))
$smoke_loaded = {}
$LOADED_FEATURES.concat(%w[sketchup.rb extensions.rb])
TB_NEVER_SHOWN = -1

def file_loaded?(path)
  $smoke_loaded.key?(path)
end

def file_loaded(path)
  $smoke_loaded[path] = true
end

class SketchupExtension
  attr_reader :path
  attr_accessor :description, :version, :creator

  def initialize(_name, path)
    @path = path
  end
end

module UI
  class Command
    attr_accessor :tooltip, :status_bar_text, :menu_text, :small_icon, :large_icon

    def initialize(*); end
  end

  class Toolbar
    def initialize(*); end
    def add_item(*); end
    def show; end

    def get_last_state
      TB_NEVER_SHOWN
    end
  end

  def self.menu(_name)
    Menu.new
  end

  class Menu
    def add_submenu(_name)
      self
    end

    def add_item(*); end
  end
end

module Sketchup
  Color = Struct.new(:r, :g, :b, :a)
  SelectionObserver = Class.new
  ComponentInstance = Class.new

  Point = Struct.new(:x, :y, :z) do
    def transform(translation)
      Point.new(x + translation.x, y + translation.y, z + translation.z)
    end
  end

  Translation = Struct.new(:x, :y, :z) do
    def *(other)
      Translation.new(x + other.x, y + other.y, z + other.z)
    end

    def to_a
      [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1]
    end
  end

  Bounds = Struct.new(:min, :max) do
    def empty?
      false
    end

    def corner(index)
      Point.new((index & 1).zero? ? min.x : max.x,
                (index & 2).zero? ? min.y : max.y,
                (index & 4).zero? ? min.z : max.z)
    end
  end

  Definition = Struct.new(:bounds)
  Group = Struct.new(:definition, :transformation, :name, :persistent_id)
  Model = Struct.new(:title, :selection, :active_path, :edit_transform)

  class << self
    attr_accessor :active_model

    def register_extension(extension, load)
      require File.join($smoke_plugins, "#{extension.path}.rb") if load
    end

    def platform
      :platform_win
    end

    def version
      'test-double'
    end
  end
end

STRESS = 'luciansvon_stress_test'
DEMO = 'rust_bounds_demo'

def load_plugins
  [STRESS, DEMO].each { |plugin| require File.join($smoke_plugins, "#{plugin}.rb") }
end

def load_hub
  require File.join($smoke_plugins, 'luciansvon_sketchup_mcp', 'registry.rb')
  require File.join($smoke_plugins, 'luciansvon_sketchup_mcp', 'commands.rb')
end

def close_vector?(actual, expected)
  actual.is_a?(Array) && actual.length == expected.length &&
    actual.zip(expected).all? { |value, reference| (value - reference).abs < 1e-7 }
end

mode = ARGV.fetch(1)
case mode
when 'plugins_first'
  load_plugins
  raise 'Plugins did not enter pending queue' unless $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE.map { |spec| spec[:id] } == [STRESS, DEMO]
  load_hub
when 'hub_first'
  load_hub
  load_plugins
else
  raise ArgumentError, 'Use plugins_first or hub_first.'
end

maximum = Sketchup::Point.new(*[1381.0, 994.0, 20.0].map { |mm| mm / 25.4 })
bounds = Sketchup::Bounds.new(Sketchup::Point.new(0, 0, 0), maximum)
part = Sketchup::Group.new(Sketchup::Definition.new(bounds), Sketchup::Translation.new(2, -1, 0.5), 'Papan', 42)
model = Sketchup::Model.new('Fixture', [part], [Object.new], Sketchup::Translation.new(10, 8, 2.5))
Sketchup.active_model = model

commands = Luciansvon::SketchUpMcp::Commands.new
commands.read_only = true
model_info = commands.call('get_model_info', {})
model_id = model_info.fetch('model_id')
plugins = commands.call('list_ecosystem_plugins', { 'model_id' => model_id }).fetch('plugins')
raise 'Plugin tools not registered' unless plugins.to_h { |spec| [spec['id'], spec['tools'].length] } == { STRESS => 11, DEMO => 4 }
raise 'Unexpected write tool' unless plugins.flat_map { |spec| spec['tools'] }.none? { |tool| tool['writes_model'] }

call = lambda do |plugin, tool, args = {}|
  result = commands.call('call_plugin_tool', {
    'model_id' => model_id, 'plugin_id' => plugin, 'tool_name' => tool, 'arguments' => args
  }).fetch('result')
  raise "Tool failed: #{tool}" unless result['ok']

  result
end

selection = call.call(STRESS, 'inspect_selection')
raise 'Existing board dimensions changed' unless close_vector?(selection.values_at('panjang_mm', 'lebar_mm', 'tebal_mm'), [1381, 994, 20])
catalog = call.call(STRESS, 'material_catalog')
raise 'Missing setup catalog' if catalog['materials'].empty? || catalog['support_types'].empty?

solver = call.call(STRESS, 'solver_status')
raise 'Invalid solver_status payload' unless [true, false].include?(solver['available']) && solver['solver_dir'].is_a?(String)

viz = call.call(STRESS, 'set_stress_visualization', 'metric' => 'displacement_mm', 'scale_mode' => 'auto', 'load_factor' => 0.5)
raise 'Visualization state mismatch' unless viz.dig('overlay', 'metric') == 'displacement_mm'
call.call(STRESS, 'clear_stress_overlay')

[STRESS, DEMO].each do |plugin|
  status = call.call(plugin, 'backend_status')
  raise "Missing packaged worker: #{plugin}" unless status['available'] && status['schema_version'] == 1
end

started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
stress_job = call.call(STRESS, 'measure_selection_start')
demo_job = call.call(DEMO, 'measure_bounds_start', 'points_mm' => [[10, -2, 4], [30, 10, 24]])
raise 'Start must return the running state' unless [stress_job, demo_job].all? { |job| job['state'] == 'running' }
final = [[STRESS, stress_job], [DEMO, demo_job]].to_h do |plugin, job|
  result = loop do
    status = call.call(plugin, 'backend_job_status', 'job_id' => job['job_id'])
    break status unless status['state'] == 'running'

    raise 'Rust worker timed out in MCP smoke' if Process.clock_gettime(Process::CLOCK_MONOTONIC) - started > 6

    sleep 0.01
  end
  raise "Unexpected Rust response: #{result.inspect}" unless result['state'] == 'succeeded'

  [plugin, result.fetch('result')]
end

stress = final.fetch(STRESS)
raise 'Wrong world origin' unless close_vector?(stress['min_mm'], [304.8, 177.8, 76.2])
raise 'Wrong world dimensions' unless close_vector?(stress['size_mm'], [1381, 994, 20]) && stress['point_count'] == 8
raise 'Wrong template dimensions' unless final.fetch(DEMO)['size_mm'] == [20, 12, 20]

model.selection = []
begin
  call.call(STRESS, 'measure_selection_start')
  raise 'Missing selection was accepted'
rescue Luciansvon::SketchUpMcp::CommandError => error
  raise unless error.code == 'invalid_selection'
end

puts JSON.pretty_generate('status' => 'passed', 'load_order' => mode, 'ruby' => RUBY_VERSION,
                          'surface' => 'actual Hub Commands and packaged workers, SketchUp API doubles',
                          'read_only' => model_info['read_only'], 'plugins' => plugins.map { |plugin| plugin['id'] },
                          'world_bounds' => stress, 'template_bounds' => final.fetch(DEMO),
                          'elapsed_poll_ms' => ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(2))
