# frozen_string_literal: true

require_relative 'oriented_box'

module Bima
  module JoineryStudio
    module Math3D
      module ObbCollider
        CROSS_EPSILON = 1e-12 unless const_defined?(:CROSS_EPSILON, false)

        def self.separation(first, second)
          delta = Vector3.subtract(second.center, first.center)
          directions = first.axes + second.axes

          first.axes.product(second.axes).each do |axis_a, axis_b|
            cross = Vector3.cross(axis_a, axis_b)
            length = Vector3.length(cross)
            directions << Vector3.scale(cross, 1.0 / length) if length > CROSS_EPSILON
          end

          # Positive means separated. Negative on every direction means volumetric overlap.
          directions.map do |direction|
            Vector3.dot(delta, direction).abs - first.projection_radius(direction) - second.projection_radius(direction)
          end.max
        end
      end
    end
  end
end
