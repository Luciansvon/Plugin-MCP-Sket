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

  def test_ecosystem_bridge_registers_all_cadops_tools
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
      forma_status
      forma_inspect_selection
      forma_generate_group
    ], names

    cap_tool = spec[:tools].find { |t| t[:name] == 'get_capabilities' }
    res = cap_tool[:handler].call(@model, {})
    assert_equal true, res['ok']
    assert_equal '0.3.0', res['plugin_version']

    inspect_tool = spec[:tools].find { |t| t[:name] == 'inspect_target' }
    assert_raises(Luciansvon::SketchUpMcp::CommandError) do
      inspect_tool[:handler].call(@model, {})
    end

    %w[lock_raw_stock sanitize_mesh apply_bevel apply_deform apply_boolean apply_mirror close_holes apply_slice apply_shell apply_thicken apply_loft forma_generate_group].each do |wtool|
      tool = spec[:tools].find { |t| t[:name] == wtool }
      assert tool[:writes_model], "#{wtool} must mark writes_model"
      assert tool[:auto_undo], "#{wtool} must mark auto_undo"
    end
  end

  def test_forma_handlers_translate_bridge_errors_to_command_error
    spec = Luciansvon::SketchUpMcp::Registry.registered['cadops_studio']
    bridge_error = Bima::CadOps::Core::FormaBridge::Error.new('manifest_digest_mismatch', 'bad manifest')
    api = Bima::CadOps::API
    originals = {}
    %i[forma_status forma_inspect_selection forma_generate_group].each do |name|
      originals[name] = api.method(name)
      api.define_singleton_method(name) { |*_args| raise bridge_error }
    end

    begin
      %w[forma_status forma_inspect_selection forma_generate_group].each do |name|
        tool = spec[:tools].find { |t| t[:name] == name }
        error = assert_raises(Luciansvon::SketchUpMcp::CommandError) do
          tool[:handler].call(@model, { 'script' => 'part.forma' })
        end
        assert_equal 'manifest_digest_mismatch', error.code
      end
    ensure
      originals.each { |name, method| api.define_singleton_method(name, method) }
    end
  end

  def test_dialog_controller_opens_and_handles_visual_callbacks
    Bima::CadOps.open_panel
    opening = UI::HtmlDialog.last
    assert_equal [980, 50], opening.size
    opening.callbacks['panel_ready'].call(nil)
    assert_includes opening.scripts.last, '"layout_mode":"ribbon"'
    assert_includes opening.scripts.last, '"theme":"light"'
    opening.callbacks['set_layout_mode'].call(nil, 'panel')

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
    ribbon = UI::HtmlDialog.last
    refute_same dialog, ribbon
    refute dialog.visible?
    assert ribbon.visible?
    refute_equal dialog.options[:preferences_key], ribbon.options[:preferences_key]
    assert_equal 46, ribbon.options[:min_height]
    assert_equal [980, 50], ribbon.size
    ribbon.set_size(760, 600)
    assert_equal [760, 86], ribbon.size
    ribbon.callbacks['set_ribbon_height'].call(nil, 50)
    assert_equal [760, 50], ribbon.size
    ribbon.callbacks['set_ribbon_height'].call(nil, 99)
    assert_equal [760, 86], ribbon.size
    ribbon.callbacks['set_ribbon_height'].call(nil, 'invalid')
    assert_equal [760, 86], ribbon.size
    ribbon.callbacks['set_ribbon_height'].call(nil, 10)
    assert_equal [760, 46], ribbon.size
    ribbon.callbacks['panel_ready'].call(nil)
    assert_includes ribbon.scripts.last, '"layout_mode":"ribbon"'
    assert_includes ribbon.scripts.last, '"active_tab":"deform"'
    assert_includes ribbon.scripts.last, '"mode":"bend"'
    assert_includes ribbon.scripts.last, '"theme":"light"'
    ribbon.callbacks['set_layout_mode'].call(nil, 'panel')
    dialog = UI::HtmlDialog.last
    ribbon.simulate_close
    refute ribbon.visible?
    assert dialog.visible?
    assert_equal 520, dialog.options[:min_height]
    assert_equal [364, 678], dialog.size
    dialog.callbacks['panel_ready'].call(nil)
    assert_includes dialog.scripts.last, '"layout_mode":"panel"'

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

  def test_ribbon_profile_preview_tracks_dimensions_and_active_model
    controller = Bima::CadOps::DialogController.new
    controller.show
    ribbon = UI::HtmlDialog.last
    ribbon.callbacks['panel_ready'].call(nil)
    preview = @model.overlays.first
    assert_equal 1, @model.overlays.length
    assert preview.enabled

    view = @model.active_view
    preview.draw(view)
    assert_equal ['Profile Preview', 'W: 3 mm', 'H: 3 mm'], view.labels
    bounds = view.drawings.first.last
    assert_equal view.vpwidth - 16, bounds.map(&:first).max
    assert_equal view.vpheight - 16, bounds.map { |point| point[1] }.max
    assert_equal 7, view.drawings.last.last.length

    ribbon.callbacks['update_bevel'].call(nil, '{"profile_id":"chamfer","width_mm":5,"height_mm":7,"link_offsets":false}')
    view.labels.clear
    preview.draw(view)
    assert_equal ['Profile Preview', 'W: 5 mm', 'H: 7 mm'], view.labels
    assert_equal 2, view.drawings.last.last.length

    view.vpwidth = 190
    view.drawings.clear
    preview.draw(view)
    assert_empty view.drawings

    other = Sketchup::Model.new
    Sketchup.active_model = other
    assert_empty @model.overlays
    refute preview.valid?
    assert_equal 1, other.overlays.length
    active_preview = other.overlays.first
    ribbon.callbacks['set_tab'].call(nil, 'create')
    assert_same active_preview, other.overlays.first
    active_preview.draw(other.active_view)
    assert_match(/\AShell\b/, other.active_view.labels.first)
    ribbon.callbacks['set_tab'].call(nil, 'bevel')
    assert_equal 1, other.overlays.length

    ribbon.callbacks['set_layout_mode'].call(nil, 'panel')
    assert_empty other.overlays
    panel = UI::HtmlDialog.last
    panel.callbacks['panel_ready'].call(nil)
    panel.callbacks['set_layout_mode'].call(nil, 'ribbon')
    reopened = UI::HtmlDialog.last
    reopened.callbacks['panel_ready'].call(nil)
    assert_equal 1, other.overlays.length
    reopened.simulate_close
    assert_empty other.overlays
    assert_empty @model.operations
    assert_empty other.operations
  ensure
    controller&.close_for_reload
  end

  def test_ribbon_preview_follows_each_tool_and_its_settings
    controller = Bima::CadOps::DialogController.new
    controller.show
    ribbon = UI::HtmlDialog.last
    ribbon.callbacks['panel_ready'].call(nil)
    preview = @model.overlays.first
    view = @model.active_view

    catalog = {
      'create' => ['update_create', 'mode', { 'shell' => 'Shell', 'thicken' => 'Thicken', 'loft' => 'Loft' }],
      'deform' => ['update_deform', 'mode', { 'taper' => 'Taper', 'bend' => 'Bend', 'twist' => 'Twist',
                                            'shear' => 'Shear', 'stretch' => 'Stretch' }],
      'boolean' => ['update_boolean', 'operation', { 'subtract' => 'Subtract', 'union' => 'Union',
                                                      'intersect' => 'Intersect', 'split' => 'Split', 'slice' => 'Slice' }],
      'tools' => ['update_tools', 'action', { 'close_hole' => 'Close Hole', 'clean' => 'Clean',
                                            'mirror' => 'Mirror', 'lock_bom' => 'Lock BOM' }]
    }

    catalog.each do |tab, (callback, key, operations)|
      ribbon.callbacks.fetch('set_tab').call(nil, tab)
      diagrams = operations.map do |operation, name|
        ribbon.callbacks.fetch(callback).call(nil, JSON.generate(key => operation))
        assert_equal [preview], @model.overlays.to_a
        view.labels.clear
        view.drawings.clear
        preview.draw(view)
        assert_match(/\A#{Regexp.escape(name)}\b/, view.labels.first)
        refute_empty view.labels.last
        strokes = view.drawings.select { |mode, _| mode == GL_LINE_STRIP }
        refute_empty strokes
        strokes
      end
      assert_equal operations.length, diagrams.uniq.length, "#{tab} operations need distinct diagrams"
    end

    ribbon.callbacks.fetch('set_tab').call(nil, 'create')
    ribbon.callbacks.fetch('update_create').call(nil, '{"mode":"shell","thickness_mm":8,"open_face":"bottom"}')
    view.labels.clear
    preview.draw(view)
    assert_match(/8\s*mm/i, view.labels.last)
    assert_match(/bottom/i, view.labels.last)
    shell_sections = %w[top front bottom none].map do |face|
      ribbon.callbacks.fetch('update_create').call(nil, JSON.generate('open_face' => face))
      view.drawings.clear
      preview.draw(view)
      view.drawings.select { |mode, _| mode == GL_LINE_STRIP }
    end
    assert_equal 4, shell_sections.uniq.length

    ribbon.callbacks.fetch('set_tab').call(nil, 'deform')
    ribbon.callbacks.fetch('update_deform').call(nil, '{"mode":"twist","axis":"X","amount":-25}')
    view.labels.clear
    preview.draw(view)
    assert_match(/\bX\b/, view.labels.last)
    assert_match(/-25/, view.labels.last)

    ribbon.callbacks.fetch('set_tab').call(nil, 'boolean')
    ribbon.callbacks.fetch('update_boolean').call(nil, '{"operation":"subtract"}')
    view.labels.clear
    preview.draw(view)
    assert_equal 'Pick A and B', view.labels.last

    target = Sketchup::Group.new(Sketchup::ComponentDefinition.new('Target'), Geom::Transformation.new, 'Panel')
    cutter = Sketchup::Group.new(Sketchup::ComponentDefinition.new('Cutter'), Geom::Transformation.new, 'Potong')
    controller.set_boolean_pair(target, cutter)
    view.labels.clear
    preview.draw(view)
    assert_equal 'A + B selected', view.labels.last

    assert_empty @model.operations
  ensure
    controller&.close_for_reload
  end
end
