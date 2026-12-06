# frozen_string_literal: true

require_relative 'backend'
require_relative 'board_dimensions'
require_relative 'material_catalog'
require_relative 'solid_exporter'
require_relative 'solver_installer'
require_relative 'stress_overlay'

module Luciansvon
  module StressTest
    module EcosystemBridge
      module_function

      def register!
        spec = {
          id: 'luciansvon_stress_test',
          name: 'StressTest Plugin',
          version: VERSION,
          description: 'Inspeksi part, katalog setup beban, ekspor solid, dan analisis tegangan FEA 3D portabel (Gmsh + CalculiX) melalui Rust.',
          source_dir: __dir__,
          open_panel: PanelDialog.method(:show_or_refresh),
          on_reload: lambda do
            Backend.cancel_current
            StressOverlay.stop_playback(notify: false)
            PanelDialog.reload_ui!
          end,
          on_model_changed: lambda { |_model, _command| PanelDialog.refresh },
          tools: [
            tool('backend_status', 'Periksa kesiapan backend Rust.') { |_model, _args| Backend.capabilities },
            tool('solver_status', 'Periksa status instalasi solver portabel Gmsh dan CalculiX.') do |_model, _args|
              SolverInstaller.status
            end,
            tool('inspect_selection', 'Baca dimensi part tunggal dalam mm.') { |model, _args| selection!(model) },
            tool('material_catalog', 'Baca opsi material dan tumpuan yang tersedia.') do |_model, _args|
              MaterialCatalog.catalog_payload.transform_keys(&:to_s)
            end,
            tool('measure_selection_start', 'Ukur kotak batas part terpilih pada sumbu dunia dengan worker Rust.') do |model, _args|
              start_measurement(model)
            end,
            tool(
              'analyze_selection_start',
              'Mulai analisis tegangan FEA 3D portabel (Gmsh + CalculiX) pada komponen tunggal terpilih.',
              material_id: 'ID material dari material_catalog (default: multipleks_20).',
              force_n: 'Besar gaya beban dalam Newton (default: 150.0).',
              load_direction: 'Arah beban: -Z, +Z, -X, +X, -Y, +Y, atau normal (default: -Z).',
              support_face_pid: 'Persistent ID Face tumpuan (opsional jika sudah ditandai di panel).',
              load_pid: 'Persistent ID Face atau Edge beban (opsional jika sudah ditandai di panel).',
              load_entity_type: 'Tipe entitas beban: Face atau Edge (opsional).'
            ) do |model, args|
              start_analysis(model, args || {})
            end,
            tool('backend_job_status', 'Ambil status dan hasil worker (termasuk aktivasi kontur 3D jika job analisis selesai).', job_id: 'ID dari start.') do |model, args|
              status = Backend.status(model, args['job_id'])
              sync_completed_analysis_overlay(model, args['job_id'], status)
              status
            end,
            tool('backend_job_cancel', 'Batalkan pekerjaan worker.', job_id: 'ID dari start.') do |model, args|
              Backend.cancel(model, args['job_id'])
            end,
            tool(
              'get_analysis_summary',
              'Ambil ringkasan hasil analisis FEA aktif atau dari job_id yang sudah selesai.',
              job_id: 'ID job analisis (opsional, pakai hasil aktif jika kosong).'
            ) do |model, args|
              fetch_analysis_summary(model, args || {})
            end,
            tool(
              'set_stress_visualization',
              'Atur tampilan kontur 3D StressTest Overlay (metrik, skala deformasi, visibilitas, faktor beban animasi).',
              metric: 'Metrik kontur: von_mises_mpa, displacement_mm, atau safety_factor.',
              visible: 'Tampilkan atau sembunyikan overlay (true/false).',
              scale_mode: 'Mode skala deformasi: undeformed, true, atau auto.',
              load_factor: 'Faktor animasi beban 0.0..1.0.',
              playing: 'Putar atau hentikan animasi kontur (true/false).'
            ) do |_model, args|
              apply_visualization_options(args || {})
            end,
            tool('clear_stress_overlay', 'Hapus overlay kontur 3D StressTest dari viewport.') do |model, _args|
              snap = StressOverlay.clear!(model)
              PanelDialog.sync_external_clear
              { 'overlay' => snap.transform_keys(&:to_s) }
            end
          ]
        }
        queue = ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= [])
        queue.reject! { |pending| pending.is_a?(Hash) && pending[:id] == spec[:id] }
        queue << spec
        Luciansvon::SketchUpMcp::Registry.flush_queue if defined?(Luciansvon::SketchUpMcp::Registry)
      end

      def selection!(model)
        result = BoardDimensions.inspect_selection(model.selection, model: model)
        raise Backend::Error.new('invalid_selection', result[:message]) unless result[:ok]

        payload = result.transform_keys(&:to_s)
        entity = model.selection.first
        if entity && (entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance))
          payload['target_pid'] = entity.persistent_id if entity.respond_to?(:persistent_id)
          payload['regions'] = collect_selectable_regions(model, entity)
        end
        payload
      end

      def collect_selectable_regions(model, entity)
        base_tx = SolidExporter.base_world_transform(model, entity)
        faces = []
        edges = []
        queue = [[SolidExporter.definition_entities(entity), base_tx]]

        until queue.empty?
          ents, tx = queue.shift
          next if ents.nil?

          ents.each do |child|
            next if child.respond_to?(:deleted?) && child.deleted?

            if child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance)
              queue << [SolidExporter.definition_entities(child), tx * child.transformation]
            elsif child.is_a?(Sketchup::Face) && faces.length < 128
              region = SolidExporter.extract_region_from_leaf(child, tx)
              pts = region[:polygon_mm] || []
              next if pts.empty?

              cx = pts.sum { |p| p[0] } / pts.length
              cy = pts.sum { |p| p[1] } / pts.length
              cz = pts.sum { |p| p[2] } / pts.length
              faces << {
                'pid' => region[:entity_pid],
                'normal' => region[:plane_normal].map { |v| v.round(4) },
                'centroid_mm' => [cx.round(2), cy.round(2), cz.round(2)],
                'vertex_count' => pts.length
              }
            elsif child.is_a?(Sketchup::Edge) && edges.length < 256
              region = SolidExporter.extract_region_from_leaf(child, tx)
              seg = region[:segment_mm] || []
              next if seg.length < 2

              mx = (seg[0][0] + seg[1][0]) * 0.5
              my = (seg[0][1] + seg[1][1]) * 0.5
              mz = (seg[0][2] + seg[1][2]) * 0.5
              edges << {
                'pid' => region[:entity_pid],
                'start_mm' => seg[0].map { |v| v.round(2) },
                'end_mm' => seg[1].map { |v| v.round(2) },
                'midpoint_mm' => [mx.round(2), my.round(2), mz.round(2)]
              }
            end
          end
        end

        { 'faces' => faces, 'edges' => edges }
      rescue StandardError
        { 'faces' => [], 'edges' => [] }
      end

      def start_measurement(model)
        selection!(model)
        entity = model.selection.first
        local = entity.definition.bounds
        to_model = model.edit_transform * entity.transformation
        points = (0...8).map do |index|
          world = local.corner(index).transform(to_model)
          [world.x, world.y, world.z].map { |inches| inches.to_f * BoardDimensions::INCH_TO_MM }
        end
        Backend.start(model, { 'operation' => 'measure_bounds', 'points_mm' => points })
      end

      def start_analysis(model, args)
        selection!(model)
        entity = model.selection.first
        target_pid = entity.persistent_id

        solver = SolverInstaller.status
        unless solver['available']
          raise Backend::Error.new('solver_missing', solver['message'])
        end

        material_id = (args['material_id'] || PanelDialog.state[:material_id] || 'multipleks_20').to_s
        material = MaterialCatalog.find_material(material_id)
        raise Backend::Error.new('invalid_arguments', "Material '#{material_id}' tidak dikenali.") if material.nil?

        force_raw = args.key?('force_n') ? args['force_n'] : PanelDialog.state[:force_text]
        force_n = Float(force_raw)
        raise Backend::Error.new('invalid_arguments', 'force_n harus lebih besar dari 0.') unless force_n.finite? && force_n.positive?

        load_dir = (args['load_direction'] || PanelDialog.state[:load_direction] || '-Z').to_s

        support_pick = if args['support_face_pid']
                         { owner_pid: target_pid, entity_type: 'Face', entity_pid: args['support_face_pid'], label: "Bidang ##{args['support_face_pid']}" }
                       else
                         PanelDialog.state[:support_pick]
                       end
        if support_pick.nil? || support_pick[:owner_pid] != target_pid
          raise Backend::Error.new('missing_pick', 'Tumpuan belum dipilih. Tandai Face tumpuan di panel atau kirim support_face_pid.')
        end

        load_pick = if args['load_pid']
                      inferred_type = (args['load_entity_type'] || detect_leaf_type(entity, args['load_pid']) || 'Face').to_s
                      { owner_pid: target_pid, entity_type: inferred_type, entity_pid: args['load_pid'], label: "#{inferred_type} ##{args['load_pid']}" }
                    else
                      PanelDialog.state[:load_pick]
                    end
        if load_pick.nil? || load_pick[:owner_pid] != target_pid
          raise Backend::Error.new('missing_pick', 'Daerah beban belum dipilih. Tandai Face/Edge beban di panel atau kirim load_pid.')
        end

        exported = SolidExporter.extract(
          model: model,
          entity: entity,
          support_pick: support_pick,
          load_pick: load_pick
        )
        cmd = MaterialCatalog.build_analysis_request(
          exported: exported,
          material: material,
          force_n: force_n,
          load_direction: load_dir
        )
        started = Backend.start(model, cmd, timeout_s: 120.0)
        @analysis_jobs ||= {}
        @analysis_jobs[started['job_id']] = target_pid
        started
      rescue ArgumentError, TypeError => e
        raise Backend::Error.new('invalid_arguments', e.message)
      rescue SolidExporter::ExportError => e
        raise Backend::Error.new(e.code.downcase, e.message)
      end

      def sync_completed_analysis_overlay(model, job_id, status)
        return unless status.is_a?(Hash) && status['state'] == 'succeeded'

        result = status['result']
        return unless result.is_a?(Hash) && result['summary'] && result['surface_mesh']

        target_pid = (@analysis_jobs ||= {}).delete(job_id) || model&.selection&.first&.persistent_id
        StressOverlay.set_result(model: model, target_pid: target_pid, result: result)
        PanelDialog.sync_external_result(result, target_pid)
      end

      def fetch_analysis_summary(model, args)
        if args['job_id'] && !args['job_id'].to_s.strip.empty?
          status = Backend.status(model, args['job_id'].to_s)
          sync_completed_analysis_overlay(model, args['job_id'].to_s, status)
          result = status['result']
          unless result
            return { 'state' => status['state'], 'error' => status['error'], 'overlay' => StressOverlay.state_snapshot.transform_keys(&:to_s) }
          end
        else
          result = StressOverlay.active_result
          raise Backend::Error.new('no_analysis_result', 'Belum ada hasil analisis tegangan yang tersedia.') unless result
        end

        {
          'summary' => result['summary'],
          'solver_info' => result['solver_info'],
          'equilibrium_check' => result['equilibrium_check'],
          'legend' => result['legend'],
          'fracture' => result['fracture'],
          'warnings' => result['warnings'],
          'overlay' => StressOverlay.state_snapshot.transform_keys(&:to_s)
        }
      end

      def apply_visualization_options(args)
        if args.key?('playing')
          if truthy_arg?(args['playing'])
            StressOverlay.start_playback
          else
            StressOverlay.stop_playback(notify: false)
          end
        end

        snap = StressOverlay.set_options(
          metric: args['metric'],
          visible: args.key?('visible') ? truthy_arg?(args['visible']) : nil,
          scale_mode: args['scale_mode'],
          load_factor: args.key?('load_factor') ? args['load_factor'].to_f : nil
        )
        PanelDialog.refresh
        { 'overlay' => snap.transform_keys(&:to_s) }
      end

      def detect_leaf_type(entity, pid)
        pid_str = pid.to_s
        queue = [entity]
        until queue.empty?
          node = queue.shift
          SolidExporter.definition_entities(node).each do |child|
            if child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance)
              queue << child
            elsif child.respond_to?(:persistent_id) && child.persistent_id.to_s == pid_str
              return 'Face' if child.is_a?(Sketchup::Face)
              return 'Edge' if child.is_a?(Sketchup::Edge)
            end
          end
        end
        nil
      end

      def truthy_arg?(val)
        val == true || val.to_s.strip.downcase == 'true' || val.to_s.strip == '1'
      end

      def tool(name, description, parameters = {}, &block)
        {
          name: name, description: description, writes_model: false, parameters: parameters,
          handler: lambda do |model, arguments|
            { 'ok' => true }.merge(block.call(model, arguments))
          rescue Backend::Error => error
            raise Luciansvon::SketchUpMcp::CommandError.new(error.code, error.message)
          end
        }
      end
    end
  end
end
