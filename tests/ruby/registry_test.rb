# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'minitest/autorun'
require 'open3'
require 'rbconfig'
require 'tmpdir'
require_relative '../../extension/luciansvon_sketchup_mcp/commands'
require_relative '../../extension/luciansvon_sketchup_mcp/registry'

class RegistryTest < Minitest::Test
  Registry = Luciansvon::SketchUpMcp::Registry
  REGISTRY_SRC = File.expand_path('../../extension/luciansvon_sketchup_mcp/registry.rb', __dir__)
  COMMANDS_SRC = File.expand_path('../../extension/luciansvon_sketchup_mcp/commands.rb', __dir__)

  def setup
    Registry.reset!
    $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE = []
  end

  def teardown
    Registry.reset!
    $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE = []
  end

  def test_reloading_registry_preserves_registered_plugins_and_listeners
    events = 0
    Registry.on_registry_changed { events += 1 }
    Registry.register(
      id: 'alpha_plugin',
      name: 'Alpha Plugin',
      version: '0.1.0',
      tools: [{ name: 'ping', description: 'Ping', writes_model: false, handler: ->(_m, _a) { { 'ok' => true } } }]
    )
    assert_equal 1, events

    prev_verbose = $VERBOSE
    begin
      $VERBOSE = nil
      Kernel.load(REGISTRY_SRC)
    ensure
      $VERBOSE = prev_verbose
    end

    assert Registry.registered?('alpha_plugin')
    assert_equal ['alpha_plugin'], Registry.list_plugins.map { |p| p['id'] }

    Registry.register(
      id: 'beta_plugin',
      name: 'Beta Plugin',
      version: '0.2.0',
      tools: [{ name: 'pong', description: 'Pong', writes_model: false, handler: ->(_m, _a) { { 'ok' => true } } }]
    )
    assert_equal 2, events
  end

  def test_reload_rejects_plugins_root_self_dir_and_outside_source_dir
    Dir.mktmpdir('sket-plugins-root-') do |plugins_root|
      mcp_dir = File.join(plugins_root, 'luciansvon_sketchup_mcp')
      FileUtils.mkdir_p(mcp_dir)
      FileUtils.cp(COMMANDS_SRC, File.join(mcp_dir, 'commands.rb'))
      FileUtils.cp(REGISTRY_SRC, File.join(mcp_dir, 'registry.rb'))

      outside_dir = Dir.mktmpdir('sket-outside-')
      begin
        File.write(File.join(outside_dir, 'evil.rb'), "$MARKER = :evil\n")

        script = <<~RUBY
          require 'json'
          require #{File.join(mcp_dir, 'commands.rb').inspect}
          require #{File.join(mcp_dir, 'registry.rb').inspect}

          reg = Luciansvon::SketchUpMcp::Registry
          reg.register(id: 'root_dir_plugin', name: 'Root', source_dir: #{plugins_root.inspect}, tools: [])
          reg.register(id: 'self_dir_plugin', name: 'Self', source_dir: #{mcp_dir.inspect}, tools: [])
          reg.register(id: 'outside_plugin', name: 'Outside', source_dir: #{outside_dir.inspect}, tools: [])
          results = reg.reload_plugins(nil)
          puts JSON.generate(results)
        RUBY

        stdout, status = Open3.capture2e(RbConfig.ruby, '-e', script)
        assert status.success?, stdout
        results = JSON.parse(stdout.lines.last)
        by_id = results.each_with_object({}) { |row, acc| acc[row['id']] = row }

        assert_equal 'skipped', by_id.fetch('root_dir_plugin')['status']
        assert_equal 'skipped', by_id.fetch('self_dir_plugin')['status']
        assert_equal 'skipped', by_id.fetch('outside_plugin')['status']
      ensure
        FileUtils.rm_rf(outside_dir)
      end
    end
  end

  def test_safe_opt_in_discovery_and_reload_order_with_main_last
    Dir.mktmpdir('sket-plugins-eco-') do |plugins_root|
      mcp_dir = File.join(plugins_root, 'luciansvon_sketchup_mcp')
      FileUtils.mkdir_p(mcp_dir)
      FileUtils.cp(COMMANDS_SRC, File.join(mcp_dir, 'commands.rb'))
      FileUtils.cp(REGISTRY_SRC, File.join(mcp_dir, 'registry.rb'))

      # Third-party plugin without opt-in queue marker: must NEVER be loaded.
      tp_a_dir = File.join(plugins_root, 'third_party_a')
      FileUtils.mkdir_p(tp_a_dir)
      tp_a_marker = File.join(plugins_root, 'tp_a_loaded.txt')
      File.write(File.join(plugins_root, 'third_party_a.rb'), "File.write(#{tp_a_marker.inspect}, 'loaded')\n")
      File.write(File.join(tp_a_dir, 'main.rb'), "File.write(#{tp_a_marker.inspect}, 'main')\n")

      # Plugin folder with opt-in marker but WITHOUT matching root <slug>.rb file: must NEVER be loaded.
      tp_b_dir = File.join(plugins_root, 'third_party_b')
      FileUtils.mkdir_p(tp_b_dir)
      tp_b_marker = File.join(plugins_root, 'tp_b_loaded.txt')
      File.write(
        File.join(tp_b_dir, 'main.rb'),
        "# $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE\nFile.write(#{tp_b_marker.inspect}, 'loaded')\n"
      )

      # Valid opt-in ecosystem plugin where slug != id (like bima_furniture_bom -> bima_bom).
      eco_dir = File.join(plugins_root, 'eco_sample_dir')
      FileUtils.mkdir_p(File.join(eco_dir, 'core'))
      File.write(File.join(plugins_root, 'eco_sample_dir.rb'), <<~RUBY)
        module EcoSample
          VERSION = '1.0.0'
        end
        ($LOAD_TRACE ||= []) << 'eco_sample_dir.rb'
      RUBY
      File.write(File.join(eco_dir, 'core', 'a_helper.rb'), <<~RUBY)
        ($LOAD_TRACE ||= []) << 'a_helper.rb'
      RUBY
      File.write(File.join(eco_dir, 'core', 'z_helper.rb'), <<~RUBY)
        ($LOAD_TRACE ||= []) << 'z_helper.rb'
      RUBY
      File.write(File.join(eco_dir, 'main.rb'), <<~RUBY)
        ($LOAD_TRACE ||= []) << 'main.rb'
        ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= []) << {
          id: 'eco_sample',
          name: 'Eco Sample',
          version: EcoSample::VERSION,
          source_dir: __dir__,
          on_reload: -> { $RELOAD_CALLBACK_COUNT = ($RELOAD_CALLBACK_COUNT || 0) + 1 },
          tools: [
            { name: 'ping', description: 'Ping', writes_model: false, handler: ->(_m, _a) { { 'ok' => true } } }
          ]
        }
        Luciansvon::SketchUpMcp::Registry.flush_queue if defined?(Luciansvon::SketchUpMcp::Registry)
      RUBY

      script = <<~RUBY
        require 'json'
        require #{File.join(mcp_dir, 'commands.rb').inspect}
        require #{File.join(mcp_dir, 'registry.rb').inspect}

        reg = Luciansvon::SketchUpMcp::Registry
        first_results = reg.reload_plugins(nil)
        first_trace = ($LOAD_TRACE || []).dup
        first_cb_count = $RELOAD_CALLBACK_COUNT || 0

        # Bump root loader version and verify reload order on already-registered plugin.
        File.write(#{File.join(plugins_root, 'eco_sample_dir.rb').inspect}, <<~'SRC')
          module EcoSample
            VERSION = '2.0.0'
          end
          ($LOAD_TRACE ||= []) << 'eco_sample_dir.rb'
        SRC

        $LOAD_TRACE.clear
        second_results = reg.reload_plugins(['eco_sample'])
        second_trace = ($LOAD_TRACE || []).dup
        second_cb_count = $RELOAD_CALLBACK_COUNT || 0

        puts JSON.generate(
          first_results: first_results,
          first_trace: first_trace,
          first_cb_count: first_cb_count,
          second_results: second_results,
          second_trace: second_trace,
          second_cb_count: second_cb_count,
          plugins: reg.list_plugins
        )
      RUBY

      stdout, status = Open3.capture2e(RbConfig.ruby, '-e', script)
      assert status.success?, stdout
      refute File.exist?(tp_a_marker), 'Third-party plugin without opt-in must not be loaded'
      refute File.exist?(tp_b_marker), 'Plugin without root <slug>.rb file must not be loaded'

      data = JSON.parse(stdout.lines.last)
      assert_equal ['eco_sample'], data['plugins'].map { |p| p['id'] }
      assert_equal '2.0.0', data['plugins'].first['version']

      assert_equal 'reloaded', data['first_results'].first['status']
      assert_equal 1, data['first_cb_count']

      assert_equal 'reloaded', data['second_results'].first['status']
      assert_equal '2.0.0', data['second_results'].first['version']
      assert_equal 2, data['second_cb_count']
      assert_equal ['eco_sample_dir.rb', 'a_helper.rb', 'z_helper.rb', 'main.rb'], data['second_trace']
    end
  end
end
