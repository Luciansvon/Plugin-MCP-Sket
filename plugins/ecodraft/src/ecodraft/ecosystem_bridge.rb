
# frozen_string_literal: true

require_relative 'workspace'

module BimaPlugin_ecodraft
  module EcosystemBridge
    module_function

    def register!
      spec = {
        id: 'ecodraft',
        name: NAME,
        version: VERSION,
        source_dir: __dir__,
        description: 'Papan gambar kerja SketchUp. Buat lembar proyeksi, potongan, BOM dan ekspor CAD.',
        open_panel: BimaPlugin_ecodraft.method(:open_panel),
        on_reload: Backend.method(:cancel_current),
        tools: [
          tool('backend_status', 'Baca kesiapan worker Rust.') { |_model, _args| Backend.capabilities },
          tool('measure_bounds_start', 'Mulai ukur kotak batas XYZ.', points_mm: 'Titik [X,Y,Z] dalam mm.') do |model, args|
            points = args['points_mm']
            unless points.is_a?(Array) && (1..100_000).cover?(points.size) &&
                   points.all? { |p| p.is_a?(Array) && p.size == 3 && p.all? { |n| n.is_a?(Numeric) && n.finite? } }
              raise Backend::Error.new('invalid_arguments', 'Berikan 1–100.000 titik XYZ dengan angka finite.')
            end
            Backend.start(model, { 'operation' => 'measure_bounds', 'points_mm' => points })
          end,
          tool('backend_job_status', 'Baca status job.', job_id: 'ID dari start.') { |model, args| Workspace.status(model, args['job_id']) },
          tool('backend_job_cancel', 'Batalkan job.', job_id: 'ID dari start.') { |model, args| Backend.cancel(model, args['job_id']) },
          tool('draft_start', 'Buat lembar dari model aktif.', scope: 'model atau selection', options: 'Objek opsi seperti sheets (bawaan 3), paper, scale, projection, preset, dan views.') do |model, args|
            opts = args.fetch('options', {})
            raise Backend::Error.new('invalid_options', 'Opsi gambar harus berupa objek.') unless opts.is_a?(Hash)

            Workspace.draft(model, args.fetch('scope', 'model'), { 'sheets' => 3 }.merge(opts))
          end,
          tool('draft_job_status', 'Baca status job gambar atau ekspor.', job_id: 'ID dari start.') { |model, args| Workspace.status(model, args['job_id']) },
          tool('draft_export_start', 'Ekspor dokumen EcoDraft terakhir di folder EcoDraft/Exports.', options: 'Objek format, sheet, range, viewport, space dan dpi.', file_name: 'Nama berkas tanpa ekstensi.') do |model, args|
            doc = Workspace.document(model)
            raise Backend::Error.new('draft_missing', 'Jalankan draft_start dan baca status hingga selesai.') unless doc
            opts = args.fetch('options', {})
            raise Backend::Error.new('invalid_options', 'Opsi ekspor harus berupa objek.') unless opts.is_a?(Hash)
            opts = { 'format' => 'pdf', 'range' => [0, doc.fetch('sheets').size - 1] }.merge(opts)
            path = Store.destination(args.fetch('file_name', doc['project']), opts['format'])
            Workspace.export(model, doc, opts, path)
          end
        ]
      }
      queue = ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= [])
      queue.reject! { |pending| pending.is_a?(Hash) && pending[:id] == spec[:id] }
      queue << spec
      Luciansvon::SketchUpMcp::Registry.flush_queue if defined?(Luciansvon::SketchUpMcp::Registry)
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
