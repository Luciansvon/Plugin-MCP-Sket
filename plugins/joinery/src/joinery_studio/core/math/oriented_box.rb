# frozen_string_literal: true

require_relative 'matrix_decomposer'

module Bima
  module JoineryStudio
    module Math3D
      class OrientedBox
        attr_reader :center, :axes, :half_sizes

        def self.from_bounds(min_xyz, max_xyz, matrix)
          transform = MatrixDecomposer.analyze(matrix)
          raise ArgumentError, 'Salah satu sumbu transformasi terlipat atau tidak memiliki panjang.' if transform.degenerate?
          raise ArgumentError, 'Sumbu objek tidak tegak lurus karena transformasi shear.' if transform.sheared?

          minimum = bounds_point(min_xyz)
          maximum = bounds_point(max_xyz)
          local_half_sizes = minimum.zip(maximum).map { |low, high| (high - low) / 2.0 }
          world_half_sizes = local_half_sizes.zip(transform.scale).map { |size, scale| size * scale }
          unless world_half_sizes.all? { |size| size.finite? && size.positive? }
            raise ArgumentError, 'Batas objek harus memiliki panjang, lebar, dan tinggi positif.'
          end

          local_center = Vector3.add(minimum, local_half_sizes)
          world_center = transform.axes.each_with_index.reduce(transform.origin) do |center, (axis, index)|
            offset = local_center[index] * transform.scale[index]
            Vector3.add(center, Vector3.scale(axis, offset))
          end
          raise ArgumentError, 'Pusat objek berada di luar rentang yang didukung.' unless world_center.all?(&:finite?)

          new(world_center.freeze, orthogonal_axes(transform), world_half_sizes.freeze)
        end

        def initialize(center, axes, half_sizes)
          @center = center
          @axes = axes
          @half_sizes = half_sizes
        end
        private_class_method :new

        def corners
          # Match Geom::BoundingBox corner ordering: x, y, z correspond to bits 0, 1, 2.
          offsets = axes.zip(half_sizes).map { |axis, size| Vector3.scale(axis, size) }
          Array.new(8) do |corner|
            offsets.each_with_index.reduce(center) do |point, (offset, axis)|
              corner[axis].zero? ? Vector3.subtract(point, offset) : Vector3.add(point, offset)
            end
          end
        end

        def projection_radius(direction)
          axes.zip(half_sizes).sum { |axis, size| Vector3.dot(axis, direction).abs * size }
        end

        def self.bounds_point(point)
          unless point.is_a?(Array) && point.length == 3
            raise ArgumentError, 'Titik batas harus berisi tiga koordinat.'
          end

          coordinates = point.map { |value| Float(value, exception: false) }
          unless coordinates.all? { |coordinate| coordinate && coordinate.finite? }
            raise ArgumentError, 'Koordinat batas harus berupa angka terbatas.'
          end

          coordinates
        end
        private_class_method :bounds_point

        def self.orthogonal_axes(transform)
          # Remove roundoff and keep the original handedness for mirrored instances.
          x, y, = transform.axes
          y = Vector3.subtract(y, Vector3.scale(x, Vector3.dot(x, y)))
          y = Vector3.scale(y, 1.0 / Vector3.length(y))
          z = Vector3.cross(x, y)
          z = Vector3.scale(z, -1.0) if transform.mirrored?
          [x, y.freeze, z.freeze].freeze
        end
        private_class_method :orthogonal_axes
      end
    end
  end
end
