# frozen_string_literal: true

require_relative 'base_joint'
require_relative '../core/validation/structural_validator'

module Bima
  module JoineryStudio
    module Joints
      module AngledTenon
        Vector = BaseJoint::Vector
        PARALLEL = Math3D::ContactAnalyzer::PARALLEL_EPSILON
        PARAMETERS = %w[width_mm height_mm depth_mm cheek_clearance_mm edge_clearance_mm end_clearance_mm offset_mm].freeze

        module_function

        def solve(host_box:, guest_box:, params:)
          frame = RailFrame.for_stock(host_box, guest_box)
          values = parameters(params, frame)
          width, height, depth, cheek, edge, glue, offset = PARAMETERS.map { |key| BaseJoint.inches(values.fetch(key)) }
          rectangle = BaseJoint.centered_rectangle(offset, 0.0, width, height)
          tongue = frame.world(rectangle.vertices)
          pocket = frame.world(rectangle.expand(cheek, edge).vertices)
          tongue_end = shifted(tongue, frame.inward(depth))
          pocket_end = shifted(pocket, frame.inward(depth + glue))
          unless (tongue + tongue_end).all? { |point| BaseJoint.within?(guest_box, point) }
            raise ArgumentError, 'Panjang atau posisi lidah melebihi stok rel miring yang tersedia.'
          end
          unless (pocket + pocket_end).all? { |point| BaseJoint.within?(host_box, point) }
            raise ArgumentError, 'Arah mortise miring menembus sisi atau punggung host.'
          end

          operations = [BaseJoint.prism(:host, :cut, pocket, frame.inward(depth + glue)), frame.trim,
                        BaseJoint.prism(:guest, :add, tongue, frame.inward(depth))]
          spec = { variant: 'angled', operations: operations, structure: measurements(frame, pocket + pocket_end, width, depth + glue) }
          { params: values, operations: operations, warnings: StructuralValidator.check(spec: spec) }
        end

        def parameters(params, frame)
          { 'width_mm' => BaseJoint.number(params, 'width_mm', default: BaseJoint.mm(frame.width / 3), positive: true),
            'height_mm' => BaseJoint.number(params, 'height_mm', default: BaseJoint.mm(frame.height / 2), positive: true),
            'depth_mm' => BaseJoint.number(params, 'depth_mm', default: 20.0, positive: true),
            'cheek_clearance_mm' => BaseJoint.number(params, 'cheek_clearance_mm', default: 0.15),
            'edge_clearance_mm' => BaseJoint.number(params, 'edge_clearance_mm', default: 0.20),
            'end_clearance_mm' => BaseJoint.number(params, 'end_clearance_mm', default: 2.0),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil),
            'angle_deg' => ::Math.acos(frame.incidence.clamp(-1.0, 1.0)) * 180 / ::Math::PI }
        end

        def measurements(frame, pocket, width, depth)
          host = frame.host
          tangents = host.axes.reject { |axis| Vector.dot(axis, frame.normal).abs > 1 - PARALLEL }
          cheek_axis = tangents.max_by { |axis| Vector.dot(axis, frame.axes.first).abs }
          grain_axis, grain_half = host.axes.zip(host.half_sizes).max_by(&:last)
          grain_margin = margin(host, pocket, grain_axis) if tangents.include?(grain_axis) && host.half_sizes.count(grain_half) == 1
          { tenon_ratio: width / frame.width, cheek_mm: margin(host, pocket, cheek_axis), grain_end_mm: grain_margin,
            blind_back_mm: BaseJoint.mm(2 * host.projection_radius(frame.normal) - depth * frame.incidence),
            rail_span_mm: BaseJoint.mm(frame.height) }
        end

        def margin(box, points, axis)
          maximum = points.map { |point| Vector.dot(Vector.subtract(point, box.center), axis).abs }.max
          BaseJoint.mm(box.projection_radius(axis) - maximum)
        end

        def shifted(points, distance)
          points.map { |point| Vector.add(point, distance) }
        end

        class RailFrame
          attr_reader :host, :normal, :axes, :incidence, :width, :height

          def self.for_stock(host, guest)
            width, height, grain = guest.half_sizes.each_index.sort_by { |index| [guest.half_sizes[index], index] }
            if BaseJoint.near?(guest.half_sizes[grain], guest.half_sizes[height])
              raise ArgumentError, 'Rel miring harus memiliki satu arah panjang yang jelas.'
            end

            delta = Vector.subtract(guest.center, host.center)
            frames = host.axes.each_with_index.filter_map do |axis, index|
              signed_distance = Vector.dot(delta, axis)
              next if signed_distance.abs <= host.half_sizes[index] + BaseJoint::EPSILON

              normal = signed_distance.positive? ? axis : Vector.scale(axis, -1.0)
              grain_angle = Vector.dot(guest.axes[grain], normal).abs
              next unless grain_angle.between?(PARALLEL, 1 - PARALLEL)

              tangents = guest.axes.values_at(width, height)
              sweep = tangents.index { |tangent| Vector.dot(normal, tangent).abs <= PARALLEL }
              next if sweep.nil?

              frame = new(host, guest, normal, grain, [width, height], sweep)
              frame if frame.complete_shoulder?
            end
            unless frames.length == 1
              raise ArgumentError, 'Tenon miring memerlukan stok rel yang menembus satu bidang host dan miring pada satu sumbu.'
            end

            frames.first
          end

          def initialize(host, guest, normal, grain_index, tangent_indices, sweep_index)
            @host, @guest, @normal = host, guest, normal
            @axes = guest.axes.values_at(*tangent_indices)
            @half_sizes = guest.half_sizes.values_at(*tangent_indices)
            @width, @height = @half_sizes.map { |size| 2 * size }
            @sweep_index = sweep_index
            @grain = guest.axes[grain_index]
            @grain = Vector.scale(@grain, -1.0) if Vector.dot(@grain, normal).negative?
            @grain_radius = guest.half_sizes[grain_index]
            @incidence = Vector.dot(normal, @grain)
            origin = Vector.add(host.center, Vector.scale(normal, host.projection_radius(normal)))
            @origin = project(guest.center, origin)
          end

          def complete_shoulder?
            full = BaseJoint.centered_rectangle(0, 0, width, height)
            world(full.vertices).all? do |point|
              along = Vector.dot(Vector.subtract(point, @guest.center), @grain)
              along.abs < @grain_radius - BaseJoint::EPSILON && BaseJoint.within?(host, point)
            end
          end

          def world(points)
            points.map { |coordinates| shoulder(coordinates) }
          end

          def inward(depth)
            Vector.scale(@grain, -depth)
          end

          def trim
            variable_axis = 1 - @sweep_index
            lower = @half_sizes.map { |size| -size }
            upper = lower.dup
            upper[variable_axis] = @half_sizes[variable_axis]
            blank_end = Vector.add(@guest.center, inward(@grain_radius))
            profile = [transverse(blank_end, lower), transverse(blank_end, upper), shoulder(upper), shoulder(lower)]
            sweep = Vector.scale(axes[@sweep_index], 2 * @half_sizes[@sweep_index])
            BaseJoint.prism(:guest, :cut, profile, sweep)
          end

          private

          def transverse(origin, coordinates)
            axes.zip(coordinates).reduce(origin) do |point, (axis, distance)|
              Vector.add(point, Vector.scale(axis, distance))
            end
          end

          def shoulder(coordinates)
            project(transverse(@origin, coordinates), @origin)
          end

          def project(point, origin)
            distance = Vector.dot(Vector.subtract(origin, point), normal) / incidence
            Vector.add(point, Vector.scale(@grain, distance))
          end
        end
      end
    end
  end
end
