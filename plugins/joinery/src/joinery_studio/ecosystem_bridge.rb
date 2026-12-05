# frozen_string_literal: true

require_relative 'config/constants'
require_relative 'core/math/contact_analyzer'
require_relative 'tools/occurrence'
require_relative 'core/geometry/apply_joint'
require_relative 'exporters/cutlist_bridge'

module Bima
  module JoineryStudio
    module EcosystemBridge
      module_function

      def register!(open_panel:, on_reload:)
        specification = {
          id: 'joinery_studio',
          name: NAME,
          version: VERSION,
          description: 'Periksa, buat, dan sinkronkan sambungan dua part furnitur.',
          source_dir: __dir__,
          open_panel: open_panel,
          on_reload: on_reload,
          tools: [
            {
              name: 'analyze_selection',
              description: 'Analisis bidang kontak dua grup atau komponen yang sedang dipilih.',
              writes_model: false,
              allow_in_edit_mode: true,
              parameters: { tolerance_mm: 'Toleransi celah dalam mm, 0 sampai 1. Bawaan 1.' },
              handler: method(:analyze_selection)
            },
            {
              name: 'preview_joint',
              description: 'Hitung dimensi, bentuk potong, dan status validasi sambungan dari dua part terpilih.',
              writes_model: false, allow_in_edit_mode: true,
              parameters: joint_parameters,
              handler: method(:preview_joint)
            },
            {
              name: 'list_joints',
              description: 'Daftar sambungan tersimpan beserta status, peserta, dan ukuran produksi.',
              writes_model: false, allow_in_edit_mode: true,
              handler: method(:list_joints)
            },
            {
              name: 'get_joinery_dimensions',
              description: 'Baca panjang bruto, panjang antar-bahu, dan ringkasan sambungan untuk BOM.',
              writes_model: false, allow_in_edit_mode: true,
              handler: method(:get_joinery_dimensions)
            },
            {
              name: 'apply_joint',
              description: 'Terapkan jenis sambungan pada dua part terpilih dalam satu Undo.',
              writes_model: true, auto_undo: true,
              parameters: joint_parameters.merge(instancing: 'reject, make_unique, atau symmetric.'),
              handler: method(:apply_joint)
            },
            {
              name: 'sync_joint',
              description: 'Bangun ulang satu sambungan tersimpan dari posisi part sekarang.',
              writes_model: true, auto_undo: true,
              parameters: { id: 'UUID yang dikembalikan list_joints.' },
              handler: method(:sync_joint)
            }
          ]
        }

        queue = ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= [])
        queue.reject! { |entry| entry.is_a?(Hash) && entry[:id] == specification[:id] }
        queue << specification
        if defined?(Luciansvon::SketchUpMcp::Registry)
          Luciansvon::SketchUpMcp::Registry.flush_queue
        end
      end

      def analyze_selection(model, arguments)
        tolerance = JoineryStudio.gap_mm(arguments.fetch('tolerance_mm', DEFAULT_GAP_MM))
        first, second = Tools::Occurrence.from_selection(model)
        result = Math3D::ContactAnalyzer.analyze(first.box, second.box, gap_tolerance: tolerance / MM_PER_INCH)
        host, guest = result.host == :second ? [second, first] : [first, second]
        {
          'ok' => true,
          'status' => result.status.to_s,
          'host' => host.label,
          'guest' => guest.label,
          'gap_mm' => result.gap && result.gap * MM_PER_INCH,
          'contact_polygon_world_mm' => result.polygon.map { |point| point.map { |axis| axis * MM_PER_INCH } }
        }
      rescue ArgumentError => error
        raise Luciansvon::SketchUpMcp::CommandError.new('invalid_arguments', error.message)
      end

      def joint_parameters
        { kind: 'Jenis sambungan, bawaan mortise_tenon.',
          variant: 'Varian, bawaan blind.',
          params: 'Objek parameter dimensi dalam mm.' }
      end

      def selected_pair(model)
        first, second = Tools::Occurrence.from_selection(model)
        result = Math3D::ContactAnalyzer.analyze(first.box, second.box)
        return { host: second, guest: first } if result.host == :second

        { host: first, guest: second }
      end

      def solve_arguments(arguments)
        params = arguments.fetch('params', {})
        raise ArgumentError, 'params harus berupa objek.' unless params.is_a?(Hash)

        {
          kind: arguments.fetch('kind', 'mortise_tenon'),
          variant: arguments.fetch('variant', 'blind'),
          params: params
        }
      end

      def preview_joint(model, arguments)
        pair = selected_pair(model)
        result = ApplyJoint.preview(model: model, pair: pair, **solve_arguments(arguments))
        {
          'ok' => true,
          'host' => pair.fetch(:host).label,
          'guest' => pair.fetch(:guest).label,
          'params' => result.fetch(:params),
          'warnings' => result.fetch(:warnings),
          'suggestions' => result.fetch(:suggestions),
          'operations' => result.fetch(:operations).size
        }
      rescue ArgumentError => error
        invalid_arguments(error)
      end

      def list_joints(model, _arguments)
        rows = StorageManager.list(model).map { |record| record.merge('status' => SyncChecker.status(model: model, record: record)) }
        { 'ok' => true, 'joints' => rows }
      end

      def get_joinery_dimensions(model, _arguments)
        rows = Tools::Occurrence.from_selection(model).filter_map do |part|
          metadata = CutlistBridge.describe(part: part.entity)
          metadata&.merge('path' => part.id, 'name' => part.label)
        end
        { 'ok' => true, 'parts' => rows }
      rescue ArgumentError => error
        invalid_arguments(error)
      end

      def apply_joint(model, arguments)
        record = ApplyJoint.call(
          model: model, pair: selected_pair(model), instancing: arguments.fetch('instancing', 'reject'),
          manage_operation: false, **solve_arguments(arguments)
        )
        { 'ok' => true, 'joint' => record }
      rescue ArgumentError => error
        invalid_arguments(error)
      end

      def sync_joint(model, arguments)
        record = ApplyJoint.regenerate(model: model, uuid: arguments['id'], manage_operation: false)
        { 'ok' => true, 'joint' => record }
      rescue ArgumentError => error
        invalid_arguments(error)
      end

      def invalid_arguments(error)
        raise Luciansvon::SketchUpMcp::CommandError.new('invalid_arguments', error.message)
      end
    end
  end
end
