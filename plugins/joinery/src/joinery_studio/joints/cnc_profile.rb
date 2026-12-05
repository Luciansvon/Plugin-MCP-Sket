# frozen_string_literal: true

require_relative 'base_joint'

module Bima
  module JoineryStudio
    module Joints
      module CncProfile
        TYPES = %w[square dogbone t_bone rounded_tenon].freeze
        ALIASES = { 'rounded' => 'rounded_tenon', 'tbone' => 't_bone', 't-bone' => 't_bone' }.freeze

        module_function

        def rounded(rectangle, radius)
          if radius * 2 > [rectangle.width, rectangle.height].min + BaseJoint::EPSILON
            raise ArgumentError, 'Diameter mata bor melebihi sisi pendek profil bulat.'
          end

          u_min, u_max, v_min, v_max = rectangle.to_a
          centers = [[u_max - radius, v_max - radius], [u_min + radius, v_max - radius],
                     [u_min + radius, v_min + radius], [u_max - radius, v_min + radius]]
          points = centers.each_with_index.flat_map do |(u, v), quadrant|
            (0..6).map do |step|
              angle = (::Math::PI / 2) * (quadrant + step / 6.0)
              [u + radius * ::Math.cos(angle), v + radius * ::Math.sin(angle)]
            end
          end
          remove_repeated_endpoints(points)
        end

        def reliefs(rectangle, type, tool_radius)
          radius = tool_radius + BaseJoint.inches(0.1)
          if radius * 2 >= [rectangle.width, rectangle.height].min - BaseJoint::EPSILON
            raise ArgumentError, 'Mata bor terlalu besar untuk relief empat sudut.'
          end

          shift_u, shift_v = if type == 'dogbone'
                               [tool_radius / ::Math.sqrt(2), tool_radius / ::Math.sqrt(2)]
                             else
                               [tool_radius, 0.0]
                             end
          [[rectangle.u_min + shift_u, rectangle.v_min + shift_v],
           [rectangle.u_max - shift_u, rectangle.v_min + shift_v],
           [rectangle.u_max - shift_u, rectangle.v_max - shift_v],
           [rectangle.u_min + shift_u, rectangle.v_max - shift_v]].map do |u, v|
            BaseJoint.circle(u, v, radius)
          end
        end

        def remove_repeated_endpoints(points)
          points.each_with_index.reject do |point, index|
            delta = BaseJoint::Vector.subtract([*point, 0], [*points[index - 1], 0])
            BaseJoint::Vector.length(delta) <= BaseJoint::EPSILON
          end.map(&:first)
        end
      end
    end
  end
end
