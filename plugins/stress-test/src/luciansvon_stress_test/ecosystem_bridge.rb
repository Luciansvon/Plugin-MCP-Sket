# frozen_string_literal: true

require_relative 'backend'
require_relative 'board_dimensions'
require_relative 'material_catalog'

module Luciansvon
  module StressTest
    module EcosystemBridge
      module_function

      def register!
        spec = {
          id: 'luciansvon_stress_test',
          name: 'StressTest Plugin',
          version: VERSION,
          description: 'Inspeksi part, katalog setup beban, dan pengukuran kotak batas melalui Rust.',
          source_dir: __dir__,
          open_panel: PanelDialog.method(:show_or_refresh),
          on_reload: lambda do
            Backend.cancel_current
            PanelDialog.refresh
          end,
          on_model_changed: lambda { |_model, _command| PanelDialog.refresh },
          tools: [
            tool('backend_status', 'Periksa kesiapan backend Rust.') { |_model, _args| Backend.capabilities },
            tool('inspect_selection', 'Baca dimensi part tunggal dalam mm.') { |model, _args| selection!(model) },
            tool('material_catalog', 'Baca opsi material dan tumpuan yang tersedia.') do |_model, _args|
              MaterialCatalog.catalog_payload.transform_keys(&:to_s)
            end,
            tool('measure_selection_start', 'Ukur kotak batas part terpilih pada sumbu dunia dengan worker Rust.') do |model, _args|
              start_measurement(model)
            end,
            tool('backend_job_status', 'Ambil status dan hasil pengukuran worker.', job_id: 'ID dari start.') do |model, args|
              Backend.status(model, args['job_id'])
            end,
            tool('backend_job_cancel', 'Batalkan pengukuran worker.', job_id: 'ID dari start.') do |model, args|
              Backend.cancel(model, args['job_id'])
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

        result.transform_keys(&:to_s)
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
        Backend.start(model, 'operation' => 'measure_bounds', 'points_mm' => points)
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
