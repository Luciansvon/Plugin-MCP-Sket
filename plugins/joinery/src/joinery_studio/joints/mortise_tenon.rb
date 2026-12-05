# frozen_string_literal: true

require_relative 'base_joint'
require_relative 'cnc_profile'
require_relative 'angled_tenon'
require_relative '../core/validation/structural_validator'

module Bima
  module JoineryStudio
    module Joints
      module MortiseTenon
        VARIANTS = %w[blind through haunched offset mitred drawbore twin wedged angled].freeze
        ALIGNMENTS = %w[centered flush_front flush_back custom].freeze
        ALIGNMENT_ALIASES = { 'center' => 'centered', 'offset' => 'custom', 'custom_offset' => 'custom',
                              'front' => 'flush_front', 'back' => 'flush_back' }.freeze
        BASE_PARAMETERS = %w[width_mm height_mm depth_mm alignment offset_mm cheek_clearance_mm edge_clearance_mm].freeze
        DEFAULT_TIP_CHAMFER_MM = 1.5
        Vector = BaseJoint::Vector

        module_function

        def solve(host_box:, guest_box:, variant:, params:)
          return AngledTenon.solve(host_box: host_box, guest_box: guest_box, params: params) if variant == 'angled'

          frame = BaseJoint::ContactFrame.new(host_box, guest_box)
          values = parameters(params, frame, variant)
          width, height, depth, cheek, edge, glue = dimensions(values)
          u, v = profile_center(values, frame, width)
          tongue = BaseJoint.centered_rectangle(u, v, width, height)

          if variant == 'mitred'
            operations, pocket, pocket_depth = mitred(frame, tongue, depth, cheek, edge, glue, values)
          else
            through = through?(variant)
            if through && depth < frame.host_depth - BaseJoint::EPSILON
              raise ArgumentError, 'Kedalaman tenon tembus harus mencapai sisi belakang host.'
            end

            pocket_depth = through ? frame.host_depth : depth + glue
            parts = sections(frame, tongue, depth, pocket_depth, edge, glue, values, variant)
            operations = parts.flat_map do |rectangle, tenon_depth, cut_depth|
              straight(frame, rectangle, tenon_depth, cut_depth, cheek, edge, values, through: through)
            end
            pocket = operations.select { |op| op[:target] == :host }.flat_map { |op| op[:profile] }
            case variant
            when 'drawbore' then operations.concat(drawbore(frame, tongue, depth, values))
            when 'wedged' then operations.concat(wedged(frame, tongue.expand(cheek, edge), tongue, depth, values))
            end
            pocket_depth = nil if through
          end

          spec = { variant: variant, operations: operations,
                   structure: structural_measurements(frame, pocket, width, pocket_depth) }
          { params: values, operations: operations, warnings: StructuralValidator.check(spec: spec) }
        end

        def parameter_names(variant)
          return AngledTenon::PARAMETERS.dup if variant == 'angled'

          names = BASE_PARAMETERS.dup
          names << 'end_clearance_mm' unless through?(variant)
          names.concat(%w[corner_profile tool_diameter_mm chamfer_mm]) if cnc_eligible?(variant)
          case variant
          when 'haunched' then names.concat(%w[haunch_height_mm haunch_depth_mm])
          when 'twin' then names << 'spacing_mm'
          when 'mitred' then names << 'mitre_side'
          when 'drawbore' then names.concat(%w[drawbore_offset_mm drawbore_depth_mm])
          when 'wedged' then names.concat(%w[kerf_mm wedge_depth_mm wedge_flare_mm])
          end
          names
        end

        def parameter_choices(variant)
          return {} if variant == 'angled'

          choices = { 'alignment' => ALIGNMENTS.dup }
          choices['corner_profile'] = CncProfile::TYPES.dup if cnc_eligible?(variant)
          choices['mitre_side'] = %w[front back] if variant == 'mitred'
          choices
        end

        def parameters(params, frame, variant)
          guest_width = frame.guest_bounds[0][1] - frame.guest_bounds[0][0]
          contact_height = frame.contact_bounds[1][1] - frame.contact_bounds[1][0]
          alignment = params.fetch('alignment', 'centered').to_s
          normalized = params.merge('alignment' => ALIGNMENT_ALIASES.fetch(alignment, alignment))
          corner = params.fetch('corner_profile', 'square').to_s
          normalized['corner_profile'] = CncProfile::ALIASES.fetch(corner, corner)
          default_height = contact_height / (variant == 'twin' ? 3 : 2)
          default_depth = through?(variant) ? BaseJoint.mm(frame.host_depth) : 20.0
          values = {
            'width_mm' => BaseJoint.number(params, 'width_mm', default: BaseJoint.mm(guest_width / 3), positive: true),
            'height_mm' => BaseJoint.number(params, 'height_mm', default: BaseJoint.mm(default_height), positive: true),
            'depth_mm' => BaseJoint.number(params, 'depth_mm', default: default_depth, positive: true),
            'cheek_clearance_mm' => BaseJoint.number(params, 'cheek_clearance_mm', default: 0.15),
            'edge_clearance_mm' => BaseJoint.number(params, 'edge_clearance_mm', default: 0.20),
            'end_clearance_mm' => through?(variant) ? 0.0 : BaseJoint.number(params, 'end_clearance_mm', default: 2.0),
            'alignment' => BaseJoint.choice(normalized, 'alignment', ALIGNMENTS, default: 'centered'),
            'offset_mm' => BaseJoint.number(params, 'offset_mm', default: 0.0, minimum: nil),
            'corner_profile' => BaseJoint.choice(normalized, 'corner_profile', cnc_eligible?(variant) ? CncProfile::TYPES : %w[square], default: 'square'),
            'tool_diameter_mm' => BaseJoint.number(params, 'tool_diameter_mm', default: 6.0, positive: true)
          }
          variant_parameters!(values, params, variant)
          values['chamfer_mm'] = BaseJoint.number(params, 'chamfer_mm', default: default_tip_chamfer(values, variant))
          if values['chamfer_mm'].positive? && (!cnc_eligible?(variant) || values['corner_profile'] == 'rounded_tenon')
            raise ArgumentError, 'Chamfer ujung hanya tersedia untuk profil lidah persegi.'
          end

          values
        end

        def default_tip_chamfer(values, variant)
          return 0.0 unless %w[blind offset twin drawbore].include?(variant) && values.fetch('corner_profile') == 'square'

          width, height, depth = values.values_at('width_mm', 'height_mm', 'depth_mm')
          limit = [width / 2, height / 2, depth].min
          if variant == 'drawbore'
            diameter, hole, offset = values.values_at('tool_diameter_mm', 'drawbore_depth_mm', 'drawbore_offset_mm')
            limit = [limit, depth - (hole - offset + diameter / 2)].min
          end
          DEFAULT_TIP_CHAMFER_MM < limit - BaseJoint.mm(BaseJoint::EPSILON) ? DEFAULT_TIP_CHAMFER_MM : 0.0
        end

        def variant_parameters!(values, params, variant)
          height, depth = values.values_at('height_mm', 'depth_mm')
          case variant
          when 'twin'
            values['spacing_mm'] = BaseJoint.number(params, 'spacing_mm', default: height + 4.0, positive: true)
          when 'haunched'
            values['haunch_height_mm'] = BaseJoint.number(params, 'haunch_height_mm', default: height / 3, positive: true)
            values['haunch_depth_mm'] = BaseJoint.number(params, 'haunch_depth_mm', default: depth / 3, positive: true)
          when 'mitred'
            values['mitre_side'] = BaseJoint.choice(params, 'mitre_side', %w[front back], default: 'back')
          when 'drawbore'
            values['drawbore_offset_mm'] = BaseJoint.number(params, 'drawbore_offset_mm', default: 0.75, positive: true)
            values['drawbore_depth_mm'] = BaseJoint.number(params, 'drawbore_depth_mm', default: depth / 2, positive: true)
          when 'wedged'
            values['kerf_mm'] = BaseJoint.number(params, 'kerf_mm', default: 1.0, positive: true)
            values['wedge_depth_mm'] = BaseJoint.number(params, 'wedge_depth_mm', default: depth / 3, positive: true)
            values['wedge_flare_mm'] = BaseJoint.number(params, 'wedge_flare_mm', default: 1.0, positive: true)
          end
        end

        def through?(variant)
          %w[through wedged].include?(variant)
        end

        def cnc_eligible?(variant)
          %w[blind through offset twin drawbore].include?(variant)
        end

        def dimensions(values)
          values.values_at('width_mm', 'height_mm', 'depth_mm', 'cheek_clearance_mm', 'edge_clearance_mm', 'end_clearance_mm')
                .map { |value| BaseJoint.inches(value) }
        end

        def profile_center(values, frame, width)
          u_min, u_max = frame.guest_bounds[0]
          u_contact, v_contact = frame.contact_bounds.map { |low, high| (low + high) / 2 }
          offset = BaseJoint.inches(values.fetch('offset_mm'))
          u = case values.fetch('alignment')
              when 'flush_front' then u_min + width / 2
              when 'flush_back' then u_max - width / 2
              else u_contact + offset
              end
          [u, v_contact]
        end

        def sections(frame, tongue, depth, pocket_depth, edge, glue, values, variant)
          if variant == 'twin'
            spacing = BaseJoint.inches(values.fetch('spacing_mm'))
            unless spacing > tongue.height + 2 * edge + BaseJoint::EPSILON
              raise ArgumentError, 'Jarak Twin Tenon harus menyisakan kayu di antara kedua mortise.'
            end

            return [-spacing / 2, spacing / 2].map do |shift|
              rectangle = BaseJoint::Rectangle.new(tongue.u_min, tongue.u_max, tongue.v_min + shift, tongue.v_max + shift)
              [rectangle, depth, pocket_depth]
            end
          end
          return [[tongue, depth, pocket_depth]] unless variant == 'haunched'

          haunch_height = BaseJoint.inches(values.fetch('haunch_height_mm'))
          haunch_depth = BaseJoint.inches(values.fetch('haunch_depth_mm'))
          raise ArgumentError, 'Haunch harus lebih dangkal daripada tenon utama.' unless haunch_depth < depth - BaseJoint::EPSILON

          top = frame.guest_bounds[1].last
          shoulder = top - haunch_height
          main = BaseJoint::Rectangle.new(tongue.u_min, tongue.u_max, shoulder - tongue.height, shoulder)
          haunch = BaseJoint::Rectangle.new(tongue.u_min, tongue.u_max, shoulder, top)
          [[main, depth, pocket_depth], [haunch, haunch_depth, haunch_depth + glue]]
        end

        def straight(frame, tongue, depth, pocket_depth, cheek, edge, values, through:)
          pocket = tongue.expand(cheek, edge)
          tool_radius = BaseJoint.inches(values.fetch('tool_diameter_mm')) / 2
          type = values.fetch('corner_profile')
          tongue_profile = type == 'rounded_tenon' ? CncProfile.rounded(tongue, tool_radius) : tongue.vertices
          pocket_profile = type == 'rounded_tenon' ? CncProfile.rounded(pocket, tool_radius) : pocket.vertices
          pocket_profiles = [pocket_profile]
          pocket_profiles.concat(CncProfile.reliefs(pocket, type, tool_radius)) if %w[dogbone t_bone].include?(type)
          world_tongue = frame.world(tongue_profile)
          world_pockets = pocket_profiles.map { |profile| frame.world(profile) }
          ensure_fit!(frame, world_tongue, world_pockets.flatten(1), through ? nil : pocket_depth)

          operations = world_pockets.map { |profile| BaseJoint.prism(:host, :cut, profile, frame.inward(pocket_depth)) }
          operations << BaseJoint.prism(:guest, :add, world_tongue, frame.inward(depth))
          fraction = BaseJoint.inches(values.fetch('chamfer_mm'))
          operations.concat(chamfer(frame, tongue, depth, fraction)) if fraction.positive?
          operations
        end

        def mitred(frame, tongue, depth, cheek, edge, glue, values)
          short = depth - tongue.width
          raise ArgumentError, 'Mitre 45° memerlukan kedalaman lebih besar dari lebar lidah.' unless short > BaseJoint::EPSILON

          pocket = tongue.expand(cheek, edge)
          pocket_depth = depth + cheek + glue
          pocket_short = short - cheek + glue
          raise ArgumentError, 'Clearance menghabiskan sisi pendek mitre.' unless pocket_short > BaseJoint::EPSILON

          ensure_fit!(frame, frame.world(tongue.vertices), frame.world(pocket.vertices), pocket_depth)
          reverse = values.fetch('mitre_side') == 'front'
          ops = [mitred_prism(frame, :host, :cut, pocket, pocket_short, pocket_depth, reverse),
                 mitred_prism(frame, :guest, :add, tongue, short, depth, reverse)]
          [ops, frame.world(pocket.vertices), pocket_depth]
        end

        def mitred_prism(frame, target, action, rectangle, short, long, reverse)
          u_min, u_max, v_min, = rectangle.to_a
          short, long = long, short if reverse
          profile = [frame.point(u_min, v_min), frame.point(u_max, v_min),
                     frame.point(u_max, v_min, long), frame.point(u_min, v_min, short)]
          BaseJoint.prism(target, action, profile, Vector.scale(frame.v, rectangle.height))
        end

        def drawbore(frame, tongue, depth, values)
          diameter, bore_depth, offset = values.values_at('tool_diameter_mm', 'drawbore_depth_mm', 'drawbore_offset_mm')
                                            .map { |value| BaseJoint.inches(value) }
          radius = diameter / 2
          if bore_depth - offset <= radius || bore_depth + radius >= depth || diameter >= tongue.height
            raise ArgumentError, 'Lubang pasak Drawbore harus berada sepenuhnya di dalam panjang dan tinggi lidah.'
          end
          unless frame.host.axes.any? { |axis| Vector.dot(axis, frame.u).abs > 1 - BaseJoint::EPSILON }
            raise ArgumentError, 'Drawbore memerlukan sisi pengeboran sejajar dengan pipi tenon.'
          end

          host_u = frame.bounds(frame.host.corners)[0]
          host_profile = bore_profile(frame, host_u.first, tongue.center_v, bore_depth, radius)
          guest_profile = bore_profile(frame, tongue.u_min, tongue.center_v, bore_depth - offset, radius)
          ensure_fit!(frame, [], host_profile, nil)
          [BaseJoint.prism(:host, :cut, host_profile, Vector.scale(frame.u, host_u.last - host_u.first)),
           BaseJoint.prism(:guest, :cut, guest_profile, Vector.scale(frame.u, tongue.width))]
        end

        def bore_profile(frame, u, v, depth, radius)
          BaseJoint.circle(v, depth, radius).map { |height, penetration| frame.point(u, height, penetration) }
        end

        def wedged(frame, pocket, tongue, depth, values)
          kerf, length, flare = values.values_at('kerf_mm', 'wedge_depth_mm', 'wedge_flare_mm').map { |value| BaseJoint.inches(value) }
          if kerf >= tongue.width / 4 || length >= frame.host_depth - BaseJoint::EPSILON || depth - length >= frame.host_depth - BaseJoint::EPSILON
            raise ArgumentError, 'Kerf harus sempit dan masuk ke bagian tenon yang masih berada di dalam host.'
          end

          shoulder = depth - length
          far_face = frame.host_depth
          cuts = [[pocket.u_min, -flare], [pocket.u_max, flare]].map do |u, amount|
            profile = [frame.point(u, pocket.v_min, shoulder), frame.point(u, pocket.v_min, far_face),
                       frame.point(u + amount, pocket.v_min, far_face)]
            extrusion = Vector.scale(frame.v, pocket.height)
            ensure_fit!(frame, [], profile + profile.map { |point| Vector.add(point, extrusion) }, nil)
            BaseJoint.prism(:host, :cut, profile, extrusion)
          end
          [0.25, 0.75].each do |division|
            middle = tongue.u_min + tongue.width * division
            profile = frame.world(BaseJoint.rectangle(middle - kerf / 2, middle + kerf / 2, tongue.v_min, tongue.v_max), depth: depth)
            cuts << BaseJoint.prism(:guest, :cut, profile, frame.inward(-length))
          end
          cuts
        end

        def chamfer(frame, tongue, depth, size)
          unless size < [depth, tongue.width / 2, tongue.height / 2].min - BaseJoint::EPSILON
            raise ArgumentError, 'Chamfer melampaui tebal, tinggi, atau kedalaman lidah.'
          end

          u_cuts = [[tongue.u_min, size], [tongue.u_max, -size]].map do |edge, inset|
            profile = [frame.point(edge, tongue.v_min, depth - size), frame.point(edge, tongue.v_min, depth),
                       frame.point(edge + inset, tongue.v_min, depth)]
            BaseJoint.prism(:guest, :cut, profile, Vector.scale(frame.v, tongue.height))
          end
          v_cuts = [[tongue.v_min, size], [tongue.v_max, -size]].map do |edge, inset|
            profile = [frame.point(tongue.u_min, edge, depth - size), frame.point(tongue.u_min, edge, depth),
                       frame.point(tongue.u_min, edge + inset, depth)]
            BaseJoint.prism(:guest, :cut, profile, Vector.scale(frame.u, tongue.width))
          end
          u_cuts + v_cuts
        end

        def ensure_fit!(frame, tongue, pocket, pocket_depth)
          unless tongue.all? { |point| BaseJoint.within?(frame.guest, point) && BaseJoint.within?(frame.host, point) }
            raise ArgumentError, 'Profil lidah keluar dari bidang temu host dan guest.'
          end
          unless pocket.all? { |point| BaseJoint.within?(frame.host, point) }
            raise ArgumentError, 'Profil mortise dan clearance keluar dari permukaan host.'
          end
          if pocket_depth && pocket_depth >= frame.host_depth - BaseJoint::EPSILON
            raise ArgumentError, 'Kedalaman dan allowance lem menembus host. Kurangi kedalaman untuk mortise blind.'
          end
        end

        def structural_measurements(frame, pocket, width, pocket_depth)
          tangent = frame.host.axes.reject { |axis| Vector.dot(axis, frame.outward).abs > 0.99 }
          cheek_axis = tangent.max_by { |axis| Vector.dot(axis, frame.u).abs }
          grain_axis, grain_size = frame.host.axes.zip(frame.host.half_sizes).max_by(&:last)
          grain_margin = margin(frame.host, pocket, grain_axis) if tangent.include?(grain_axis) &&
                                                                   frame.host.half_sizes.count(grain_size) == 1
          guest_width = frame.guest_bounds[0][1] - frame.guest_bounds[0][0]
          { tenon_ratio: width / guest_width, cheek_mm: margin(frame.host, pocket, cheek_axis),
            grain_end_mm: grain_margin, blind_back_mm: pocket_depth && BaseJoint.mm(frame.host_depth - pocket_depth),
            rail_span_mm: BaseJoint.mm(frame.guest_bounds[1][1] - frame.guest_bounds[1][0]) }
        end

        def margin(box, profile, axis)
          used = profile.map { |point| Vector.dot(Vector.subtract(point, box.center), axis).abs }.max
          BaseJoint.mm(box.projection_radius(axis) - used)
        end
      end
    end
  end
end
