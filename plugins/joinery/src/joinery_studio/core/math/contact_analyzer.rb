# frozen_string_literal: true

require_relative 'obb_collider'

module Bima
  module JoineryStudio
    module Math3D
      module ContactAnalyzer
        DEFAULT_GAP = 1.0 / 25.4 unless const_defined?(:DEFAULT_GAP, false)
        LINEAR_EPSILON = 1e-7 unless const_defined?(:LINEAR_EPSILON, false)
        PARALLEL_EPSILON = 1e-8 unless const_defined?(:PARALLEL_EPSILON, false)
        Result = Struct.new(:status, :polygon, :gap, :host, keyword_init: true) unless const_defined?(:Result, false)

        class << self
          def analyze(first, second, gap_tolerance: DEFAULT_GAP)
            tolerance = Float(gap_tolerance, exception: false)
            unless tolerance && tolerance.finite? && !tolerance.negative?
              raise ArgumentError, 'Toleransi celah harus berupa angka nonnegatif.'
            end

            separation = ObbCollider.separation(first, second)
            return empty_result(:overlap) if separation < -LINEAR_EPSILON
            return empty_result(:separated) if separation > tolerance + LINEAR_EPSILON

            contact = find_face_contact(first, second, tolerance)
            return contact if contact

            empty_result(separation <= LINEAR_EPSILON ? :edge_contact : :separated)
          end

          private

          def find_face_contact(first, second, tolerance)
            first_grain = longest_axis(first)
            second_grain = longest_axis(second)

            first.axes.each_with_index do |first_axis, first_index|
              second.axes.each_with_index do |second_axis, second_index|
                next if Vector3.length(Vector3.cross(first_axis, second_axis)) > PARALLEL_EPSILON

                if first_grain == first_index && second_grain && second_grain != second_index
                  host = :second
                  patch = face_patch(second, second_index, first, first_index, tolerance)
                else
                  host = :first
                  patch = face_patch(first, first_index, second, second_index, tolerance)
                end
                next unless patch

                polygon, gap = patch
                status = gap > LINEAR_EPSILON ? :gap : :contact
                return Result.new(status: status, polygon: polygon, gap: status == :gap ? gap : 0.0, host: host)
              end
            end
            nil
          end

          def face_patch(host, host_index, guest, guest_index, tolerance)
            delta = Vector3.subtract(guest.center, host.center)
            host_axis = host.axes[host_index]
            outward = Vector3.dot(delta, host_axis).negative? ? Vector3.scale(host_axis, -1.0) : host_axis
            guest_axis = guest.axes[guest_index]
            guest_sign = Vector3.dot(outward, guest_axis).positive? ? -1.0 : 1.0
            guest_face = Vector3.add(delta, Vector3.scale(guest_axis, guest_sign * guest.half_sizes[guest_index]))

            host_depth = host.half_sizes[host_index]
            gap = Vector3.dot(guest_face, outward) - host_depth
            return unless gap.between?(-LINEAR_EPSILON, tolerance + LINEAR_EPSILON)

            guest_edge_u, guest_edge_v = tangent_indices(guest_index).map do |index|
              Vector3.scale(guest.axes[index], guest.half_sizes[index])
            end
            plane_spread = Vector3.dot(guest_edge_u, outward).abs + Vector3.dot(guest_edge_v, outward).abs
            return if plane_spread > LINEAR_EPSILON

            u_index, v_index = tangent_indices(host_index)
            u_axis = host.axes[u_index]
            v_axis = host.axes[v_index]
            v_axis = Vector3.scale(v_axis, -1.0) if Vector3.dot(Vector3.cross(u_axis, v_axis), outward).negative?
            polygon = face_rectangle(guest_face, guest_edge_u, guest_edge_v, [u_axis, v_axis])
            polygon = clip_rectangle(polygon, [host.half_sizes[u_index], host.half_sizes[v_index]])
            return if polygon.length < 3

            area = signed_double_area(polygon)
            longest_span = polygon.transpose.map { |coordinates| coordinates.max - coordinates.min }.max
            return if area.abs <= LINEAR_EPSILON * longest_span

            polygon.reverse! if area.negative?
            origin = Vector3.add(host.center, Vector3.scale(outward, host_depth))
            world_polygon = polygon.map do |u, v|
              offset = Vector3.add(Vector3.scale(u_axis, u), Vector3.scale(v_axis, v))
              Vector3.add(origin, offset)
            end
            [world_polygon, gap]
          end

          def face_rectangle(center, edge_u, edge_v, axes)
            center_u, center_v = axes.map { |axis| Vector3.dot(center, axis) }
            uu, uv = axes.map { |axis| Vector3.dot(edge_u, axis) }
            vu, vv = axes.map { |axis| Vector3.dot(edge_v, axis) }
            [[center_u - uu - vu, center_v - uv - vv],
             [center_u + uu - vu, center_v + uv - vv],
             [center_u + uu + vu, center_v + uv + vv],
             [center_u - uu + vu, center_v - uv + vv]]
          end

          def clip_rectangle(polygon, half_sizes)
            # Sutherland-Hodgman clipping against the four sides of the host face.
            half_sizes.each_with_index do |limit, axis|
              polygon = clip_side(polygon, axis, 1.0, limit)
              polygon = clip_side(polygon, axis, -1.0, limit)
            end
            polygon.uniq
          end

          def clip_side(polygon, axis, sign, limit)
            return polygon if polygon.empty?

            clipped = []
            previous = polygon.last
            previous_distance = limit - sign * previous[axis]
            polygon.each do |point|
              distance = limit - sign * point[axis]
              if distance.negative? != previous_distance.negative?
                ratio = previous_distance / (previous_distance - distance)
                other = 1 - axis
                intersection = [0.0, 0.0]
                intersection[axis] = sign * limit
                intersection[other] = previous[other] + ratio * (point[other] - previous[other])
                clipped << intersection
              end
              clipped << point unless distance.negative?
              previous = point
              previous_distance = distance
            end
            clipped
          end

          def signed_double_area(polygon)
            origin_u, origin_v = polygon.first
            (1...(polygon.length - 1)).sum do |index|
              u, v = polygon[index]
              next_u, next_v = polygon[index + 1]
              (u - origin_u) * (next_v - origin_v) - (v - origin_v) * (next_u - origin_u)
            end
          end

          def tangent_indices(face_index)
            [(face_index + 1) % 3, (face_index + 2) % 3]
          end

          def longest_axis(box)
            longest, runner_up = (0...3).sort_by { |index| -box.half_sizes[index] }
            longest if box.half_sizes[longest] - box.half_sizes[runner_up] > LINEAR_EPSILON
          end

          def empty_result(status)
            Result.new(status: status, polygon: [], gap: nil, host: :first)
          end
        end
      end
    end
  end
end
