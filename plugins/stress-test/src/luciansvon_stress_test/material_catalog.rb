# frozen_string_literal: true

module Luciansvon
  module StressTest
    # Provides reference material properties, support presets, and setup
    # validation prior to solver execution.
    module MaterialCatalog
      MAX_FORCE_N = 1_000_000.0

      MATERIALS = [
        {
          id: 'multipleks_20',
          name: 'Multipleks 20 mm',
          elastic_modulus_mpa: 9858.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 35.0,
          density_kg_m3: 680.0,
          source: 'Handbook of Finnish Plywood (EN 636 / EN 323)'
        }.freeze,
        {
          id: 'kayu_jati',
          name: 'Kayu Jati (Acuan Umum)',
          elastic_modulus_mpa: 12_000.0,
          poisson_ratio: 0.35,
          bending_strength_mpa: 90.0,
          density_kg_m3: 650.0,
          source: 'Rentang umum kayu jati kering udara'
        }.freeze,
        {
          id: 'mdf_18',
          name: 'MDF 18 mm (Acuan Umum)',
          elastic_modulus_mpa: 2500.0,
          poisson_ratio: 0.30,
          bending_strength_mpa: 22.0,
          density_kg_m3: 750.0,
          source: 'Rentang umum MDF furnitur (EN 622-5)'
        }.freeze
      ].freeze

      SUPPORT_TYPES = [
        {
          id: 'fixed_end',
          name: 'Jepit Satu Ujung',
          constraint: 'fixed'
        }.freeze
      ].freeze

      module_function

      def find_material(id)
        key = id.to_s.strip
        MATERIALS.find { |item| item[:id] == key }
      end

      def find_support_type(id)
        key = id.to_s.strip
        SUPPORT_TYPES.find { |item| item[:id] == key }
      end

      def catalog_payload
        {
          materials: MATERIALS.map(&:dup),
          support_types: SUPPORT_TYPES.map(&:dup)
        }
      end

      def parse_force(raw_value)
        return nil if raw_value.nil?

        str = raw_value.to_s.strip.tr(',', '.')
        return nil if str.empty?
        return nil unless /\A[+-]?\d+(?:\.\d+)?\z/.match?(str)

        value = str.to_f
        return nil unless value.finite?

        value
      end

      def validate_setup(entity_result:, target_pid:, material_id:, support_type_id:, force_n:, support_pick:, load_pick:)
        errors = []

        unless entity_result && entity_result[:ok]
          errors << 'Pilih tepat satu Grup atau Komponen papan terlebih dahulu.'
        end

        material = find_material(material_id)
        errors << 'Pilih bahan papan yang tersedia.' if material.nil?

        support_type = find_support_type(support_type_id)
        errors << 'Pilih jenis tumpuan yang tersedia.' if support_type.nil?

        parsed_force = parse_force(force_n)
        if parsed_force.nil? || parsed_force <= 0.0 || parsed_force > MAX_FORCE_N
          errors << "Isi gaya beban berupa angka lebih dari 0 dan maksimal #{MAX_FORCE_N.to_i} N."
        end

        support_valid = valid_pick_for_target?(support_pick, target_pid)
        errors << 'Tandai bidang tumpuan di layar 3D lewat tombol Pilih di 3D.' unless support_valid

        load_valid = valid_pick_for_target?(load_pick, target_pid)
        errors << 'Tandai tepi atau bidang lokasi beban di layar 3D lewat tombol Pilih di 3D.' unless load_valid

        if support_valid && load_valid &&
           support_pick[:entity_type] == load_pick[:entity_type] &&
           support_pick[:entity_pid] == load_pick[:entity_pid]
          errors << 'Lokasi gaya beban tidak boleh sama persis dengan bidang tumpuan jepit.'
        end

        if errors.any?
          return {
            valid: false,
            errors: errors,
            summary: 'Masukan analisis belum lengkap.'
          }
        end

        {
          valid: true,
          errors: [],
          summary: "Paket masukan siap untuk mesin hitung: #{entity_result[:badge_text]} · " \
                   "#{material[:name]} · #{support_type[:name]} (#{support_pick[:label]}) · " \
                   "#{format_force(parsed_force)} N (#{load_pick[:label]}). " \
                   'Perhitungan tegangan dan lendutan aktif setelah jembatan mesin hitung (#18) terpasang.',
          draft_payload: {
            object_badge: entity_result[:badge_text],
            dimensions_mm: {
              panjang: entity_result[:panjang_mm].round(2),
              lebar: entity_result[:lebar_mm].round(2),
              tebal: entity_result[:tebal_mm].round(2)
            },
            material: material,
            support: {
              type: support_type[:id],
              label: support_pick[:label],
              entity_type: support_pick[:entity_type],
              entity_pid: support_pick[:entity_pid]
            },
            load: {
              direction: '-Z',
              force_n: parsed_force.round(2),
              label: load_pick[:label],
              entity_type: load_pick[:entity_type],
              entity_pid: load_pick[:entity_pid]
            }
          }
        }
      end

      def valid_pick_for_target?(pick, target_pid)
        return false unless pick.is_a?(Hash) && !target_pid.nil?

        pick[:owner_pid] == target_pid && !pick[:entity_pid].nil?
      end
      private_class_method :valid_pick_for_target?

      def format_force(value)
        rounded = value.to_f.round(2)
        format('%.2f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
      end
      private_class_method :format_force
    end
  end
end
