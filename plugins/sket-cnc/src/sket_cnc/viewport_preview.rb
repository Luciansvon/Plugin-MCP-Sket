# frozen_string_literal: true

module BimaPlugin_sket_cnc
  module ViewportPreview
    GROUP_NAME = 'SketCNC_Pratinjau_Jalur' unless const_defined?(:GROUP_NAME, false)
    TAG_NAME = 'SketCNC_Pratinjau' unless const_defined?(:TAG_NAME, false)

    module_function

    def clear(model, manage_operation: true)
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      existing = model.entities.grep(Sketchup::Group).select { |g| g.name == GROUP_NAME }
      return { 'removed' => 0 } if existing.empty?

      model.start_operation('Sket CNC: Hapus Pratinjau Jalur', true) if manage_operation
      existing.each { |g| g.erase! if g.valid? }
      model.commit_operation if manage_operation
      { 'removed' => existing.length }
    rescue StandardError
      model.abort_operation if manage_operation && model.respond_to?(:abort_operation)
      raise
    end

    def show(model, toolpaths, manage_operation: true)
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model
      raise ArgumentError, 'Hitung jalur potong terlebih dahulu sebelum menampilkan pratinjau.' unless toolpaths.is_a?(Array) && !toolpaths.empty?

      model.start_operation('Sket CNC: Pratinjau Jalur Pisau', true) if manage_operation
      model.entities.grep(Sketchup::Group).select { |g| g.name == GROUP_NAME }.each { |g| g.erase! if g.valid? }

      tag = model.layers.add(TAG_NAME)
      group = model.entities.add_group
      group.name = GROUP_NAME
      group.layer = tag

      ents = group.entities
      drawn_segments = 0
      # Place preview above or beside active model cleanly in mm
      toolpaths.each do |pass|
        next unless pass.is_a?(Hash)

        side_offset_x = pass['side'] == 'bottom' ? 1400.0 : 0.0
        sheet_offset_x = pass['sheet_index'].to_i * 1350.0 + side_offset_x
        segments = pass['segments'] || []
        segments.each do |seg|
          p0 = seg['from']
          p1 = seg['to']
          next unless p0.is_a?(Array) && p1.is_a?(Array) && p0.length == 3 && p1.length == 3

          pt0 = Geom::Point3d.new((p0[0].to_f + sheet_offset_x).mm, p0[1].to_f.mm, p0[2].to_f.mm)
          pt1 = Geom::Point3d.new((p1[0].to_f + sheet_offset_x).mm, p1[1].to_f.mm, p1[2].to_f.mm)
          next if pt0.distance(pt1) <= 1e-4

          if seg['move_kind'] == 'rapid'
            ents.add_cline(pt0, pt1)
          else
            ents.add_line(pt0, pt1)
          end
          drawn_segments += 1
          break if drawn_segments >= 25_000
        end
        break if drawn_segments >= 25_000
      end

      model.commit_operation if manage_operation
      { 'visible' => true, 'segments_drawn' => drawn_segments, 'group_name' => GROUP_NAME }
    rescue StandardError
      model.abort_operation if manage_operation && model.respond_to?(:abort_operation)
      raise
    end
  end
end
