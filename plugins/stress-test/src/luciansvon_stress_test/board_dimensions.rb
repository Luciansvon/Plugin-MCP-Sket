# frozen_string_literal: true

module Luciansvon
  module StressTest
    # Validates the active selection and reads board dimensions in millimeters
    # from the object's local bounding box multiplied by instance axis scales.
    module BoardDimensions
      INCH_TO_MM = 25.4
      SIZE_KEY_DECIMALS = 1

      module_function

      def inspect_selection(selection, model: nil)
        if selection.nil? || selection.empty?
          return failure(
            :empty,
            "Belum ada objek yang dipilih.\n\n" \
            'Pilih tepat satu Group atau Component terlebih dahulu, lalu klik Cek Dimensi.',
            title: 'Belum ada objek yang dipilih',
            hint: 'Pilih tepat satu Grup atau Komponen terlebih dahulu, lalu klik Cek Ulang.',
            badge_text: 'Belum Ada Pilihan'
          )
        end

        if selection.length > 1
          return failure(
            :multiple,
            "Terlalu banyak objek yang dipilih (#{selection.length} objek).\n\n" \
            'Pilih tepat satu Group atau Component saja, lalu klik Cek Dimensi.',
            title: "Terlalu banyak objek dipilih (#{selection.length} objek)",
            hint: 'Pilih tepat satu Grup atau Komponen saja, lalu klik Cek Ulang.',
            badge_text: "#{selection.length} Objek Terpilih"
          )
        end

        entity = selection.first
        unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
          return failure(
            :invalid_type,
            "Pilihan bukan Group atau Component.\n\n" \
            'Pilih tepat satu Group atau Component utuh (bukan garis atau bidang lepas), lalu klik Cek Dimensi.',
            title: 'Pilihan bukan Grup atau Komponen',
            hint: 'Pilih tepat satu Grup atau Komponen utuh (bukan garis atau bidang lepas).',
            badge_text: 'Geometri Lepas'
          )
        end

        if entity.definition.bounds.empty?
          return failure(
            :empty_geometry,
            "Group atau Component yang dipilih tidak memiliki geometri.\n\n" \
            'Pilih objek yang berisi bentuk untuk diukur.',
            title: 'Objek tidak memiliki geometri',
            hint: 'Pilih Grup atau Komponen yang berisi bentuk untuk diukur.',
            badge_text: 'Objek Kosong'
          )
        end

        measured = measure_entity(entity)
        display_kind = entity.is_a?(Sketchup::ComponentInstance) ? 'Komponen' : 'Grup'
        display_name = resolve_display_name(measured[:name], model)
        has_name = !display_name.empty?
        badge_text = has_name ? "#{display_kind} • #{display_name}" : "#{display_kind} • Belum Dinamai"
        entity_pid = entity.respond_to?(:persistent_id) ? entity.persistent_id : nil

        measured.merge(
          ok: true,
          has_name: has_name,
          entity_pid: entity_pid,
          size_key: size_key_for(measured),
          dimensions_label: format_dimensions_label(measured),
          display_kind: display_kind,
          display_name: display_name,
          badge_text: badge_text,
          panjang_text: format_number(measured[:panjang_mm]),
          lebar_text: format_number(measured[:lebar_mm]),
          tebal_text: format_number(measured[:tebal_mm]),
          message: format_result_message(measured)
        )
      end

      def resolve_display_name(entity_name, _model = nil)
        entity_name.to_s.strip
      end

      def size_key_for(measured)
        dims = [measured[:panjang_mm], measured[:lebar_mm], measured[:tebal_mm]].map do |value|
          rounded = value.to_f.round(SIZE_KEY_DECIMALS)
          rounded.zero? ? 0.0 : rounded
        end
        format('%.1f|%.1f|%.1f', *dims)
      end

      def format_dimensions_label(measured)
        "#{format_number(measured[:panjang_mm])} × " \
          "#{format_number(measured[:lebar_mm])} × " \
          "#{format_number(measured[:tebal_mm])} mm"
      end

      def measure_entity(entity)
        bounds = entity.definition.bounds
        local_x = (bounds.max.x - bounds.min.x).abs.to_f
        local_y = (bounds.max.y - bounds.min.y).abs.to_f
        local_z = (bounds.max.z - bounds.min.z).abs.to_f

        # Read axis scale factors from the 4x4 column-major matrix, accounting for m[15].
        m = entity.transformation.to_a
        w = m[15].to_f
        w_abs = w.zero? ? 1.0 : w.abs
        scale_x = Math.sqrt(m[0]**2 + m[1]**2 + m[2]**2) / w_abs
        scale_y = Math.sqrt(m[4]**2 + m[5]**2 + m[6]**2) / w_abs
        scale_z = Math.sqrt(m[8]**2 + m[9]**2 + m[10]**2) / w_abs

        x_mm = local_x * scale_x * INCH_TO_MM
        y_mm = local_y * scale_y * INCH_TO_MM
        z_mm = local_z * scale_z * INCH_TO_MM

        panjang_mm, lebar_mm, tebal_mm = [x_mm, y_mm, z_mm].sort.reverse

        kind = entity.is_a?(Sketchup::ComponentInstance) ? 'Component' : 'Group'
        name = entity.name.to_s.strip
        name = entity.definition.name.to_s.strip if name.empty? && entity.is_a?(Sketchup::ComponentInstance)

        {
          kind: kind,
          name: name,
          panjang_mm: panjang_mm,
          lebar_mm: lebar_mm,
          tebal_mm: tebal_mm,
          local_xyz_mm: [x_mm, y_mm, z_mm]
        }
      end

      def format_number(value_mm)
        rounded = value_mm.to_f.round(2)
        rounded = 0.0 if rounded.zero?
        format('%.2f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
      end

      def format_mm(value_mm)
        "#{format_number(value_mm)} mm"
      end

      def format_result_message(result)
        name = result[:name].to_s.strip
        header = if name.empty?
                   "Dimensi papan terpilih (#{result[:kind]}):"
                 else
                   "Dimensi papan terpilih (#{result[:kind]}: #{name}):"
                 end

        "#{header}\n\n" \
          "Panjang : #{format_mm(result[:panjang_mm])}\n" \
          "Lebar   : #{format_mm(result[:lebar_mm])}\n" \
          "Tebal   : #{format_mm(result[:tebal_mm])}"
      end

      def failure(reason, message, title:, hint:, badge_text:)
        {
          ok: false,
          reason: reason,
          title: title,
          hint: hint,
          badge_text: badge_text,
          message: message
        }
      end
      private_class_method :failure
    end
  end
end
