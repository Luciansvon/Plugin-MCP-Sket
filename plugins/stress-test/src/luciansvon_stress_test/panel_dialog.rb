# frozen_string_literal: true

require 'json'
require 'sketchup.rb'
require_relative 'board_dimensions'
require_relative 'group_naming'
require_relative 'material_catalog'
require_relative 'region_picker_tool'

module Luciansvon
  module StressTest
    # Manages the StressTest UI::HtmlDialog side panel, synchronizes selection
    # changes, and coordinates interactive 3D picking for support and load regions.
    module PanelDialog
      class SelectionListener < Sketchup::SelectionObserver
        def onSelectionBulkChange(_selection)
          PanelDialog.refresh
        rescue StandardError
          nil
        end

        def onSelectionCleared(_selection)
          PanelDialog.refresh
        rescue StandardError
          nil
        end

        def onSelectionAdded(_selection, _entity)
          PanelDialog.refresh
        rescue StandardError
          nil
        end

        def onSelectionRemoved(_selection, _entity)
          PanelDialog.refresh
        rescue StandardError
          nil
        end
      end

      module_function

      def state
        @state ||= {
          material_id: 'multipleks_20',
          support_type_id: 'fixed_end',
          force_text: '150',
          support_pick: nil,
          load_pick: nil,
          active_pick_mode: nil,
          validation: nil,
          naming_feedback: nil,
          rename_scope: 'all_same_size',
          last_selection_key: nil
        }
      end

      def show_or_refresh
        if @dialog && @dialog.visible?
          @dialog.bring_to_front
          attach_observer
          refresh
          return @dialog
        end

        @dialog = build_dialog
        @dialog.show
        attach_observer
        @dialog
      end

      def refresh
        return nil unless @dialog && @dialog.visible?

        model = Sketchup.active_model
        attach_observer if model && @observed_model != model
        selection_data, target_entity = inspect_active_model(model)
        sync_picks_with_target(target_entity)

        selected_entities = GroupNaming.collect_selected_parts(model)
        selected_pids = selected_entities.map(&:persistent_id)
        selection_key = selected_pids.sort.join(',')
        if state[:last_selection_key] != selection_key
          state[:naming_feedback] = nil
          state[:last_selection_key] = selection_key
        end

        naming_summary = GroupNaming.model_parts_summary(model, selected_pids: selected_pids)

        payload = selection_data.merge(
          catalog: MaterialCatalog.catalog_payload,
          naming: naming_summary.merge(
            rename_scope: state[:rename_scope],
            feedback: state[:naming_feedback]
          ),
          setup: {
            material_id: state[:material_id],
            support_type_id: state[:support_type_id],
            force_text: state[:force_text],
            active_pick_mode: state[:active_pick_mode],
            has_picks: !state[:support_pick].nil? || !state[:load_pick].nil?,
            support_pick: sanitize_pick(state[:support_pick]),
            load_pick: sanitize_pick(state[:load_pick]),
            validation: state[:validation]
          }
        )

        @dialog.execute_script("window.StressTestPanel && window.StressTestPanel.render(#{JSON.generate(payload)});")
        payload
      end

      def inspect_active_model(model)
        if model.nil?
          data = {
            ok: false,
            reason: 'no_model',
            badge_text: 'Belum Ada Model',
            title: 'Tidak ada model SketchUp aktif',
            hint: 'Buka atau buat model papan terlebih dahulu untuk memeriksa ukuran.'
          }
          return [data, nil]
        end

        data = BoardDimensions.inspect_selection(model.selection, model: model)
        target = data[:ok] ? model.selection.first : nil
        [data, target]
      end
      private_class_method :inspect_active_model

      def sync_picks_with_target(target_entity)
        target_pid = target_entity&.persistent_id

        if state[:support_pick] && state[:support_pick][:owner_pid] != target_pid
          state[:support_pick] = nil
          state[:validation] = nil
        end

        if state[:load_pick] && state[:load_pick][:owner_pid] != target_pid
          state[:load_pick] = nil
          state[:validation] = nil
        end

        if target_pid.nil? && !state[:active_pick_mode].nil?
          state[:active_pick_mode] = nil
        end
      end
      private_class_method :sync_picks_with_target

      def sanitize_pick(pick)
        return nil unless pick.is_a?(Hash)

        {
          entity_type: pick[:entity_type],
          label: pick[:label]
        }
      end
      private_class_method :sanitize_pick

      def start_picker(mode)
        model = Sketchup.active_model
        selection_data, target_entity = inspect_active_model(model)

        unless selection_data[:ok] && target_entity
          state[:active_pick_mode] = nil
          state[:validation] = {
            valid: false,
            errors: ['Pilih tepat satu Grup atau Komponen papan terlebih dahulu sebelum menandai sisi di layar 3D.'],
            summary: 'Belum bisa memilih sisi 3D.'
          }
          refresh
          return
        end

        state[:active_pick_mode] = mode.to_s
        state[:validation] = nil
        refresh

        tool = RegionPickerTool.new(
          mode: mode,
          target_entity: target_entity,
          existing_support: state[:support_pick],
          existing_load: state[:load_pick],
          on_picked: lambda do |pick_data|
            if mode == :support
              state[:support_pick] = pick_data
            else
              state[:load_pick] = pick_data
            end
            state[:active_pick_mode] = nil
            state[:validation] = nil
            refresh
          end,
          on_cancelled: lambda do
            if state[:active_pick_mode] == mode.to_s
              state[:active_pick_mode] = nil
              refresh
            end
          end
        )
        model.select_tool(tool)
      end
      private_class_method :start_picker

      def handle_validate
        model = Sketchup.active_model
        selection_data, target_entity = inspect_active_model(model)
        sync_picks_with_target(target_entity)

        state[:validation] = MaterialCatalog.validate_setup(
          entity_result: selection_data,
          target_pid: target_entity&.persistent_id,
          material_id: state[:material_id],
          support_type_id: state[:support_type_id],
          force_n: state[:force_text],
          support_pick: state[:support_pick],
          load_pick: state[:load_pick]
        )
        refresh
      end
      private_class_method :handle_validate

      def handle_rename_selected(raw_new_name)
        model = Sketchup.active_model
        selected_entities = GroupNaming.collect_selected_parts(model)
        if selected_entities.empty?
          state[:naming_feedback] = {
            kind: 'warn',
            message: 'Pilih minimal satu Grup atau Komponen terlebih dahulu untuk memberi nama.'
          }
          refresh
          return
        end

        result = if selected_entities.size == 1 && state[:rename_scope] == 'all_same_size'
                   GroupNaming.rename_entity_with_duplicates(model, selected_entities.first, raw_new_name)
                 else
                   GroupNaming.rename_selected_entities(model, selected_entities, raw_new_name)
                 end
        state[:naming_feedback] = { kind: result[:kind], message: result[:message] }
        state[:validation] = nil if result[:renamed_count].to_i.positive?
        refresh
      end
      private_class_method :handle_rename_selected

      def handle_organize_duplicates(fill_unnamed:)
        model = Sketchup.active_model
        selected_entities = GroupNaming.collect_selected_parts(model)
        only_pids = selected_entities.size >= 2 ? selected_entities.map(&:persistent_id) : nil
        result = GroupNaming.auto_organize_duplicates(model, fill_unnamed: fill_unnamed, only_pids: only_pids)
        state[:naming_feedback] = { kind: result[:kind], message: result[:message] }
        state[:validation] = nil if result[:renamed_count].to_i.positive?
        refresh
      end
      private_class_method :handle_organize_duplicates

      def handle_set_rename_scope(value)
        scope = value.to_s.strip
        return unless %w[all_same_size selected_only].include?(scope)

        state[:rename_scope] = scope
        state[:naming_feedback] = nil
        refresh
      end
      private_class_method :handle_set_rename_scope

      def handle_select_part(raw_pid)
        model = Sketchup.active_model
        state[:naming_feedback] = nil
        GroupNaming.select_part_by_pid(model, raw_pid)
        refresh
      end
      private_class_method :handle_select_part

      def handle_toggle_part_selection(raw_pid)
        model = Sketchup.active_model
        state[:naming_feedback] = nil
        GroupNaming.toggle_part_selection(model, raw_pid)
        refresh
      end
      private_class_method :handle_toggle_part_selection

      def handle_select_all_parts
        model = Sketchup.active_model
        state[:naming_feedback] = nil
        GroupNaming.select_all_parts(model)
        refresh
      end
      private_class_method :handle_select_all_parts

      def handle_clear_part_selection
        model = Sketchup.active_model
        state[:naming_feedback] = nil
        GroupNaming.clear_part_selection(model)
        refresh
      end
      private_class_method :handle_clear_part_selection

      def build_dialog
        dialog = UI::HtmlDialog.new(
          dialog_title: 'StressTest',
          preferences_key: 'Luciansvon.StressTest.Panel',
          scrollable: true,
          resizable: true,
          width: 344,
          height: 680,
          min_width: 320,
          min_height: 520,
          style: UI::HtmlDialog::STYLE_UTILITY
        )
        dialog.set_file(File.join(__dir__, 'ui', 'panel.html'))
        dialog.add_action_callback('ready') { |_ctx| refresh }
        dialog.add_action_callback('refresh') { |_ctx| refresh }
        dialog.add_action_callback('set_material') do |_ctx, value|
          state[:material_id] = value.to_s unless value.nil?
          state[:validation] = nil
          refresh
        end
        dialog.add_action_callback('set_support_type') do |_ctx, value|
          state[:support_type_id] = value.to_s unless value.nil?
          state[:validation] = nil
          refresh
        end
        dialog.add_action_callback('set_force') do |_ctx, value|
          state[:force_text] = value.to_s
          state[:validation] = nil
          refresh
        end
        dialog.add_action_callback('start_pick_support') { |_ctx| start_picker(:support) }
        dialog.add_action_callback('start_pick_load') { |_ctx| start_picker(:load) }
        dialog.add_action_callback('clear_picks') do |_ctx|
          state[:support_pick] = nil
          state[:load_pick] = nil
          state[:active_pick_mode] = nil
          state[:validation] = nil
          Sketchup.active_model&.select_tool(nil)
          refresh
        end
        dialog.add_action_callback('validate_and_prepare') { |_ctx| handle_validate }
        dialog.add_action_callback('rename_selected') { |_ctx, value| handle_rename_selected(value) }
        dialog.add_action_callback('set_rename_scope') { |_ctx, value| handle_set_rename_scope(value) }
        dialog.add_action_callback('organize_duplicates') { |_ctx| handle_organize_duplicates(fill_unnamed: false) }
        dialog.add_action_callback('auto_name_all') { |_ctx| handle_organize_duplicates(fill_unnamed: true) }
        dialog.add_action_callback('select_part') { |_ctx, pid| handle_select_part(pid) }
        dialog.add_action_callback('toggle_part_selection') { |_ctx, pid| handle_toggle_part_selection(pid) }
        dialog.add_action_callback('select_all_parts') { |_ctx| handle_select_all_parts }
        dialog.add_action_callback('clear_part_selection') { |_ctx| handle_clear_part_selection }
        dialog.set_on_closed do
          state[:active_pick_mode] = nil
          detach_observer
          @dialog = nil
        end
        dialog
      end
      private_class_method :build_dialog

      def attach_observer
        model = Sketchup.active_model
        return if model.nil?
        return if @observer && @observed_model == model

        detach_observer
        @observer = SelectionListener.new
        model.selection.add_observer(@observer)
        @observed_model = model
      end
      private_class_method :attach_observer

      def detach_observer
        return unless @observer

        @observed_model.selection.remove_observer(@observer) if @observed_model&.valid?
      rescue StandardError
        nil
      ensure
        @observer = nil
        @observed_model = nil
      end
      private_class_method :detach_observer
    end
  end
end
