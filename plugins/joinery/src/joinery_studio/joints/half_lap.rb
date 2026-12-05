# frozen_string_literal: true

require_relative 'base_joint'

module Bima
  module JoineryStudio
    module Joints
      module HalfLap
        VARIANTS = %w[corner t_lap cross_lap].freeze
        PARAMETERS = %w[depth_mm cheek_clearance_mm edge_clearance_mm end_clearance_mm chamfer_mm].freeze
        END_PAIRS = { 'corner' => [true, true], 't_lap' => [false, true], 'cross_lap' => [false, false] }.freeze

        module_function

        def parameter_names(_variant)
          PARAMETERS.dup
        end

        def parameter_choices(_variant)
          {}
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = BaseJoint::OverlapFrame.new(host_box, guest_box)
          host_axis = frame.length_axis(:host)
          guest_axis = frame.length_axis(:guest)
          if host_axis == guest_axis || frame.spans?(:host, host_axis) || frame.spans?(:guest, guest_axis)
            raise ArgumentError, 'Half-lap memerlukan balok menyilang 90° yang tetap memiliki bahu.'
          end

          ends = [frame.touches_end?(:host, host_axis), frame.touches_end?(:guest, guest_axis)]
          unless ends == END_PAIRS.fetch(variant)
            raise ArgumentError, 'Posisi pertemuan balok tidak sesuai varian corner, T, atau cross lap yang dipilih.'
          end

          thickness_axis = ([0, 1, 2] - [host_axis, guest_axis]).first
          unless frame.spans?(:host, thickness_axis) && frame.spans?(:guest, thickness_axis)
            raise ArgumentError, 'Half-lap rata memerlukan ketebalan dan elevasi yang sama.'
          end

          low, high = frame.intersection[thickness_axis]
          values = parameters(params, high - low)
          depth, cheek, edge, end_gap, chamfer = PARAMETERS.map { |key| BaseJoint.inches(values.fetch(key)) }
          seat = high - depth
          if seat <= low + BaseJoint::EPSILON || seat + end_gap >= high - BaseJoint::EPSILON
            raise ArgumentError, 'Gabungan kedalaman dan celah harus menyisakan kayu pada kedua balok.'
          end

          clearance = { host_axis => cheek, guest_axis => edge }
          host = pocket_limits(frame, :host, thickness_axis, [seat, high], clearance)
          guest = pocket_limits(frame, :guest, thickness_axis, [low, seat + end_gap], clearance)
          operations = [frame.box_cut(:host, host, thickness_axis, backwards: true), frame.box_cut(:guest, guest, thickness_axis)]
          if chamfer.positive?
            if chamfer >= [depth, seat + end_gap - low].min - BaseJoint::EPSILON
              raise ArgumentError, 'Chamfer harus lebih kecil daripada kedalaman kedua potongan lap.'
            end

            operations.concat(chamfers(frame, :host, host, thickness_axis, chamfer))
            operations.concat(chamfers(frame, :guest, guest, thickness_axis, chamfer))
          end
          { params: values, operations: operations, warnings: [] }
        end

        def parameters(params, thickness)
          { 'depth_mm' => BaseJoint.number(params, 'depth_mm', default: BaseJoint.mm(thickness / 2), positive: true),
            'cheek_clearance_mm' => BaseJoint.number(params, 'cheek_clearance_mm', default: 0.0),
            'edge_clearance_mm' => BaseJoint.number(params, 'edge_clearance_mm', default: 0.0),
            'end_clearance_mm' => BaseJoint.number(params, 'end_clearance_mm', default: 0.0),
            'chamfer_mm' => BaseJoint.number(params, 'chamfer_mm', default: 0.0) }
        end

        def pocket_limits(frame, target, thickness_axis, depth_range, clearance)
          frame.intersection.each_with_index.map do |(low, high), axis|
            next depth_range if axis == thickness_axis

            gap = clearance.fetch(axis)
            frame.intersect([low - gap, high + gap], frame.limits_for(target)[axis])
          end
        end

        def chamfers(frame, target, pocket, thickness_axis, size)
          face_index = target == :host ? 1 : 0
          face = pocket[thickness_axis][face_index]
          depth = face + (target == :host ? -size : size)
          first, second = frame.indices_except(thickness_axis)
          [[first, second], [second, first]].flat_map do |wall_axis, span_axis|
            stock_range = frame.limits_for(target)[wall_axis]
            pocket[wall_axis].each_with_index.filter_map do |wall, side|
              next if BaseJoint.near?(wall, stock_range[side])

              bevel = wall + (side.zero? ? -size : size)
              unless bevel.between?(*stock_range)
                raise ArgumentError, 'Chamfer menghabiskan bahu half-lap.'
              end

              profile = [[wall, face], [wall, depth], [bevel, face]].map do |position, height|
                coordinates = Array.new(3)
                coordinates[wall_axis], coordinates[span_axis], coordinates[thickness_axis] = position, pocket[span_axis].first, height
                frame.point(coordinates)
              end
              vector = BaseJoint::Vector.scale(frame.axes[span_axis], pocket[span_axis].last - pocket[span_axis].first)
              BaseJoint.prism(target, :cut, profile, vector)
            end
          end
        end
      end
    end
  end
end
