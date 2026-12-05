# frozen_string_literal: true

require_relative 'base_joint'
require_relative 'cnc_profile'

module Bima
  module JoineryStudio
    module Joints
      module DowelDomino
        VARIANTS = %w[dowel loose_tenon].freeze
        COMMON_PARAMETERS = %w[tool_diameter_mm depth_mm guest_depth_mm count spacing_mm edge_clearance_mm offset_mm].freeze

        module_function

        def parameter_names(variant)
          variant == 'dowel' ? COMMON_PARAMETERS.dup : %w[width_mm height_mm] + COMMON_PARAMETERS
        end

        def parameter_choices(_variant)
          {}
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = BaseJoint::ContactFrame.new(host_box, guest_box)
          values = parameters(params, frame, variant)
          host_depth, guest_depth, spacing, buffer, offset = values.values_at('depth_mm', 'guest_depth_mm', 'spacing_mm',
                                                                              'edge_clearance_mm', 'offset_mm')
                                                                  .map { |value| BaseJoint.inches(value) }
          if host_depth >= frame.host_depth - BaseJoint::EPSILON || guest_depth >= BaseJoint.dimensions(guest_box, frame.outward) - BaseJoint::EPSILON
            raise ArgumentError, 'Kedalaman lubang harus menyisakan dasar pada host dan guest.'
          end

          centers = row_centers(frame, spacing, offset, values)
          width = BaseJoint.inches(values.fetch('width_mm'))
          height = BaseJoint.inches(values.fetch('height_mm'))
          diameter = BaseJoint.inches(values.fetch('tool_diameter_mm'))
          if centers.length > 1 && spacing - height <= BaseJoint::EPSILON
            raise ArgumentError, 'Jarak pusat lubang harus menyisakan material di antara potongan.'
          end
          if diameter > [width, height].min + BaseJoint::EPSILON
            raise ArgumentError, 'Diameter mata bor melebihi sisi pendek slot.'
          end

          operations = centers.flat_map do |u, v|
            rectangle = BaseJoint.centered_rectangle(u, v, width, height)
            reserved = frame.world(opening(rectangle.expand(buffer, buffer), variant, diameter / 2 + buffer))
            unless reserved.all? { |point| BaseJoint.within?(host_box, point) && BaseJoint.within?(guest_box, point) }
              raise ArgumentError, 'Pola lubang melebihi area kontak atau jarak tepi pada host dan guest.'
            end

            profile = frame.world(opening(rectangle, variant, diameter / 2))
            [BaseJoint.prism(:host, :cut, profile, frame.inward(host_depth)),
             BaseJoint.prism(:guest, :cut, profile, frame.inward(-guest_depth))]
          end
          { params: values, operations: operations, warnings: [] }
        end

        def parameters(params, frame, variant)
          round = variant == 'dowel'
          default_diameter = round ? 8.0 : BaseJoint.number(params, 'width_mm', default: 8.0, positive: true)
          diameter = BaseJoint.number(params, 'tool_diameter_mm', default: default_diameter, positive: true)
          width = round ? diameter : BaseJoint.number(params, 'width_mm', default: diameter, positive: true)
          height = round ? diameter : BaseJoint.number(params, 'height_mm', default: 2.25 * width, positive: true)
          host_default = [12.0, BaseJoint.mm(frame.host_depth / 2)].min
          depth = BaseJoint.number(params, 'depth_mm', default: host_default, positive: true)
          guests_default = [depth, BaseJoint.mm(BaseJoint.dimensions(frame.guest, frame.outward) / 2)].min
          span = BaseJoint.mm(frame.contact_bounds[1].last - frame.contact_bounds[1].first)
          pitch = height + [4.0, width / 2].max
          default_count = pitch + height + 2 < span ? 2 : 1
          { 'width_mm' => width, 'height_mm' => height, 'tool_diameter_mm' => diameter, 'depth_mm' => depth,
            'guest_depth_mm' => BaseJoint.number(params, 'guest_depth_mm', default: guests_default, positive: true),
            'count' => BaseJoint.count(params, 'count', default: default_count),
            'spacing_mm' => BaseJoint.number(params, 'spacing_mm', default: pitch, positive: true),
            'edge_clearance_mm' => BaseJoint.number(params, 'edge_clearance_mm', default: 1.0),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil) }
        end

        def row_centers(frame, spacing, offset, values)
          u, v = frame.contact_bounds.map { |low, high| (low + high) / 2 }
          count = values.fetch('count')
          Array.new(count) { |index| [u + offset, v + (index - (count - 1) / 2.0) * spacing] }
        end

        def opening(rectangle, variant, radius)
          return CncProfile.rounded(rectangle, radius) if variant == 'loose_tenon'

          BaseJoint.circle((rectangle.u_min + rectangle.u_max) / 2, rectangle.center_v, radius)
        end
      end
    end
  end
end
