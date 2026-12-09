# frozen_string_literal: true

require 'json'
require 'sketchup.rb'
require_relative 'backend'
require_relative 'board_dimensions'
require_relative 'group_naming'
require_relative 'material_catalog'
require_relative 'region_picker_tool'
require_relative 'report_store'
require_relative 'solid_exporter'
require_relative 'solver_installer'
require_relative 'stl_reader'
require_relative 'stress_overlay'
require_relative 'video_store'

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

      if defined?(Sketchup::ModelObserver)
        class ModelChangeListener < Sketchup::ModelObserver
          def onTransactionCommit(_model)
            PanelDialog.handle_model_geometry_changed
          rescue StandardError
            nil
          end

          def onActivePathChanged(_model)
            PanelDialog.handle_model_geometry_changed
          rescue StandardError
            nil
          end
        end
      end

      module_function

      def state
        @state ||= {
          material_id: 'multipleks_20',
          support_type_id: 'fixed_end',
          grain_direction: 'auto',
          force_unit: 'kg',
          force_display_text: '20',
          force_text: '196.13',
          load_direction: '-Z',
          support_pick: nil,
          load_pick: nil,
          support_picks: [],
          load_picks: [],
          part_materials: {},
          ignored_part_ids: [],
          joint_modes: {},
          manual_joints: [],
          ignored_joint_ids: [],
          gap_tolerance_mm: 1.5,
          lifetime_options: {
            'usage_mode' => 'cyclic',
            'cycles_per_day' => 25,
            'environment' => 'dry_ac',
            'horizon_years' => 10
          },
          active_pick_mode: nil,
          validation: nil,
          naming_feedback: nil,
          rename_scope: 'all_same_size',
          last_selection_key: nil,
          analysis_job_id: nil,
          analysis_state: 'idle',
          analysis_status_text: nil,
          analysis_error: nil,
          analysis_result: nil,
          analysis_result_id: 0,
          analysis_target_pid: nil,
          studio_model: nil,
          studio_model_version: 0,
          studio_error: nil,
          import_state: 'idle',
          import_progress: nil,
          cached_joints_key: nil,
          cached_joints: [],
          result_stale: false,
          result_stale_reason: nil,
          result_setup_fingerprint: nil,
          result_setup_snapshot: nil,
          analysis_launch_fingerprint: nil,
          analysis_launch_snapshot: nil,
          studio_source_entities: nil,
          studio_geometry_stale: false,
          studio_model_guid: nil
        }
        @state[:force_unit] ||= 'kg'
        @state[:force_display_text] ||= '20'
        @state[:grain_direction] ||= 'auto'
        @state[:cached_joints] ||= []
        @state[:import_state] ||= 'idle'
        @state
      end

      def canonical_picks_fingerprint(picks, include_load_fields: false)
        Array(picks).compact.map do |p|
          base = {
            id: (p[:id] || p['id']).to_s,
            part_id: (p[:part_id] || p['part_id']).to_s,
            entity_pid: (p[:entity_pid] || p['entity_pid']).to_s,
            polygon_mm: p[:polygon_mm] || p['polygon_mm'],
            segment_mm: p[:segment_mm] || p['segment_mm']
          }
          if include_load_fields
            base[:force_n] = (p[:force_n] || p['force_n']).to_f.round(4)
            base[:load_direction] = (p[:load_direction] || p['load_direction']).to_s
          end
          base
        end
      end
      private_class_method :canonical_picks_fingerprint

      def setup_fingerprint
        manual_sorted = Array(state[:manual_joints]).map do |mj|
          [
            (mj[:id] || mj['id']).to_s,
            (mj[:part_a_id] || mj['part_a_id']).to_s,
            (mj[:part_b_id] || mj['part_b_id']).to_s,
            (mj[:mode] || mj['mode']).to_s
          ]
        end.sort

        payload = {
          model_version: state[:studio_model_version].to_i,
          geometry_stale: !!state[:studio_geometry_stale],
          material_id: state[:material_id].to_s,
          grain_direction: state[:grain_direction].to_s,
          part_materials: (state[:part_materials] || {}).transform_keys(&:to_s).sort.to_h,
          ignored_part_ids: Array(state[:ignored_part_ids]).map(&:to_s).sort,
          gap_tolerance_mm: state[:gap_tolerance_mm].to_f.round(4),
          joint_modes: (state[:joint_modes] || {}).transform_keys(&:to_s).sort.to_h,
          manual_joints: manual_sorted,
          ignored_joint_ids: Array(state[:ignored_joint_ids]).map(&:to_s).sort,
          support_picks: canonical_picks_fingerprint(state[:support_picks]),
          load_picks: canonical_picks_fingerprint(state[:load_picks], include_load_fields: true)
        }
        if state[:load_picks].empty?
          payload[:force_text] = state[:force_text].to_s
          payload[:load_direction] = state[:load_direction].to_s
        end
        JSON.generate(payload)
      rescue StandardError
        ''
      end

      def build_result_setup_snapshot(res = nil)
        tot_n = effective_total_force_n.to_f
        tot_kg = MaterialCatalog.n_to_kg(tot_n) || 0.0
        dirs = Array(state[:load_picks]).filter_map { |p| (p[:load_direction] || p['load_direction']).to_s.strip }.reject(&:empty?).uniq
        crit_mat_id = state[:material_id].to_s
        if res.is_a?(Hash) && res['parts_summary'].is_a?(Array) && !res['parts_summary'].empty?
          weak = res['parts_summary'].min_by { |p| (p['min_safety_factor'] || p[:min_safety_factor] || 9999.0).to_f }
          weak_id = weak && (weak['id'] || weak[:id]).to_s
          crit_mat_id = state[:part_materials][weak_id] || crit_mat_id unless weak_id.nil? || weak_id.empty?
        end
        mat = MaterialCatalog.find_material(crit_mat_id) || MaterialCatalog.find_material(state[:material_id]) || {}
        {
          total_force_n: tot_n.round(2),
          total_force_kg: tot_kg.round(2),
          load_direction: dirs.empty? ? (state[:load_direction] || '-Z') : dirs.join(' / '),
          material_id: crit_mat_id,
          material_name: (mat[:name] || crit_mat_id).to_s,
          gravity_enabled: true
        }
      end
      private_class_method :build_result_setup_snapshot

      def invalidate_analysis_result!(model = nil)
        state[:analysis_result] = nil
        state[:analysis_result_id] = 0
        state[:analysis_state] = 'idle'
        state[:analysis_status_text] = nil
        state[:analysis_error] = nil
        state[:result_stale] = false
        state[:result_stale_reason] = nil
        state[:result_setup_fingerprint] = nil
        state[:result_setup_snapshot] = nil
        state[:analysis_launch_fingerprint] = nil
        state[:analysis_launch_snapshot] = nil
        StressOverlay.clear!(model) if model && defined?(StressOverlay)
      end

      def mark_result_stale_if_needed!(model = nil, reason: nil)
        res = state[:analysis_result]
        return unless res.is_a?(Hash) && res['summary']

        fp_changed = !state[:result_setup_fingerprint].nil? && setup_fingerprint != state[:result_setup_fingerprint]
        return unless reason || state[:studio_geometry_stale] || fp_changed

        was_stale = state[:result_stale]
        state[:result_stale] = true
        state[:result_stale_reason] ||= reason ||
          'Pengaturan beban, bahan, tumpuan, atau sambungan telah diubah sejak hitungan terakhir. Hitung ulang analisis agar hasil akurat.'
        if !was_stale && model && defined?(StressOverlay)
          StressOverlay.clear!(model)
        end
      end

      def check_sketchup_model_consistency!(model)
        studio = state[:studio_model]
        return unless studio.is_a?(Hash) && studio[:source].to_s == 'sketchup'

        cur_guid = model&.respond_to?(:guid) ? model.guid.to_s : nil
        if state[:studio_model_guid] && cur_guid && state[:studio_model_guid] != cur_guid
          # Setiap aksi panel (sambungan, bahan, tumpuan, beban) memanggil refresh.
          # Membuang jaring impor di sini membuat model hilang hanya karena GUID dokumen berubah.
          state[:studio_model_guid] = cur_guid
          state[:studio_geometry_stale] = true
          state[:support_picks] = []
          state[:load_picks] = []
          sync_legacy_single_picks!
          mark_result_stale_if_needed!(
            model,
            reason: 'Dokumen SketchUp berubah sejak model diimpor. Klik Impor Pilihan untuk menyegarkan jaring 3D.'
          )
          return
        end

        return unless state[:studio_source_entities] && studio[:geometry_signature]

        cur_sig = SolidExporter.compute_entities_signature(state[:studio_source_entities], model: model)
        if !cur_sig.empty? && cur_sig != studio[:geometry_signature].to_s
          state[:studio_geometry_stale] = true
          mark_result_stale_if_needed!(
            model,
            reason: 'Geometri model di SketchUp berubah setelah diimpor. Klik Impor Pilihan lalu hitung ulang analisis.'
          )
        end
      end

      def handle_model_geometry_changed
        model = Sketchup.active_model if defined?(Sketchup) && Sketchup.respond_to?(:active_model)
        return unless model

        prev_stale = state[:result_stale]
        prev_geom_stale = state[:studio_geometry_stale]
        check_sketchup_model_consistency!(model)
        if state[:studio_geometry_stale] != prev_geom_stale || state[:result_stale] != prev_stale
          refresh(skip_model_scan: true)
        end
      end

      def clear_studio_error!
        state[:studio_error] = nil
      end

      def dismiss_studio_error
        clear_studio_error!
        refresh
      end

      def video_store
        @video_store ||= VideoStore.new
      end

      def reload_ui!
        stop_import_timer
        stop_analysis_timer
        stop_solver_poll_timer
        detach_observer
        attach_observer
        @sent_model_version = nil
        @sent_result_id = nil
        @cached_selection_data = nil
        @cached_naming_summary = nil
        @cached_solver_info = nil
        @cached_scan_model = nil
        StressOverlay.handle_reload(Sketchup.active_model)
        if @dialog && @dialog.visible?
          if defined?(VERSION) && @dialog_version != VERSION
            @dialog.close
            @dialog = build_dialog
            @dialog.show
          else
            @dialog.set_file(File.join(__dir__, 'ui', 'panel.html'))
          end
        end
        refresh
      end

      def sync_external_result(result, target_pid)
        state[:analysis_state] = 'succeeded'
        state[:analysis_status_text] = nil
        state[:analysis_error] = nil
        state[:analysis_result] = result
        state[:analysis_result_id] = state[:analysis_result_id].to_i + 1
        state[:analysis_target_pid] = target_pid
        state[:result_setup_fingerprint] = setup_fingerprint
        state[:result_setup_snapshot] = build_result_setup_snapshot(result)
        state[:result_stale] = false
        state[:result_stale_reason] = nil
        refresh
      end

      def sync_external_clear
        model = defined?(Sketchup) && Sketchup.respond_to?(:active_model) ? Sketchup.active_model : nil
        invalidate_analysis_result!(model)
        refresh
      end

      def show_or_refresh
        if @dialog && @dialog.visible?
          @dialog.bring_to_front
          attach_observer
          refresh
          return @dialog
        end

        @sent_model_version = nil
        @sent_result_id = nil
        @cached_selection_data = nil
        @cached_naming_summary = nil
        @cached_solver_info = nil
        @cached_scan_model = nil
        @dialog = build_dialog
        @dialog.show
        attach_observer
        @dialog
      end

      def refresh(skip_model_scan: false)
        return nil unless @dialog && @dialog.visible?

        model = Sketchup.active_model
        attach_observer if model && @observed_model != model
        check_sketchup_model_consistency!(model)
        mark_result_stale_if_needed!(model)
        can_reuse_scan = skip_model_scan && @cached_scan_model == model && !@cached_selection_data.nil? && !@cached_naming_summary.nil?
        if can_reuse_scan
          selection_data = @cached_selection_data
          target_entity = @cached_target_entity
          naming_summary = @cached_naming_summary
          solver_info = @cached_solver_info || SolverInstaller.status
        else
          selection_data, target_entity = inspect_active_model(model)
          if selection_data[:ok] && state[:studio_error].to_s.include?('Pilih')
            clear_studio_error!
          end
          if state[:studio_model].nil?
            sync_picks_with_target(target_entity)
          else
            sync_picks_with_studio_target(state[:studio_model])
          end

          selected_entities = GroupNaming.collect_selected_parts(model)
          selected_pids = selected_entities.map(&:persistent_id)
          selection_key = selected_pids.sort.join(',')
          if state[:last_selection_key] != selection_key
            state[:naming_feedback] = nil
            state[:last_selection_key] = selection_key
          end

          naming_summary = GroupNaming.model_parts_summary(model, selected_pids: selected_pids)
          solver_info = SolverInstaller.status
          @cached_scan_model = model
          @cached_selection_data = selection_data
          @cached_target_entity = target_entity
          @cached_naming_summary = naming_summary
          @cached_solver_info = solver_info
        end
        if state[:studio_model].nil?
          sync_picks_with_target(target_entity)
        else
          sync_picks_with_studio_target(state[:studio_model])
        end
        include_studio_mesh = !state[:studio_model].nil? && @sent_model_version != state[:studio_model_version]
        include_surface_mesh = !state[:analysis_result].nil? && @sent_result_id != state[:analysis_result_id]
        overlap_warn = compute_overlap_warning

        payload = selection_data.merge(
          catalog: MaterialCatalog.catalog_payload,
          solver: solver_info,
          studio: build_studio_payload(include_mesh: include_studio_mesh),
          naming: naming_summary.merge(
            rename_scope: state[:rename_scope],
            feedback: state[:naming_feedback]
          ),
          setup: {
            material_id: state[:material_id],
            support_type_id: state[:support_type_id],
            grain_direction: state[:grain_direction],
            force_unit: state[:force_unit],
            force_display_text: state[:force_display_text],
            force_text: state[:force_text],
            force_n: (MaterialCatalog.parse_force(state[:force_text]) || 0.0).round(2),
            force_kg: (MaterialCatalog.n_to_kg(state[:force_text]) || 0.0).round(2),
            total_force_n: effective_total_force_n.round(2),
            total_force_kg: (MaterialCatalog.n_to_kg(effective_total_force_n) || 0.0).round(2),
            load_direction: state[:load_direction],
            active_pick_mode: state[:active_pick_mode],
            has_picks: state[:support_picks].any? || state[:load_picks].any?,
            support_pick: sanitize_pick(state[:support_pick]),
            load_pick: sanitize_pick(state[:load_pick]),
            support_picks: state[:support_picks].map { |p| sanitize_pick(p) },
            load_picks: state[:load_picks].map { |p| sanitize_pick(p) },
            joint_tolerance_mm: state[:gap_tolerance_mm],
            lifetime_options: state[:lifetime_options],
            overlap_warning: overlap_warn,
            validation: state[:validation]
          },
          analysis: {
            state: state[:analysis_state],
            status_text: state[:analysis_status_text],
            error: state[:analysis_error],
            stale: !!state[:result_stale],
            stale_reason: state[:result_stale_reason],
            setup_snapshot: state[:result_setup_snapshot],
            result_id: state[:analysis_result] ? state[:analysis_result_id] : nil,
            result: summarize_result_for_ui(state[:analysis_result]),
            surface_mesh: include_surface_mesh ? state[:analysis_result]&.dig('surface_mesh') : nil,
            overlay: StressOverlay.state_snapshot
          }
        )

        @dialog.execute_script("window.StressTestPanel && window.StressTestPanel.render(#{JSON.generate(payload)});")
        @sent_model_version = state[:studio_model_version] if include_studio_mesh
        @sent_result_id = state[:analysis_result_id] if include_surface_mesh
        payload
      end

      def inspect_active_model(model)
        if model.nil?
          data = {
            ok: false,
            reason: 'no_model',
            badge_text: 'Belum Ada Model',
            title: 'Tidak ada model SketchUp aktif',
            hint: 'Buka atau buat model terlebih dahulu untuk memeriksa ukuran.'
          }
          return [data, nil]
        end

        data = if BoardDimensions.respond_to?(:inspect_selection_summary)
                 BoardDimensions.inspect_selection_summary(model.selection, model: model)
               else
                 BoardDimensions.inspect_selection(model.selection, model: model)
               end
        target = data[:ok] && !data[:is_assembly_selection] ? model.selection.first : nil
        [data, target]
      end
      private_class_method :inspect_active_model

      def sync_picks_with_target(target_entity)
        target_pid = target_entity&.persistent_id

        state[:support_picks].reject! { |p| target_pid.nil? || (p[:owner_pid] && p[:owner_pid] != target_pid) }
        state[:load_picks].reject! { |p| target_pid.nil? || (p[:owner_pid] && p[:owner_pid] != target_pid) }
        sync_legacy_single_picks!

        if state[:support_picks].empty? && state[:load_picks].empty? && target_pid.nil? && !state[:active_pick_mode].nil?
          state[:active_pick_mode] = nil
        end
      end
      private_class_method :sync_picks_with_target

      def sync_legacy_single_picks!
        state[:support_pick] = state[:support_picks].first
        state[:load_pick] = state[:load_picks].first
      end
      private_class_method :sync_legacy_single_picks!

      def sanitize_pick(pick)
        return nil unless pick.is_a?(Hash)

        res = {
          id: pick[:id] || pick['id'] || pick[:entity_pid] || pick['entity_pid'],
          entity_type: pick[:entity_type] || pick['entity_type'],
          entity_pid: pick[:entity_pid] || pick['entity_pid'],
          label: pick[:label] || pick['label']
        }
        %i[part_id part_name owner_pid plane_normal centroid_mm polygon_mm segment_mm load_direction force_n].each do |key|
          val = pick[key] || pick[key.to_s]
          res[key] = val unless val.nil?
        end
        res
      end
      private_class_method :sanitize_pick

      def compute_overlap_warning
        state[:support_picks].each do |sp|
          state[:load_picks].each do |lp|
            s_part = (sp[:part_id] || sp['part_id']).to_s
            l_part = (lp[:part_id] || lp['part_id']).to_s
            next if !s_part.empty? && !l_part.empty? && s_part != l_part

            msg = MaterialCatalog.overlap_warning(sp, lp)
            return msg if msg
          end
        end
        nil
      end
      private_class_method :compute_overlap_warning

      def build_studio_payload(include_mesh:)
        studio = state[:studio_model]
        if studio.nil?
          return {
            has_model: false,
            is_assembly: false,
            source: nil,
            model_version: state[:studio_model_version],
            parts: [],
            joints: [],
            joint_tolerance_mm: state[:gap_tolerance_mm],
            connectivity: nil,
            error: state[:studio_error],
            mesh: nil
          }
        end

        dims = studio[:dimensions_mm] || {}
        raw_parts = studio[:parts] || []
        ignored_set = {}
        Array(state[:ignored_part_ids]).each { |pid| ignored_set[pid.to_s] = true }

        is_assembly = !!(studio[:is_assembly] || raw_parts.length > 1)
        joints = is_assembly ? cached_or_detect_joints(studio) : []

        connectivity = if is_assembly
                         compute_studio_connectivity(raw_parts, joints, ignored_set)
                       else
                         nil
                       end
        disconnected_lookup = {}
        Array(connectivity && connectivity[:disconnected_part_ids]).each { |id| disconnected_lookup[id.to_s] = true }

        light_parts = raw_parts.each_with_index.map do |p, idx|
          pid_str = (p[:id] || p['id'] || "part-#{idx + 1}").to_s
          mat_id = state[:part_materials][pid_str] || state[:material_id]
          mat = MaterialCatalog.find_material(mat_id) || MaterialCatalog.find_material(state[:material_id]) || {}
          p_dims = p[:dimensions_mm] || {}
          {
            id: pid_str,
            part_id: pid_str,
            pid: p[:pid],
            name: p[:name] || "Bagian #{idx + 1}",
            dimensions_label: "#{p_dims[:panjang].to_f.round}×#{p_dims[:lebar].to_f.round}×#{p_dims[:tebal].to_f.round} mm",
            material_id: mat[:id] || mat_id,
            material_name: mat[:name] || mat_id,
            ignored: ignored_set[pid_str] == true,
            is_connected: !disconnected_lookup[pid_str],
            floating: disconnected_lookup[pid_str] == true,
            tri_start: p[:tri_start],
            tri_count: p[:tri_count]
          }
        end

        mesh_payload = include_mesh ? compact_mesh_for_ui(studio, light_parts) : nil

        {
          has_model: true,
          is_assembly: is_assembly,
          source: studio[:source],
          model_version: state[:studio_model_version],
          part_name: studio[:part_name],
          target_pid: studio[:target_pid],
          geometry_stale: !!state[:studio_geometry_stale],
          unit_hint: studio[:unit_hint],
          panjang_mm: dims[:panjang].to_f.round(2),
          lebar_mm: dims[:lebar].to_f.round(2),
          tebal_mm: dims[:tebal].to_f.round(2),
          parts: light_parts,
          joints: joints,
          joint_tolerance_mm: state[:gap_tolerance_mm],
          connectivity: connectivity,
          error: state[:studio_error],
          mesh: mesh_payload
        }
      end
      private_class_method :build_studio_payload

      def compute_studio_connectivity(raw_parts, joints, ignored_set)
        active_parts = raw_parts.reject { |p| ignored_set[(p[:id] || p['id']).to_s] }
        return nil if active_parts.empty?

        if state[:support_picks].any?
          return SolidExporter.check_assembly_connectivity(
            parts: raw_parts,
            joints: joints,
            support_picks: state[:support_picks],
            load_picks: state[:load_picks],
            ignored_part_ids: state[:ignored_part_ids]
          )
        end

        return { connected: true, connected_part_ids: [active_parts[0][:id]], disconnected_part_ids: [], message: nil } if active_parts.length <= 1

        # Before supports are picked, only flag completely isolated parts (0 active joints)
        # or split disconnected islands relative to the largest connected component.
        adj = Hash.new { |h, k| h[k] = [] }
        active_ids = {}
        active_parts.each { |p| active_ids[p[:id].to_s] = true }
        joints.each do |j|
          a = j[:part_a_id].to_s
          b = j[:part_b_id].to_s
          next unless active_ids[a] && active_ids[b] && a != b

          adj[a] << b
          adj[b] << a
        end

        visited = {}
        components = []
        active_parts.each do |p|
          start = p[:id].to_s
          next if visited[start]

          comp = []
          q = [start]
          visited[start] = true
          until q.empty?
            cur = q.shift
            comp << cur
            adj[cur].each do |nxt|
              next if visited[nxt]

              visited[nxt] = true
              q << nxt
            end
          end
          components << comp
        end

        return { connected: true, connected_part_ids: components.flatten, disconnected_part_ids: [], message: nil } if components.length <= 1

        main_comp = components.max_by(&:length)
        main_set = {}
        main_comp.each { |id| main_set[id] = true }
        disconnected_parts = active_parts.reject { |p| main_set[p[:id].to_s] }
        disconnected_ids = disconnected_parts.map { |p| p[:id].to_s }
        names = disconnected_parts.map { |p| p[:name] }.join(', ')

        {
          connected: false,
          connected_part_ids: main_comp,
          disconnected_part_ids: disconnected_ids,
          disconnected_part_names: disconnected_parts.map { |p| p[:name] },
          message: "Bagian berikut terpisah dari rangka utama: #{names}. Naikkan toleransi celah, pakai Sambung Manual (2 Klik), atau tandai Abaikan/Hiasan."
        }
      end
      private_class_method :compute_studio_connectivity

      def sync_picks_with_studio_target(studio)
        return if studio.nil?

        studio_target_pid = studio[:target_pid]
        valid_part_ids = {}
        valid_pids = {}
        valid_pids[studio_target_pid.to_s] = true unless studio_target_pid.nil?
        Array(studio[:parts]).each do |p|
          valid_part_ids[p[:id].to_s] = true if p[:id]
          valid_pids[p[:pid].to_s] = true if p[:pid]
        end

        keep = lambda do |pick|
          part_ok = pick[:part_id].nil? || pick[:part_id].to_s.empty? || valid_part_ids[pick[:part_id].to_s]
          owner_ok = pick[:owner_pid].nil? || valid_pids[pick[:owner_pid].to_s] || pick[:source] == 'studio'
          part_ok && owner_ok
        end

        state[:support_picks].select!(&keep)
        state[:load_picks].select!(&keep)
        sync_legacy_single_picks!
      end
      private_class_method :sync_picks_with_studio_target

      def build_joints_cache_key(studio_version: state[:studio_model_version])
        [
          studio_version.to_i,
          state[:gap_tolerance_mm].to_f.round(3),
          Array(state[:ignored_part_ids]).map(&:to_s).sort,
          Array(state[:ignored_joint_ids]).map(&:to_s).sort,
          Array(state[:manual_joints]).map do |mj|
            [mj[:id] || mj['id'], mj[:part_a_id] || mj['part_a_id'], mj[:part_b_id] || mj['part_b_id'], mj[:mode] || mj['mode']]
          end
        ]
      end
      private_class_method :build_joints_cache_key

      def cached_or_detect_joints(studio)
        return [] if studio.nil?

        raw_parts = studio[:parts] || []
        return [] unless studio[:is_assembly] || raw_parts.length > 1

        cache_key = build_joints_cache_key
        joints = if state[:cached_joints_key] == cache_key && state[:cached_joints].is_a?(Array)
                   SolidExporter.apply_joint_modes(joints: state[:cached_joints], joint_modes: state[:joint_modes])
                 else
                   detected = SolidExporter.detect_assembly_joints(
                     parts: raw_parts,
                     tolerance_mm: state[:gap_tolerance_mm],
                     ignored_part_ids: state[:ignored_part_ids],
                     joint_modes: {},
                     manual_joints: state[:manual_joints]
                   )
                   state[:cached_joints_key] = cache_key
                   state[:cached_joints] = detected
                   SolidExporter.apply_joint_modes(joints: detected, joint_modes: state[:joint_modes])
                 end

        ignored = {}
        Array(state[:ignored_joint_ids]).each { |id| ignored[id.to_s] = true }
        return joints if ignored.empty?

        joints.reject do |j|
          ignored[j[:id].to_s] ||
            ignored[(j[:joint_id] || j[:id]).to_s] ||
            ignored["#{j[:part_a_id]}|#{j[:part_b_id]}"]
        end
      end
      private_class_method :cached_or_detect_joints

      def compact_mesh_for_ui(studio, light_parts)
        verts = Array(studio[:vertices_mm]).map { |v| [v[0].to_f.round(3), v[1].to_f.round(3), v[2].to_f.round(3)] }
        faces = Array(studio[:pickable_faces]).map do |f|
          copy = f.dup
          copy.delete(:world_points_mm)
          copy.delete('world_points_mm')
          copy
        end
        edges = Array(studio[:pickable_edges]).map do |e|
          copy = e.dup
          copy.delete(:world_points_mm)
          copy.delete('world_points_mm')
          copy
        end
        {
          vertices_mm: verts,
          triangles: studio[:triangles],
          vertex_part_indices: studio[:vertex_part_indices],
          tri_part_indices: studio[:tri_part_indices],
          pickable_faces: faces,
          pickable_edges: edges,
          parts: light_parts
        }
      end
      private_class_method :compact_mesh_for_ui

      def push_import_progress(progress_hash)
        state[:import_progress] = progress_hash
        return unless @dialog && @dialog.visible?

        @dialog.execute_script("window.StressTestPanel && window.StressTestPanel.onImportProgress(#{JSON.generate(progress_hash)});")
      rescue StandardError
        nil
      end
      private_class_method :push_import_progress

      def stop_import_timer
        if @import_timer_id && defined?(UI) && UI.respond_to?(:stop_timer)
          begin
            UI.stop_timer(@import_timer_id)
          rescue StandardError
            nil
          end
        end
        @import_timer_id = nil
        @import_job = nil
      end
      private_class_method :stop_import_timer

      def selected_import_containers(model)
        return [] unless model && model.respond_to?(:selection)

        model.selection.select do |ent|
          (ent.is_a?(Sketchup::Group) || ent.is_a?(Sketchup::ComponentInstance)) &&
            (!ent.respond_to?(:valid?) || ent.valid?) &&
            (!ent.respond_to?(:deleted?) || !ent.deleted?)
        end
      end
      private_class_method :selected_import_containers

      def start_chunked_sketchup_import(model: Sketchup.active_model, quiet: false)
        stop_import_timer
        selection_data, _target_entity = inspect_active_model(model)
        selected_containers = selected_import_containers(model)

        unless selection_data[:ok] && !selected_containers.empty?
          state[:import_state] = 'idle'
          unless quiet
            state[:studio_error] = 'Pilih satu atau beberapa Grup/Komponen solid tertutup di SketchUp terlebih dahulu sebelum klik Impor.'
          end
          push_import_progress({ active: false })
          refresh
          return false
        end

        unless defined?(UI) && UI.respond_to?(:start_timer) && @dialog && @dialog.visible?
          return import_selected_from_sketchup(model: model, quiet: quiet)
        end

        state[:import_state] = 'running'
        clear_studio_error! unless quiet
        @import_job = {
          phase: :collect_leaves,
          model: model,
          containers: selected_containers,
          quiet: quiet,
          leaves: [],
          multi_part: false,
          part_idx: 0,
          part_records: [],
          part_by_id: {},
          candidate_pairs: [],
          pair_idx: 0,
          joints_by_pair: {},
          tol: SolidExporter::DEFAULT_GAP_TOLERANCE_MM
        }
        push_import_progress(
          active: true,
          percent: 4,
          phase: 'Menyiapkan daftar bagian...',
          detail: "Memeriksa #{selected_containers.length} pilihan dari SketchUp...",
          current: 0,
          total: selected_containers.length
        )
        schedule_next_import_tick(0.02)
        true
      end
      private_class_method :start_chunked_sketchup_import

      def schedule_next_import_tick(delay_s = 0.015)
        return unless defined?(UI) && UI.respond_to?(:start_timer)

        @import_timer_id = UI.start_timer(delay_s, false) do
          advance_chunked_import
        end
      end
      private_class_method :schedule_next_import_tick

      def advance_chunked_import
        @import_timer_id = nil
        job = @import_job
        return if job.nil? || state[:import_state] != 'running'

        tick_start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        budget_s = 0.035

        case job[:phase]
        when :collect_leaves
          leaves = SolidExporter.prepare_studio_assembly_leaves(model: job[:model], entities: job[:containers])
          job[:leaves] = leaves
          job[:multi_part] = leaves.length > 1
          job[:phase] = :extract_parts
          push_import_progress(
            active: true,
            percent: 8,
            phase: "Membaca 0 dari #{leaves.length} bagian...",
            detail: 'Menyiapkan geometri solid...',
            current: 0,
            total: leaves.length
          )
          schedule_next_import_tick(0.015)

        when :extract_parts
          total = job[:leaves].length
          processed_any = false
          while job[:part_idx] < total
            break if processed_any && (Process.clock_gettime(Process::CLOCK_MONOTONIC) - tick_start) >= budget_s

            idx = job[:part_idx]
            leaf_entity, leaf_tx = job[:leaves][idx]
            rec = SolidExporter.extract_single_leaf_part(
              leaf_entity: leaf_entity,
              leaf_tx: leaf_tx,
              part_index: idx,
              multi_part: job[:multi_part]
            )
            job[:part_records] << rec
            job[:part_idx] += 1
            processed_any = true
          end

          done_cnt = job[:part_idx]
          last_name = job[:part_records].last&.dig(:part, :name) || 'Bagian'
          pct = total.positive? ? (10 + (55.0 * done_cnt / total).round) : 65
          if done_cnt < total
            push_import_progress(
              active: true,
              percent: pct,
              phase: "Membaca bagian #{done_cnt} dari #{total}...",
              detail: last_name,
              current: done_cnt,
              total: total
            )
            schedule_next_import_tick(0.015)
          else
            job[:phase] = job[:multi_part] ? :prepare_joints : :finalize
            push_import_progress(
              active: true,
              percent: 66,
              phase: job[:multi_part] ? 'Menyiapkan deteksi sambungan...' : 'Menyiapkan tampilan 3D...',
              detail: "#{total} bagian selesai dibaca",
              current: total,
              total: total
            )
            schedule_next_import_tick(0.015)
          end

        when :prepare_joints
          parts_only = job[:part_records].map { |r| r[:part] }
          _active, part_by_id, cand_pairs = SolidExporter.collect_joint_candidate_pairs(
            parts: parts_only,
            tolerance_mm: job[:tol],
            ignored_part_ids: []
          )
          job[:part_by_id] = part_by_id
          job[:candidate_pairs] = cand_pairs
          if cand_pairs.empty?
            job[:phase] = :finalize
            push_import_progress(
              active: true,
              percent: 94,
              phase: 'Menyiapkan tampilan 3D...',
              detail: "#{parts_only.length} bagian siap ditampilkan",
              current: 0,
              total: 0
            )
          else
            job[:phase] = :detect_joints
            push_import_progress(
              active: true,
              percent: 68,
              phase: "Mendeteksi sambungan 0 dari #{cand_pairs.length}...",
              detail: 'Memeriksa celah antar bagian...',
              current: 0,
              total: cand_pairs.length
            )
          end
          schedule_next_import_tick(0.015)

        when :detect_joints
          cand_pairs = job[:candidate_pairs]
          total_pairs = cand_pairs.length
          processed_any = false
          last_pair_label = ''
          while job[:pair_idx] < total_pairs
            break if processed_any && (Process.clock_gettime(Process::CLOCK_MONOTONIC) - tick_start) >= budget_s

            part_a, part_b = cand_pairs[job[:pair_idx]]
            last_pair_label = "#{part_a[:name]} ↔ #{part_b[:name]}"
            rec = SolidExporter.detect_pair_joint(part_a: part_a, part_b: part_b, tol: job[:tol], modes_hash: {})
            if rec
              pair_key = part_a[:id] <= part_b[:id] ? [part_a[:id], part_b[:id]] : [part_b[:id], part_a[:id]]
              job[:joints_by_pair][pair_key] = rec
            end
            job[:pair_idx] += 1
            processed_any = true
          end

          done_pairs = job[:pair_idx]
          pct = total_pairs.positive? ? (68 + (24.0 * done_pairs / total_pairs).round) : 92
          if done_pairs < total_pairs
            push_import_progress(
              active: true,
              percent: pct,
              phase: "Mendeteksi sambungan #{done_pairs} dari #{total_pairs}...",
              detail: last_pair_label,
              current: done_pairs,
              total: total_pairs
            )
            schedule_next_import_tick(0.015)
          else
            job[:phase] = :finalize
            push_import_progress(
              active: true,
              percent: 95,
              phase: 'Menyiapkan tampilan 3D...',
              detail: "#{job[:part_records].length} bagian · #{job[:joints_by_pair].size} sambungan ditemukan",
              current: total_pairs,
              total: total_pairs
            )
            schedule_next_import_tick(0.02)
          end

        when :finalize
          joints = if job[:multi_part]
                     SolidExporter.finalize_assembly_joints(
                       joints_by_pair: job[:joints_by_pair],
                       part_by_id: job[:part_by_id],
                       tol: job[:tol],
                       ignored_set: {},
                       modes_hash: {},
                       manual_joints: []
                     )
                   else
                     []
                   end
          studio = SolidExporter.finalize_studio_assembly(
            part_records: job[:part_records],
            joints: joints
          )
          studio[:geometry_signature] = SolidExporter.compute_entities_signature(job[:containers], model: job[:model])
          @import_job = nil
          state[:import_state] = 'idle'
          apply_imported_studio_model(studio, model: job[:model], source_entities: job[:containers])
          refresh
          push_import_progress(active: false, percent: 100)
        end
      rescue SolidExporter::ExportError, StandardError => e
        quiet = job && job[:quiet]
        stop_import_timer
        state[:import_state] = 'idle'
        state[:studio_error] = e.message unless quiet
        push_import_progress(active: false)
        refresh
      end
      private_class_method :advance_chunked_import

      def handle_cancel_import
        stop_import_timer
        state[:import_state] = 'cancelled'
        push_import_progress(active: false, cancelled: true)
        refresh
      end
      private_class_method :handle_cancel_import

      def import_selected_from_sketchup(model: Sketchup.active_model, quiet: false)
        selection_data, _target_entity = inspect_active_model(model)
        selected_containers = selected_import_containers(model)

        unless selection_data[:ok] && !selected_containers.empty?
          unless quiet
            state[:studio_error] = 'Pilih satu atau beberapa Grup/Komponen solid tertutup di SketchUp terlebih dahulu sebelum klik Impor.'
          end
          return false
        end

        studio = SolidExporter.extract_studio_assembly(model: model, entities: selected_containers)
        apply_imported_studio_model(studio, model: model, source_entities: selected_containers)
        true
      rescue SolidExporter::ExportError => e
        state[:studio_error] = e.message unless quiet
        false
      end
      private_class_method :import_selected_from_sketchup

      def handle_import_stl
        return unless defined?(UI) && UI.respond_to?(:openpanel)

        path = UI.openpanel('Impor Berkas STL ke StressTest Studio', default_stl_dir, 'Berkas STL (*.stl)|*.stl||')
        return if path.nil? || path.to_s.strip.empty?

        if defined?(UI) && UI.respond_to?(:start_timer) && @dialog && @dialog.visible?
          stop_import_timer
          state[:import_state] = 'running'
          push_import_progress(
            active: true,
            percent: 25,
            phase: 'Membaca berkas STL...',
            detail: File.basename(path),
            current: 0,
            total: 1
          )
          @import_timer_id = UI.start_timer(0.02, false) do
            @import_timer_id = nil
            begin
              studio = StlReader.load(path)
              state[:import_state] = 'idle'
              apply_imported_studio_model(studio, model: Sketchup.active_model)
              refresh
              push_import_progress(active: false, percent: 100)
            rescue SolidExporter::ExportError, StandardError => e
              state[:import_state] = 'idle'
              state[:studio_error] = e.message
              push_import_progress(active: false)
              refresh
            end
          end
        else
          studio = StlReader.load(path)
          apply_imported_studio_model(studio, model: Sketchup.active_model)
          refresh
        end
      rescue SolidExporter::ExportError => e
        state[:import_state] = 'idle'
        state[:studio_error] = e.message
        push_import_progress(active: false)
        refresh
      end
      private_class_method :handle_import_stl

      def apply_imported_studio_model(studio, model:, source_entities: nil)
        state[:studio_model] = studio
        state[:studio_model_version] = state[:studio_model_version].to_i + 1
        state[:studio_source_entities] = source_entities
        state[:studio_geometry_stale] = false
        state[:studio_model_guid] = model&.respond_to?(:guid) ? model.guid.to_s : nil
        clear_studio_error!
        state[:support_picks] = []
        state[:load_picks] = []
        sync_legacy_single_picks!
        state[:part_materials] = {}
        state[:ignored_part_ids] = []
        state[:joint_modes] = {}
        state[:manual_joints] = []
        state[:ignored_joint_ids] = []
        state[:gap_tolerance_mm] = 1.5
        if studio.is_a?(Hash) && studio[:joints].is_a?(Array)
          state[:cached_joints_key] = build_joints_cache_key(studio_version: state[:studio_model_version])
          state[:cached_joints] = studio[:joints]
        else
          state[:cached_joints_key] = nil
          state[:cached_joints] = []
        end
        state[:active_pick_mode] = nil
        state[:validation] = nil
        invalidate_analysis_result!(model)
      end
      private_class_method :apply_imported_studio_model

      def default_stl_dir
        path = Sketchup.active_model&.path.to_s
        return File.dirname(path) unless path.empty?

        Dir.home
      rescue StandardError
        ''
      end
      private_class_method :default_stl_dir

      def handle_select_studio_region(json_str)
        data = JSON.parse(json_str.to_s)
        mode = data['mode'].to_s
        raw_pick = data['pick']
        return unless %w[support load].include?(mode) && raw_pick.is_a?(Hash)

        clear_studio_error!
        studio = state[:studio_model]
        parts = studio ? (studio[:parts] || []) : []
        owner_pid = studio ? studio[:target_pid] : nil
        part_id = raw_pick['part_id'] || (parts.length == 1 ? parts[0][:id] : nil)
        part_name = raw_pick['part_name']
        if part_id && part_name.to_s.strip.empty?
          matched_part = parts.find { |p| p[:id].to_s == part_id.to_s }
          part_name = matched_part[:name] if matched_part
        end
        etype = raw_pick['entity_type'].to_s
        epid = raw_pick['entity_pid'].to_s
        pick_uid = (raw_pick['id'] || "#{mode}-#{part_id || 'p'}-#{etype.downcase}-#{epid}").to_s

        pick_data = {
          id: pick_uid,
          mode: mode.to_sym,
          source: 'studio',
          owner_pid: owner_pid,
          part_id: part_id,
          part_name: part_name,
          entity_type: etype,
          entity_pid: epid,
          label: raw_pick['label'].to_s,
          plane_normal: raw_pick['plane_normal'],
          centroid_mm: raw_pick['centroid_mm'],
          polygon_mm: raw_pick['polygon_mm'],
          holes_mm: raw_pick['holes_mm'] || [],
          segment_mm: raw_pick['segment_mm'],
          world_points_mm: raw_pick['world_points_mm'] || raw_pick['polygon_mm'] || raw_pick['segment_mm']
        }
        if mode == 'load'
          pick_data[:load_direction] = (raw_pick['load_direction'] || raw_pick['direction'] || state[:load_direction] || '-Z').to_s
          raw_f = raw_pick['force_n'] || raw_pick[:force_n]
          parsed_raw = MaterialCatalog.parse_force(raw_f)
          fallback_f = MaterialCatalog.parse_force(state[:force_text]) || 196.13
          fallback_f = 196.13 unless fallback_f.positive?
          pick_data[:force_n] = (parsed_raw && parsed_raw.positive? ? parsed_raw : fallback_f).round(4)
        end

        target_list = mode == 'support' ? state[:support_picks] : state[:load_picks]
        existing_idx = target_list.index do |existing|
          existing[:id].to_s == pick_uid ||
            (!epid.empty? && existing[:entity_pid].to_s == epid && existing[:part_id].to_s == part_id.to_s && existing[:entity_type].to_s == etype)
        end
        if existing_idx
          target_list.delete_at(existing_idx)
        else
          target_list << pick_data
        end
        sync_legacy_single_picks!
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_select_studio_region

      def handle_remove_pick(mode, raw_key)
        clear_studio_error!
        key = raw_key.to_s.strip
        list = mode == :support ? state[:support_picks] : state[:load_picks]
        removed = list.reject! do |p|
          p[:id].to_s == key || p[:entity_pid].to_s == key
        end
        if removed.nil? && /\A\d+\z/.match?(key)
          idx = key.to_i
          list.delete_at(idx) if idx >= 0 && idx < list.length
        end
        sync_legacy_single_picks!
        state[:validation] = nil
        refresh(skip_model_scan: true)
      end
      private_class_method :handle_remove_pick

      def handle_set_load_pick_direction(json_str)
        data = JSON.parse(json_str.to_s)
        key = (data['id'] || data[:id]).to_s.strip
        dir = (data['direction'] || data[:direction] || data['load_direction']).to_s.strip
        allowed = %w[-Z +Z -X +X -Y +Y normal]
        return if key.empty? || !allowed.include?(dir)

        clear_studio_error!
        list = state[:load_picks]
        target = list.find { |p| p[:id].to_s == key || p[:entity_pid].to_s == key }
        if target.nil? && /\A\d+\z/.match?(key)
          idx = key.to_i
          target = list[idx] if idx >= 0 && idx < list.length
        end
        return if target.nil?

        target[:load_direction] = dir
        sync_legacy_single_picks!
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_set_load_pick_direction

      def handle_set_load_pick_force(json_str)
        data = JSON.parse(json_str.to_s)
        key = (data['id'] || data[:id]).to_s.strip
        return if key.empty?

        clear_studio_error!
        list = state[:load_picks]
        target = list.find { |p| p[:id].to_s == key || p[:entity_pid].to_s == key }
        if target.nil? && /\A\d+\z/.match?(key)
          idx = key.to_i
          target = list[idx] if idx >= 0 && idx < list.length
        end
        return if target.nil?

        force_n = if data.key?('force_n') || data.key?(:force_n)
                    MaterialCatalog.parse_force(data['force_n'] || data[:force_n])
                  else
                    unit = (data['unit'] || data[:unit] || state[:force_unit] || 'kg').to_s.strip.downcase
                    raw_val = data['value'] || data[:value]
                    MaterialCatalog.parse_force_in_unit(raw_val, unit == 'n' ? 'n' : 'kg')
                  end
        return unless force_n && force_n.finite? && force_n.positive? && force_n <= MaterialCatalog::MAX_FORCE_N

        target[:force_n] = force_n.round(4)
        sync_legacy_single_picks!
        state[:validation] = nil
        sync_ui = data['sync_ui'] != false && data[:sync_ui] != false
        refresh(skip_model_scan: true) if sync_ui
      rescue StandardError
        nil
      end
      private_class_method :handle_set_load_pick_force

      def handle_apply_force_to_all_load_picks(raw_val = nil)
        clear_studio_error!
        force_n = if raw_val.nil? || raw_val.to_s.strip.empty?
                    MaterialCatalog.parse_force(state[:force_text])
                  else
                    unit = state[:force_unit] == 'n' ? 'n' : 'kg'
                    MaterialCatalog.parse_force_in_unit(raw_val, unit)
                  end
        return unless force_n && force_n.finite? && force_n.positive? && force_n <= MaterialCatalog::MAX_FORCE_N

        state[:force_text] = format('%.2f', force_n).sub(/0+\z/, '').sub(/\.\z/, '')
        disp = state[:force_unit] == 'n' ? force_n : MaterialCatalog.n_to_kg(force_n)
        rounded = disp >= 10.0 ? disp.round(1) : disp.round(2)
        state[:force_display_text] = format('%.2f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
        state[:load_picks].each { |p| p[:force_n] = force_n.round(4) }
        sync_legacy_single_picks!
        state[:validation] = nil
        refresh(skip_model_scan: true)
      end
      private_class_method :handle_apply_force_to_all_load_picks

      def effective_total_force_n
        picks = state[:load_picks]
        default_n = MaterialCatalog.parse_force(state[:force_text]) || 0.0
        return default_n if picks.empty?

        default_each = default_n.positive? ? default_n : 196.13
        picks.sum do |p|
          explicit = p[:force_n] || p['force_n']
          (explicit && explicit.to_f.positive?) ? explicit.to_f : default_each
        end
      end
      private_class_method :effective_total_force_n

      def handle_set_part_material(json_str)
        data = JSON.parse(json_str.to_s)
        part_id = (data['part_id'] || data[:part_id]).to_s.strip
        mat_id = (data['material_id'] || data[:material_id]).to_s.strip
        return if part_id.empty? || MaterialCatalog.find_material(mat_id).nil?

        clear_studio_error!
        state[:part_materials][part_id] = mat_id
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_set_part_material

      def handle_set_all_parts_material(raw_mat_id)
        mat_id = raw_mat_id.to_s.strip
        return if mat_id.empty? || MaterialCatalog.find_material(mat_id).nil?

        clear_studio_error!
        state[:material_id] = mat_id
        ignored_set = {}
        Array(state[:ignored_part_ids]).each { |pid| ignored_set[pid.to_s] = true }
        Array(state[:studio_model]&.dig(:parts)).each do |part|
          pid = (part[:id] || part['id']).to_s
          next if pid.empty? || ignored_set[pid]

          state[:part_materials][pid] = mat_id
        end
        state[:validation] = nil
        refresh(skip_model_scan: true)
      end
      private_class_method :handle_set_all_parts_material

      def handle_set_part_ignored(json_str)
        data = JSON.parse(json_str.to_s)
        part_id = (data['part_id'] || data[:part_id]).to_s.strip
        ignored = data['ignored'] == true || data['ignored'].to_s == 'true'
        return if part_id.empty?

        clear_studio_error!
        if ignored
          state[:ignored_part_ids] << part_id unless state[:ignored_part_ids].include?(part_id)
          state[:support_picks].reject! { |p| p[:part_id].to_s == part_id }
          state[:load_picks].reject! { |p| p[:part_id].to_s == part_id }
          sync_legacy_single_picks!
        else
          state[:ignored_part_ids].delete(part_id)
        end
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_set_part_ignored

      def handle_set_joint_tolerance(raw_val)
        clear_studio_error!
        val = raw_val.to_f
        return unless val.finite?

        state[:gap_tolerance_mm] = val.clamp(0.5, 3.0).round(2)
        state[:validation] = nil
        refresh(skip_model_scan: true)
      end
      private_class_method :handle_set_joint_tolerance

      def handle_set_joint_mode(json_str)
        data = JSON.parse(json_str.to_s)
        joint_id = (data['joint_id'] || data[:joint_id]).to_s.strip
        mode = (data['mode'] || data[:mode]).to_s.strip
        return if joint_id.empty? || !%w[bonded knockdown bracket].include?(mode)

        clear_studio_error!
        state[:joint_modes][joint_id] = mode

        studio = state[:studio_model]
        if studio
          joints = cached_or_detect_joints(studio)
          matched = joints.find { |j| j[:id].to_s == joint_id }
          if matched
            state[:joint_modes]["#{matched[:part_a_id]}|#{matched[:part_b_id]}"] = mode
          end
        end

        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_set_joint_mode

      def handle_set_all_joints_mode(raw_mode)
        mode = raw_mode.to_s.strip
        return unless %w[bonded knockdown bracket].include?(mode)

        clear_studio_error!
        studio = state[:studio_model]
        if studio
          joints = cached_or_detect_joints(studio)
          joints.each do |j|
            state[:joint_modes][j[:id].to_s] = mode
            state[:joint_modes]["#{j[:part_a_id]}|#{j[:part_b_id]}"] = mode
          end
        end
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_set_all_joints_mode

      def handle_add_manual_joint(json_str)
        data = JSON.parse(json_str.to_s)
        part_a = (data['part_a_id'] || data[:part_a_id]).to_s.strip
        part_b = (data['part_b_id'] || data[:part_b_id]).to_s.strip
        return if part_a.empty? || part_b.empty? || part_a == part_b

        clear_studio_error!
        canonical = part_a <= part_b ? [part_a, part_b] : [part_b, part_a]
        existing = state[:manual_joints].any? do |mj|
          ma, mb = mj[:part_a_id].to_s, mj[:part_b_id].to_s
          pair = ma <= mb ? [ma, mb] : [mb, ma]
          pair == canonical
        end
        unless existing
          state[:manual_joints] << {
            id: "manual-#{canonical[0]}-#{canonical[1]}",
            part_a_id: canonical[0],
            part_b_id: canonical[1]
          }
        end
        state[:active_pick_mode] = nil
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_add_manual_joint

      def handle_remove_manual_joint(raw_id)
        clear_studio_error!
        target_id = raw_id.to_s.strip
        return if target_id.empty?

        studio = state[:studio_model]
        pair_key = nil
        if studio
          joints = cached_or_detect_joints(studio)
          found = joints.find { |j| j[:id].to_s == target_id }
          pair_key = found ? [found[:part_a_id], found[:part_b_id]].sort : nil
        end

        state[:manual_joints].reject! do |mj|
          mj[:id].to_s == target_id || (pair_key && [mj[:part_a_id].to_s, mj[:part_b_id].to_s].sort == pair_key)
        end
        state[:validation] = nil
        refresh(skip_model_scan: true)
      end
      private_class_method :handle_remove_manual_joint

      # Sambungan otomatis boleh diabaikan bila kontaknya bukan sambungan nyata
      # (misal pengait yang hanya menumpu). Joint yang diabaikan tidak masuk tie FEA.
      def handle_remove_joint(raw_id)
        clear_studio_error!
        target_id = raw_id.to_s.strip
        return if target_id.empty?

        keys = [target_id]
        studio = state[:studio_model]
        if studio
          found = cached_or_detect_joints(studio).find do |j|
            j[:id].to_s == target_id || (j[:joint_id] || j[:id]).to_s == target_id
          end
          if found
            keys << "#{found[:part_a_id]}|#{found[:part_b_id]}"
            state[:manual_joints].reject! do |mj|
              [mj[:part_a_id].to_s, mj[:part_b_id].to_s].sort ==
                [found[:part_a_id].to_s, found[:part_b_id].to_s].sort
            end
          end
        end

        ignored = Array(state[:ignored_joint_ids]).map(&:to_s)
        state[:ignored_joint_ids] = (ignored + keys).uniq
        state[:validation] = nil
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_remove_joint

      def handle_set_lifetime_options(json_str)
        data = JSON.parse(json_str.to_s)
        clear_studio_error!
        opts = state[:lifetime_options].dup
        usage = (data['usage_mode'] || data[:usage_mode]).to_s.strip
        opts['usage_mode'] = usage unless usage.empty?
        if data.key?('cycles_per_day') || data.key?(:cycles_per_day)
          cpd = (data['cycles_per_day'] || data[:cycles_per_day]).to_f
          opts['cycles_per_day'] = cpd.clamp(1.0, 5000.0) if cpd.finite? && cpd.positive?
        end
        env = (data['environment'] || data[:environment]).to_s.strip
        opts['environment'] = env unless env.empty?
        state[:lifetime_options] = opts

        if state[:analysis_result].is_a?(Hash) && state[:analysis_result]['summary']
          updated_lt = recompute_lifetime_for_active_result
          if updated_lt
            state[:analysis_result] = state[:analysis_result].dup
            state[:analysis_result]['lifetime'] = updated_lt
            notify_video_callback('onLifetimeUpdated', updated_lt)
          end
        end
        refresh(skip_model_scan: true)
      rescue StandardError
        nil
      end
      private_class_method :handle_set_lifetime_options

      def recompute_lifetime_for_active_result
        return nil if state[:result_stale]

        res = state[:analysis_result]
        return nil unless res.is_a?(Hash) && res['summary']

        summary = res['summary']
        parts = Array(res['parts_summary'])
        critical_part = parts.min_by { |p| (p['min_safety_factor'] || 9999.0).to_f }
        crit_part_id = critical_part && (critical_part['id'] || critical_part[:id]).to_s
        mat_id = (!crit_part_id.nil? && !crit_part_id.empty? && state[:part_materials][crit_part_id]) || state[:material_id]
        mat = MaterialCatalog.find_material(mat_id) || MaterialCatalog.find_material('multipleks_20')

        studio = state[:studio_model]
        joints = studio && (studio[:parts] || []).length > 1 ? cached_or_detect_joints(studio) : []

        req = MaterialCatalog.build_recompute_lifetime_request(
          material: mat,
          min_safety_factor: (summary['min_safety_factor'] || 1.0).to_f,
          max_displacement_mm: (summary['max_displacement_mm'] || 0.0).to_f,
          joints: joints,
          lifetime_options: state[:lifetime_options]
        )
        Backend.run_sync(req, timeout_s: 5.0)
      rescue StandardError
        nil
      end
      private_class_method :recompute_lifetime_for_active_result

      def handle_save_custom_material(json_str)
        data = JSON.parse(json_str.to_s)
        existing_all = MaterialCatalog.all_materials
        res = CustomMaterialStore.save(data, all_existing: existing_all)
        if res[:ok] && res[:material]
          clear_studio_error!
          apply_after = data['apply_after_save'] != false
          target_part_id = data['target_part_id'].to_s.strip
          if apply_after
            if !target_part_id.empty?
              state[:part_materials][target_part_id] = res[:material][:id]
            else
              state[:material_id] = res[:material][:id]
            end
          end
          state[:validation] = nil
        end
        notify_video_callback('onMaterialSaved', res)
        refresh if res[:ok]
        res
      rescue StandardError => e
        err = { ok: false, errors: [e.message], warnings: [], message: e.message }
        notify_video_callback('onMaterialSaved', err)
        err
      end
      private_class_method :handle_save_custom_material

      def handle_delete_custom_material(raw_id)
        target_id = raw_id.to_s.strip
        res = CustomMaterialStore.delete(target_id)
        if res[:ok]
          state[:material_id] = 'multipleks_20' if state[:material_id] == target_id
          state[:part_materials].delete_if { |_pid, mid| mid == target_id }
          state[:validation] = nil
        end
        notify_video_callback('onMaterialDeleted', res)
        refresh if res[:ok]
        res
      end
      private_class_method :handle_delete_custom_material

      def handle_export_material_library
        unless defined?(UI) && UI.respond_to?(:savepanel)
          notify_video_callback('onMaterialLibraryIO', { ok: false, message: 'Dialog simpan SketchUp tidak tersedia.' })
          return
        end
        path = UI.savepanel('Ekspor Pustaka Bahan Pribadi', default_stl_dir, 'stresstest_pustaka_bahan.json', 'Pustaka Bahan (*.json)|*.json||')
        if path.nil? || path.to_s.strip.empty?
          notify_video_callback('onMaterialLibraryIO', { ok: true, cancelled: true, message: 'Ekspor pustaka dibatalkan.' })
          return
        end
        path = "#{path}.json" if File.extname(path).empty?
        res = CustomMaterialStore.export_to_file(path)
        notify_video_callback('onMaterialLibraryIO', res)
      end
      private_class_method :handle_export_material_library

      def handle_import_material_library
        unless defined?(UI) && UI.respond_to?(:openpanel)
          notify_video_callback('onMaterialLibraryIO', { ok: false, message: 'Dialog buka berkas SketchUp tidak tersedia.' })
          return
        end
        path = UI.openpanel('Impor Pustaka Bahan ke StressTest', default_stl_dir, 'Pustaka Bahan (*.json)|*.json||')
        if path.nil? || path.to_s.strip.empty?
          notify_video_callback('onMaterialLibraryIO', { ok: true, cancelled: true, message: 'Impor pustaka dibatalkan.' })
          return
        end
        res = CustomMaterialStore.import_from_file(path, builtin_materials: MaterialCatalog::MATERIALS)
        notify_video_callback('onMaterialLibraryIO', res)
        refresh if res[:imported_count].to_i.positive?
      end
      private_class_method :handle_import_material_library

      def apply_force_input(raw_val, sync_ui: false)
        clear_studio_error!
        str = raw_val.to_s.strip
        state[:force_display_text] = str
        unit = state[:force_unit] == 'n' ? 'n' : 'kg'
        force_n = MaterialCatalog.parse_force_in_unit(str, unit)
        if force_n
          state[:force_text] = format('%.2f', force_n).sub(/0+\z/, '').sub(/\.\z/, '')
        else
          state[:force_text] = str
        end
        state[:validation] = nil
        refresh if sync_ui
      end
      private_class_method :apply_force_input

      def handle_set_force_unit(raw_unit)
        next_unit = raw_unit.to_s.strip.downcase == 'n' ? 'n' : 'kg'
        return if state[:force_unit] == next_unit

        cur_n = MaterialCatalog.parse_force(state[:force_text])
        state[:force_unit] = next_unit
        if cur_n && cur_n.positive?
          disp_val = next_unit == 'kg' ? MaterialCatalog.n_to_kg(cur_n) : cur_n
          rounded = disp_val >= 10.0 ? disp_val.round(1) : disp_val.round(2)
          state[:force_display_text] = format('%.2f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
          state[:force_text] = format('%.2f', cur_n).sub(/0+\z/, '').sub(/\.\z/, '')
        end
        state[:validation] = nil
        refresh(skip_model_scan: true)
      end
      private_class_method :handle_set_force_unit

      def handle_video_export_start(json_str)
        if state[:result_stale]
          notify_video_callback('onVideoExportSession', {
            ok: false,
            message: state[:result_stale_reason] || 'Pengaturan model telah diubah. Jalankan analisis ulang sebelum merekam video.'
          })
          return
        end

        meta = JSON.parse(json_str.to_s)
        res = video_store.begin_export(meta: meta)
        notify_video_callback('onVideoExportSession', res)
      rescue StandardError => e
        notify_video_callback('onVideoExportSession', { ok: false, message: e.message })
      end
      private_class_method :handle_video_export_start

      def handle_video_export_chunk(json_str)
        data = JSON.parse(json_str.to_s)
        res = video_store.append_chunk(
          session_id: data['session_id'],
          index: data['index'],
          data_b64: data['data_b64']
        )
        notify_video_callback('onVideoChunkAck', res)
      rescue StandardError => e
        notify_video_callback('onVideoChunkAck', { ok: false, error: e.message })
      end
      private_class_method :handle_video_export_chunk

      def handle_video_export_frame(json_str)
        data = JSON.parse(json_str.to_s)
        res = video_store.append_frame(
          session_id: data['session_id'],
          index: data['index'],
          data_b64: data['data_b64']
        )
        notify_video_callback('onVideoFrameAck', res)
      rescue StandardError => e
        notify_video_callback('onVideoFrameAck', { ok: false, error: e.message })
      end
      private_class_method :handle_video_export_frame

      def handle_video_export_finish(json_str)
        data = JSON.parse(json_str.to_s)
        res = video_store.finish_export(session_id: data['session_id'])
        notify_video_callback('onVideoExportDone', res)
      rescue StandardError => e
        notify_video_callback('onVideoExportDone', { ok: false, message: e.message })
      end
      private_class_method :handle_video_export_finish

      def handle_video_export_cancel(json_str)
        data = JSON.parse(json_str.to_s)
        video_store.cancel_export(session_id: data['session_id'])
      rescue StandardError
        nil
      end
      private_class_method :handle_video_export_cancel

      def format_picks_summary(picks, suffix: nil, fallback: '-', include_force: false)
        list = Array(picks).compact
        return fallback if list.empty?

        labels = list.map do |p|
          part = (p[:part_name] || p['part_name']).to_s.strip
          lbl = (p[:label] || p['label'] || 'Titik').to_s.strip
          base = part.empty? ? lbl : "#{part}: #{lbl}"
          if include_force
            f_n = (p[:force_n] || p['force_n']).to_f
            if f_n.positive?
              val_txt = if state[:force_unit] == 'n'
                          "#{f_n.round(1).to_s.sub(/\.0\z/, '')} N"
                        else
                          kg_val = MaterialCatalog.n_to_kg(f_n) || 0.0
                          "#{kg_val.round(1).to_s.sub(/\.0\z/, '')} kg"
                        end
              base = "#{base} (#{val_txt})"
            end
          end
          base
        end.uniq
        joined = labels.length <= 3 ? labels.join(', ') : "#{labels.first} (+#{labels.length - 1} lainnya)"
        suffix ? "#{joined} (#{suffix})" : joined
      end
      private_class_method :format_picks_summary

      def handle_export_report(json_str)
        req = JSON.parse(json_str.to_s)
        if state[:result_stale]
          notify_video_callback('onReportExportDone', {
            ok: false,
            message: state[:result_stale_reason] || 'Pengaturan model telah diubah. Jalankan analisis ulang sebelum mengekspor laporan.'
          })
          return
        end

        studio = state[:studio_model]
        res = state[:analysis_result]
        unless res && res['summary']
          notify_video_callback('onReportExportDone', { ok: false, message: 'Jalankan analisis terlebih dahulu sebelum mengekspor laporan.' })
          return
        end

        parts_summary = Array(res['parts_summary'])
        crit_mat_id = state[:material_id]
        if parts_summary.length > 1
          weak = parts_summary.min_by { |p| (p['min_safety_factor'] || p[:min_safety_factor] || 9999.0).to_f }
          weak_id = weak && (weak['id'] || weak[:id]).to_s
          crit_mat_id = state[:part_materials][weak_id] || crit_mat_id unless weak_id.nil? || weak_id.empty?
        end
        mat = MaterialCatalog.find_material(crit_mat_id) || MaterialCatalog.find_material(state[:material_id]) || {}
        snap = state[:result_setup_snapshot] || {}
        report_force_n = snap[:total_force_n] || effective_total_force_n
        report_dir = snap[:load_direction] || begin
          dirs = state[:load_picks].filter_map { |p| (p[:load_direction] || p['load_direction']).to_s.strip }.reject(&:empty?).uniq
          dirs.empty? ? (state[:load_direction] || '-Z') : dirs.join(' / ')
        end

        payload = {
          'format' => req['format'] || 'pdf',
          'part_name' => (studio && studio[:part_name]) || req['part_name'] || 'Komponen',
          'source' => (studio && studio[:source]) || 'sketchup',
          'dimensions_mm' => (studio && studio[:dimensions_mm]) || {},
          'material' => {
            'name' => mat[:name] || crit_mat_id,
            'category' => mat[:category],
            'grain_direction' => state[:grain_direction],
            'model_type' => mat[:model_type] || 'isotropic',
            'safety_criterion' => mat[:safety_criterion] || 'bending_strength',
            'elastic_modulus_mpa' => mat[:elastic_modulus_mpa],
            'poisson_ratio' => mat[:poisson_ratio],
            'shear_modulus_mpa' => mat[:shear_modulus_mpa],
            'bending_strength_mpa' => mat[:bending_strength_mpa],
            'yield_strength_mpa' => mat[:yield_strength_mpa],
            'ultimate_strength_mpa' => mat[:ultimate_strength_mpa],
            'density_kg_m3' => mat[:density_kg_m3],
            'source' => mat[:source],
            'builtin' => mat[:builtin] != false
          },
          'support_label' => format_picks_summary(state[:support_picks], suffix: 'Jepit'),
          'load_label' => format_picks_summary(state[:load_picks], include_force: state[:load_picks].length > 1),
          'force_n' => report_force_n,
          'force_unit' => state[:force_unit],
          'load_direction' => report_dir,
          'gravity_enabled' => snap.key?(:gravity_enabled) ? !!snap[:gravity_enabled] : true,
          'summary' => res['summary'],
          'equilibrium_error_percent' => res.dig('equilibrium_check', 'force_error_percent') || 0.0,
          'parts_summary' => res['parts_summary'],
          'fracture' => res['fracture'],
          'lifetime' => res['lifetime'],
          'warnings' => res['warnings'],
          'joint_warnings' => res['joint_warnings'],
          'image_jpeg_b64' => req['image_jpeg_b64'].to_s
        }
        out = ReportStore.export(payload: payload)
        notify_video_callback('onReportExportDone', out)
      rescue StandardError => e
        notify_video_callback('onReportExportDone', { ok: false, message: e.message })
      end
      private_class_method :handle_export_report

      def notify_video_callback(fn_name, payload)
        return unless @dialog && @dialog.visible?

        @dialog.execute_script("window.StressTestPanel && window.StressTestPanel.#{fn_name}(#{JSON.generate(payload)});")
      rescue StandardError
        nil
      end
      private_class_method :notify_video_callback

      def start_picker(mode)
        model = Sketchup.active_model
        selection_data, target_entity = inspect_active_model(model)
        containers = selected_import_containers(model)
        pick_targets = if !containers.empty?
                         containers
                       elsif target_entity
                         [target_entity]
                       elsif state[:studio_source_entities].is_a?(Array) && !state[:studio_source_entities].empty?
                         state[:studio_source_entities].select { |e| !e.respond_to?(:valid?) || e.valid? }
                       else
                         []
                       end

        if pick_targets.empty? || (!selection_data[:ok] && containers.empty?)
          state[:active_pick_mode] = nil
          state[:validation] = {
            valid: false,
            errors: ['Pilih Grup atau Komponen solid di SketchUp terlebih dahulu sebelum menandai sisi di layar 3D.'],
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
          target_entity: pick_targets,
          existing_support: state[:support_pick],
          existing_load: state[:load_pick],
          on_picked: lambda do |pick_data|
            clear_studio_error!
            list = mode == :support ? state[:support_picks] : state[:load_picks]
            if state[:studio_model].is_a?(Hash) && (pick_data[:part_id].nil? || pick_data[:part_id].to_s.empty?)
              inferred = SolidExporter.find_pick_part_id(pick_data, state[:studio_model][:parts] || [])
              pick_data[:part_id] = inferred if inferred
            end
            epid = (pick_data[:entity_pid] || pick_data['entity_pid']).to_s
            etype = (pick_data[:entity_type] || pick_data['entity_type']).to_s
            pid_part = (pick_data[:part_id] || pick_data['part_id']).to_s
            pick_data[:id] ||= "su-#{mode}-#{pid_part.empty? ? 'p' : pid_part}-#{etype.downcase}-#{epid}"
            if mode == :load
              pick_data[:load_direction] ||= (state[:load_direction] || '-Z').to_s
              unless pick_data[:force_n] && pick_data[:force_n].to_f.positive?
                def_f = MaterialCatalog.parse_force(state[:force_text]) || 196.13
                pick_data[:force_n] = def_f.round(4)
              end
            end
            dup = list.any? do |ex|
              ex[:id].to_s == pick_data[:id].to_s ||
                (!epid.empty? && ex[:entity_pid].to_s == epid && ex[:part_id].to_s == pid_part && ex[:entity_type].to_s == etype)
            end
            list << pick_data unless dup
            sync_legacy_single_picks!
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

        single_load_force = state[:load_pick] && (state[:load_pick][:force_n] || state[:load_pick]['force_n'])
        effective_force = (single_load_force && single_load_force.to_f.positive?) ? single_load_force.to_f : state[:force_text]
        state[:validation] = MaterialCatalog.validate_setup(
          entity_result: selection_data,
          target_pid: target_entity&.persistent_id || state[:studio_model]&.dig(:target_pid),
          material_id: state[:material_id],
          support_type_id: state[:support_type_id],
          force_n: effective_force,
          support_pick: state[:support_pick],
          load_pick: state[:load_pick],
          studio_model: state[:studio_model]
        )
        refresh
      end
      private_class_method :handle_validate

      def use_assembly_pipeline?(studio)
        return false unless studio.is_a?(Hash)

        raw_parts = studio[:parts] || []
        !!(studio[:is_assembly] ||
          raw_parts.length > 1 ||
          state[:support_picks].length > 1 ||
          state[:load_picks].length > 1 ||
          !state[:part_materials].empty? ||
          !state[:ignored_part_ids].empty? ||
          !state[:manual_joints].empty?)
      end
      private_class_method :use_assembly_pipeline?

      def handle_run_analysis
        return if state[:analysis_state] == 'running'

        clear_studio_error!
        model = Sketchup.active_model
        selection_data, target_entity = inspect_active_model(model)
        if state[:studio_model].nil? && selection_data[:ok]
          import_selected_from_sketchup(model: model, quiet: true)
        end

        studio = state[:studio_model]
        target_pid = target_entity&.persistent_id || studio&.dig(:target_pid)
        assembly_mode = use_assembly_pipeline?(studio)
        cached_joints = assembly_mode ? cached_or_detect_joints(studio) : []

        validation = if assembly_mode
                       MaterialCatalog.validate_assembly_setup(
                         studio_model: studio,
                         default_material_id: state[:material_id],
                         force_n: state[:force_text],
                         support_picks: state[:support_picks],
                         load_picks: state[:load_picks],
                         load_direction: state[:load_direction],
                         part_materials: state[:part_materials],
                         ignored_part_ids: state[:ignored_part_ids],
                         joint_modes: state[:joint_modes],
                         manual_joints: state[:manual_joints],
                         gap_tolerance_mm: state[:gap_tolerance_mm],
                         joints: cached_joints
                       )
                     else
                       single_load_force = state[:load_pick] && (state[:load_pick][:force_n] || state[:load_pick]['force_n'])
                       effective_force = (single_load_force && single_load_force.to_f.positive?) ? single_load_force.to_f : state[:force_text]
                       MaterialCatalog.validate_setup(
                         entity_result: selection_data,
                         target_pid: target_pid,
                         material_id: state[:material_id],
                         support_type_id: state[:support_type_id],
                         force_n: effective_force,
                         support_pick: state[:support_pick],
                         load_pick: state[:load_pick],
                         studio_model: studio
                       )
                     end
        state[:validation] = validation

        unless validation[:valid]
          state[:analysis_error] = nil
          state[:analysis_status_text] = nil
          refresh
          return
        end

        solver = SolverInstaller.status
        unless solver['available']
          state[:analysis_state] = 'failed'
          state[:analysis_status_text] = nil
          state[:analysis_error] = 'Mesin hitung portabel (Gmsh + CalculiX) belum lengkap. Klik tombol "Pasang Solver Otomatis" di atas panel.'
          refresh
          return
        end

        cmd = if assembly_mode
                exported = SolidExporter.extract_assembly_from_snapshot(
                  snapshot: studio,
                  support_picks: state[:support_picks],
                  load_picks: state[:load_picks],
                  part_materials: state[:part_materials],
                  ignored_part_ids: state[:ignored_part_ids],
                  joint_modes: state[:joint_modes],
                  manual_joints: state[:manual_joints],
                  gap_tolerance_mm: state[:gap_tolerance_mm],
                  joints: cached_joints,
                  skip_heal: !studio.nil?
                )
                force_n = validation.dig(:draft_payload, :force_n) || effective_total_force_n
                MaterialCatalog.build_assembly_analysis_request(
                  exported: exported,
                  default_material_id: state[:material_id],
                  force_n: force_n,
                  load_direction: state[:load_direction],
                  part_materials: state[:part_materials],
                  gravity: { 'enabled' => true },
                  solver_options: { 'timeout_seconds' => 210 },
                  lifetime_options: state[:lifetime_options],
                  grain_direction: state[:grain_direction]
                )
              else
                exported = if studio
                             SolidExporter.extract_from_snapshot(
                               snapshot: studio,
                               support_pick: state[:support_pick],
                               load_pick: state[:load_pick]
                             )
                           else
                             SolidExporter.extract(
                               model: model,
                               entity: target_entity,
                               support_pick: state[:support_pick],
                               load_pick: state[:load_pick]
                             )
                           end
                single_f = state[:load_pick] && (state[:load_pick][:force_n] || state[:load_pick]['force_n'])
                force_n = (single_f && single_f.to_f.positive?) ? single_f.to_f : validation.dig(:draft_payload, :load, :force_n)
                single_dir = (state[:load_pick] && (state[:load_pick][:load_direction] || state[:load_pick]['load_direction'])) || state[:load_direction]
                MaterialCatalog.build_analysis_request(
                  exported: exported,
                  material: state[:material_id],
                  force_n: force_n,
                  load_direction: single_dir,
                  gravity: { 'enabled' => true },
                  solver_options: { 'timeout_seconds' => 120 },
                  lifetime_options: state[:lifetime_options],
                  grain_direction: state[:grain_direction]
                )
              end

        started = Backend.start(model, cmd, timeout_s: assembly_mode ? 240.0 : 150.0)
        @analysis_started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @last_analysis_tick_push = 0.0
        state[:validation] = nil
        state[:analysis_launch_fingerprint] = setup_fingerprint
        state[:analysis_launch_snapshot] = build_result_setup_snapshot
        state[:analysis_job_id] = started['job_id']
        state[:analysis_state] = 'running'
        state[:analysis_status_text] = assembly_mode ? 'Menghitung kekuatan rakitan...' : 'Menghitung kekuatan struktur...'
        state[:analysis_error] = nil
        state[:analysis_target_pid] = target_pid
        ensure_analysis_timer(model)
        refresh(skip_model_scan: true)
      rescue SolidExporter::ExportError, Backend::Error, ArgumentError => e
        state[:analysis_state] = 'failed'
        state[:analysis_status_text] = nil
        state[:analysis_error] = e.message
        refresh
      end
      private_class_method :handle_run_analysis

      def handle_cancel_analysis
        model = Sketchup.active_model
        if model && state[:analysis_job_id]
          begin
            Backend.cancel(model, state[:analysis_job_id])
          rescue StandardError
            nil
          end
        end
        stop_analysis_timer
        state[:analysis_job_id] = nil
        state[:analysis_state] = 'cancelled'
        state[:analysis_status_text] = 'Analisis dibatalkan.'
        state[:analysis_error] = nil
        refresh
      end
      private_class_method :handle_cancel_analysis

      def ensure_analysis_timer(model)
        stop_analysis_timer
        return unless defined?(UI) && UI.respond_to?(:start_timer)

        @analysis_timer_id = UI.start_timer(0.15, true) do
          poll_analysis_job(model)
        end
      end
      private_class_method :ensure_analysis_timer

      def stop_analysis_timer
        if @analysis_timer_id && defined?(UI) && UI.respond_to?(:stop_timer)
          begin
            UI.stop_timer(@analysis_timer_id)
          rescue StandardError
            nil
          end
        end
        @analysis_timer_id = nil
      end
      private_class_method :stop_analysis_timer

      def poll_analysis_job(model)
        job_id = state[:analysis_job_id]
        return stop_analysis_timer if job_id.nil? || state[:analysis_state] != 'running'

        st = Backend.status(model, job_id)
        if %w[running cancelling].include?(st['state'])
          now_t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          if now_t - (@last_analysis_tick_push || 0.0) >= 0.45
            @last_analysis_tick_push = now_t
            elapsed = @analysis_started_at ? (now_t - @analysis_started_at).round(1) : 0.0
            notify_video_callback('onAnalysisProgress', {
              active: true,
              elapsed_sec: elapsed,
              phase: state[:analysis_status_text] || 'Menghitung kekuatan struktur...'
            })
          end
          return
        end

        stop_analysis_timer
        state[:analysis_job_id] = nil
        if st['state'] == 'succeeded'
          result = st['result']
          state[:analysis_result] = result
          state[:analysis_result_id] = state[:analysis_result_id].to_i + 1
          state[:analysis_state] = 'succeeded'
          state[:analysis_status_text] = nil
          state[:analysis_error] = nil
          state[:result_setup_fingerprint] = state[:analysis_launch_fingerprint] || setup_fingerprint
          state[:result_setup_snapshot] = state[:analysis_launch_snapshot] || build_result_setup_snapshot(result)
          state[:result_stale] = (setup_fingerprint != state[:result_setup_fingerprint])
          state[:result_stale_reason] = state[:result_stale] ? 'Pengaturan model berubah saat simulasi berjalan. Jalankan ulang untuk menyegarkan hasil.' : nil
          show_su_overlay = !state[:result_stale] && StressOverlay.state_snapshot[:visible]
          StressOverlay.set_result(
            model: model,
            target_pid: state[:analysis_target_pid],
            result: result,
            visible: show_su_overlay
          )
        elsif st['state'] == 'cancelled'
          state[:analysis_state] = 'cancelled'
          state[:analysis_status_text] = 'Analisis dibatalkan.'
          state[:analysis_error] = nil
        elsif st['state'] == 'timed_out'
          state[:analysis_state] = 'failed'
          state[:analysis_status_text] = nil
          state[:analysis_error] = st.dig('error', 'message') || 'Perhitungan melebihi batas waktu.'
        else
          state[:analysis_state] = st['state']
          state[:analysis_status_text] = nil
          state[:analysis_error] = st.dig('error', 'message') || 'Analisis FEA gagal diselesaikan.'
        end
        refresh
      rescue StandardError => e
        stop_analysis_timer
        state[:analysis_job_id] = nil
        state[:analysis_state] = 'failed'
        state[:analysis_status_text] = nil
        state[:analysis_error] = e.message
        refresh
      end
      private_class_method :poll_analysis_job

      def handle_install_solver
        SolverInstaller.start_install
        ensure_solver_poll_timer
        refresh
      end
      private_class_method :handle_install_solver

      def ensure_solver_poll_timer
        stop_solver_poll_timer
        return unless defined?(UI) && UI.respond_to?(:start_timer)

        @solver_timer_id = UI.start_timer(0.5, true) do
          snap = SolverInstaller.poll_install
          if snap['state'] != 'running'
            stop_solver_poll_timer
          end
          refresh
        end
      end
      private_class_method :ensure_solver_poll_timer

      def stop_solver_poll_timer
        if @solver_timer_id && defined?(UI) && UI.respond_to?(:stop_timer)
          begin
            UI.stop_timer(@solver_timer_id)
          rescue StandardError
            nil
          end
        end
        @solver_timer_id = nil
      end
      private_class_method :stop_solver_poll_timer

      def notify_simulation_tick(snap)
        return unless @dialog && @dialog.visible?

        @dialog.execute_script("window.StressTestPanel && window.StressTestPanel.updateSimulation(#{JSON.generate(snap)});")
      rescue StandardError
        nil
      end
      private_class_method :notify_simulation_tick

      def summarize_result_for_ui(result)
        return nil unless result.is_a?(Hash)

        {
          summary: result['summary'],
          solver_info: result['solver_info'],
          equilibrium_check: result['equilibrium_check'],
          legend: result['legend'],
          fracture: result['fracture'],
          parts_summary: result['parts_summary'],
          lifetime: result['lifetime'],
          joint_warnings: result['joint_warnings'],
          warnings: result['warnings']
        }
      end
      private_class_method :summarize_result_for_ui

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
          dialog_title: 'StressTest Studio',
          preferences_key: 'Luciansvon.StressTest.Studio',
          scrollable: true,
          resizable: true,
          width: 1220,
          height: 780,
          min_width: 720,
          min_height: 540,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        dialog.set_file(File.join(__dir__, 'ui', 'panel.html'))
        @dialog_version = defined?(VERSION) ? VERSION : nil
        dialog.add_action_callback('ready') do |_ctx|
          @sent_model_version = nil
          @sent_result_id = nil
          refresh
          start_chunked_sketchup_import(quiet: true) if state[:studio_model].nil?
        end
        dialog.add_action_callback('refresh') { |_ctx| refresh }
        dialog.add_action_callback('dismiss_studio_error') { |_ctx| dismiss_studio_error }
        dialog.add_action_callback('import_from_sketchup') do |_ctx|
          start_chunked_sketchup_import(quiet: false)
        end
        dialog.add_action_callback('cancel_import') { |_ctx| handle_cancel_import }
        dialog.add_action_callback('import_stl_file') { |_ctx| handle_import_stl }
        dialog.add_action_callback('select_studio_region') { |_ctx, json_str| handle_select_studio_region(json_str) }
        dialog.add_action_callback('set_studio_pick_mode') do |_ctx, mode_str|
          m = mode_str.to_s.strip
          state[:active_pick_mode] = %w[support load joint_a joint_b].include?(m) ? m : nil
        end
        dialog.add_action_callback('set_part_material') { |_ctx, json_str| handle_set_part_material(json_str) }
        dialog.add_action_callback('set_all_parts_material') { |_ctx, mat_id| handle_set_all_parts_material(mat_id) }
        dialog.add_action_callback('set_part_ignored') { |_ctx, json_str| handle_set_part_ignored(json_str) }
        dialog.add_action_callback('set_joint_tolerance') { |_ctx, val| handle_set_joint_tolerance(val) }
        dialog.add_action_callback('set_joint_mode') { |_ctx, json_str| handle_set_joint_mode(json_str) }
        dialog.add_action_callback('set_all_joints_mode') { |_ctx, mode| handle_set_all_joints_mode(mode) }
        dialog.add_action_callback('add_manual_joint') { |_ctx, json_str| handle_add_manual_joint(json_str) }
        dialog.add_action_callback('remove_manual_joint') { |_ctx, val| handle_remove_manual_joint(val) }
        dialog.add_action_callback('remove_joint') { |_ctx, val| handle_remove_joint(val) }
        dialog.add_action_callback('remove_support_pick') { |_ctx, val| handle_remove_pick(:support, val) }
        dialog.add_action_callback('remove_load_pick') { |_ctx, val| handle_remove_pick(:load, val) }
        dialog.add_action_callback('set_load_pick_direction') { |_ctx, json_str| handle_set_load_pick_direction(json_str) }
        dialog.add_action_callback('set_load_pick_force') { |_ctx, json_str| handle_set_load_pick_force(json_str) }
        dialog.add_action_callback('apply_force_to_all_load_picks') { |_ctx, val| handle_apply_force_to_all_load_picks(val) }
        dialog.add_action_callback('set_lifetime_options') { |_ctx, json_str| handle_set_lifetime_options(json_str) }
        dialog.add_action_callback('save_custom_material') { |_ctx, json_str| handle_save_custom_material(json_str) }
        dialog.add_action_callback('delete_custom_material') { |_ctx, mat_id| handle_delete_custom_material(mat_id) }
        dialog.add_action_callback('export_material_library') { |_ctx| handle_export_material_library }
        dialog.add_action_callback('import_material_library') { |_ctx| handle_import_material_library }
        dialog.add_action_callback('set_force_unit') { |_ctx, unit| handle_set_force_unit(unit) }
        dialog.add_action_callback('video_export_start') { |_ctx, json_str| handle_video_export_start(json_str) }
        dialog.add_action_callback('video_export_chunk') { |_ctx, json_str| handle_video_export_chunk(json_str) }
        dialog.add_action_callback('video_export_frame') { |_ctx, json_str| handle_video_export_frame(json_str) }
        dialog.add_action_callback('video_export_finish') { |_ctx, json_str| handle_video_export_finish(json_str) }
        dialog.add_action_callback('video_export_cancel') { |_ctx, json_str| handle_video_export_cancel(json_str) }
        dialog.add_action_callback('export_report') { |_ctx, json_str| handle_export_report(json_str) }
        dialog.add_action_callback('set_material') do |_ctx, value|
          clear_studio_error!
          state[:material_id] = value.to_s unless value.nil?
          state[:validation] = nil
          refresh(skip_model_scan: true)
        end
        dialog.add_action_callback('set_support_type') do |_ctx, value|
          clear_studio_error!
          state[:support_type_id] = value.to_s unless value.nil?
          state[:validation] = nil
          refresh(skip_model_scan: true)
        end
        dialog.add_action_callback('set_force') { |_ctx, value| apply_force_input(value, sync_ui: false) }
        dialog.add_action_callback('set_load_direction') do |_ctx, value|
          clear_studio_error!
          state[:load_direction] = value.to_s unless value.nil? || value.to_s.strip.empty?
          state[:validation] = nil
          refresh(skip_model_scan: true)
        end
        dialog.add_action_callback('set_grain_direction') do |_ctx, value|
          g = value.to_s.strip.downcase
          if %w[auto x y z].include?(g)
            clear_studio_error!
            state[:grain_direction] = g
            state[:validation] = nil
            refresh(skip_model_scan: true)
          end
        end
        dialog.add_action_callback('start_pick_support') { |_ctx| start_picker(:support) }
        dialog.add_action_callback('start_pick_load') { |_ctx| start_picker(:load) }
        dialog.add_action_callback('clear_picks') do |_ctx|
          clear_studio_error!
          state[:support_picks] = []
          state[:load_picks] = []
          sync_legacy_single_picks!
          state[:active_pick_mode] = nil
          state[:validation] = nil
          Sketchup.active_model&.select_tool(nil)
          refresh(skip_model_scan: true)
        end
        dialog.add_action_callback('validate_and_prepare') { |_ctx| handle_validate }
        dialog.add_action_callback('run_analysis') { |_ctx| handle_run_analysis }
        dialog.add_action_callback('cancel_analysis') { |_ctx| handle_cancel_analysis }
        dialog.add_action_callback('install_solver') { |_ctx| handle_install_solver }
        dialog.add_action_callback('set_overlay_visible') do |_ctx, val|
          visible = val == true || val.to_s == 'true' || val.to_s == '1'
          StressOverlay.set_options(visible: visible)
          refresh
        end
        dialog.add_action_callback('set_overlay_metric') do |_ctx, metric|
          StressOverlay.set_options(metric: metric.to_s)
          refresh
        end
        dialog.add_action_callback('set_overlay_scale_mode') do |_ctx, mode|
          StressOverlay.set_options(scale_mode: mode.to_s)
          refresh
        end
        dialog.add_action_callback('set_sim_load_factor') do |_ctx, val|
          StressOverlay.stop_playback(notify: false)
          snap = StressOverlay.set_options(load_factor: val.to_f)
          notify_simulation_tick(snap)
        end
        dialog.add_action_callback('toggle_sim_play') do |_ctx, playing|
          want_play = playing == true || playing.to_s == 'true' || playing.to_s == '1'
          if want_play
            snap = StressOverlay.start_playback { |tick_snap| notify_simulation_tick(tick_snap) }
            notify_simulation_tick(snap)
          else
            snap = StressOverlay.stop_playback(notify: true)
            notify_simulation_tick(snap)
          end
        end
        dialog.add_action_callback('reset_sim') do |_ctx|
          StressOverlay.stop_playback(notify: false)
          StressOverlay.set_options(load_factor: 1.0)
          refresh
        end
        dialog.add_action_callback('clear_overlay') do |_ctx|
          clear_studio_error!
          invalidate_analysis_result!(defined?(Sketchup) && Sketchup.respond_to?(:active_model) ? Sketchup.active_model : nil)
          refresh
        end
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
          stop_import_timer
          StressOverlay.stop_playback(notify: false)
          stop_solver_poll_timer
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
        if defined?(ModelChangeListener)
          @model_observer = ModelChangeListener.new
          model.add_observer(@model_observer)
        end
        @observed_model = model
      end
      private_class_method :attach_observer

      def detach_observer
        if @observer && @observed_model&.valid?
          @observed_model.selection.remove_observer(@observer)
        end
        if @model_observer && @observed_model&.valid?
          @observed_model.remove_observer(@model_observer)
        end
      rescue StandardError
        nil
      ensure
        @observer = nil
        @model_observer = nil
        @observed_model = nil
      end
      private_class_method :detach_observer
    end
  end
end
