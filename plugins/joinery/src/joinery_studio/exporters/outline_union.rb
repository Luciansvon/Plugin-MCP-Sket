# frozen_string_literal: true

module Bima
  module JoineryStudio
    module OutlineUnion
      EPSILON = 1e-6 unless const_defined?(:EPSILON, false)

      module_function

      def loops(polygons)
        segments = polygons.flat_map do |polygon|
          polygon.each_index.filter_map do |index|
            first, second = polygon[index], polygon[(index + 1) % polygon.length]
            [first, second] if distance(first, second) > EPSILON
          end
        end
        boundary = {}
        segments.each do |a, b|
          points_on(a, b, segments).each_cons(2) do |start, finish|
            next if distance(start, finish) <= EPSILON

            edge = boundary_edge(start, finish, polygons)
            boundary[[key(edge.first), key(edge.last)]] = edge if edge
          end
        end
        connect(boundary.values)
      end

      def points_on(a, b, segments)
        vector = subtract(b, a)
        length2 = dot(vector, vector)
        positions = [0.0, 1.0]
        segments.each do |c, d|
          other = subtract(d, c)
          offset = subtract(c, a)
          denominator = cross(vector, other)
          if denominator.abs <= EPSILON * Math.sqrt(length2 * dot(other, other))
            next if cross(offset, vector).abs > EPSILON * Math.sqrt(length2)

            positions.concat([c, d].map { |point| dot(subtract(point, a), vector).fdiv(length2) })
            next
          end
          along = cross(offset, other).fdiv(denominator)
          across = cross(offset, vector).fdiv(denominator)
          positions << along if across.between?(0.0, 1.0)
        end
        positions.select { |t| t.between?(0.0, 1.0) }.sort.map do |t|
          [a[0] + t * vector[0], a[1] + t * vector[1]]
        end.uniq { |point| key(point) }
      end

      def boundary_edge(first, second, polygons)
        vector = subtract(second, first)
        length = Math.sqrt(dot(vector, vector))
        normal = [-vector[1] / length, vector[0] / length]
        center = [(first[0] + second[0]) / 2.0, (first[1] + second[1]) / 2.0]
        left, right = [-1, 1].map do |sign|
          test = [center[0] + sign * normal[0] * EPSILON * 5, center[1] + sign * normal[1] * EPSILON * 5]
          polygons.any? { |polygon| inside?(polygon, test) }
        end
        return if left == right

        left ? [second, first] : [first, second]
      end

      def inside?(polygon, point)
        x, y = point
        crossings = polygon.each_index.count do |index|
          a, b = polygon[index], polygon[(index + 1) % polygon.length]
          next false if (a[1] > y) == (b[1] > y)

          x < a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1])
        end
        crossings.odd?
      end

      def connect(edges)
        by_start = edges.group_by { |first, _last| key(first) }
        result = []
        until by_start.empty?
          initial = by_start.keys.first
          cursor = initial
          path = []
          loop do
            options = by_start[cursor]
            unless options&.length == 1
              raise ArgumentError, 'Kontur DXF bertemu pada simpul yang ambigu.'
            end
            first, last = options.first
            by_start.delete(cursor)
            path << first
            cursor = key(last)
            break if cursor == initial
          end
          result << path if path.length >= 3 && area(path) > EPSILON
        end
        result
      end

      def area(polygon)
        polygon.each_index.sum { |i| cross(polygon[i], polygon[(i + 1) % polygon.length]) } / 2.0
      end

      def distance(first, second)
        vector = subtract(first, second)
        Math.sqrt(dot(vector, vector))
      end

      def subtract(first, second)
        [first[0] - second[0], first[1] - second[1]]
      end

      def dot(first, second)
        first[0] * second[0] + first[1] * second[1]
      end

      def cross(first, second)
        first[0] * second[1] - first[1] * second[0]
      end

      def key(point)
        point.map { |value| (value / EPSILON).round }
      end
    end
  end
end
