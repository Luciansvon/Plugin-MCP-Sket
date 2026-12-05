# frozen_string_literal: true

require_relative 'base_joint'

module Bima
  module JoineryStudio
    module Joints
      module CamLock
        VARIANTS = %w[cam_lock shelf_pin].freeze
        CAM_SIDES = %w[front back].freeze
        PIN_ROWS = %w[front back both].freeze
        # Häfele OHA 2026, Minifix 15 without rim. Values are drilling depth, A, and bright SKU.
        MINIFIX = {
          12 => [9.5, 6.0, '262.26.070'].freeze, 13 => [11.0, 6.5, '262.26.031'].freeze,
          15 => [12.0, 7.5, '262.26.032'].freeze, 16 => [12.5, 8.0, '262.26.033'].freeze,
          18 => [13.5, 9.0, '262.26.034'].freeze, 19 => [14.0, 9.5, '262.26.035'].freeze,
          23 => [16.5, 11.5, '262.26.536'].freeze, 26 => [18.5, 13.0, '262.26.037'].freeze,
          29 => [19.5, 14.5, '262.26.538'].freeze
        }.freeze
        BOLTS = { 24.0 => '262.27.921', 34.0 => '262.28.928' }.freeze
        CAM_DIAMETER = 15.0
        PASSAGE_DIAMETER = 8.0
        PILOT_DIAMETER = 5.0
        THREAD_LENGTH = 11.0

        module_function

        def parameter_names(variant)
          shared = %w[depth_mm count spacing_mm offset_mm]
          if variant == 'shelf_pin'
            shared + %w[tool_diameter_mm setback_mm pin_rows]
          else
            shared + %w[bolt_setback_mm cam_side]
          end
        end

        def parameter_choices(variant)
          variant == 'shelf_pin' ? { 'pin_rows' => PIN_ROWS.dup } : { 'cam_side' => CAM_SIDES.dup }
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = BaseJoint::ContactFrame.new(host_box, guest_box)
          if variant == 'shelf_pin'
            values = shelf_params(params)
            operations = shelf_operations(frame, values)
          else
            values = cam_params(params, frame)
            operations = cam_operations(frame, values)
          end
          { params: values, operations: operations, warnings: [] }
        end

        def cam_params(params, frame)
          guest_thickness = BaseJoint.mm(frame.guest_bounds[0].last - frame.guest_bounds[0].first)
          size = MINIFIX.keys.reverse.find { |thickness| thickness <= guest_thickness + 1e-5 }
          raise ArgumentError, 'Minifix 15 memerlukan panel guest setebal minimal 12 mm.' unless size

          depth, level, sku = MINIFIX.fetch(size)
          setback = BaseJoint.number(params, 'bolt_setback_mm', default: 24.0, positive: true)
          bolt = BOLTS[setback]
          raise ArgumentError, 'Jarak Minifix ke tepi harus 24 atau 34 mm sesuai pilihan baut S100.' unless bolt

          pilot_depth = BaseJoint.number(params, 'depth_mm', default: 12.0, minimum: THREAD_LENGTH)
          if BaseJoint.inches(pilot_depth) >= frame.host_depth - BaseJoint::EPSILON
            raise ArgumentError, 'Kedalaman pilot Minifix menembus panel host.'
          end

          span = BaseJoint.mm(frame.contact_bounds[1].last - frame.contact_bounds[1].first)
          { 'cam_sku' => sku, 'bolt_sku' => bolt, 'cam_depth_mm' => depth, 'dimension_a_mm' => level,
            'bolt_setback_mm' => setback, 'depth_mm' => pilot_depth,
            'cam_side' => BaseJoint.choice(params, 'cam_side', CAM_SIDES, default: 'front'),
            'count' => BaseJoint.count(params, 'count', default: span >= 60.0 ? 2 : 1, maximum: 16),
            'spacing_mm' => BaseJoint.number(params, 'spacing_mm', default: [span * 0.6, 20.0].max, positive: true),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil) }
        end

        def cam_operations(frame, values)
          count = values.fetch('count')
          pitch, offset, setback, pilot_depth, cam_depth, level = values.values_at('spacing_mm', 'offset_mm', 'bolt_setback_mm',
                                                                                  'depth_mm', 'cam_depth_mm', 'dimension_a_mm')
                                                                        .map { |value| BaseJoint.inches(value) }
          if count > 1 && values.fetch('spacing_mm') <= CAM_DIAMETER
            raise ArgumentError, 'Jarak pusat Minifix harus lebih besar dari diameter housing 15 mm.'
          end

          middle = frame.contact_bounds[1].sum / 2 + offset
          near = values.fetch('cam_side') == 'front'
          cam_face = near ? frame.guest_bounds[0].first : frame.guest_bounds[0].last
          cam_direction = near ? 1 : -1
          bolt_level = cam_face + cam_direction * level
          cam_vector = BaseJoint::Vector.scale(frame.u, cam_direction * cam_depth)
          Array.new(count) do |index|
            v = middle + (index - (count - 1) / 2.0) * pitch
            pilot = frame.world(BaseJoint.circle(bolt_level, v, BaseJoint.inches(PILOT_DIAMETER) / 2))
            passage = frame.world(BaseJoint.circle(bolt_level, v, BaseJoint.inches(PASSAGE_DIAMETER) / 2))
            housing = BaseJoint.circle(v, setback, BaseJoint.inches(CAM_DIAMETER) / 2).map do |around, away|
              frame.point(cam_face, around, -away)
            end
            check_profile!(pilot, frame.host, 'Pilot Minifix keluar dari sisi host.')
            check_profile!(passage, frame.guest, 'Lubang baut Minifix keluar dari bidang ujung guest.')
            check_profile!(housing, frame.guest, 'Recess housing Minifix keluar dari sisi guest.')
            [BaseJoint.prism(:host, :cut, pilot, frame.inward(pilot_depth)),
             BaseJoint.prism(:guest, :cut, housing, cam_vector),
             BaseJoint.prism(:guest, :cut, passage, frame.inward(-setback))]
          end.flatten(1)
        end

        def shelf_params(params)
          # Standard cabinet row dimensions also used by Kreg KMA3232.
          { 'tool_diameter_mm' => BaseJoint.number(params, 'tool_diameter_mm', default: 5.0, positive: true),
            'depth_mm' => BaseJoint.number(params, 'depth_mm', default: 8.0, positive: true),
            'setback_mm' => BaseJoint.number(params, 'setback_mm', default: 37.0, positive: true),
            'count' => BaseJoint.count(params, 'count', default: 3),
            'spacing_mm' => BaseJoint.number(params, 'spacing_mm', default: 32.0, positive: true),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil),
            'pin_rows' => BaseJoint.choice(params, 'pin_rows', PIN_ROWS, default: 'both') }
        end

        def shelf_operations(frame, values)
          diameter, depth, setback, pitch, offset = values.values_at('tool_diameter_mm', 'depth_mm', 'setback_mm', 'spacing_mm', 'offset_mm')
                                                          .map { |value| BaseJoint.inches(value) }
          if depth >= frame.host_depth - BaseJoint::EPSILON
            raise ArgumentError, 'Kedalaman shelf pin menembus panel host.'
          end
          count = values.fetch('count')
          if count > 1 && pitch <= diameter + BaseJoint::EPSILON
            raise ArgumentError, 'Jarak pusat shelf pin harus lebih besar dari diameter lubang.'
          end

          radius = diameter / 2
          columns = shelf_columns(frame, setback, radius, values.fetch('pin_rows'))
          position = frame.guest_bounds[0].first - radius + offset
          columns.flat_map do |v|
            Array.new(count) do |index|
              u = position + (index - (count - 1) / 2.0) * pitch
              profile = frame.world(BaseJoint.circle(u, v, radius))
              check_profile!(profile, frame.host, 'Baris shelf pin keluar dari permukaan host.')
              BaseJoint.prism(:host, :cut, profile, frame.inward(depth))
            end
          end
        end

        def shelf_columns(frame, setback, radius, rows)
          front, back = frame.bounds(frame.host.corners)[1]
          first = front + setback
          second = back - setback
          if second - first <= 2 * radius + BaseJoint::EPSILON
            raise ArgumentError, 'Setback meninggalkan ruang yang terlalu sempit untuk baris shelf pin.'
          end

          columns = rows == 'both' ? [first, second] : [rows == 'front' ? first : second]
          guest_front, guest_back = frame.guest_bounds[1]
          unless columns.all? { |column| column.between?(guest_front + radius, guest_back - radius) }
            raise ArgumentError, 'Posisi shelf pin berada di luar kedalaman panel rak.'
          end

          columns
        end

        def check_profile!(profile, box, message)
          raise ArgumentError, message unless profile.all? { |point| BaseJoint.within?(box, point) }
        end
      end
    end
  end
end
