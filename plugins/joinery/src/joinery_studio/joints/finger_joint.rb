# frozen_string_literal: true

require_relative 'casework_corner'

module Bima
  module JoineryStudio
    module Joints
      module FingerJoint
        VARIANTS = %w[box].freeze

        module_function

        def parameter_names(_variant)
          %w[count cheek_clearance_mm]
        end

        def parameter_choices(_variant)
          {}
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = CaseworkCorner.new(host_box, guest_box)
          pairs = BaseJoint.count(params, 'count', default: 3, maximum: 24)
          clearance_mm = BaseJoint.number(params, 'cheek_clearance_mm', default: 0.0)
          clearance = BaseJoint.inches(clearance_mm)
          first, last = frame.seam
          pitch = (last - first) / (pairs * 2)
          if 2 * clearance >= pitch - BaseJoint::EPSILON
            raise ArgumentError, 'Clearance melebihi lebar jari dan menghabiskan kayu di antaranya.'
          end

          operations = Array.new(pairs * 2) do |index|
            limits = frame.intersection.map(&:dup)
            start = first + pitch * index
            finish = first + pitch * (index + 1)
            if index.even?
              limits[frame.seam_axis] = [[start - clearance, first].max, [finish + clearance, last].min]
              frame.box_cut(:host, limits, frame.host_run, backwards: frame.outside_high?(:host, frame.host_run))
            else
              limits[frame.seam_axis] = [start, finish]
              frame.box_cut(:guest, limits, frame.guest_run, backwards: frame.outside_high?(:guest, frame.guest_run))
            end
          end
          { params: { 'count' => pairs, 'cheek_clearance_mm' => clearance_mm }, operations: operations, warnings: [] }
        end
      end
    end
  end
end
