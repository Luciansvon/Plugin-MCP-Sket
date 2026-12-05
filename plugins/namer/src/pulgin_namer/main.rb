# frozen_string_literal: true

# Main bootstrap for Sket Namer (toolbar, HtmlDialog bridge, observers, and MCP ecosystem registration).
require 'sketchup.rb'
require 'json'

require_relative 'core/inspector'
require_relative 'core/namer'
require_relative 'core/visibility_manager'
require_relative 'core/health_scanner'
require_relative 'core/geometry_tools'
require_relative 'core/ecosystem_bridge'
require_relative 'viewport/hud_tool'
require_relative 'viewport/native_callout'
require_relative 'viewport/object_focus'
require_relative 'viewport/auto_hover'

module PulginNamer
  class ModelEntitiesObserver < Sketchup::EntitiesObserver
    def onElementAdded(_entities, _entity)
      PulginNamer.schedule_overlay_refresh
      PulginNamer.schedule_panel_refresh
    end

    def onElementModified(_entities, _entity)
      PulginNamer.schedule_overlay_refresh
      PulginNamer.schedule_panel_refresh
    end

    def onElementRemoved(_entities, _entity_id)
      PulginNamer.schedule_overlay_refresh
      PulginNamer.schedule_panel_refresh
    end
  end

  class ModelObserver < Sketchup::ModelObserver
    def onTransactionCommit(_model)
      PulginNamer.schedule_overlay_refresh(immediate: true)
      PulginNamer.schedule_panel_refresh
    end

    def onTransactionUndo(_model)
      PulginNamer.schedule_overlay_refresh(immediate: true)
      PulginNamer.schedule_panel_refresh
    end

    def onTransactionRedo(_model)
      PulginNamer.schedule_overlay_refresh(immediate: true)
      PulginNamer.schedule_panel_refresh
    end

    def onActivePathChanged(_model)
      PulginNamer.schedule_selection_sync
    end
  end

  class SelectionObserver < Sketchup::SelectionObserver
    def onSelectionBulkChange(_selection)
      PulginNamer.schedule_selection_sync
    end

    def onSelectionCleared(_selection)
      PulginNamer.schedule_selection_sync
    end

    def onSelectionAdded(_selection, _entity)
      PulginNamer.schedule_selection_sync
    end

    def onSelectionRemoved(_selection, _entity)
      PulginNamer.schedule_selection_sync
    end

    def onSelectedRemoved(_selection, _entity)
      PulginNamer.schedule_selection_sync
    end
  end

  class AppObserver < Sketchup::AppObserver
    def onNewModel(model)
      PulginNamer.attach_model_observers(model)
      PulginNamer.schedule_panel_refresh(immediate: true)
    end

    alias onOpenModel onNewModel
    alias onActivateModel onNewModel

    def onQuit
      PulginNamer.shutdown_callout_ui
    end
  end

  class << self
    def activate_hud_tool(sequence_config: nil)
      model = Sketchup.active_model
      return unless model

      @sequence_config_state = sequence_config
      @active_hud = Viewport::HudTool.new(
        sequence_config: sequence_config,
        on_sequence_changed: lambda { |cfg|
          @sequence_config_state = cfg
          push_sequence_status(cfg)
        },
        on_model_edited: lambda {
          refresh_overlay_for(Sketchup.active_model)
          schedule_panel_refresh(immediate: true)
        },
        on_active_changed: lambda { |active|
          @hud_tool_active = active
          if active
            Viewport::NativeCalloutWindow.hide if defined?(Viewport::NativeCalloutWindow)
            if @overlay
              @overlay.hover_path = nil
              @overlay.hover_anchor = nil
            end
          end
        }
      )
      model.select_tool(@active_hud)
    end

    def hover_card_enabled?
      if @hover_card_enabled.nil?
        @hover_card_enabled = if Sketchup.respond_to?(:read_default)
                                Sketchup.read_default('PulginNamer', 'auto_hover_card', true) != false
                              else
                                true
                              end
      end
      @hover_card_enabled
    end

    def toggle_hover_card(enabled = nil)
      current = hover_card_enabled?
      @hover_card_enabled = enabled.nil? ? !current : !!enabled
      if Sketchup.respond_to?(:write_default)
        Sketchup.write_default('PulginNamer', 'auto_hover_card', @hover_card_enabled)
      end

      if @auto_hover
        @auto_hover.enabled = @hover_card_enabled
      elsif @hover_card_enabled
        ensure_auto_hover_tracker
      end

      model = Sketchup.active_model
      if @overlay
        @overlay.hover_card_enabled = @hover_card_enabled
        unless @hover_card_enabled
          @overlay.hover_path = nil
          @overlay.hover_anchor = nil
          unless Core::Inspector.path_valid?(@overlay.focus_path)
            Viewport::NativeCalloutWindow.hide if defined?(Viewport::NativeCalloutWindow)
          end
        end
        @overlay.enabled = @overlay.active?
      end
      model.active_view&.invalidate if model && model.valid?
      schedule_panel_refresh(immediate: true)
      @hover_card_enabled
    end

    def handle_hot_reload
      @auto_hover.stop if @auto_hover.respond_to?(:stop)
      @auto_hover = nil
      Viewport::NativeCalloutWindow.destroy if defined?(Viewport::NativeCalloutWindow)
      @app_observer ||= AppObserver.new
      if Sketchup.respond_to?(:remove_observer) && Sketchup.respond_to?(:add_observer)
        Sketchup.remove_observer(@app_observer)
        Sketchup.add_observer(@app_observer)
      end

      model = Sketchup.active_model
      if model && model.valid?
        attach_model_observers(model)
      else
        ensure_auto_hover_tracker
      end

      if @dialog && @dialog.visible?
        register_dialog_callbacks(@dialog)
        @dialog.set_file(File.join(__dir__, 'ui', 'eye_panel.html'))
      end
      schedule_panel_refresh(immediate: true)
    end

    def shutdown_callout_ui
      @auto_hover.stop if @auto_hover.respond_to?(:stop)
      @auto_hover = nil
      Viewport::NativeCalloutWindow.destroy if defined?(Viewport::NativeCalloutWindow)
    end

    def ensure_auto_hover_tracker
      return unless defined?(Viewport::AutoHoverTracker)

      @auto_hover ||= Viewport::AutoHoverTracker.new(
        on_hover_changed: lambda { |model, chain, anchor_pt|
          handle_auto_hover(model, chain, anchor_pt)
        },
        paused_check: lambda { !!@hud_tool_active || !hover_card_enabled? }
      )
      @auto_hover.enabled = hover_card_enabled?
      @auto_hover
    rescue StandardError
      nil
    end

    def handle_auto_hover(model, chain, anchor_pt)
      return unless model && model.valid?

      overlay = ensure_overlay(model)
      return unless overlay

      ctx = @auto_hover&.viewport_context
      overlay.viewport_context = ctx if ctx
      overlay.hover_card_enabled = hover_card_enabled?
      overlay.hover_path = chain ? Core::Inspector.build_instance_path(chain) : nil
      overlay.hover_anchor = anchor_pt
      overlay.enabled = overlay.active?
      if chain.nil? && !Core::Inspector.path_valid?(overlay.focus_path)
        Viewport::NativeCalloutWindow.hide if defined?(Viewport::NativeCalloutWindow)
      end
      model.active_view&.invalidate
    end

    def toggle_eye_panel
      @dialog ||= create_eye_dialog
      if @dialog.visible?
        @dialog.close
      else
        @dialog.show
      end
    end

    def show_eye_panel
      @dialog ||= create_eye_dialog
      if @dialog.visible?
        @dialog.bring_to_front
      else
        @dialog.show
      end
    end

    def toggle_thickness_heatmap(enabled = nil)
      @thickness_heatmap = enabled.nil? ? !@thickness_heatmap : !!enabled
      model = Sketchup.active_model
      refresh_overlay_for(model) if model && model.valid?
      schedule_panel_refresh(immediate: true)
      @thickness_heatmap
    end

    def handle_external_model_change
      model = Sketchup.active_model
      refresh_overlay_for(model) if model && model.valid?
      schedule_panel_refresh(immediate: true)
    end

    def schedule_overlay_refresh(immediate: false)
      model = Sketchup.active_model
      return unless model && model.valid?

      if @overlay_refresh_timer.is_a?(Integer)
        UI.stop_timer(@overlay_refresh_timer)
        @overlay_refresh_timer = nil
      end

      delay = immediate ? 0.04 : 0.18
      @overlay_refresh_timer = UI.start_timer(delay, false) do
        @overlay_refresh_timer = nil
        active = Sketchup.active_model
        refresh_overlay_for(active) if active && active.valid?
      end
    rescue StandardError
      nil
    end

    def schedule_panel_refresh(immediate: false)
      return unless @dialog && @dialog.visible?

      if @refresh_timer.is_a?(Integer)
        UI.stop_timer(@refresh_timer)
        @refresh_timer = nil
      end

      delay = immediate ? 0.05 : 0.25
      @refresh_timer = UI.start_timer(delay, false) do
        @refresh_timer = nil
        refresh_eye_dialog(@dialog) if @dialog && @dialog.visible?
      end
    rescue StandardError
      nil
    end

    def schedule_selection_sync(immediate: false)
      return if @syncing_selection
      return unless @dialog && @dialog.visible?

      if @selection_sync_timer.is_a?(Integer)
        UI.stop_timer(@selection_sync_timer)
        @selection_sync_timer = nil
      end

      delay = immediate ? 0.01 : 0.06
      @selection_sync_timer = UI.start_timer(delay, false) do
        @selection_sync_timer = nil
        if !@syncing_selection && @dialog && @dialog.visible?
          model = Sketchup.active_model
          if model && model.valid?
            exec_ui(@dialog, 'setSelection', { paths: current_selected_paths(model) })
          end
        end
      end
    rescue StandardError
      nil
    end

    def current_selected_paths(model)
      return [] unless model && model.valid?

      prefix = if model.respond_to?(:active_path) && model.active_path
                 model.active_path.to_a.select { |ent| ent && ent.valid? && ent.respond_to?(:persistent_id) }
               else
                 []
               end
      selection = model.respond_to?(:selection) && model.selection ? model.selection : []
      containers = selection.select { |ent| ent && ent.valid? && Core::Inspector.container_entity?(ent) }
      if containers.any?
        return containers.map { |ent| (prefix + [ent]).map(&:persistent_id).join('.') }.uniq
      end

      has_valid_selection = selection.any? { |ent| ent && ent.valid? }
      return [prefix.map(&:persistent_id).join('.')] if has_valid_selection && !prefix.empty?

      []
    rescue StandardError
      []
    end

    def attach_model_observers(model)
      if @observed_selection && @selection_observer
        begin
          @observed_selection.remove_observer(@selection_observer)
        rescue StandardError
          nil
        end
      end
      @observed_selection = nil

      if @observed_model && !@observed_model.equal?(model) && @observed_model.valid?
        begin
          @observed_model.remove_observer(@model_observer) if @model_observer
          @observed_model.entities.remove_observer(@entities_observer) if @entities_observer
        rescue StandardError
          nil
        end
      end
      @observed_model = nil

      return unless model && model.valid?

      @model_observer ||= ModelObserver.new
      @entities_observer ||= ModelEntitiesObserver.new
      @selection_observer ||= SelectionObserver.new
      model.remove_observer(@model_observer)
      model.entities.remove_observer(@entities_observer)
      model.selection.remove_observer(@selection_observer) if model.respond_to?(:selection) && model.selection
      model.add_observer(@model_observer)
      model.entities.add_observer(@entities_observer)
      if model.respond_to?(:selection) && model.selection
        model.selection.add_observer(@selection_observer)
        @observed_selection = model.selection
      end
      @observed_model = model
      ensure_auto_hover_tracker
      refresh_overlay_for(model)
    rescue StandardError
      nil
    end

    def ensure_overlay(model)
      return nil unless defined?(Viewport::EcosystemOverlay) && model && model.valid?

      legacy = model.overlays.find { |item| item.overlay_id == Viewport::EcosystemOverlay::LEGACY_FOCUS_ID }
      if legacy
        legacy.enabled = false if legacy.respond_to?(:enabled=)
        legacy.path = nil if legacy.respond_to?(:path=)
      end

      overlay = model.overlays.find { |item| item.overlay_id == Viewport::EcosystemOverlay::ID }
      unless overlay
        overlay = Viewport::EcosystemOverlay.new
        model.overlays.add(overlay)
      end
      @overlay = overlay
      overlay
    rescue StandardError
      nil
    end

    def refresh_overlay_for(model)
      overlay = ensure_overlay(model)
      return unless overlay

      overlay.hover_card_enabled = hover_card_enabled?
      overlay.highlight_unnamed = !!@highlight_unnamed
      overlay.thickness_heatmap = !!@thickness_heatmap
      overlay.refresh_model_data(model)
      model.active_view&.invalidate
    end

    def clear_focus_callout
      return unless @overlay

      @overlay.focus_path = nil
      @overlay.enabled = @overlay.active?
      unless @overlay.hover_card_enabled && Core::Inspector.path_valid?(@overlay.hover_path)
        Viewport::NativeCalloutWindow.hide if defined?(Viewport::NativeCalloutWindow)
      end
      view_model = Sketchup.active_model || @panel_model
      view_model&.active_view&.invalidate if view_model && view_model.valid?
    end

    def focus_model_path(model, path)
      leaf = Core::Inspector.path_leaf(path)
      unless Core::Inspector.path_valid?(path) && Core::Inspector.container_entity?(leaf)
        return { ok: false, error: 'not_found', message: 'Objek berpindah atau sudah dihapus. Muat ulang daftar.' }
      end

      nodes = path.respond_to?(:to_a) ? path.to_a : Array(path)
      if nodes.any? { |ent| Core::Inspector.read_vis_state(ent) == 'hidden' }
        return {
          ok: false,
          error: 'object_hidden',
          message: 'Objek sedang tersembunyi. Ubah tampilannya ke Utuh atau Tembus dulu agar terlihat.'
        }
      end

      view = model.active_view
      unless Viewport::ObjectFocus.focus(view, path)
        return { ok: false, error: 'empty_geometry', message: 'Objek ini tidak memiliki geometri untuk disorot.' }
      end

      overlay = ensure_overlay(model)
      if overlay
        overlay.focus_path = path
        overlay.refresh_model_data(model)
        view.invalidate
      end

      { ok: true, path: Core::Inspector.instance_path_string(path, leaf.persistent_id) }
    end

    private

    def toolbar_command(label, icon, &action)
      command = UI::Command.new(label, &action)
      command.tooltip = label
      command.small_icon = File.join(__dir__, 'ui', 'icons', "#{icon}-16.png")
      command.large_icon = File.join(__dir__, 'ui', 'icons', "#{icon}-24.png")
      command
    end

    def register_commands
      eye = toolbar_command('Buka Panel Sket Namer', 'eye') { toggle_eye_panel }
      hud = toolbar_command('Aktifkan Sorot 3D & Penama', 'hud') { activate_hud_tool }
      card = toolbar_command('Tampilkan / Sembunyikan Kartu Sorot Otomatis', 'card') { toggle_hover_card }
      card.set_validation_proc { hover_card_enabled? ? MF_CHECKED : MF_UNCHECKED }

      menu = UI.menu('Plugins').add_submenu(PLUGIN_NAME)
      menu.add_item(hud)
      menu.add_item(card)
      menu.add_item(eye)

      @toolbar = UI::Toolbar.new(PLUGIN_NAME)
      @toolbar.add_item(eye)
      @toolbar.add_item(card)
      @toolbar.add_item(hud)
      case @toolbar.get_last_state
      when TB_NEVER_SHOWN then @toolbar.show
      when TB_VISIBLE then @toolbar.restore
      end
    end

    def setup_observers
      @app_observer ||= AppObserver.new
      Sketchup.remove_observer(@app_observer) if Sketchup.respond_to?(:remove_observer)
      Sketchup.add_observer(@app_observer)
      ensure_auto_hover_tracker
      attach_model_observers(Sketchup.active_model) if Sketchup.active_model
    rescue StandardError
      nil
    end

    def create_eye_dialog
      html_path = File.join(__dir__, 'ui', 'eye_panel.html')
      dlg = UI::HtmlDialog.new(
        dialog_title: PLUGIN_NAME,
        preferences_key: 'com.shint.pulgin_namer.eye_panel',
        scrollable: false,
        resizable: true,
        width: 400,
        height: 640,
        min_width: 350,
        min_height: 480,
        style: UI::HtmlDialog::STYLE_DIALOG
      )
      dlg.set_file(html_path)
      dlg.set_on_closed do
        clear_focus_callout
        if @refresh_timer.is_a?(Integer)
          UI.stop_timer(@refresh_timer)
          @refresh_timer = nil
        end
        if @selection_sync_timer.is_a?(Integer)
          UI.stop_timer(@selection_sync_timer)
          @selection_sync_timer = nil
        end
        @dialog = nil
        @panel_model = nil
      end

      register_dialog_callbacks(dlg)
      dlg
    end

    def register_dialog_callbacks(dlg)
      dlg.add_action_callback('refresh_entities') { refresh_eye_dialog(dlg) }
      dlg.add_action_callback('activate_hud_tool') { activate_hud_tool }
      dlg.add_action_callback('clear_focus') do |_ctx|
        clear_focus_callout
        report_focus(dlg, nil, '')
      end
      dlg.add_action_callback('focus_entity') { |_ctx, path| focus_panel_entity(dlg, path) }

      dlg.add_action_callback('select_entity') do |_ctx, path_str|
        with_eye_model(dlg) do |model|
          res = select_paths_in_viewport(model, [path_str.to_s])
          send_action_feedback(dlg, res)
        end
      end

      dlg.add_action_callback('cycle_visibility') do |_ctx, path_str|
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.cycle_state(model, path_str.to_s)
          send_action_feedback(dlg, res)
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('bulk_visibility') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.apply_bulk_state(model, payload['paths'], payload['state'])
          send_action_feedback(dlg, res)
          if res[:ok] && res[:skipped_locked_count].to_i.positive?
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "#{res[:updated_count]} objek diperbarui (#{res[:skipped_locked_count]} terkunci dilewati)."
                    })
          end
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('bulk_select') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          res = select_paths_in_viewport(model, payload['paths'])
          send_action_feedback(dlg, res)
        end
      end

      dlg.add_action_callback('rename_entity') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          entity, _p = Core::Inspector.resolve_target(model, entity_path: payload['path'])
          res = Core::Namer.rename_entity(
            model,
            entity,
            payload['name'],
            rename_definition: !!payload['rename_definition']
          )
          send_action_feedback(dlg, res)
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('drop_entity') do |_ctx, path_str|
        with_eye_model(dlg) do |model|
          entity, inst_path = Core::Inspector.resolve_target(model, entity_path: path_str.to_s)
          res = Core::Namer.drop_to_surface(model, entity, instance_path: inst_path)
          send_action_feedback(dlg, res)
          if res[:ok]
            exec_ui(dlg, 'showNotice', { tone: 'info', message: res[:message].to_s })
          end
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('unhide_all_deep') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.unhide_all_deep(model, include_layers: false)
          send_action_feedback(dlg, res)
          if res[:ok] && res[:hidden_layers_count].to_i.positive?
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "Masih ada objek di #{res[:hidden_layers_count]} lapisan/Tag yang mati. Klik Nyalakan Lapisan bila perlu."
                    })
          end
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('unhide_layers') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.unhide_all_deep(model, include_layers: true)
          send_action_feedback(dlg, res)
          if res[:ok]
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "#{res[:layers_revealed_count]} lapisan yang mati telah dinyalakan."
                    })
          end
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('toggle_isolate') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          if Core::VisibilityManager.isolation_active?(model)
            res = Core::VisibilityManager.restore_isolation(model)
          else
            targets = Array(payload['paths']).reject(&:empty?)
            targets = model.selection.to_a if targets.empty?
            res = Core::VisibilityManager.isolate_targets(model, targets)
          end
          send_action_feedback(dlg, res)
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('toggle_unnamed_highlight') do |_ctx|
        @highlight_unnamed = !@highlight_unnamed
        model = Sketchup.active_model
        refresh_overlay_for(model) if model && model.valid?
        refresh_eye_dialog(dlg)
      end

      dlg.add_action_callback('toggle_thickness_heatmap') do |_ctx|
        active = toggle_thickness_heatmap
        exec_ui(dlg, 'showNotice', {
                  tone: 'info',
                  message: active ? 'Peta warna ketebalan papan diaktifkan.' : 'Peta ketebalan papan dimatikan.'
                })
      end

      dlg.add_action_callback('toggle_hover_card') do |_ctx|
        active = toggle_hover_card
        exec_ui(dlg, 'showNotice', {
                  tone: 'info',
                  message: active ? 'Kartu sorot otomatis diaktifkan.' : 'Kartu sorot otomatis disembunyikan.'
                })
      end

      dlg.add_action_callback('find_identical_groups') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::GeometryTools.find_identical_groups(model)
          if res[:ok] && res[:paths].any?
            select_paths_in_viewport(model, res[:paths])
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "Ditemukan #{res[:match_count]} grup kembar (#{res[:mergeable_count]} siap digabung)."
                    })
          else
            send_action_feedback(dlg, res)
          end
          exec_ui(dlg, 'setIdenticalResult', res)
        end
      end

      dlg.add_action_callback('merge_identical_groups') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::GeometryTools.merge_identical_groups(model)
          send_action_feedback(dlg, res)
          if res[:ok]
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "#{res[:merged_count]} grup kembar digabung menjadi komponen #{res[:component_name]}."
                    })
          end
          exec_ui(dlg, 'setIdenticalResult', res)
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('sync_names_to_tags') do |_ctx, scope|
        with_eye_model(dlg) do |model|
          res = Core::GeometryTools.sync_names_to_tags(model, scope: scope.to_s.empty? ? 'all' : scope.to_s)
          send_action_feedback(dlg, res)
          if res[:ok]
            created = res[:created_tags].any? ? " (#{res[:created_tags].length} Tag baru dibuat)" : ''
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "#{res[:updated_count]} objek disinkronkan ke Tag#{created}."
                    })
          end
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('save_preset') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.save_preset(model, payload['slot'], payload['label'])
          send_action_feedback(dlg, res)
        end
      end

      dlg.add_action_callback('rename_preset') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.rename_preset(model, payload['slot'], payload['label'])
          send_action_feedback(dlg, res)
        end
      end

      dlg.add_action_callback('delete_preset') do |_ctx, slot|
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.delete_preset(model, slot)
          send_action_feedback(dlg, res)
        end
      end

      dlg.add_action_callback('apply_preset') do |_ctx, slot|
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.apply_preset(model, slot)
          send_action_feedback(dlg, res)
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('switch_ab_option') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.switch_ab_option(model, payload['key'], payload['choice'])
          send_action_feedback(dlg, res)
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('toggle_loose_radar') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::VisibilityManager.toggle_loose_radar(model)
          send_action_feedback(dlg, res)
          refresh_overlay_for(model)
          report = Core::HealthScanner.scan(model)
          exec_ui(dlg, 'setHealthReport', report)
        end
      end

      dlg.add_action_callback('select_loose_geometry') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::HealthScanner.select_loose_geometry(model)
          send_action_feedback(dlg, res)
          if res[:ok]
            exec_ui(dlg, 'showNotice', { tone: 'info', message: "#{res[:selected_count]} geometri lepas dipilih di layar." })
          end
        end
      end

      dlg.add_action_callback('group_loose_geometry') do |_ctx|
        with_eye_model(dlg) do |model|
          res = Core::HealthScanner.group_loose_geometry(model)
          send_action_feedback(dlg, res)
          if res[:ok]
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "#{res[:grouped_count]} geometri lepas dibungkus jadi grup #{res[:name]}."
                    })
          end
          refresh_overlay_for(model)
          report = Core::HealthScanner.scan(model)
          exec_ui(dlg, 'setHealthReport', report)
        end
      end

      dlg.add_action_callback('start_sequence_mode') do |_ctx, raw|
        payload = parse_json_payload(raw)
        cfg = {
          prefix: payload['prefix'].to_s,
          index: [payload.fetch('index', 1).to_i, 1].max,
          digits: [[payload.fetch('digits', 2).to_i, 1].max, 6].min
        }
        activate_hud_tool(sequence_config: cfg)
        push_sequence_status(cfg)
      end

      dlg.add_action_callback('stop_sequence_mode') do |_ctx|
        @sequence_config_state = nil
        @active_hud&.update_sequence_mode(nil)
        push_sequence_status(nil)
      end

      dlg.add_action_callback('preview_batch_rename') do |_ctx, raw|
        payload = parse_json_payload(raw)
        model = Sketchup.active_model
        targets = selection_targets(model)
        preview = Core::Namer.preview_batch_rename(
          targets,
          pattern: payload['pattern'],
          category: payload['category'],
          start_index: payload.fetch('start_index', 1),
          digits: payload.fetch('digits', 2)
        )
        exec_ui(dlg, 'setBatchPreview', preview)
      end

      dlg.add_action_callback('apply_batch_rename') do |_ctx, raw|
        payload = parse_json_payload(raw)
        with_eye_model(dlg) do |model|
          targets = selection_targets(model)
          res = Core::Namer.apply_batch_rename(
            model,
            targets,
            pattern: payload['pattern'],
            category: payload['category'],
            start_index: payload.fetch('start_index', 1),
            digits: payload.fetch('digits', 2)
          )
          send_action_feedback(dlg, res)
          if res[:ok]
            exec_ui(dlg, 'showNotice', {
                      tone: 'info',
                      message: "#{res[:renamed_count]} objek berhasil dinamai."
                    })
          end
          refresh_overlay_for(model)
        end
      end

      dlg.add_action_callback('run_health_scan') do |_ctx|
        model = Sketchup.active_model
        report = Core::HealthScanner.scan(model)
        exec_ui(dlg, 'setHealthReport', report)
      end

      dlg
    end

    def selection_targets(model)
      return [] unless model && model.valid?

      prefix = model.respond_to?(:active_path) && model.active_path ? model.active_path.to_a : []
      model.selection.select { |e| e.valid? && Core::Inspector.container_entity?(e) }.map do |ent|
        [ent, Sketchup::InstancePath.new(prefix + [ent])]
      end
    end

    def select_paths_in_viewport(model, raw_paths)
      paths = Array(raw_paths).map(&:to_s).reject(&:empty?)
      return { ok: false, error: 'invalid_arguments', message: 'Tidak ada objek untuk dipilih.' } if paths.empty?

      active_set = model.respond_to?(:active_entities) ? model.active_entities : model.entities
      selected = []
      seen = {}
      fell_back_to_parent = false

      paths.each do |path_str|
        inst_path = Core::Inspector.resolve_path(model, path_str)
        next unless Core::Inspector.path_valid?(inst_path)

        leaf = Core::Inspector.path_leaf(inst_path)
        target = if active_set.include?(leaf)
                   leaf
                 else
                   fell_back_to_parent = true
                   nodes = inst_path.respond_to?(:to_a) ? inst_path.to_a : Array(inst_path)
                   nodes.reverse.find { |ent| ent.valid? && active_set.include?(ent) }
                 end
        next unless target && target.valid? && !seen[target.entityID]

        seen[target.entityID] = true
        selected << target
      end

      if selected.empty?
        return {
          ok: false,
          error: 'not_in_active_context',
          message: 'Objek berada di luar grup yang sedang kamu buka. Keluar dari edit grup dulu untuk memilihnya.'
        }
      end

      if @selection_sync_timer.is_a?(Integer)
        UI.stop_timer(@selection_sync_timer)
        @selection_sync_timer = nil
      end

      @syncing_selection = true
      begin
        model.selection.clear
        model.selection.add(selected)
      ensure
        @syncing_selection = false
      end
      model.active_view&.invalidate
      if fell_back_to_parent
        return {
          ok: true,
          selected_count: selected.length,
          message: 'Dipilih grup induknya di konteks aktif (klik 2x grup induk untuk masuk).'
        }
      end

      { ok: true, selected_count: selected.length }
    end

    def with_eye_model(dialog)
      model = Sketchup.active_model
      unless model && model.valid?
        exec_ui(dialog, 'showNotice', { tone: 'error', message: 'Buka model SketchUp terlebih dahulu.' })
        refresh_eye_dialog(dialog)
        return
      end

      @panel_model = model
      yield model
      refresh_eye_dialog(dialog)
    rescue StandardError => error
      show_eye_error(dialog, error)
    end

    def refresh_eye_dialog(dialog)
      model = Sketchup.active_model
      clear_focus_callout unless model.equal?(@panel_model)
      @panel_model = model

      items = @panel_model && @panel_model.valid? ? Core::Inspector.collect_hierarchy(@panel_model) : []
      payload = {
        items: items.map { |i| format_ui_item(i) },
        isolationActive: Core::VisibilityManager.isolation_active?(@panel_model),
        looseRadarActive: Core::VisibilityManager.loose_radar_active?(@panel_model),
        highlightUnnamed: !!@highlight_unnamed,
        thicknessHeatmapActive: !!@thickness_heatmap,
        hoverCardEnabled: hover_card_enabled?,
        presets: Core::VisibilityManager.list_presets(@panel_model),
        abOptions: Core::VisibilityManager.list_ab_options(@panel_model),
        hiddenLayersCount: Core::VisibilityManager.count_hidden_layer_containers(@panel_model),
        mcpConnected: Core::EcosystemBridge.mcp_connected?,
        modelTitle: @panel_model && @panel_model.valid? ? (@panel_model.title.empty? ? 'Model Tanpa Judul' : @panel_model.title) : nil,
        selectedPaths: current_selected_paths(@panel_model),
        sequenceConfig: @sequence_config_state
      }
      exec_ui(dialog, 'setState', payload)
    rescue StandardError => error
      show_eye_error(dialog, error)
    end

    def format_ui_item(item)
      {
        id: item[:id],
        path: item[:path],
        parentPath: item[:parent_path],
        depth: item[:tree_depth].to_i,
        hasChildren: item[:has_children],
        type: item[:type],
        context: item[:context],
        name: item[:name],
        rawName: item[:raw_name],
        dims: "#{item[:width]} x #{item[:depth]} x #{item[:height]}",
        widthMm: item[:width_mm],
        depthMm: item[:depth_mm],
        heightMm: item[:height_mm],
        unnamed: item[:unnamed],
        locked: item[:locked],
        sharedDef: item[:shared_definition],
        nonUniformScale: item[:non_uniform_scale],
        oddDimension: item[:odd_dimension],
        visState: item[:vis_state],
        ancestorHidden: item[:ancestor_hidden],
        layerName: item[:layer_name],
        layerHidden: item[:layer_hidden]
      }
    end

    def focus_panel_entity(dialog, path_id)
      model = Sketchup.active_model
      unless model && model.equal?(@panel_model)
        refresh_eye_dialog(dialog)
        return report_focus(dialog, nil, 'Model aktif berubah. Pilih objek dari daftar terbaru.')
      end

      path = Core::Inspector.resolve_path(model, path_id.to_s)
      res = focus_model_path(model, path)
      if res[:ok]
        report_focus(dialog, res[:path], '')
      else
        report_focus(dialog, nil, res[:message])
      end
    rescue StandardError => error
      warn "Sket Namer Focus: #{error.message}"
      report_focus(dialog, nil, 'Gagal memusatkan kamera ke objek. Muat ulang daftar lalu coba lagi.')
    end

    def push_sequence_status(cfg)
      return unless @dialog && @dialog.visible?

      exec_ui(@dialog, 'setSequenceStatus', cfg)
    end

    def send_action_feedback(dialog, res)
      return unless res.is_a?(Hash)

      if res[:ok] == false
        exec_ui(dialog, 'showNotice', { tone: 'error', message: res[:message].to_s })
      elsif res[:message] && !res[:message].to_s.empty?
        exec_ui(dialog, 'showNotice', { tone: 'info', message: res[:message].to_s })
      end
    end

    def report_focus(dialog, path, message)
      clear_focus_callout unless path
      exec_ui(dialog, 'setFocus', { path: path, message: message })
    end

    def show_eye_error(dialog, error)
      warn "Sket Namer Panel: #{error.message}"
      exec_ui(dialog, 'setError', true)
    end

    def exec_ui(dialog, method_name, data)
      return unless dialog && dialog.visible?

      json = JSON.generate(data).gsub("\u2028", '\\u2028').gsub("\u2029", '\\u2029')
      dialog.execute_script("window.PulginNamerUI && window.PulginNamerUI.#{method_name}(#{json});")
    end

    def parse_json_payload(raw)
      return raw if raw.is_a?(Hash)
      return {} unless raw.is_a?(String) && !raw.empty?

      JSON.parse(raw)
    rescue JSON::ParserError
      {}
    end
  end

  unless file_loaded?(__FILE__)
    register_commands
    setup_observers
    file_loaded(__FILE__)
  end
  Core::EcosystemBridge.register!(force: true)
end
