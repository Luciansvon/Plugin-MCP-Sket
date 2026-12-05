# frozen_string_literal: true

require_relative 'casework_corner'

module Bima
  module JoineryStudio
    module Joints
      module Dovetail
        VARIANTS = %w[through half_blind].freeze
        DEFAULT_ANGLE = ::Math.atan(1.0 / 6) * 180 / ::Math::PI

        module_function

        def parameter_names(variant)
          names = %w[count width_mm angle_deg cheek_clearance_mm]
          names << 'blind_back_mm' if variant == 'half_blind'
          names
        end

        def parameter_choices(_variant)
          {}
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = CaseworkCorner.new(host_box, guest_box)
          values = parameters(params, variant, frame)
          count = values.fetch('count')
          pitch = (frame.seam.last - frame.seam.first) / count
          root_half = BaseJoint.inches(values.fetch('width_mm')) / 2
          clearance = BaseJoint.inches(values.fetch('cheek_clearance_mm'))
          start = BaseJoint.inches(values.fetch('blind_back_mm'))
          finish = frame.tail_depth
          if start >= finish - BaseJoint::EPSILON
            raise ArgumentError, 'Punggung half-blind menghabiskan kedalaman dovetail.'
          end

          angle = values.fetch('angle_deg') * ::Math::PI / 180
          tip_half = root_half + ::Math.tan(angle) * (finish - start)
          if 2 * (tip_half + clearance) >= pitch - BaseJoint::EPSILON
            raise ArgumentError, 'Lebar, sudut, dan jumlah dovetail harus menyisakan pin di antara ekor.'
          end

          centers = Array.new(count) { |index| frame.seam.first + (index + 0.5) * pitch }
          operations = centers.map do |center|
            socket = trapezoid(start, finish, [center - tip_half - clearance, center + tip_half + clearance],
                               [center - root_half - clearance, center + root_half + clearance])
            frame.tail_cut(:host, socket)
          end
          operations << end_trim(frame, start) if start.positive?

          tip_limits = [frame.seam.first] + centers.flat_map { |center| [center - tip_half, center + tip_half] } + [frame.seam.last]
          root_limits = [frame.seam.first] + centers.flat_map { |center| [center - root_half, center + root_half] } + [frame.seam.last]
          tip_limits.each_slice(2).zip(root_limits.each_slice(2)).each do |tip, root|
            operations << frame.tail_cut(:guest, trapezoid(start, finish, tip, root))
          end
          { params: values, operations: operations, warnings: [] }
        end

        def parameters(params, variant, frame)
          count = BaseJoint.count(params, 'count', default: 2, maximum: 24)
          pitch = BaseJoint.mm((frame.seam.last - frame.seam.first) / count)
          angle = BaseJoint.number(params, 'angle_deg', default: DEFAULT_ANGLE, positive: true)
          raise ArgumentError, 'Sudut sisi dovetail harus kurang dari 45°.' unless angle < 45

          back = if variant == 'half_blind'
                   BaseJoint.number(params, 'blind_back_mm', default: BaseJoint.mm(frame.tail_depth / 4), positive: true)
                 else
                   0.0
                 end
          { 'count' => count, 'angle_deg' => angle, 'blind_back_mm' => back,
            'width_mm' => BaseJoint.number(params, 'width_mm', default: pitch * 0.45, positive: true),
            'cheek_clearance_mm' => BaseJoint.number(params, 'cheek_clearance_mm', default: 0.0) }
        end

        def trapezoid(start, finish, tip, root)
          [[start, tip.first], [finish, root.first], [finish, root.last], [start, tip.last]]
        end

        def end_trim(frame, thickness)
          limits = frame.intersection.map(&:dup)
          limits[frame.guest_run] = [frame.tail_location(0), frame.tail_location(thickness)].sort
          frame.box_cut(:guest, limits, frame.guest_run, backwards: frame.outside_high?(:guest, frame.guest_run))
        end
      end
    end
  end
end
