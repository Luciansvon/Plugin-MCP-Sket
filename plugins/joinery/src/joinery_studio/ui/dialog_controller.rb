# frozen_string_literal: true

require 'json'
require_relative '../config/constants'
require_relative '../tools/joinery_tool'
require_relative 'joint_session'
require_relative '../config/preset_store'
require_relative '../exporters/dxf_25d_exporter'

module Bima
  module JoineryStudio
    class DialogController
      def initialize
        @tolerance_mm = DEFAULT_GAP_MM
        @joint = JointSession.new
      end

      def show
        if @dialog&.visible?
          @dialog.bring_to_front
          push_state
          return
        end

        dialog = UI::HtmlDialog.new(
          dialog_title: NAME,
          preferences_key: 'bima.joinery_studio.panel',
          width: 344,
          height: 568,
          min_width: 304,
          min_height: 350,
          resizable: true,
          scrollable: true,
          use_content_size: true,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dialog = dialog
        @ready = false
        bind_callbacks(dialog)
        dialog.set_file(panel_file)
        dialog.show
        observe_active_model
      end

      def reload
        @joint = JointSession.new
        visible = @dialog&.visible?
        stop_tool
        return unless visible

        @dialog.close
        show
      end

      private

      def panel_file
        File.join(__dir__, 'web', 'index.html')
      end

      def bind_callbacks(dialog)
        dialog.add_action_callback('panel_ready') do |_context|
          @ready = true
          push_state
        end
        dialog.add_action_callback('start_pick') { |_context| start_pick }
        dialog.add_action_callback('swap_roles') { |_context| current_tool&.swap_roles }
        dialog.add_action_callback('reset_pick') { |_context| current_tool&.reset }
        dialog.add_action_callback('set_gap_tolerance_mm') { |_context, value| update_gap(value) }
        bind_joint_callbacks(dialog)
        dialog.set_on_closed do
          @ready = false
          @dialog = nil
          stop_tool
          observe_active_model(nil)
        end
      end

      def start_pick
        model = Sketchup.active_model
        return push_error('Buka model SketchUp untuk mulai memilih komponen.') unless model&.valid?

        if current_tool&.active?
          @tool.reset
          return
        end

        observe_active_model(model)
        candidate = Tools::JoineryTool.new(
          model: model,
          on_state: lambda { |state| tool_changed(state) if @tool.equal?(candidate) && current_tool },
          on_apply: -> { action { apply_joint } },
          on_view: ->(mode) { action { @joint.toggle(mode) } }
        )
        @tool = candidate
        @model = model
        candidate.gap_tolerance_mm = @tolerance_mm
        model.select_tool(candidate)
      end

      def bind_joint_callbacks(dialog)
        dialog.add_action_callback('set_joint_type') { |_, type, variant| action { @joint.choose(type, variant) } }
        dialog.add_action_callback('set_joint_parameter') { |_, name, value| action { @joint.parameter(name, value) } }
        dialog.add_action_callback('use_joint_suggestion') { |_, id| action { use_joint_suggestion(id) } }
        dialog.add_action_callback('normalize_part_scale') { |_| action { normalize_part_scale } }
        dialog.add_action_callback('set_instancing') { |_, value| action { @joint.instancing(value) } }
        dialog.add_action_callback('toggle_xray') { |_| action { @joint.toggle(:xray) } }
        dialog.add_action_callback('toggle_exploded') { |_| action { @joint.toggle(:exploded) } }
        dialog.add_action_callback('apply_joint') { |_| action { apply_joint } }
        dialog.add_action_callback('edit_joint') { |_, id| action { edit_joint(id) } }
        dialog.add_action_callback('sync_joint') { |_, id| action { sync_joint(id) } }
        dialog.add_action_callback('sync_all_joints') { |_| action { sync_all } }
        dialog.add_action_callback('save_preset') do |_, name|
          action do
            PresetStore.save(name, @joint.preset)
            @joint.message = 'Preset bengkel sudah tersimpan.'
          end
        end
        dialog.add_action_callback('load_preset') do |_, id|
          action do
            @joint.load_preset(PresetStore.fetch(id))
            @joint.message = 'Preset bengkel sudah diterapkan.'
          end
        end
        dialog.add_action_callback('import_presets') { |_| action { preset_file(:import) } }
        dialog.add_action_callback('export_presets') { |_| action { preset_file(:export) } }
        dialog.add_action_callback('export_dxf') { |_| action { export_dxf } }
      end

      def action
        yield
        refresh_joint
      rescue ArgumentError, IOError, SystemCallError => error
        @joint.message = error.message
        refresh_joint
      end

      def tool_changed(state)
        @joint.reset_record unless state[:phase] == 'review'
        refresh_joint(state)
      end

      def refresh_joint(state = current_state)
        tool = current_tool
        @joint.preview(tool&.pair, model: tool && @model)
        tool&.preview_geometry(@joint.spec&.fetch(:operations), xray: @joint.xray, exploded: @joint.exploded)
        push_state(state)
      end

      def active_model
        model = Sketchup.active_model
        raise ArgumentError, 'Buka model SketchUp untuk melanjutkan.' unless model&.valid?
        if @observed_model && @observed_model != model
          @joint.reset_record
          observe_active_model(model)
          raise ArgumentError, 'Model aktif berubah. Pilih part atau sambungan pada model ini.'
        end

        model
      end

      def apply_joint
        @joint.apply(active_model, current_tool&.pair)
        current_tool&.reset
      end

      def use_joint_suggestion(id)
        model = active_model
        @joint.preview(current_tool&.pair, model: model)
        @joint.use_suggestion(id)
      end

      def normalize_part_scale
        model = active_model
        raise ArgumentError, 'Normalisasi skala tersedia sebelum membuat sambungan.' if @joint.record_id

        tool = current_tool
        fresh = Geometry::AxesProtector.normalize(model: model, pair: tool&.pair)
        tool.show_pair(fresh)
        @joint.message = 'Skala part sudah dinormalkan.'
      end

      def edit_joint(id)
        model = active_model
        start_pick unless current_tool&.active?
        pair = @joint.edit(model, id)
        current_tool.show_pair(pair)
      end

      def sync_joint(id)
        ApplyJoint.regenerate(model: active_model, uuid: id)
        @joint.reset_record
        current_tool&.reset
        @joint.message = 'Sambungan sudah disinkronkan.'
      end

      def sync_all
        count = ApplyJoint.sync_all(model: active_model)
        @joint.reset_record
        current_tool&.reset
        @joint.message = count.zero? ? 'Semua sambungan sudah sinkron.' : "#{count} sambungan disinkronkan."
      end

      def preset_file(mode)
        if mode == :import
          path = UI.openpanel('Impor preset bengkel', '', '*.json')
          return unless path

          PresetStore.import(path)
          @joint.message = 'Preset bengkel sudah dimuat.'
        else
          path = UI.savepanel('Ekspor preset bengkel', '', 'Joinery-Presets.json')
          return unless path

          PresetStore.export(path)
          @joint.message = 'Berkas preset sudah tersimpan.'
        end
      end

      def export_dxf
        model = active_model
        parts = Dxf25dExporter.parts(model, record_id: @joint.record_id)
        path = UI.savepanel('Ekspor DXF 2.5D', '', 'Joinery.dxf')
        return unless path

        Dxf25dExporter.export(parts: parts, path: path)
        @joint.message = "DXF tersimpan · #{parts.length} tampilan part"
      end

      def observe_active_model(model = Sketchup.active_model)
        return if model == @observed_model

        @observed_model.remove_observer(@observer) if @observed_model&.valid?
        @observed_model = model
        return unless model&.valid?

        @observer ||= JoineryModelObserver.new { UI.start_timer(0, false) { refresh_joint if @dialog&.visible? } }
        model.add_observer(@observer)
      end

      def update_gap(value)
        @tolerance_mm = JoineryStudio.gap_mm(value)
        if current_tool
          @tool.gap_tolerance_mm = @tolerance_mm
        else
          push_state
        end
      rescue ArgumentError => error
        push_error(error.message)
      end

      def current_tool
        @tool if @model == Sketchup.active_model && @model&.valid?
      end

      def stop_tool
        tool = current_tool
        model = @model
        @tool = @model = nil
        @joint.reset_record
        model.select_tool(nil) if tool&.active?
      end

      def current_state
        current_tool&.state || {
          phase: 'idle', status: 'idle', host: nil, guest: nil, gap_mm: nil,
          tolerance_mm: @tolerance_mm, detail: nil, active: false,
          can_swap: false, can_reset: false
        }
      end

      def push_error(message)
        push_state(current_state.merge(status: 'unsupported', detail: message))
      end

      def push_state(state = current_state)
        return unless @ready && @dialog&.visible?

        presets = PresetStore.list.map { |preset| { id: preset.fetch('id'), label: preset.fetch('label') } }
        joint = @joint.state(Sketchup.active_model, current_tool&.pair, presets: presets)
        @dialog.execute_script("window.joineryStudio.render(#{JSON.generate(state.merge(joint: joint))});")
      end
    end

    class JoineryModelObserver < Sketchup::ModelObserver
      def initialize(&refresh)
        @refresh = refresh
      end

      def onTransactionCommit(_model)
        @refresh.call
      end

      alias onTransactionUndo onTransactionCommit
      alias onTransactionRedo onTransactionCommit
    end
  end
end
