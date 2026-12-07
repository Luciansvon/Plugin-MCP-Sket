# frozen_string_literal: true

require 'sketchup.rb'

module Luciansvon
  module StressTest
    # Interactive SketchUp tool allowing users to click a face (support) or
    # edge/face (load) inside the selected board group or component.
    class RegionPickerTool
      SUPPORT_FILL = Sketchup::Color.new(16, 185, 129, 105)
      SUPPORT_LINE = Sketchup::Color.new(5, 150, 105, 255)
      LOAD_FILL = Sketchup::Color.new(249, 115, 22, 115)
      LOAD_LINE = Sketchup::Color.new(234, 88, 12, 255)
      HOVER_FILL = Sketchup::Color.new(37, 99, 235, 95)
      HOVER_LINE = Sketchup::Color.new(29, 78, 216, 255)

      def initialize(mode:, target_entity:, existing_support: nil, existing_load: nil, on_picked: nil, on_cancelled: nil)
        @mode = mode
        @target_entities = Array(target_entity).compact
        @target_entity = @target_entities.first
        @existing_support = existing_support
        @existing_load = existing_load
        @on_picked = on_picked
        @on_cancelled = on_cancelled
        @hover_leaf = nil
        @hover_transform = IDENTITY
        @picked = false
      end

      def activate
        Sketchup.status_text = if @mode == :support
                                 'Klik bidang pada papan terpilih untuk menandai Tumpuan Jepit (Esc untuk batal).'
                               else
                                 'Klik tepi atau bidang ujung papan untuk menandai lokasi Gaya Beban ke bawah (Esc untuk batal).'
                               end
        view = Sketchup.active_model&.active_view
        view&.invalidate
      end

      def deactivate(view)
        Sketchup.status_text = ''
        @on_cancelled&.call unless @picked
        view.invalidate
      end

      def onMouseMove(_flags, x, y, view)
        leaf, transform, _path = pick_target_leaf(x, y, view)
        @hover_leaf = leaf
        @hover_transform = transform || IDENTITY
        view.invalidate
      end

      def onLButtonDown(_flags, x, y, view)
        leaf, transform, path = pick_target_leaf(x, y, view)
        return if leaf.nil?

        pick_data = build_pick_data(leaf, transform || IDENTITY, path)
        @picked = true
        @on_picked&.call(pick_data)
        view.model.select_tool(nil)
      end

      def onCancel(_reason, view)
        @hover_leaf = nil
        view.model.select_tool(nil)
      end

      def getExtents
        bb = Geom::BoundingBox.new
        @target_entities.each { |ent| bb.add(ent.bounds) if ent&.valid? }
        add_points_to_bounds(bb, @existing_support)
        add_points_to_bounds(bb, @existing_load)
        bb
      end

      def draw(view)
        draw_saved_pick(view, @existing_support, SUPPORT_FILL, SUPPORT_LINE, draw_arrows: false)
        draw_saved_pick(view, @existing_load, LOAD_FILL, LOAD_LINE, draw_arrows: true)

        return unless @hover_leaf&.valid?

        hover_points = extract_world_points(@hover_leaf, @hover_transform)
        draw_geometry(view, @hover_leaf.is_a?(Sketchup::Face) ? 'Face' : 'Edge', hover_points, HOVER_FILL, HOVER_LINE, draw_arrows: @mode == :load)
      end

      private

      def pick_target_leaf(x, y, view)
        valid_targets = @target_entities.select { |ent| !ent.respond_to?(:valid?) || ent.valid? }
        return [nil, nil, nil] if valid_targets.empty?

        ph = view.pick_helper
        ph.do_pick(x, y)

        if @mode == :support
          find_matching_pick(ph, Sketchup::Face, valid_targets)
        else
          edge_match = find_matching_pick(ph, Sketchup::Edge, valid_targets)
          return edge_match unless edge_match.first.nil?

          find_matching_pick(ph, Sketchup::Face, valid_targets)
        end
      end

      def find_matching_pick(ph, klass, valid_targets = @target_entities)
        ph.count.times do |i|
          path = ph.path_at(i)
          leaf = ph.leaf_at(i)
          next unless path && leaf.is_a?(klass) && valid_targets.any? { |ent| path.include?(ent) }

          return [leaf, ph.transformation_at(i), path]
        end
        [nil, nil, nil]
      end

      def extract_world_points(leaf, transform)
        if leaf.is_a?(Sketchup::Face)
          leaf.outer_loop.vertices.map { |v| v.position.transform(transform) }
        elsif leaf.is_a?(Sketchup::Edge)
          [leaf.start.position.transform(transform), leaf.end.position.transform(transform)]
        else
          []
        end
      end

      def build_pick_data(leaf, transform, path = nil)
        points = extract_world_points(leaf, transform)
        entity_type = leaf.is_a?(Sketchup::Face) ? 'Face' : 'Edge'
        label = format_pick_label(leaf, transform, points)
        world_points_mm = points.map { |pt| [pt[0].to_f * 25.4, pt[1].to_f * 25.4, pt[2].to_f * 25.4] }

        container_pids = Array(path).filter_map do |node|
          next unless node.is_a?(Sketchup::Group) || node.is_a?(Sketchup::ComponentInstance)
          next unless node.respond_to?(:persistent_id)

          node.persistent_id
        end

        data = {
          mode: @mode,
          owner_pid: container_pids.first || @target_entity&.persistent_id,
          part_pid: container_pids.last,
          path_pids: container_pids,
          entity_type: entity_type,
          entity_pid: leaf.persistent_id,
          world_points: points,
          world_points_mm: world_points_mm,
          label: label
        }

        if defined?(SolidExporter)
          region = SolidExporter.extract_region_from_leaf(leaf, transform, label: label, mode: @mode)
          data[:holes_mm] = region[:holes_mm] if region[:holes_mm]
          data[:plane_normal] = region[:plane_normal] if region[:plane_normal]
          data[:segment_mm] = region[:segment_mm] if region[:segment_mm]
        end

        data
      end

      def format_pick_label(leaf, transform, points)
        if leaf.is_a?(Sketchup::Face)
          lengths = leaf.outer_loop.edges.map do |edge|
            p1 = edge.start.position.transform(transform)
            p2 = edge.end.position.transform(transform)
            p1.distance(p2).to_mm
          end
          if lengths.size >= 2
            max_mm = format_num(lengths.max)
            min_mm = format_num(lengths.min)
            "Bidang #{max_mm} × #{min_mm} mm"
          else
            'Bidang terpilih'
          end
        elsif points.size >= 2
          len_mm = format_num(points[0].distance(points[1]).to_mm)
          "Tepi #{len_mm} mm (-Z)"
        else
          'Tepi terpilih (-Z)'
        end
      end

      def format_num(value)
        rounded = value.to_f.round(1)
        format('%.1f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
      end

      def add_points_to_bounds(bb, pick)
        return unless pick.is_a?(Hash) && pick[:world_points].is_a?(Array)

        pick[:world_points].each do |pt|
          bb.add(pt)
          bb.add(pt.offset(Z_AXIS, -80.mm))
        end
      end

      def draw_saved_pick(view, pick, fill_color, line_color, draw_arrows:)
        return unless pick.is_a?(Hash) && pick[:world_points].is_a?(Array)

        draw_geometry(view, pick[:entity_type], pick[:world_points], fill_color, line_color, draw_arrows: draw_arrows)
      end

      def draw_geometry(view, entity_type, points, fill_color, line_color, draw_arrows:)
        return if points.empty?

        if entity_type == 'Face' && points.size >= 3
          view.drawing_color = fill_color
          view.draw(GL_POLYGON, points)
          view.line_width = 3
          view.drawing_color = line_color
          view.draw(GL_LINE_LOOP, points)
        elsif points.size >= 2
          view.line_width = 5
          view.drawing_color = line_color
          view.draw(GL_LINES, points[0], points[1])
        end

        draw_downward_arrows(view, points, line_color) if draw_arrows
      end

      def draw_downward_arrows(view, points, color)
        return if points.empty?

        anchors = if points.size == 2
                    mid = Geom::Point3d.linear_combination(0.5, points[0], 0.5, points[1])
                    [points[0], mid, points[1]]
                  else
                    cx = points.sum(&:x) / points.size.to_f
                    cy = points.sum(&:y) / points.size.to_f
                    cz = points.sum(&:z) / points.size.to_f
                    [Geom::Point3d.new(cx, cy, cz)]
                  end

        arrow_len = 80.mm
        head_len = 18.mm
        head_spread = 10.mm
        segments = []

        anchors.each do |tip|
          tail = tip.offset(Z_AXIS, arrow_len)
          segments << tail << tip
          segments << tip << Geom::Point3d.new(tip.x + head_spread, tip.y, tip.z + head_len)
          segments << tip << Geom::Point3d.new(tip.x - head_spread, tip.y, tip.z + head_len)
        end

        view.line_width = 2
        view.drawing_color = color
        view.draw(GL_LINES, segments)
      end
    end
  end
end
