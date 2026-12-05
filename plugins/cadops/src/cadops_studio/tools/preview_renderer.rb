# frozen_string_literal: true

module Bima
  module CadOps
    module Tools
      module PreviewRenderer
        module_function

        def draw(view, plan, selected_edges, hover_info, transform = Geom::Transformation.new)
          draw_hover(view, hover_info, transform) if hover_info
          draw_selected_edges(view, selected_edges, plan, transform)
          return unless plan && !plan[:edges].empty?

          tri_pts = []
          wire_pts = []

          plan[:strip_quads].each do |sq|
            pts = transform_points(sq[:points], transform)
            p0, p1, p2, p3 = pts
            tri_pts.push(p0, p1, p2, p0, p2, p3)
            wire_pts.push(p0, p1, p1, p2, p2, p3, p3, p0)
          end

          plan[:corner_faces].each do |cf|
            pts = transform_points(cf[:points], transform)
            next if pts.length < 3

            (1...(pts.length - 1)).each { |i| tri_pts.push(pts[0], pts[i], pts[i + 1]) }
            pts.each_with_index { |p, idx| wire_pts.push(p, pts[(idx + 1) % pts.length]) }
          end

          if tri_pts.length >= 3
            view.drawing_color = Sketchup::Color.new(0, 180, 216, 72)
            view.draw(GL_TRIANGLES, tri_pts)
          end

          if wire_pts.length >= 2
            view.line_width = 1.5
            view.line_stipple = ''
            view.drawing_color = Sketchup::Color.new(0, 224, 255, 220)
            view.draw(GL_LINES, wire_pts)
          end

          return unless plan[:sample_section] && plan[:sample_section].length >= 2

          sec_pts = transform_points(plan[:sample_section], transform)
          view.line_width = 3
          view.line_stipple = ''
          view.drawing_color = Sketchup::Color.new(250, 204, 21, 245)
          view.draw(GL_LINE_STRIP, sec_pts)
        end

        def bounds(plan, selected_edges, transform = Geom::Transformation.new)
          bb = Geom::BoundingBox.new
          Array(selected_edges).each do |edge|
            next unless edge.valid?

            bb.add(edge.start.position.transform(transform))
            bb.add(edge.end.position.transform(transform))
          end

          if plan
            plan[:strip_quads].each { |sq| sq[:points].each { |p| bb.add(p.transform(transform)) } }
            plan[:corner_faces].each { |cf| cf[:points].each { |p| bb.add(p.transform(transform)) } }
          end
          bb
        end

        def draw_selected_edges(view, selected_edges, plan, transform)
          return if selected_edges.nil? || selected_edges.empty?

          over_set = plan && plan[:over_offset_edges] ? plan[:over_offset_edges].each_with_object({}) { |e, h| h[e] = true } : {}
          normal_lines = []
          warn_lines = []

          selected_edges.each do |edge|
            next unless edge.valid?

            p1 = edge.start.position.transform(transform)
            p2 = edge.end.position.transform(transform)
            if over_set[edge]
              warn_lines.push(p1, p2)
            else
              normal_lines.push(p1, p2)
            end
          end

          view.line_stipple = ''
          unless normal_lines.empty?
            view.line_width = 2.5
            view.drawing_color = Sketchup::Color.new(56, 189, 248, 210)
            view.draw(GL_LINES, normal_lines)
          end
          return if warn_lines.empty?

          view.line_width = 3.5
          view.drawing_color = Sketchup::Color.new(255, 77, 109, 240)
          view.draw(GL_LINES, warn_lines)
        end

        def draw_hover(view, hover_info, transform)
          ht = hover_info[:transform] || transform
          if hover_info[:face] && hover_info[:face].valid?
            pts = hover_info[:face].outer_loop.vertices.map { |v| v.position.transform(ht) }
            if pts.length >= 3
              tris = []
              (1...(pts.length - 1)).each { |i| tris.push(pts[0], pts[i], pts[i + 1]) }
              view.drawing_color = Sketchup::Color.new(251, 191, 36, 48)
              view.draw(GL_TRIANGLES, tris)
            end
          end

          edges = hover_info[:edges] || []
          return if edges.empty?

          lines = []
          edges.each do |e|
            next unless e.valid?

            lines.push(e.start.position.transform(ht), e.end.position.transform(ht))
          end
          return if lines.empty?

          view.line_width = 3.0
          view.line_stipple = ''
          view.drawing_color = Sketchup::Color.new(251, 191, 36, 235)
          view.draw(GL_LINES, lines)
        end

        def transform_points(pts, transform)
          pts.map { |p| p.transform(transform) }
        end
      end
    end
  end
end
