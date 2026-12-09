# frozen_string_literal: true

require 'json'
require_relative '../config/constants'
require_relative '../api'
require_relative '../tools/bevel_tool'
require_relative '../tools/boolean_pick_tool'
require_relative 'profile_preview_overlay'

module Bima
  module CadOps
    class DialogController
      RIBBON_MIN_HEIGHT = 46 unless const_defined?(:RIBBON_MIN_HEIGHT, false)
      RIBBON_MAX_HEIGHT = 86 unless const_defined?(:RIBBON_MAX_HEIGHT, false)

      attr_reader :selection_mode, :component_mode, :boolean_target, :boolean_cutter

      def initialize
        @active_tab = 'bevel'
        @layout_mode = 'ribbon'
        @theme = 'light'
        @selection_mode = 'edge'
        @component_mode = 'reject'
        @bevel = {
          'profile_id' => 'fillet',
          'width_mm' => 3.0,
          'height_mm' => 3.0,
          'link_offsets' => true,
          'segments' => 6,
          'flip' => false,
          'invert' => false,
          'soften' => true,
          'corner_mode' => 'round'
        }
        @create = {
          'mode' => 'shell',
          'thickness_mm' => 5.0,
          'open_face' => 'top',
          'thicken_mm' => 18.0,
          'direction' => 'out',
          'loft_segments' => 6,
          'closed_caps' => true,
          'soften' => true
        }
        @deform = {
          'mode' => 'taper',
          'axis' => 'Z',
          'amount' => 8.0,
          'stretch_mm' => 20.0,
          'segments' => 12
        }
        @boolean = {
          'operation' => 'subtract',
          'keep_cutter' => false,
          'slice_axis' => 'X',
          'slice_pos' => 50,
          'slice_keep' => 'both'
        }
        @tools = {
          'action' => 'close_hole',
          'mirror_axis' => 'X',
          'mirror_copy' => true,
          'remove_coplanar' => true,
          'lock_raw_stock' => true
        }
        @ready = false
        @bevel_tool = nil
        @boolean_tool = nil
        @boolean_target = nil
        @boolean_cutter = nil
      end

      def show
        if @dialog && @dialog.visible?
          @dialog.bring_to_front
          push_state
          return
        end

        dialog = UI::HtmlDialog.new(
          dialog_title: NAME,
          resizable: true,
          scrollable: false,
          use_content_size: true,
          **dialog_layout
        )
        @dialog = dialog
        @ready = false
        bind_callbacks(dialog)
        dialog.set_file(panel_file)
        dialog.show
        observe_model_activation
        observe_active_model
      end

      def show_at(tab: nil, submode: nil, activate_tool: nil)
        @active_tab = tab.to_s if %w[bevel create deform boolean tools].include?(tab.to_s)
        if submode
          case @active_tab
          when 'create'
            @create['mode'] = submode.to_s if %w[shell thicken loft].include?(submode.to_s)
          when 'boolean'
            @boolean['operation'] = submode.to_s if (Engines::BooleanEngine::OPERATIONS + ['slice']).include?(submode.to_s)
          when 'tools'
            @tools['action'] = submode.to_s if %w[clean close_hole mirror lock_bom].include?(submode.to_s)
          end
        end

        show
        if activate_tool == :bevel
          activate_bevel_tool
        elsif activate_tool == :boolean
          activate_boolean_tool
        else
          push_state
        end
      end

      def visible?
        !!(@dialog && @dialog.visible?)
      end

      def close_for_reload
        model = Sketchup.active_model
        if (@bevel_tool&.active? || @boolean_tool&.active?) && model&.valid?
          model.select_tool(nil)
        end
        detach_observers
        close_dialog
      end

      def reload
        return unless @dialog && @dialog.visible?

        @ready = false
        @dialog.set_file(panel_file)
        observe_active_model
      end

      def refresh_from_hub
        return unless @ready && @dialog && @dialog.visible?

        push_state
      end

      def on_viewport_selection_changed
        push_state
      end

      def set_boolean_pair(target, cutter)
        @boolean_target = target&.valid? ? target : nil
        @boolean_cutter = cutter&.valid? ? cutter : nil
        push_state
      end

      def apply_boolean_from_tool!
        handle_boolean_apply
      end

      def update_bevel_params(patch)
        apply_bevel_patch(patch)
        push_state
      end

      def bevel_engine_params
        w_mm = [@bevel['width_mm'].to_f, 0.1].max
        h_mm = @bevel['link_offsets'] ? w_mm : [@bevel['height_mm'].to_f, 0.1].max
        {
          profile_id: @bevel['profile_id'],
          offset_w: w_mm / MM_PER_INCH,
          offset_h: h_mm / MM_PER_INCH,
          link_offsets: !!@bevel['link_offsets'],
          segments: @bevel['segments'].to_i,
          flip: !!@bevel['flip'],
          invert: !!@bevel['invert'],
          soften: !!@bevel['soften'],
          corner_mode: @bevel['corner_mode']
        }
      end

      private

      def panel_file
        File.join(__dir__, 'web', 'index.html')
      end

      def bevel_tool
        @bevel_tool ||= Tools::BevelTool.new(controller: self)
      end

      def boolean_tool
        @boolean_tool ||= Tools::BooleanPickTool.new(controller: self)
      end

      def dialog_layout
        if @layout_mode == 'ribbon'
          { preferences_key: 'bima.cadops_studio.ribbon.v4', width: 980, height: 50,
            min_width: 760, min_height: RIBBON_MIN_HEIGHT, max_height: RIBBON_MAX_HEIGHT, style: UI::HtmlDialog::STYLE_UTILITY }
        else
          { preferences_key: 'bima.cadops_studio.panel.v4', width: 364, height: 678,
            min_width: 320, min_height: 520, style: UI::HtmlDialog::STYLE_DIALOG }
        end
      end

      def close_dialog
        previous = @dialog
        @dialog = nil
        @ready = false
        stop_refresh_timer
        clear_profile_preview
        previous.close if previous&.visible?
      end

      def bind_callbacks(dialog)
        dialog.add_action_callback('panel_ready') do |_ctx|
          next unless @dialog.equal?(dialog)

          @ready = true
          sync_bevel_tool_selection
          push_state
        end
        dialog.add_action_callback('set_theme') do |_ctx, theme|
          @theme = %w[dark light].include?(theme.to_s) ? theme.to_s : 'dark'
          push_state
        end
        dialog.add_action_callback('set_ribbon_height') do |_ctx, height|
          next unless @dialog.equal?(dialog) && @layout_mode == 'ribbon'

          requested = Integer(height, exception: false)
          next unless requested

          width, current_height = dialog.get_content_size
          target_height = requested.clamp(RIBBON_MIN_HEIGHT, RIBBON_MAX_HEIGHT)
          dialog.set_content_size(width, target_height) if width && current_height != target_height
        end
        dialog.add_action_callback('set_layout_mode') do |_ctx, mode|
          next unless @dialog.equal?(dialog)
          next unless %w[panel ribbon].include?(mode) && mode != @layout_mode

          @layout_mode = mode
          # HtmlDialog size limits are set at construction.
          close_dialog
          show
        end
        dialog.add_action_callback('set_tab') do |_ctx, tab|
          @active_tab = %w[bevel create deform boolean tools].include?(tab.to_s) ? tab.to_s : 'bevel'
          push_state
        end
        dialog.add_action_callback('set_component_mode') do |_ctx, mode|
          @component_mode = VALID_COMPONENT_MODES.include?(mode.to_s) ? mode.to_s : 'reject'
          push_state
        end
        dialog.add_action_callback('update_bevel') do |_ctx, raw|
          patch = parse_hash(raw)
          if patch.key?('selection_mode')
            sm = patch.delete('selection_mode').to_s
            @selection_mode = sm if %w[edge loop face object].include?(sm)
          end
          apply_bevel_patch(patch)
          bevel_tool.recompute_preview
          Sketchup.active_model&.active_view&.invalidate
          push_state
        end
        dialog.add_action_callback('update_deform') do |_ctx, raw|
          patch = parse_hash(raw)
          @deform['mode'] = patch['mode'].to_s if Engines::DeformEngine::MODES.include?(patch['mode'].to_s)
          @deform['axis'] = patch['axis'].to_s.upcase if Engines::DeformEngine::AXES.include?(patch['axis'].to_s.upcase)
          @deform['amount'] = Float(patch['amount']) if patch.key?('amount') && Float(patch['amount'], exception: false)
          @deform['stretch_mm'] = Float(patch['stretch_mm']) if patch.key?('stretch_mm') && Float(patch['stretch_mm'], exception: false)
          @deform['segments'] = [[patch['segments'].to_i, 2].max, 48].min if patch.key?('segments')
          push_state
        end
        dialog.add_action_callback('update_create') do |_ctx, raw|
          patch = parse_hash(raw)
          @create['mode'] = patch['mode'].to_s if %w[shell thicken loft].include?(patch['mode'].to_s)
          if patch.key?('thickness_mm')
            v = Float(patch['thickness_mm'], exception: false)
            @create['thickness_mm'] = v.round(2) if v && v.finite? && v > 0.0
          end
          @create['open_face'] = patch['open_face'].to_s if Engines::ShellEngine::OPEN_FACES.include?(patch['open_face'].to_s)
          if patch.key?('thicken_mm')
            v = Float(patch['thicken_mm'], exception: false)
            @create['thicken_mm'] = v.round(2) if v && v.finite? && v > 0.0
          end
          @create['direction'] = patch['direction'].to_s if Engines::ThickenEngine::DIRECTIONS.include?(patch['direction'].to_s)
          @create['loft_segments'] = [[patch['loft_segments'].to_i, 1].max, 24].min if patch.key?('loft_segments')
          @create['closed_caps'] = !!patch['closed_caps'] if patch.key?('closed_caps')
          @create['soften'] = !!patch['soften'] if patch.key?('soften')
          push_state
        end
        dialog.add_action_callback('update_boolean') do |_ctx, raw|
          patch = parse_hash(raw)
          if (Engines::BooleanEngine::OPERATIONS + ['slice']).include?(patch['operation'].to_s)
            @boolean['operation'] = patch['operation'].to_s
          end
          @boolean['keep_cutter'] = !!patch['keep_cutter'] if patch.key?('keep_cutter')
          @boolean['slice_axis'] = patch['slice_axis'].to_s.upcase if Engines::SliceEngine::AXES.include?(patch['slice_axis'].to_s.upcase)
          if patch.key?('slice_pos')
            v = Float(patch['slice_pos'], exception: false)
            @boolean['slice_pos'] = [[v.round(1), 2.0].max, 98.0].min if v && v.finite?
          end
          @boolean['slice_keep'] = patch['slice_keep'].to_s if Engines::SliceEngine::KEEP_MODES.include?(patch['slice_keep'].to_s)
          push_state
        end
        dialog.add_action_callback('swap_boolean_targets') do |_ctx|
          @boolean_target, @boolean_cutter = @boolean_cutter, @boolean_target
          boolean_tool.set_pair(@boolean_target, @boolean_cutter) if @boolean_tool
          Sketchup.active_model&.active_view&.invalidate if Sketchup.active_model&.respond_to?(:active_view)
          push_state
        end
        dialog.add_action_callback('update_tools') do |_ctx, raw|
          patch = parse_hash(raw)
          @tools['action'] = patch['action'].to_s if %w[clean close_hole mirror lock_bom].include?(patch['action'].to_s)
          @tools['mirror_axis'] = patch['mirror_axis'].to_s.upcase if Engines::MirrorEngine::AXES.include?(patch['mirror_axis'].to_s.upcase)
          @tools['mirror_copy'] = !!patch['mirror_copy'] if patch.key?('mirror_copy')
          @tools['remove_coplanar'] = !!patch['remove_coplanar'] if patch.key?('remove_coplanar')
          @tools['lock_raw_stock'] = !!patch['lock_raw_stock'] if patch.key?('lock_raw_stock')
          push_state
        end
        dialog.add_action_callback('pick_viewport') do |_ctx|
          if @active_tab == 'boolean'
            activate_boolean_tool
          else
            activate_bevel_tool
          end
        end
        dialog.add_action_callback('clear_selection') do |_ctx|
          clear_all_selection
        end
        dialog.add_action_callback('apply_active') do |_ctx|
          handle_apply_active
        end
        dialog.add_action_callback('run_tool_action') do |_ctx, action_name|
          @tools['action'] = action_name.to_s if %w[clean close_hole mirror lock_bom].include?(action_name.to_s)
          handle_tools_apply
        end
        dialog.set_on_closed do
          next unless @dialog.equal?(dialog)

          @ready = false
          @dialog = nil
          clear_profile_preview
          detach_observers
          stop_refresh_timer
        end
      end

      def apply_bevel_patch(patch)
        return unless patch.is_a?(Hash)

        if patch.key?('profile_id')
          @bevel['profile_id'] = Engines::BevelProfiles.find_profile(patch['profile_id'])[:id]
        end
        @bevel['link_offsets'] = !!patch['link_offsets'] if patch.key?('link_offsets')
        @bevel['flip'] = !!patch['flip'] if patch.key?('flip')
        @bevel['invert'] = !!patch['invert'] if patch.key?('invert')
        @bevel['soften'] = !!patch['soften'] if patch.key?('soften')
        if patch.key?('corner_mode') && %w[round sharp].include?(patch['corner_mode'].to_s)
          @bevel['corner_mode'] = patch['corner_mode'].to_s
        end
        if patch.key?('segments')
          @bevel['segments'] = [[patch['segments'].to_i, 1].max, 24].min
        end
        if patch.key?('width_mm')
          val = Float(patch['width_mm'], exception: false)
          if val && val.finite? && val > 0.0
            @bevel['width_mm'] = val.round(2)
            @bevel['height_mm'] = @bevel['width_mm'] if @bevel['link_offsets']
          end
        end
        if patch.key?('height_mm')
          val = Float(patch['height_mm'], exception: false)
          if val && val.finite? && val > 0.0
            @bevel['height_mm'] = val.round(2)
            @bevel['width_mm'] = @bevel['height_mm'] if @bevel['link_offsets']
          end
        end
      end

      def activate_bevel_tool
        model = Sketchup.active_model
        return push_toast('Open a SketchUp model first.', 'warn') unless model && model.valid?

        @active_tab = 'bevel'
        model.select_tool(bevel_tool)
        push_state
      end

      def activate_boolean_tool
        model = Sketchup.active_model
        return push_toast('Open a SketchUp model first.', 'warn') unless model && model.valid?

        @active_tab = 'boolean'
        boolean_tool.set_pair(@boolean_target, @boolean_cutter)
        model.select_tool(boolean_tool)
        push_state
      end

      def clear_all_selection
        bevel_tool.clear
        boolean_tool.clear
        @boolean_target = nil
        @boolean_cutter = nil
        model = Sketchup.active_model
        model.selection.clear if model && model.valid? && model.selection.respond_to?(:clear)
        model&.active_view&.invalidate if model&.respond_to?(:active_view)
        push_state
      end

      def handle_apply_active
        case @active_tab
        when 'bevel'
          res = bevel_tool.apply!
          if res['ok']
            push_toast("Bevel applied (#{res['edges_beveled']} edges).", 'success')
          else
            push_toast(res['message'] || 'Select edges or object first.', 'warn')
          end
          push_state
        when 'create'
          handle_create_apply
        when 'deform'
          model = active_model
          res = API.apply_deform(
            model,
            mode: @deform['mode'],
            axis: @deform['axis'],
            amount: @deform['amount'],
            stretch_mm: @deform['stretch_mm'],
            segments: @deform['segments'],
            component_mode: @component_mode,
            manage_operation: true
          )
          push_toast("#{@deform['mode'].capitalize} applied on #{res['target_name']}.", 'success')
          push_state
        when 'boolean'
          handle_boolean_apply
        when 'tools'
          handle_tools_apply
        end
      rescue ArgumentError => error
        push_toast(error.message, 'warn')
        push_state
      end

      def handle_create_apply
        model = active_model
        case @create['mode']
        when 'shell'
          res = API.apply_shell(
            model,
            thickness_mm: @create['thickness_mm'],
            open_face: @create['open_face'],
            component_mode: @component_mode,
            manage_operation: true
          )
          msg = "Shell #{res['thickness_mm']}mm (#{res['open_face']}) applied."
          msg += " #{res['warnings'].first}" unless Array(res['warnings']).empty?
          push_toast(msg, 'success')
        when 'thicken'
          res = API.apply_thicken(
            model,
            thickness_mm: @create['thicken_mm'],
            direction: @create['direction'],
            component_mode: @component_mode,
            manage_operation: true
          )
          push_toast("Thickened #{res['thickness_mm']}mm (#{res['direction']}).", 'success')
        when 'loft'
          res = API.apply_loft(
            model,
            segments: @create['loft_segments'],
            closed_caps: @create['closed_caps'],
            soften: @create['soften'],
            manage_operation: true
          )
          push_toast("Loft created (#{res['profiles_used']} profiles, #{res['face_count']} faces).", 'success')
        end
        push_state
      rescue ArgumentError => error
        push_toast(error.message, 'warn')
        push_state
      end

      def handle_boolean_apply
        model = active_model
        if @boolean['operation'] == 'slice'
          res = API.apply_slice(
            model,
            axis: @boolean['slice_axis'],
            position_pct: @boolean['slice_pos'],
            keep_mode: @boolean['slice_keep'],
            component_mode: @component_mode,
            manage_operation: true
          )
          extra = Array(res['created_names']).empty? ? '' : ' into 2 solid parts'
          push_toast("Sliced #{res['axis']} at #{res['position_pct']}%#{extra}.", 'success')
          push_state
          return
        end

        sync_boolean_selection(model) unless @boolean_target&.valid? && @boolean_cutter&.valid?
        unless @boolean_target&.valid? && @boolean_cutter&.valid?
          raise ArgumentError, 'Select Target (A) then Cutter (B) first.'
        end

        prefix = active_path_prefix(model)
        t_path = entity_id_path(prefix, @boolean_target)
        c_path = entity_id_path(prefix, @boolean_cutter)

        res = API.apply_boolean(
          model,
          operation: @boolean['operation'],
          keep_cutter: @boolean['keep_cutter'],
          target_path: t_path,
          cutter_path: c_path,
          component_mode: @component_mode,
          manage_operation: true
        )
        @boolean_cutter = nil unless @boolean['keep_cutter'] && @boolean_cutter&.valid?
        boolean_tool.set_pair(@boolean_target, @boolean_cutter) if @boolean_tool

        if @boolean['operation'] == 'split'
          parts = Array(res['created_names']).length + 1
          push_toast("Split into #{parts} solid parts.", 'success')
        else
          push_toast("#{@boolean['operation'].capitalize} done.", 'success')
        end
        push_state
      rescue ArgumentError => error
        push_toast(error.message, 'warn')
        push_state
      end

      def handle_tools_apply
        model = active_model
        case @tools['action']
        when 'close_hole'
          res = API.close_holes(
            model,
            component_mode: @component_mode,
            lock_raw_stock: @tools['lock_raw_stock'],
            manage_operation: true
          )
          if res['faces_added'].to_i.positive?
            push_toast("Closed #{res['faces_added']} holes (#{res['manifold'] ? 'Solid OK' : 'Repaired'}).", 'success')
          else
            push_toast("Clean: #{res['stray_removed']} stray removed (no open holes).", 'info')
          end
        when 'mirror'
          res = API.apply_mirror(
            model,
            axis: @tools['mirror_axis'],
            keep_original: @tools['mirror_copy'],
            manage_operation: true
          )
          push_toast("Mirrored #{res['target_name']} (#{@tools['mirror_axis']}).", 'success')
        when 'lock_bom'
          res = API.lock_raw_stock(model, manage_operation: true)
          bounds = res.dig('metadata', 'raw_stock_bounds_mm')
          push_toast("BOM locked (#{Array(bounds).join(' x ')} mm).", 'success')
        else
          res = API.sanitize_mesh(
            model,
            component_mode: @component_mode,
            remove_coplanar: @tools['remove_coplanar'],
            lock_raw_stock: @tools['lock_raw_stock'],
            manage_operation: true
          )
          push_toast("Cleaned #{res['removed_stray_edges']} stray, #{res['removed_coplanar_edges']} coplanar.", 'success')
        end
        push_state
      rescue ArgumentError => error
        push_toast(error.message, 'warn')
        push_state
      end

      def sync_bevel_tool_selection
        model = Sketchup.active_model
        return unless model && model.valid?

        bevel_tool.sync_from_model_selection(model)
        sync_boolean_selection(model)
      end

      def sync_boolean_selection(model)
        @boolean_target = nil unless @boolean_target&.valid?
        @boolean_cutter = nil unless @boolean_cutter&.valid?

        containers = Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
        if containers.empty?
          unless boolean_tool.active?
            @boolean_target = nil
            @boolean_cutter = nil
          end
        elsif containers.length == 1
          @boolean_target = containers[0]
          @boolean_cutter = nil unless boolean_tool.active? && @boolean_cutter != @boolean_target
        else
          if @boolean_target && containers.include?(@boolean_target)
            unless @boolean_cutter && @boolean_cutter != @boolean_target && containers.include?(@boolean_cutter)
              @boolean_cutter = containers.find { |c| c != @boolean_target }
            end
          elsif @boolean_cutter && containers.include?(@boolean_cutter)
            @boolean_target = containers.find { |c| c != @boolean_cutter }
          else
            @boolean_target = containers[0]
            @boolean_cutter = containers[1]
          end
        end

        boolean_tool.set_pair(@boolean_target, @boolean_cutter) if @boolean_tool
      end

      def active_path_prefix(model)
        return [] unless model.respond_to?(:active_path)

        Array(model.active_path).select(&:valid?).map do |node|
          (node.respond_to?(:persistent_id) ? node.persistent_id : node.entityID).to_s
        end
      end

      def entity_id_path(prefix, entity)
        pid = (entity.respond_to?(:persistent_id) ? entity.persistent_id : entity.entityID).to_s
        (prefix + [pid]).join('.')
      end

      def entity_display_name(entity)
        return nil unless entity&.valid?

        raw = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
        return raw unless raw.empty?

        def_name = entity.respond_to?(:definition) && entity.definition ? entity.definition.name.to_s.strip : ''
        pid = entity.respond_to?(:persistent_id) ? entity.persistent_id : entity.entityID
        def_name.empty? ? "Group ##{pid}" : "#{def_name} ##{pid}"
      end

      def active_model
        model = Sketchup.active_model
        raise ArgumentError, 'Open a SketchUp model first.' unless model && model.valid?

        model
      end

      def build_state
        model = Sketchup.active_model
        containers = model && model.valid? ? Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) } : []
        inspection = nil
        preflight = nil

        if model && model.valid? && containers.length == 1
          begin
            inspection = API.inspect_target(model)
            preflight = API.preflight_check(
              model,
              operation: @active_tab == 'deform' ? @deform['mode'] : 'bevel',
              params: { 'distance_mm' => [@bevel['width_mm'].to_f, @bevel['height_mm'].to_f].max },
              component_mode: @component_mode
            )
          rescue ArgumentError
            inspection = nil
          end
        end

        plan = bevel_tool.plan
        bevel_edge_count = bevel_tool.selected_edges.count(&:valid?)
        bevel_warnings = plan ? Array(plan[:warnings]) : []

        faces_count = model && model.valid? ? model.selection.grep(Sketchup::Face).count(&:valid?) : 0
        {
          'version' => VERSION,
          'theme' => @theme,
          'layout_mode' => @layout_mode,
          'active_tab' => @active_tab,
          'selection_mode' => @selection_mode,
          'component_mode' => @component_mode,
          'tool_active' => bevel_tool.active? || boolean_tool.active?,
          'bevel' => @bevel.merge(
            'supports_segments' => Engines::BevelProfiles.supports_segments?(@bevel['profile_id']),
            'edge_count' => bevel_edge_count,
            'source_label' => bevel_tool.source_label,
            'warnings' => bevel_warnings
          ),
          'create' => @create,
          'profiles' => Engines::BevelProfiles.all_profiles,
          'deform' => @deform,
          'boolean' => @boolean.merge(
            'target_name' => entity_display_name(@boolean_target),
            'cutter_name' => entity_display_name(@boolean_cutter),
            'ready' => !!(@boolean_target&.valid? && @boolean_cutter&.valid? && @boolean_target != @boolean_cutter)
          ),
          'tools' => @tools,
          'selection_count' => containers.length,
          'face_selection_count' => faces_count,
          'inspection' => inspection,
          'preflight' => preflight
        }
      end

      def push_state
        return unless @ready && @dialog && @dialog.visible?

        state = build_state
        payload = JSON.generate(state)
        @dialog.execute_script("window.cadopsStudio && window.cadopsStudio.render(#{payload});")
        sync_profile_preview(state)
      rescue StandardError
        nil
      end

      def sync_profile_preview(state)
        model = Sketchup.active_model
        show_preview = @layout_mode == 'ribbon' &&
                       defined?(ProfilePreviewOverlay) && model&.valid? && model.respond_to?(:overlays)
        clear_profile_preview if !show_preview || @profile_preview_model != model || !@profile_preview&.valid?
        return unless show_preview

        unless @profile_preview
          preview = ProfilePreviewOverlay.new
          return unless model.overlays.add(preview)

          @profile_preview = preview
          @profile_preview_model = model
          preview.enabled = true
        end
        model.active_view.invalidate if @profile_preview.update(state, bevel_engine_params)
      end

      def clear_profile_preview
        model = @profile_preview_model
        preview = @profile_preview
        @profile_preview_model = nil
        @profile_preview = nil
        return unless model&.valid? && preview&.valid?

        model.overlays.remove(preview)
        model.active_view.invalidate
      end

      def push_toast(message, kind = 'info')
        return unless @ready && @dialog && @dialog.visible?

        @dialog.execute_script("window.cadopsStudio && window.cadopsStudio.showToast(#{JSON.generate(message.to_s)}, #{JSON.generate(kind.to_s)});")
      rescue StandardError
        nil
      end

      def parse_hash(raw)
        return raw if raw.is_a?(Hash)
        return JSON.parse(raw.to_s) if raw.is_a?(String)

        {}
      rescue JSON::ParserError
        {}
      end

      def observe_active_model
        model = Sketchup.active_model
        return if @observed_model == model

        detach_model_observers
        return unless model && model.valid?

        @observed_model = model
        @selection_observer ||= SelectionObserver.new { schedule_refresh }
        @model_observer ||= ModelObserver.new { schedule_refresh }
        model.selection.add_observer(@selection_observer) if model.selection.respond_to?(:add_observer)
        model.add_observer(@model_observer) if model.respond_to?(:add_observer)
      end

      def observe_model_activation
        return if @app_observer

        @app_observer = ActiveModelObserver.new { schedule_refresh }
        Sketchup.add_observer(@app_observer)
      end

      def detach_observers
        detach_model_observers
        Sketchup.remove_observer(@app_observer) if @app_observer
        @app_observer = nil
      end

      def detach_model_observers
        if @observed_model && @observed_model.valid?
          @observed_model.selection.remove_observer(@selection_observer) if @selection_observer && @observed_model.selection.respond_to?(:remove_observer)
          @observed_model.remove_observer(@model_observer) if @model_observer && @observed_model.respond_to?(:remove_observer)
        end
        @observed_model = nil
      end

      def stop_refresh_timer
        timer = @refresh_timer
        @refresh_timer = nil
        UI.stop_timer(timer) if timer && defined?(UI) && UI.respond_to?(:stop_timer)
      end

      def schedule_refresh
        return unless defined?(UI) && UI.respond_to?(:start_timer)

        stop_refresh_timer
        @refresh_timer = UI.start_timer(0.05, false) do
          @refresh_timer = nil
          next unless visible?

          observe_active_model
          sync_bevel_tool_selection
          push_state
        end
      end

      class ActiveModelObserver < Sketchup::AppObserver
        def initialize(&on_change)
          @on_change = on_change
        end

        def onActivateModel(_model)
          @on_change.call
        end

        alias onNewModel onActivateModel
        alias onOpenModel onActivateModel
      end

      class SelectionObserver < Sketchup::SelectionObserver
        def initialize(&on_change)
          @on_change = on_change
        end

        def onSelectionAdded(_selection, _entity)
          @on_change.call
        end

        def onSelectionRemoved(_selection, _entity)
          @on_change.call
        end

        def onSelectionBulkChange(_selection)
          @on_change.call
        end

        def onSelectionCleared(_selection)
          @on_change.call
        end
      end

      class ModelObserver < Sketchup::ModelObserver
        def initialize(&on_change)
          @on_change = on_change
        end

        def onTransactionCommit(_model)
          @on_change.call
        end

        alias onTransactionUndo onTransactionCommit
        alias onTransactionRedo onTransactionCommit
      end
    end
  end
end
