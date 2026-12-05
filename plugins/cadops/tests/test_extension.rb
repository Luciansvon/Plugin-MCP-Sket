# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'support/sketchup_stub'

module Luciansvon
  module SketchUpMcp
    class CommandError < StandardError
      attr_reader :code

      def initialize(code, message)
        super(message)
        @code = code
      end
    end

    module Registry
      @registered = {}
      @flushed = 0

      module_function

      def flush_queue
        queue = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE
        return 0 unless queue.is_a?(Array)

        while (spec = queue.shift)
          @registered[spec[:id]] = spec
          @flushed += 1
        end
        @flushed
      end

      def registered
        @registered
      end
    end
  end
end

require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/main'

class CadOpsExtensionTest < Minitest::Test
  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
  end

  def test_extension_registered_with_reload_safe_constants
    assert_equal 'CadOps Studio', Bima::CadOps::NAME
    assert_equal '0.3.0', Bima::CadOps::VERSION
    refute_empty Sketchup.extensions
  end

  def test_ecosystem_bridge_registers_all_fifteen_cadops_tools
    spec = Luciansvon::SketchUpMcp::Registry.registered['cadops_studio']
    refute_nil spec
    assert_equal '0.3.0', spec[:version]

    names = spec[:tools].map { |tool| tool[:name] }
    assert_equal %w[
      get_capabilities
      inspect_target
      select_topology
      preflight_check
      lock_raw_stock
      sanitize_mesh
      apply_bevel
      apply_deform
      apply_boolean
      apply_mirror
      close_holes
      apply_slice
      apply_shell
      apply_thicken
      apply_loft
    ], names

    cap_tool = spec[:tools].find { |t| t[:name] == 'get_capabilities' }
    res = cap_tool[:handler].call(@model, {})
    assert_equal true, res['ok']
    assert_equal '0.3.0', res['plugin_version']

    inspect_tool = spec[:tools].find { |t| t[:name] == 'inspect_target' }
    assert_raises(Luciansvon::SketchUpMcp::CommandError) do
      inspect_tool[:handler].call(@model, {})
    end

    %w[lock_raw_stock sanitize_mesh apply_bevel apply_deform apply_boolean apply_mirror close_holes apply_slice apply_shell apply_thicken apply_loft].each do |wtool|
      tool = spec[:tools].find { |t| t[:name] == wtool }
      assert tool[:writes_model], "#{wtool} must mark writes_model"
      assert tool[:auto_undo], "#{wtool} must mark auto_undo"
    end
  end

  def test_dialog_controller_opens_and_handles_visual_callbacks
    Bima::CadOps.open_panel
    dialog = UI::HtmlDialog.last
    refute_nil dialog
    assert dialog.visible?
    assert_match(%r{ui/web/index\.html\z}, dialog.file_loaded_path)

    dialog.callbacks['panel_ready'].call(nil)
    refute_empty dialog.scripts
    assert_includes dialog.scripts.last, 'window.cadopsStudio.render('

    dialog.callbacks['set_tab'].call(nil, 'deform')
    assert_includes dialog.scripts.last, '"active_tab":"deform"'

    dialog.callbacks['update_deform'].call(nil, '{"mode":"bend","axis":"X","amount":30}')
    assert_includes dialog.scripts.last, '"mode":"bend"'

    dialog.callbacks['set_theme'].call(nil, 'light')
    assert_includes dialog.scripts.last, '"theme":"light"'

    dialog.callbacks['set_layout_mode'].call(nil, 'ribbon')
    assert_includes dialog.scripts.last, '"layout_mode":"ribbon"'
    assert_equal [980, 86], dialog.size
    dialog.callbacks['set_layout_mode'].call(nil, 'panel')
    assert_equal [364, 678], dialog.size

    dialog.callbacks['set_tab'].call(nil, 'create')
    assert_includes dialog.scripts.last, '"active_tab":"create"'
    dialog.callbacks['update_create'].call(nil, '{"mode":"shell","thickness_mm":8.0}')
    assert_includes dialog.scripts.last, '"thickness_mm":8.0'

    # Boolean A/B tracking and swap
    g_a = Sketchup::Group.new(Sketchup::ComponentDefinition.new('TargetA'), Geom::Transformation.new, 'Panel_A')
    g_b = Sketchup::Group.new(Sketchup::ComponentDefinition.new('CutterB'), Geom::Transformation.new, 'Cutter_B')
    @model.entities.add_raw(g_a)
    @model.entities.add_raw(g_b)
    @model.selection.set([g_a, g_b])
    dialog.callbacks['set_tab'].call(nil, 'boolean')
    ctrl = Bima::CadOps.instance_variable_get(:@dialog_controller)
    ctrl.send(:sync_bevel_tool_selection)
    dialog.callbacks['swap_boolean_targets'].call(nil)
    assert_includes dialog.scripts.last, '"target_name":"Cutter_B"'
    assert_includes dialog.scripts.last, '"cutter_name":"Panel_A"'
    assert_includes dialog.scripts.last, '"keep_cutter":false'

    old_ctrl = Bima::CadOps.instance_variable_get(:@dialog_controller)
    Bima::CadOps.reload_panel
    new_ctrl = Bima::CadOps.instance_variable_get(:@dialog_controller)
    refute_equal old_ctrl.object_id, new_ctrl.object_id
    new_dialog = UI::HtmlDialog.last
    assert new_dialog.visible?

    new_dialog.simulate_close
    refute new_dialog.visible?
  end
end
