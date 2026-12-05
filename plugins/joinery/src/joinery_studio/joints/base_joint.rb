# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/math/contact_analyzer'

module Bima
  module JoineryStudio
    module Joints
      module BaseJoint
        Vector = Math3D::Vector3
        EPSILON = Math3D::ContactAnalyzer::LINEAR_EPSILON
        Rectangle = Struct.new(:u_min, :u_max, :v_min, :v_max) do
          def width
            u_max - u_min
          end

          def height
            v_max - v_min
          end

          def center_v
            (v_min + v_max) / 2
          end

          def expand(horizontal, vertical)
            self.class.new(u_min - horizontal, u_max + horizontal, v_min - vertical, v_max + vertical)
          end

          def vertices
            BaseJoint.rectangle(u_min, u_max, v_min, v_max)
          end
        end

        module_function

        def inches(value)
          value / MM_PER_INCH
        end

        def mm(value)
          value * MM_PER_INCH
        end

        def number(params, name, default: nil, minimum: 0.0, positive: false)
          value = Float(params.fetch(name, default), exception: false)
          valid = value && value.finite? && (minimum.nil? || value >= minimum) && (!positive || value.positive?)
          raise ArgumentError, "#{name} harus berupa angka dalam rentang yang valid." unless valid

          value
        end

        def choice(params, name, choices, default:)
          value = params.fetch(name, default).to_s
          raise ArgumentError, "#{name} tidak didukung: #{value}." unless choices.include?(value)

          value
        end

        def rectangle(u_min, u_max, v_min, v_max)
          [[u_min, v_min], [u_max, v_min], [u_max, v_max], [u_min, v_max]]
        end

        def centered_rectangle(u, v, width, height)
          Rectangle.new(u - width / 2, u + width / 2, v - height / 2, v + height / 2)
        end

        def circle(u, v, radius)
          Array.new(24) do |index|
            angle = 2 * ::Math::PI * index / 24
            [u + radius * ::Math.cos(angle), v + radius * ::Math.sin(angle)]
          end
        end

        def count(params, name, default:, minimum: 1, maximum: 32)
          value = number(params, name, default: default, minimum: minimum)
          unless value == value.to_i && value <= maximum
            raise ArgumentError, "#{name} harus berupa bilangan bulat antara #{minimum} dan #{maximum}."
          end

          value.to_i
        end

        def prism(target, action, profile, extrusion)
          origin = profile.first
          normal = Vector.cross(Vector.subtract(profile[1], origin), Vector.subtract(profile[2], origin))
          profile = profile.reverse if Vector.dot(normal, extrusion).negative?
          { target: target, action: action, profile: profile, extrusion: extrusion }
        end

        def within?(box, point)
          offset = Vector.subtract(point, box.center)
          box.axes.zip(box.half_sizes).all? { |axis, half_size| Vector.dot(offset, axis).abs <= half_size + EPSILON }
        end

        def dimensions(box, direction)
          2 * box.projection_radius(direction)
        end

        def near?(first, second)
          (first - second).abs <= EPSILON
        end

        class OverlapFrame
          attr_reader :axes, :host_limits, :guest_limits, :intersection

          def initialize(host, guest)
            @axes = host.axes
            @origin = host.center
            unless axes.all? { |direction| guest.axes.any? { |axis| Vector.length(Vector.cross(direction, axis)) <= EPSILON } }
              raise ArgumentError, 'Sumbu kedua bagian harus sejajar untuk jenis sambungan ini.'
            end

            @host_limits = host.half_sizes.map { |size| [-size, size] }
            delta = Vector.subtract(guest.center, host.center)
            @guest_limits = axes.map do |axis|
              radius = guest.projection_radius(axis)
              center = Vector.dot(delta, axis)
              [center - radius, center + radius]
            end
            @intersection = host_limits.zip(guest_limits).map { |first, second| intersect(first, second) }
            unless intersection.all? { |low, high| high - low > EPSILON }
              raise ArgumentError, 'Balok host dan guest harus bertumpang tindih dengan volume positif.'
            end
          end

          def point(coordinates)
            axes.zip(coordinates).reduce(@origin) { |point, (axis, distance)| Vector.add(point, Vector.scale(axis, distance)) }
          end

          def box_cut(target, limits, direction, backwards: false)
            normal_range = limits[direction]
            start, finish = backwards ? normal_range.reverse : normal_range
            u_axis, v_axis = indices_except(direction)
            profile = BaseJoint.rectangle(*limits[u_axis], *limits[v_axis]).map do |u, v|
              coordinates = Array.new(3)
              coordinates[u_axis], coordinates[v_axis], coordinates[direction] = u, v, start
              point(coordinates)
            end
            BaseJoint.prism(target, :cut, profile, Vector.scale(axes[direction], finish - start))
          end

          def limits_for(target)
            target == :host ? host_limits : guest_limits
          end

          def touches_end?(target, direction)
            range = limits_for(target)[direction]
            low, high = intersection[direction]
            BaseJoint.near?(low, range.first) ^ BaseJoint.near?(high, range.last)
          end

          def spans?(target, direction)
            range = limits_for(target)[direction]
            low, high = intersection[direction]
            BaseJoint.near?(low, range.first) && BaseJoint.near?(high, range.last)
          end

          def length_axis(target)
            lengths = limits_for(target).map { |low, high| high - low }
            first, second = lengths.each_index.sort_by { |index| -lengths[index] }
            if BaseJoint.near?(lengths[first], lengths[second])
              raise ArgumentError, 'Arah panjang balok tidak unik. Pilih dua bagian dengan sumbu panjang yang jelas.'
            end

            first
          end

          def indices_except(direction)
            [0, 1, 2] - [direction]
          end

          def intersect(first, second)
            [[first.first, second.first].max, [first.last, second.last].min]
          end
        end

        class ContactFrame
          attr_reader :host, :guest, :origin, :outward, :u, :v, :guest_bounds, :contact_bounds

          def initialize(host, guest)
            @host, @guest = host, guest
            contact = Math3D::ContactAnalyzer.analyze(host, guest, gap_tolerance: 0.0)
            unless contact.status == :contact
              raise ArgumentError, 'Permukaan host dan guest harus bertemu tanpa celah atau tumpang tindih.'
            end

            @outward = host_normal(contact.polygon)
            @origin = Vector.add(host.center, Vector.scale(outward, host.projection_radius(outward)))
            normal_index = guest.axes.each_index.max_by { |index| Vector.dot(guest.axes[index], outward).abs }
            u_index, v_index = ((0...3).to_a - [normal_index]).sort_by { |index| [guest.half_sizes[index], index] }
            @u, @v = guest.axes.values_at(u_index, v_index)
            @guest_bounds = bounds(guest.corners)
            @contact_bounds = bounds(contact.polygon)
          end

          def host_depth
            BaseJoint.dimensions(host, outward)
          end

          def bounds(points)
            points.map do |point|
              delta = Vector.subtract(point, origin)
              [Vector.dot(delta, u), Vector.dot(delta, v)]
            end.transpose.map(&:minmax)
          end

          def world(profile, depth: 0.0)
            profile.map { |x, y| point(x, y, depth) }
          end

          def point(x, y, depth = 0.0)
            start = Vector.add(origin, inward(depth))
            Vector.add(Vector.add(start, Vector.scale(u, x)), Vector.scale(v, y))
          end

          def inward(depth)
            Vector.scale(outward, -depth)
          end

          private

          def host_normal(polygon)
            first = polygon.first
            normal = (1...(polygon.length - 1)).reduce([0.0, 0.0, 0.0]) do |sum, index|
              edge = Vector.subtract(polygon[index], first)
              following = Vector.subtract(polygon[index + 1], first)
              Vector.add(sum, Vector.cross(edge, following))
            end
            direction = host.axes.max_by { |axis| Vector.dot(axis, normal).abs }
            delta = Vector.subtract(guest.center, host.center)
            Vector.dot(delta, direction).positive? ? direction : Vector.scale(direction, -1.0)
          end
        end
      end
    end
  end
end
