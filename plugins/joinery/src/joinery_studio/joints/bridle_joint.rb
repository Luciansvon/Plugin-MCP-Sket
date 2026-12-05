# frozen_string_literal: true

require_relative 'base_joint'
require_relative '../core/validation/structural_validator'

module Bima
  module JoineryStudio
    module Joints
      module BridleJoint
        VARIANTS = %w[corner t_bridle].freeze
        PARAMETERS = %w[width_mm cheek_clearance_mm offset_mm].freeze

        module_function

        def parameter_names(_variant)
          PARAMETERS.dup
        end

        def parameter_choices(_variant)
          {}
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = BaseJoint::OverlapFrame.new(host_box, guest_box)
          axis = thickness_axis(frame, variant)
          low, high = frame.intersection[axis]
          thickness = high - low
          values = {
            'width_mm' => BaseJoint.number(params, 'width_mm', default: BaseJoint.mm(thickness / 3), positive: true),
            'cheek_clearance_mm' => BaseJoint.number(params, 'cheek_clearance_mm', default: 0.15),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil)
          }
          width, clearance, offset = PARAMETERS.map { |key| BaseJoint.inches(values.fetch(key)) }
          middle = (low + high) / 2 + offset
          first = middle - width / 2
          second = middle + width / 2
          if first - clearance <= low + BaseJoint::EPSILON || second + clearance >= high - BaseJoint::EPSILON
            raise ArgumentError, 'Lebar, offset, dan clearance bridle harus menyisakan dua pipi host.'
          end

          limits = frame.intersection.map(&:dup)
          limits[axis] = [first - clearance, second + clearance]
          fork = frame.box_cut(:host, limits, axis)
          limits[axis] = [low, first]
          lower = frame.box_cut(:guest, limits, axis)
          limits[axis] = [second, high]
          upper = frame.box_cut(:guest, limits, axis, backwards: true)

          operations = [fork, lower, upper]
          validation = { variant: variant, operations: operations, structure: { tenon_ratio: width / thickness } }
          { params: values, operations: operations, warnings: StructuralValidator.check(spec: validation) }
        end

        def thickness_axis(frame, variant)
          host_length = frame.length_axis(:host)
          guest_length = frame.length_axis(:guest)
          if host_length == guest_length || !frame.touches_end?(:host, host_length) || frame.spans?(:guest, guest_length)
            raise ArgumentError, 'Bridle memerlukan host yang berakhir pada pertemuan balok 90°.'
          end

          unless frame.touches_end?(:guest, guest_length) == (variant == 'corner')
            raise ArgumentError, 'Posisi ujung guest tidak sesuai dengan varian corner atau T-bridle.'
          end

          thickness = ([0, 1, 2] - [host_length, guest_length]).first
          unless frame.spans?(:host, guest_length) && frame.spans?(:guest, host_length) &&
                 frame.spans?(:host, thickness) && frame.spans?(:guest, thickness)
            raise ArgumentError, 'Lebar silang dan tebal stok harus bertemu penuh agar fork dan lidah dapat masuk.'
          end

          thickness
        end
      end
    end
  end
end
