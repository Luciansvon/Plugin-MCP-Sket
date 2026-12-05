# frozen_string_literal: true

require_relative 'backend'

module __RUBY_NAMESPACE__
  module EcosystemBridge
    module_function

    def register!
      spec = {
        id: '__PLUGIN_ID__',
        name: NAME,
        version: VERSION,
        source_dir: __dir__,
        description: 'Pengaya SketchUp dengan backend Rust lokal.',
        open_panel: __RUBY_NAMESPACE__.method(:show_backend_status),
        on_reload: Backend.method(:cancel_current),
        tools: [
          tool('backend_status', 'Baca kesiapan backend Rust.') { |_model, _args| Backend.capabilities },
          tool('measure_bounds_start', 'Mulai ukur kotak batas XYZ dari titik dalam milimeter.',
               points_mm: 'Array berisi titik [x, y, z] dalam mm.') do |model, args|
            points = args['points_mm']
            unless points.is_a?(Array) && !points.empty? && points.length <= 100_000 &&
                   points.all? { |point| point.is_a?(Array) && point.length == 3 && point.all? { |n| n.is_a?(Numeric) && n.finite? } }
              raise Backend::Error.new('invalid_arguments', 'Berikan 1–100.000 titik XYZ dengan angka finite.')
            end

            Backend.start(model, 'operation' => 'measure_bounds', 'points_mm' => points)
          end,
          tool('backend_job_status', 'Baca status dan hasil job backend.', job_id: 'ID dari start.') do |model, args|
            Backend.status(model, args['job_id'])
          end,
          tool('backend_job_cancel', 'Batalkan job backend.', job_id: 'ID dari start.') do |model, args|
            Backend.cancel(model, args['job_id'])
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
