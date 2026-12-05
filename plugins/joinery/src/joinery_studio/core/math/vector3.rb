# frozen_string_literal: true

module Bima
  module JoineryStudio
    module Math3D
      module Vector3
        module_function

        def add(a, b)
          [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
        end

        def subtract(a, b)
          [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
        end

        def scale(vector, factor)
          vector.map { |component| component * factor }
        end

        def dot(a, b)
          a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
        end

        def cross(a, b)
          [a[1] * b[2] - a[2] * b[1],
           a[2] * b[0] - a[0] * b[2],
           a[0] * b[1] - a[1] * b[0]]
        end

        def length(vector)
          ::Math.hypot(::Math.hypot(vector[0], vector[1]), vector[2])
        end
      end
    end
  end
end
