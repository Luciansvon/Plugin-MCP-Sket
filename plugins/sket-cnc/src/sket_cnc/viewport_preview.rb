# frozen_string_literal: true

module BimaPlugin_sket_cnc
  module ViewportPreview
    GROUP_NAME = 'SketCNC_Pratinjau_Jalur' unless const_defined?(:GROUP_NAME, false)
    TAG_NAME = 'SketCNC_Pratinjau' unless const_defined?(:TAG_NAME, false)

    module_function

    def preview_groups(model)
      model.entities.grep(Sketchup::Group).select { |group| group.get_attribute('sket_cnc', 'preview') == true }
    end

    def clear(model, manage_operation: true)
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      existing = preview_groups(model)
      tag = model.layers[TAG_NAME] if model.respond_to?(:layers) && model.layers.respond_to?(:[])
      return { 'removed' => 0 } if existing.empty?

      started = false
      if manage_operation
        model.start_operation('Sket CNC: Hapus Pratinjau Jalur', true)
        started = true
      end
      existing.each { |g| g.erase! if g.valid? }
      tag.visible = false if tag && tag.respond_to?(:visible=)
      model.commit_operation if started
      { 'removed' => existing.length, 'layer_hidden' => !!tag }
    rescue StandardError
      model.abort_operation if started && model.respond_to?(:abort_operation)
      raise
    end

    def show(model, toolpaths, manage_operation: true)
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model
      raise ArgumentError, 'Hitung jalur potong terlebih dahulu sebelum menampilkan pratinjau.' unless toolpaths.is_a?(Array) && !toolpaths.empty?

      layout = sheet_layout(toolpaths)
      started = false
      if manage_operation
        model.start_operation('Sket CNC: Pratinjau Jalur Pisau', true)
        started = true
      end
      preview_groups(model).each { |g| g.erase! if g.valid? }

      tag = model.layers.add(TAG_NAME)
      tag.visible = true if tag.respond_to?(:visible=)
      group = model.entities.add_group
      group.name = GROUP_NAME
      group.set_attribute('sket_cnc', 'preview', true)
      group.layer = tag

      ents = group.entities
      drawn_segments = 0
      skipped_segments = 0
      # Space each actual sheet and its top/bottom passes by its own width.
      toolpaths.each do |pass|
        unless pass.is_a?(Hash)
          skipped_segments += 1
          next
        end

        sheet_index = valid_sheet_index(pass['sheet_index'])
        unless sheet_index
          skipped_segments += Array(pass['segments']).length
          next
        end
        offsets = layout.fetch(sheet_index)
        side_offset_x = pass['side'] == 'bottom' ? offsets[:width] + 50.0 : 0.0
        sheet_offset_x = offsets[:base] + side_offset_x - offsets[:min_x]
        segments = pass['segments'] || []
        unless segments.is_a?(Array)
          skipped_segments += 1
          next
        end
        segments.each_with_index do |seg, segment_index|
          if drawn_segments >= 25_000
            skipped_segments += segments.length - segment_index
            break
          end
          unless seg.is_a?(Hash)
            skipped_segments += 1
            next
          end
          p0 = seg['from']
          p1 = seg['to']
          unless valid_point?(p0) && valid_point?(p1)
            skipped_segments += 1
            next
          end
          p0 = p0.map { |value| Float(value) }
          p1 = p1.map { |value| Float(value) }

          pt0 = Geom::Point3d.new((p0[0] + sheet_offset_x).mm, p0[1].mm, p0[2].mm)
          pt1 = Geom::Point3d.new((p1[0] + sheet_offset_x).mm, p1[1].mm, p1[2].mm)
          if pt0.distance(pt1) <= 1e-4
            skipped_segments += 1
            next
          end

          if seg['move_kind'] == 'rapid'
            ents.add_cline(pt0, pt1)
          else
            ents.add_line(pt0, pt1)
          end
          drawn_segments += 1
        end
      end

      model.commit_operation if started
      { 'visible' => true, 'segments_drawn' => drawn_segments, 'segments_skipped' => skipped_segments,
        'simplified' => skipped_segments.positive?, 'group_name' => GROUP_NAME }
    rescue StandardError
      model.abort_operation if started && model.respond_to?(:abort_operation)
      raise
    end

    def valid_point?(point)
      point.is_a?(Array) && point.length == 3 && point.all? do |value|
        number = Float(value)
        number.finite? && number.abs <= 1_000_000.0
      rescue ArgumentError, TypeError
        false
      end
    end

    def valid_sheet_index(value)
      index = Integer(value)
      return nil if value.respond_to?(:to_f) && value.to_f != index.to_f

      index if index >= 0 && index <= 10_000
    rescue ArgumentError, TypeError, RangeError
      nil
    end

    def sheet_layout(toolpaths)
      sheets = {}
      toolpaths.each do |pass|
        next unless pass.is_a?(Hash)
        index = valid_sheet_index(pass['sheet_index'])
        next unless index

        paths = Array(pass['segments']).select do |segment|
          segment.is_a?(Hash) && valid_point?(segment['from']) && valid_point?(segment['to'])
        end
        xs = paths.flat_map { |segment| [segment['from'][0], segment['to'][0]].map { |n| Float(n) } }
        supplied = pass['sheet_width_mm']
        supplied_width = begin
          number = Float(supplied)
          number if number.finite? && number.positive? && number <= 1_000_000.0
        rescue ArgumentError, TypeError, RangeError
          nil
        end
        current = sheets[index] ||= { min_x: nil, max_x: nil, max_supplied: 0.0 }
        current[:max_supplied] = [current[:max_supplied], supplied_width].max if supplied_width
        unless xs.empty?
          p_min = xs.min
          p_max = xs.max
          current[:min_x] = current[:min_x].nil? ? p_min : [current[:min_x], p_min].min
          current[:max_x] = current[:max_x].nil? ? p_max : [current[:max_x], p_max].max
        end
      end

      base = 0.0
      result = {}
      sheets.keys.sort.each do |index|
        entry = sheets[index]
        min_x = entry[:min_x] || 0.0
        span_x = entry[:min_x].nil? ? 0.0 : (entry[:max_x] - entry[:min_x])
        width = [entry[:max_supplied], span_x].max
        result[index] = { width: width, min_x: min_x, base: base }
        base += width * 2.0 + 100.0
      end
      result
    end
  end
end
