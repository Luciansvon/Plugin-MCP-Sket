# frozen_string_literal: true

require_relative 'vector3'

module Bima
  module JoineryStudio
    module Math3D
      module MatrixDecomposer
        AXIS_EPSILON = 1e-12 unless const_defined?(:AXIS_EPSILON, false)
        # A stricter threshold than preflight keeps the accepted axes suitable for OBB SAT.
        SHEAR_EPSILON = 1e-8 unless const_defined?(:SHEAR_EPSILON, false)
        SCALE_EPSILON = 1e-4 unless const_defined?(:SCALE_EPSILON, false)

        unless const_defined?(:Analysis, false)
          Analysis = Struct.new(:axes, :scale, :origin, :mirrored, :sheared, :degenerate, :non_uniform,
                                keyword_init: true) do
            alias_method :mirrored?, :mirrored
            alias_method :sheared?, :sheared
            alias_method :degenerate?, :degenerate
            alias_method :non_uniform?, :non_uniform
          end
        end

        def self.analyze(matrix)
          elements = affine_elements(matrix)
          columns = [elements[0, 3], elements[4, 3], elements[8, 3]]
          scale = columns.map { |column| Vector3.length(column) }
          raise ArgumentError, 'Skala transformasi berada di luar rentang yang didukung.' unless scale.all?(&:finite?)

          axes = columns.zip(scale).map do |column, axis_scale|
            Vector3.scale(column, 1.0 / axis_scale).freeze if axis_scale > AXIS_EPSILON
          end
          determinant = axes.all? ? Vector3.dot(Vector3.cross(axes[0], axes[1]), axes[2]) : 0.0

          Analysis.new(
            axes: axes.freeze,
            scale: scale.freeze,
            origin: elements[12, 3].freeze,
            mirrored: determinant < -AXIS_EPSILON,
            sheared: axes.compact.combination(2).any? { |a, b| Vector3.dot(a, b).abs > SHEAR_EPSILON },
            degenerate: determinant.abs <= AXIS_EPSILON,
            non_uniform: scale.max - scale.min > SCALE_EPSILON
          ).freeze
        end

        def self.affine_elements(matrix)
          unless matrix.is_a?(Array) && matrix.length == 16
            raise ArgumentError, 'Transformasi harus berisi 16 elemen.'
          end

          elements = matrix.map { |value| Float(value, exception: false) }
          unless elements.all? { |element| element && element.finite? } &&
                 elements.values_at(3, 7, 11).all?(&:zero?) && !elements[15].zero?
            raise ArgumentError, 'Transformasi harus berupa matriks afin dengan angka terbatas.'
          end

          normalized = elements.map { |element| element / elements[15] }
          raise ArgumentError, 'Transformasi berada di luar rentang yang didukung.' unless normalized.all?(&:finite?)

          normalized
        end
        private_class_method :affine_elements
      end
    end
  end
end
