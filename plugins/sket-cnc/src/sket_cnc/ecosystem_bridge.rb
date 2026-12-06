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
            ModelScanner.scan(model, scope: args.fetch('scope', 'auto'))
          end,
          tool('list_tools', 'Baca pustaka mata pisau dan bahan CNC yang aktif.') do |model, _args|
            ToolLibrary.load(model)
          end,
          tool('save_tools', 'Simpan daftar mata pisau dan bahan pilihan ke model.',
               writes_model: true,
               tools: 'Array definisi mata pisau.',
               material: 'softwood, hardwood, mdf, atau acrylic.') do |model, args|
            ToolLibrary.save(
              model,
              tools: args.fetch('tools'),
              material: args.fetch('material', 'softwood'),
              manage_operation: false
            )
          end,
          tool('nest_and_dxf', 'Tata papan ke lembaran utuh dan hasilkan DXF 2.5D berlapis.',
               parts: 'Daftar part hasil scan_parts (opsional; otomatis memindai jika kosong).',
               sheet: 'Setelan ukuran lembaran {width_mm, length_mm, gap_mm, border_margin_mm}.',
               corner_relief: 'Setelan coakan sudut {mode: none|dogbone|t_bone, tool_diameter_mm}.') do |model, args|
            parts = resolve_parts(model, args)
            Backend.run_sync({
              'operation' => 'nest_and_dxf',
              'parts' => parts,
              'sheet' => args.fetch('sheet', {}),
              'corner_relief' => args.fetch('corner_relief', {})
            })
          end,
          tool('generate_cam', 'Hitung seluruh jalur potong 2.5D/3D, simulasi, dan kode mesin GRBL/Mach3/LinuxCNC.',
               parts: 'Daftar part (opsional; otomatis memindai jika kosong).',
               sheet: 'Setelan lembaran.',
               corner_relief: 'Setelan coakan sudut.',
               material: 'softwood, hardwood, mdf, atau acrylic.',
               ops_25d: 'Setelan potong keliling, kantong, bor, tab, ramp.',
               v_carve: 'Opsi ukir V {enabled, tool_id, flat_depth_mm}.',
               chamfer: 'Opsi talang tepi {enabled, tool_id, width_mm}.',
               double_sided: 'Opsi potong dua sisi {enabled, flip_axis, pin_diameter_mm, pin_depth_mm}.',
               surface_3d: 'Opsi ukir 3D {enabled, roughing_tool_id, finishing_tool_id, stock_to_leave_mm, finishing_stepover_pct, raster_angle_deg}.',
               machine: 'grbl, mach3, atau linuxcnc.') do |model, args|
            parts = resolve_parts(model, args)
            lib = ToolLibrary.load(model)
            tools = args['tools'].is_a?(Array) && !args['tools'].empty? ? args['tools'] : lib['tools']
            Backend.run_sync({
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
          end,
          tool('export_files', 'Tulis berkas DXF atau kode mesin CNC ke disk.',
               kind: 'dxf atau gcode.',
               path: 'Path berkas tujuan.',
               dxf_content: 'Isi DXF (jika kind=dxf).',
               gcode_files: 'Array keluaran gcode_files (jika kind=gcode).') do |_model, args|
            case args['kind'].to_s
            when 'dxf'
              Exporter.export_dxf(path: args.fetch('path'), dxf_content: args.fetch('dxf_content'))
            when 'gcode'
              Exporter.export_gcode(base_path: args.fetch('path'), gcode_files: args.fetch('gcode_files'))
            else
              raise ArgumentError, 'Parameter kind harus dxf atau gcode.'
            end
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

    def resolve_parts(model, args)
      provided = args['parts']
      return provided if provided.is_a?(Array) && !provided.empty?

      ModelScanner.scan(model, scope: 'auto').fetch('parts')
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
        rescue ArgumentError => error
          raise Luciansvon::SketchUpMcp::CommandError.new('invalid_arguments', error.message)
        end
      }
    end
  end
end
