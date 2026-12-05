# frozen_string_literal: true

require_relative 'base_joint'

module Bima
  module JoineryStudio
    module Joints
      class CaseworkCorner < BaseJoint::OverlapFrame
        attr_reader :seam_axis, :host_run, :guest_run

        def initialize(host, guest)
          super
          common = (0...3).select { |axis| spans?(:host, axis) && spans?(:guest, axis) }
          unless common.length == 1
            raise ArgumentError, 'Pertemuan kabinet memerlukan satu sumbu utuh dengan panjang yang sama pada kedua panel.'
          end

          @seam_axis = common.first
          directions = indices_except(seam_axis)
          @host_run = directions.find { |axis| touches_end?(:host, axis) && spans?(:guest, axis) }
          @guest_run = directions.find { |axis| touches_end?(:guest, axis) && spans?(:host, axis) }
          unless host_run && guest_run && host_run != guest_run
            raise ArgumentError, 'Panel harus bertemu di ujung sudut 90° dan mencakup tebal panel pasangannya.'
          end
        end

        def seam
          intersection[seam_axis]
        end

        def outside_high?(target, axis)
          BaseJoint.near?(limits_for(target)[axis].last, intersection[axis].last)
        end

        def tail_depth
          intersection[guest_run].last - intersection[guest_run].first
        end

        def tail_location(depth)
          low, high = intersection[guest_run]
          outside_high?(:guest, guest_run) ? high - depth : low + depth
        end

        def tail_cut(target, polygon)
          host_high = outside_high?(:host, host_run)
          low, high = intersection[host_run]
          profile = polygon.map do |depth, position|
            coordinates = Array.new(3)
            coordinates[host_run] = host_high ? high : low
            coordinates[guest_run] = tail_location(depth)
            coordinates[seam_axis] = position
            point(coordinates)
          end
          travel = host_high ? low - high : high - low
          BaseJoint.prism(target, :cut, profile, BaseJoint::Vector.scale(axes[host_run], travel))
        end
      end
    end
  end
end
