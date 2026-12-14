# frozen_string_literal: true

require_relative 'backend'
require_relative 'dialog_controller'
require_relative 'exporter'
require_relative 'model_scanner'
require_relative 'tool_library'
require_relative 'viewport_preview'

module BimaPlugin_sket_cnc
  module EcosystemBridge
    module_function

    def register!
      spec = {
        id: 'sket_cnc',
        name: NAME,
        version: VERSION,
        source_dir: __dir__,
        description: 'Pengaya CNC lengkap: bongkar papan 3D->2D, penataan lembaran, pustaka pisau, jalur potong 2.5D, ukir V, potong dua sisi, ukir 3D, dan kode mesin GRBL/Mach3/LinuxCNC.',
        open_panel: DialogController.method(:open_panel),
        on_reload: lambda do
          Backend.cancel_current
          DialogController.on_reload
        end,
        tools: [
          tool('backend_status', 'Baca kesiapan mesin hitung CNC.') { |_model, _args| Backend.capabilities },
          tool('scan_parts', 'Pindai komponen SketchUp menjadi daftar papan 2D/3D siap CNC.',
               scope: 'auto, selection, atau model.') do |model, args|
            result = ModelScanner.scan(model, scope: args.fetch('scope', 'auto'))
            DialogController.invalidate_results!
            result
          end,
          tool('list_tools', 'Baca pustaka mata pisau dan bahan CNC yang aktif.') do |model, _args|
            ToolLibrary.load(model)
          end,
          tool('save_tools', 'Simpan daftar mata pisau dan bahan pilihan ke model.',
               writes_model: true,
               tools: 'Array definisi mata pisau.',
               material: 'softwood, hardwood, mdf, acrylic, atau plywood_hpl.') do |model, args|
            result = ToolLibrary.save(
              model,
              tools: args.fetch('tools'),
              material: args.fetch('material', 'softwood'),
              manage_operation: false
            )
            DialogController.invalidate_results!
            result
          end,
          tool('nest_and_dxf', 'Tata papan ke lembaran utuh dan hasilkan DXF 2.5D berlapis.',
               parts: 'Daftar part hasil scan_parts (opsional; otomatis memindai jika kosong).',
               sheet: 'Setelan ukuran lembaran {width_mm, length_mm, gap_mm, border_margin_mm}.',
               corner_relief: 'Setelan coakan sudut {mode: none|dogbone|t_bone, tool_diameter_mm}.') do |model, args|
            DialogController.cancel_panel_job
            DialogController.remember_cam(nil)
            DialogController.remember_nest(nil)
            parts = resolve_parts(model, args)
            result = Backend.run_sync({
              'operation' => 'nest_and_dxf',
              'parts' => parts,
              'sheet' => args.fetch('sheet', {}),
              'corner_relief' => args.fetch('corner_relief', {})
            })
            result = result_with_id(result)
            DialogController.remember_nest(result, model: model, source: 'mcp')
            result
          end,
          tool('generate_cam', 'Hitung seluruh jalur potong 2.5D/3D, simulasi, dan kode mesin GRBL/Mach3/LinuxCNC.',
               parts: 'Daftar part (opsional; otomatis memindai jika kosong).',
               sheet: 'Setelan lembaran.',
               corner_relief: 'Setelan coakan sudut.',
               tools: 'Daftar definisi mata pisau (opsional; memakai pustaka model jika dikosongkan).',
               material: 'softwood, hardwood, mdf, acrylic, atau plywood_hpl.',
               ops_25d: 'Setelan potong keliling, kantong, bor, tab, ramp.',
               v_carve: 'Opsi ukir V {enabled, tool_id, flat_depth_mm}.',
               chamfer: 'Opsi talang tepi {enabled, tool_id, width_mm}.',
               double_sided: 'Opsi potong dua sisi {enabled, flip_axis, pin_diameter_mm, pin_depth_mm}.',
               surface_3d: 'Opsi ukir 3D {enabled, roughing_tool_id, finishing_tool_id, stock_to_leave_mm, finishing_stepover_pct, raster_angle_deg}.',
               machine: 'grbl, mach3, atau linuxcnc.') do |model, args|
            if args.key?('tools') && !args['tools'].nil? && !args['tools'].is_a?(Array)
              raise ArgumentError, 'Parameter tools harus berupa array definisi mata pisau.'
            end
            DialogController.cancel_panel_job
            DialogController.remember_cam(nil)
            DialogController.remember_nest(nil)
            parts = resolve_parts(model, args)
            lib = ToolLibrary.load(model)
            tools = args['tools'].is_a?(Array) && !args['tools'].empty? ? args['tools'] : lib['tools']
            tools = ToolLibrary.validate_tools!(tools) unless tools.empty?
            result = Backend.run_sync({
              'operation' => 'generate_cam',
              'parts' => parts,
              'sheet' => args.fetch('sheet', {}),
              'corner_relief' => args.fetch('corner_relief', {}),
              'tools' => tools,
              'material' => args.fetch('material', lib['material']),
              'ops_25d' => args.fetch('ops_25d', {}),
              'v_carve' => args['v_carve'],
              'chamfer' => args['chamfer'],
              'double_sided' => args['double_sided'],
              'surface_3d' => args['surface_3d'],
              'machine' => args.fetch('machine', 'grbl'),
              'project_name' => ModelScanner.model_label(model)
            })
            result = result_with_id(result)
            DialogController.remember_cam(result, model: model, source: 'mcp')
            result
          end,
          tool('export_files', 'Tulis hasil hitungan DXF atau kode mesin CNC ke disk yang dipilih pengguna.',
                kind: 'dxf atau gcode.',
                result_kind: 'Opsional: cam atau nest untuk ekspor DXF (otomatis mendeteksi jika dikosongkan).',
                result_id: 'ID hasil nest_and_dxf atau generate_cam.') do |model, args|
            export_files(args, model: model)
          end,
          tool('toggle_preview', 'Tampilkan atau bersihkan pratinjau jalur pisau di jendela SketchUp.',
               writes_model: true,
               visible: 'true untuk tampilkan, false untuk bersihkan.',
               toolpaths: 'Daftar toolpaths hasil generate_cam.') do |model, args|
            if args['visible'] == false
              ViewportPreview.clear(model, manage_operation: false)
            else
              ViewportPreview.show(model, args.fetch('toolpaths'), manage_operation: false)
            end
          end
        ]
      }

      queue = ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= [])
      queue.reject! { |pending| pending.is_a?(Hash) && pending[:id] == spec[:id] }
      queue << spec
      Luciansvon::SketchUpMcp::Registry.flush_queue if defined?(Luciansvon::SketchUpMcp::Registry)
    end

    # Ekspor tidak pernah menerima path/konten dari pemanggil: keduanya berasal
    # dari hasil hitungan terakhir dan dialog UI.savepanel.
    def export_files(args, model: nil)
      case args['kind'].to_s
      when 'dxf'
        raw_kind = args['result_kind'].to_s.strip
        kind = if raw_kind.empty?
                 DialogController.result_eligible?(:cam, model: model, revision: nil, source: 'mcp', result_id: args['result_id']) ? :cam : :nest
               elsif %w[cam nest].include?(raw_kind)
                 raw_kind.to_sym
               else
                 raise ArgumentError, 'Parameter result_kind harus cam atau nest.'
               end
        unless DialogController.result_eligible?(kind, model: model, revision: nil, source: 'mcp', result_id: args['result_id'])
          raise ArgumentError, 'Hasil DXF tidak cocok dengan model atau ID hasil. Hitung ulang lalu kirim result_id.'
        end
        DialogController.reject_unsafe_cam!(DialogController.last_cam) if kind == :cam
        result = kind == :nest ? DialogController.last_nest : DialogController.last_cam
        dxf = result&.dig('dxf_content')
        raise ArgumentError, 'Tata papan terlebih dahulu sebelum menyimpan DXF.' if dxf.to_s.strip.empty?

        path = savepanel_path('Simpan Berkas DXF CNC', 'sket_cnc_lembaran.dxf')
        return { 'cancelled' => true } unless path

        Exporter.export_dxf(path: path, dxf_content: dxf)
      when 'gcode'
        cam = DialogController.last_cam
        unless DialogController.result_eligible?(:cam, model: model, revision: nil, source: 'mcp', result_id: args['result_id'])
          raise ArgumentError, 'Hasil kode CNC tidak cocok dengan model atau ID hasil. Hitung ulang lalu kirim result_id.'
        end
        blockers = DialogController.safety_errors(cam)
        unless blockers.empty?
          detail = blockers.filter_map { |item| item['message'].to_s }.reject(&:empty?).uniq.first(3).join('; ')
          suffix = detail.empty? ? '' : " (#{detail})"
          raise ArgumentError, "Ekspor kode mesin ditolak: pemeriksaan keamanan CAM berlevel error#{suffix}. Perbaiki model/setelan lalu hitung ulang CAM."
        end

        files = cam.is_a?(Hash) ? cam['gcode_files'] : nil
        raise ArgumentError, 'Belum ada kode mesin CNC yang dihitung.' unless files.is_a?(Array) && !files.empty?

        first_hint = files[0].is_a?(Hash) ? files[0]['filename_hint'].to_s : ''
        first_hint = 'sket_cnc.nc' if first_hint.strip.empty? || File.extname(first_hint).empty?
        path = savepanel_path('Simpan Kode Mesin CNC', first_hint)
        return { 'cancelled' => true } unless path

        Exporter.export_gcode(base_path: path, gcode_files: files)
      else
        raise ArgumentError, 'Parameter kind harus dxf atau gcode.'
      end
    end

    def result_with_id(result)
      result['result_id'] ||= "sket-cnc-#{Time.now.to_f}-#{result.object_id}"
      result
    end

    def savepanel_path(title, default_name)
      return nil unless defined?(UI) && UI.respond_to?(:savepanel)

      chosen = UI.savepanel(title, '', default_name)
      chosen.is_a?(String) && !chosen.strip.empty? ? chosen : nil
    end

    def resolve_parts(model, args)
      provided = args['parts']
      return provided if provided.is_a?(Array) && !provided.empty?

      scanned = ModelScanner.scan(model, scope: 'auto')
      errors = Array(scanned['diagnostics']).reject { |entry| entry['code'] == 'hidden_entity_skipped' }
      raise ArgumentError, errors.first.fetch('message') unless errors.empty?

      scanned.fetch('parts')
    end

    def tool(name, description, writes_model: false, **parameters, &block)
      {
        name: name,
        description: description,
        writes_model: writes_model,
        auto_undo: true,
        parameters: parameters,
        handler: lambda do |model, arguments|
          { 'ok' => true }.merge(block.call(model, arguments))
        rescue Backend::Error => error
          raise Luciansvon::SketchUpMcp::CommandError.new(error.code, error.message)
        rescue ArgumentError, KeyError => error
          raise Luciansvon::SketchUpMcp::CommandError.new('invalid_arguments', error.message)
        end
      }
    end
  end
end
