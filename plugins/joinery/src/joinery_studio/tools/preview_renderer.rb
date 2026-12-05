# frozen_string_literal: true

module Bima
  module JoineryStudio
    module Tools
      module PreviewRenderer
        BOX_EDGES = [
          0, 1, 0, 2, 0, 4, 1, 3, 1, 5, 2, 3,
          2, 6, 3, 7, 4, 5, 4, 6, 5, 7, 6, 7
        ].freeze

        HOST_COLOR = [239, 199, 151].freeze
        GUEST_COLOR = [160, 202, 255].freeze
        HOVER_COLOR = [231, 238, 242].freeze
        BORDER_COLOR = [23, 30, 39].freeze
        STATUS_COLOR = {
          contact: [96, 224, 169].freeze,
          gap: [255, 194, 98].freeze,
          overlap: [255, 123, 118].freeze,
          edge_contact: [255, 194, 98].freeze
        }.freeze

        module_function

        def draw(view, host:, guest:, hover:, result:, hover_result:)
          draw_box(view, host, HOST_COLOR) if host
          draw_box(view, guest, guest_color(result)) if guest
          draw_box(view, hover, STATUS_COLOR.fetch(hover_result&.status, HOVER_COLOR)) if hover
          draw_patch(view, result) if result && result.polygon.length >= 3
        ensure
          view.line_stipple = ''
          view.line_width = 1
        end

        def guest_color(result)
          result&.status == :overlap ? STATUS_COLOR.fetch(:overlap) : GUEST_COLOR
        end

        def draw_box(view, occurrence, color)
          points = point_list(occurrence.box.corners)
          stroke(view, GL_LINES, points.values_at(*BOX_EDGES), color)
        end

        def draw_patch(view, result)
          points = point_list(result.polygon)
          color = STATUS_COLOR.fetch(result.status, HOVER_COLOR)
          view.drawing_color = Sketchup::Color.new(*color, 54)
          view.draw(GL_POLYGON, points)
          stroke(view, GL_LINE_LOOP, points, color)
          draw_hidden_perimeter(view, points, color)
        end

        def draw_hidden_perimeter(view, points, color)
          camera = view.camera
          return unless points.all? { |point| camera.eye.vector_to(point).dot(camera.direction).positive? }

          # Keep the interface legible where the joint plane is inside opaque parts.
          projected = points.map do |point|
            screen = view.screen_coords(point)
            Geom::Point3d.new(screen.x, screen.y, 0)
          end
          view.line_width = 2
          view.line_stipple = '-'
          view.drawing_color = Sketchup::Color.new(*color, 180)
          view.draw2d(GL_LINE_LOOP, projected)
        end

        def stroke(view, mode, points, color)
          view.line_stipple = ''
          view.line_width = 4
          view.drawing_color = Sketchup::Color.new(*BORDER_COLOR)
          view.draw(mode, points)
          view.line_width = 2
          view.drawing_color = Sketchup::Color.new(*color)
          view.draw(mode, points)
        end

        def point_list(coordinates)
          coordinates.map { |point| Geom::Point3d.new(*point) }
        end

        def draw_operations(view, pair, operations, xray:, exploded:)
          math = Math3D::Vector3
          offset = [0.0, 0.0, 0.0]
          if exploded
            delta = math.subtract(pair.fetch(:guest).box.center, pair.fetch(:host).box.center)
            length = math.length(delta)
            offset = math.scale(delta, 1.25 / length) if length > 1e-9
            draw_box_at(view, pair.fetch(:guest).box, offset)
          end
          operations.each do |operation|
            profile = operation.fetch(:profile)
            if operation.fetch(:target) == :guest
              profile = profile.map { |point| math.add(point, offset) }
            end
            vector = operation.fetch(:extrusion)
            end_profile = profile.map { |point| math.add(point, vector) }
            color = operation.fetch(:action) == :cut ? STATUS_COLOR.fetch(:overlap) : STATUS_COLOR.fetch(:contact)
            [profile, end_profile].each do |coordinates|
              points = point_list(coordinates)
              stroke(view, GL_LINE_LOOP, points, color)
              draw_hidden_perimeter(view, points, color) if xray
            end
            guides = profile.zip(end_profile).flatten(1)
            stroke(view, GL_LINES, point_list(guides), color)
          end
        ensure
          view.line_stipple = ''
          view.line_width = 1
        end

        def draw_box_at(view, box, offset)
          points = point_list(box.corners.map { |point| Math3D::Vector3.add(point, offset) })
          stroke(view, GL_LINES, points.values_at(*BOX_EDGES), GUEST_COLOR)
        end
      end
    end
  end
end
