# frozen_string_literal: true

require_relative 'base_joint'

module Bima
  module JoineryStudio
    module Joints
      module DadoRabbet
        VARIANTS = %w[through stopped rabbet].freeze
        ALIGNMENTS = %w[centered flush_front flush_back custom].freeze
        PARAMETERS = %w[depth_mm width_mm alignment offset_mm cheek_clearance_mm edge_clearance_mm end_clearance_mm].freeze
        STOP_SIDES = %w[front back both].freeze

        module_function

        def parameter_names(variant)
          variant == 'stopped' ? PARAMETERS + %w[stop_mm stop_side] : PARAMETERS - %w[edge_clearance_mm]
        end

        def parameter_choices(variant)
          options = { 'alignment' => variant == 'rabbet' ? %w[flush_front flush_back] : ALIGNMENTS.dup }
          options['stop_side'] = STOP_SIDES.dup if variant == 'stopped'
          options
        end

        def solve(host_box:, guest_box:, variant:, params:)
          frame = BaseJoint::ContactFrame.new(host_box, guest_box)
          unless [frame.u, frame.v].all? { |tangent| host_box.axes.any? { |axis| BaseJoint::Vector.length(BaseJoint::Vector.cross(tangent, axis)) <= BaseJoint::EPSILON } }
            raise ArgumentError, 'Dado dan rabbet memerlukan sisi panel sejajar dengan sisi host.'
          end

          host_u, host_v = frame.bounds(host_box.corners)
          alignment = rabbet_alignment(frame, host_u) if variant == 'rabbet'
          values = parameters(params, frame, variant, alignment)
          width, depth, cheek, edge, bottom = values.values_at('width_mm', 'depth_mm', 'cheek_clearance_mm', 'edge_clearance_mm', 'end_clearance_mm')
                                                    .map { |value| BaseJoint.inches(value) }
          if depth + bottom >= frame.host_depth - BaseJoint::EPSILON
            raise ArgumentError, 'Kedalaman alur harus menyisakan dasar host.'
          end

          u = groove_width(frame, host_u, width, values, variant)
          v = groove_length(host_v, values, variant)
          groove_u = [u.first - cheek, u.last + cheek]
          groove_v = [[v.first - edge, host_v.first].max, [v.last + edge, host_v.last].min]
          if variant == 'rabbet'
            side = values.fetch('alignment') == 'flush_front' ? 0 : 1
            groove_u[side] = host_u[side]
          end

          ensure_groove_edges!(host_u, groove_u, host_v, groove_v, values, variant)
          lip = frame.world(BaseJoint.rectangle(*u, *v))
          groove = frame.world(BaseJoint.rectangle(*groove_u, *groove_v))
          unless lip.all? { |point| BaseJoint.within?(guest_box, point) && BaseJoint.within?(host_box, point) }
            raise ArgumentError, 'Bibir panel harus mencakup lebar dan panjang alur yang dipilih.'
          end

          operations = [BaseJoint.prism(:host, :cut, groove, frame.inward(depth + bottom)),
                        BaseJoint.prism(:guest, :add, lip, frame.inward(depth))]
          { params: values, operations: operations, warnings: [] }
        end

        def parameters(params, frame, variant, rabbet_side)
          alignments = parameter_choices(variant).fetch('alignment')
          normalized = params.dup
          raw_alignment = params['alignment'].to_s
          aliases = { 'center' => 'centered', 'custom_offset' => 'custom', 'offset' => 'custom' }
          normalized['alignment'] = aliases.fetch(raw_alignment, raw_alignment) if params.key?('alignment')
          guest_min, guest_max = frame.guest_bounds.first
          host_depth = BaseJoint.mm(frame.host_depth)
          values = {
            'width_mm' => BaseJoint.number(params, 'width_mm', default: BaseJoint.mm(guest_max - guest_min), positive: true),
            'depth_mm' => BaseJoint.number(params, 'depth_mm', default: host_depth / 3, positive: true),
            'cheek_clearance_mm' => BaseJoint.number(params, 'cheek_clearance_mm', default: 0.15),
            'edge_clearance_mm' => BaseJoint.number(params, 'edge_clearance_mm', default: 0.0),
            'end_clearance_mm' => BaseJoint.number(params, 'end_clearance_mm', default: 0.0),
            'alignment' => BaseJoint.choice(normalized, 'alignment', alignments, default: rabbet_side || 'centered'),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil)
          }
          if variant == 'stopped'
            values['stop_mm'] = BaseJoint.number(params, 'stop_mm', default: 10.0, positive: true)
            values['stop_side'] = BaseJoint.choice(params, 'stop_side', STOP_SIDES, default: 'front')
          end
          values
        end

        def rabbet_alignment(frame, host_u)
          low, high = frame.contact_bounds.first
          return 'flush_front' if BaseJoint.near?(low, host_u.first)
          return 'flush_back' if BaseJoint.near?(high, host_u.last)

          raise ArgumentError, 'Rabbet harus berada di tepi luar host.'
        end

        def groove_width(frame, host_u, width, values, variant)
          alignment = values.fetch('alignment')
          guest_min, guest_max = frame.guest_bounds.first
          installed_min, installed_max = variant == 'rabbet' ? host_u : [guest_min, guest_max]
          case alignment
          when 'flush_front' then [installed_min, installed_min + width]
          when 'flush_back' then [installed_max - width, installed_max]
          else
            center = (guest_min + guest_max) / 2 + BaseJoint.inches(values.fetch('offset_mm'))
            [center - width / 2, center + width / 2]
          end
        end

        def groove_length(host_v, values, variant)
          return host_v if variant != 'stopped'

          inset = BaseJoint.inches(values.fetch('stop_mm'))
          stops = values.fetch('stop_side')
          length = [host_v.first + (stops == 'back' ? 0 : inset), host_v.last - (stops == 'front' ? 0 : inset)]
          if length.last - length.first <= BaseJoint::EPSILON
            raise ArgumentError, 'Jarak berhenti dado lebih besar dari panjang alur.'
          end

          length
        end

        def ensure_groove_edges!(host_u, groove_u, host_v, groove_v, values, variant)
          u_signs = [groove_u.first - host_u.first, host_u.last - groove_u.last]
          if u_signs.any? { |distance| distance < -BaseJoint::EPSILON } ||
             u_signs.count { |distance| distance > BaseJoint::EPSILON } != (variant == 'rabbet' ? 1 : 2)
            raise ArgumentError, 'Posisi dan clearance alur tidak menyisakan sisi host yang diperlukan.'
          end
          return unless variant == 'stopped'

          stopped_ends = [groove_v.first - host_v.first, host_v.last - groove_v.last]
          required = values.fetch('stop_side') == 'both' ? 2 : 1
          unless stopped_ends.count { |distance| distance > BaseJoint::EPSILON } == required
            raise ArgumentError, 'Clearance tepi menghabiskan material penutup stopped dado.'
          end
        end
      end
    end
  end
end
