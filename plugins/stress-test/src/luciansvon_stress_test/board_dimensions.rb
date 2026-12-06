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
            'Pilih satu grup atau komponen di SketchUp.',
            title: 'Belum ada objek yang dipilih',
            hint: 'Pilih satu grup atau komponen di SketchUp.',
            badge_text: 'Belum Ada Pilihan'
          )
        end

        if selection.length > 1
          return failure(
            :multiple,
            "Terpilih #{selection.length} objek. Pilih satu untuk mengukur.",
            title: "Terlalu banyak objek dipilih (#{selection.length} objek)",
            hint: 'Pilih satu grup atau komponen di SketchUp.',
            badge_text: "#{selection.length} Objek Terpilih"
          )
        end

        entity = selection.first
        unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
          return failure(
            :invalid_type,
            'Pilih grup atau komponen utuh di SketchUp.',
            title: 'Pilihan bukan Grup atau Komponen',
            hint: 'Pilih satu grup atau komponen utuh di SketchUp.',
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

      # Summarizes either a single selected object (via `inspect_selection`) or a
      # multi-part assembly selection (2+ non-empty Group/ComponentInstance items).
      def inspect_selection_summary(selection, model: nil)
        items = selection.nil? ? [] : selection.to_a
        return inspect_selection(selection, model: model) if items.length <= 1

        invalid_item = items.find do |entity|
          !(entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)) ||
            (entity.respond_to?(:valid?) && !entity.valid?) ||
            (entity.respond_to?(:deleted?) && entity.deleted?)
        end
        if invalid_item
          return failure(
            :invalid_type,
            "Semua objek dalam pilihan perakitan harus berupa Group atau Component.\n\n" \
            'Hapus garis atau bidang lepas dari pilihan, lalu klik Cek Ulang.',
            title: 'Pilihan memuat geometri lepas',
            hint: 'Pastikan seluruh objek terpilih adalah Grup atau Komponen utuh.',
            badge_text: 'Geometri Lepas'
          )
        end

        empty_item = items.find { |entity| entity.definition.bounds.empty? }
        if empty_item
          return failure(
            :empty_geometry,
            "Salah satu Group atau Component yang dipilih tidak memiliki geometri.\n\n" \
            'Pilih bagian yang memiliki bentuk solid untuk diukur.',
            title: 'Ada objek tanpa geometri',
            hint: 'Pastikan semua Grup atau Komponen terpilih berisi bentuk solid.',
            badge_text: 'Objek Kosong'
          )
        end

        measured = measure_assembly_bounds(items, model: model)
        n = items.length
        display_name = "Perakitan #{n} Bagian"
        pids = items.filter_map { |e| e.respond_to?(:persistent_id) ? e.persistent_id : nil }

        measured.merge(
          ok: true,
          is_assembly_selection: true,
          selected_count: n,
          has_name: true,
          entity_pid: pids.first,
          entity_pids: pids,
          size_key: size_key_for(measured),
          dimensions_label: format_dimensions_label(measured),
          display_kind: 'Perakitan',
          display_name: display_name,
          badge_text: "Perakitan · #{n} Bagian",
          title: "#{display_name} dipilih",
          hint: 'Klik Impor dari SketchUp untuk memuat seluruh bagian perakitan ke Studio 3D.',
          panjang_text: format_number(measured[:panjang_mm]),
          lebar_text: format_number(measured[:lebar_mm]),
          tebal_text: format_number(measured[:tebal_mm]),
          message: format_assembly_message(n, measured)
        )
      end

      def measure_assembly_bounds(entities, model: nil)
        edit_tx = model && model.respond_to?(:edit_transform) && model.edit_transform ? model.edit_transform : nil
        xs = []
        ys = []
        zs = []

        entities.each do |entity|
          bb = entity.definition.bounds
          tx = edit_tx ? (edit_tx * entity.transformation) : entity.transformation
          8.times do |corner_idx|
            pt = bb.corner(corner_idx).transform(tx)
            xs << pt.x.to_f * INCH_TO_MM
            ys << pt.y.to_f * INCH_TO_MM
            zs << pt.z.to_f * INCH_TO_MM
          end
        end

        dx = xs.empty? ? 0.0 : (xs.max - xs.min).abs
        dy = ys.empty? ? 0.0 : (ys.max - ys.min).abs
        dz = zs.empty? ? 0.0 : (zs.max - zs.min).abs
        panjang_mm, lebar_mm, tebal_mm = [dx, dy, dz].sort.reverse

        {
          kind: 'Assembly',
          name: "Perakitan #{entities.length} Bagian",
          panjang_mm: panjang_mm,
          lebar_mm: lebar_mm,
          tebal_mm: tebal_mm,
          local_xyz_mm: [dx, dy, dz]
        }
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

      def format_assembly_message(count, result)
        "Dimensi perakitan terpilih (#{count} bagian):\n\n" \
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
