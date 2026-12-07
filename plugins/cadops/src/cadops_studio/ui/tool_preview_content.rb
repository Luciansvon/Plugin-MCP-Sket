# frozen_string_literal: true

module Bima
  module CadOps
    # Diagrams describe an operation on an illustrative shape. The inputs and
    # readiness text come from the current Ribbon state.
    module ToolPreviewContent
      module_function

      def build(state)
        case state['active_tab']
        when 'create' then create(state['create'] || {})
        when 'deform' then deform(state['deform'] || {})
        when 'boolean' then boolean(state['boolean'] || {}, state['selection_count'])
        when 'tools' then tools(state['tools'] || {}, state['inspection'] || {})
        end
      end

      def create(settings)
        case settings['mode']
        when 'thicken'
          thicken(settings)
        when 'loft'
          loft(settings)
        else
          shell(settings)
        end
      end

      def shell(settings)
        thickness = number(settings['thickness_mm'], 5)
        face = settings.fetch('open_face', 'top')
        detail = face == 'none' ? 'Closed' : "#{face.capitalize} open"
        inset = (0.06 + thickness * 0.006).clamp(0.07, 0.18)

        # In the schematic section the front and back openings sit on
        # opposite sides of the stock profile.
        section_face = { 'front' => 'right', 'back' => 'left' }.fetch(face, face)
        turns = %w[top right bottom left].index(section_face)
        if turns
          mouth_left = 0.22 + inset
          mouth_right = 0.78 - inset
          section = [[mouth_left, 0.13], [0.22, 0.13], [0.22, 0.87], [0.78, 0.87],
                     [0.78, 0.13], [mouth_right, 0.13], [mouth_right, 0.87 - inset],
                     [mouth_left, 0.87 - inset], [mouth_left, 0.13]]
          turns.times { section = section.map { |x, y| [1 - y, x] } }
          paths = [[:result, section]]
        else
          paths = [box(:result, 0.22, 0.13, 0.78, 0.87),
                   box(:source, 0.22 + inset, 0.13 + inset, 0.78 - inset, 0.87 - inset)]
        end

        preview('Shell', "#{display(thickness)} mm · #{detail}", paths)
      end

      def thicken(settings)
        thickness = number(settings['thicken_mm'], 18)
        direction = settings.fetch('direction', 'out')
        gap = (0.12 + thickness * 0.009).clamp(0.13, 0.28)
        upper = { 'out' => gap, 'center' => gap / 2.0, 'in' => 0.0 }.fetch(direction, gap)
        lower = gap - upper

        midsurface = (0..10).map do |index|
          t = index / 10.0
          [0.17 + t * 0.66, 0.67 - 0.26 * Math.sin(t * Math::PI)]
        end
        top = midsurface.map { |x, y| [x, y - upper] }
        bottom = midsurface.reverse.map { |x, y| [x, y + lower] }

        preview('Thicken', "#{display(thickness)} mm · #{direction.capitalize}",
                [[:axis, midsurface], [:result, closed(top + bottom)]])
      end

      def loft(settings)
        segments = number(settings['loft_segments'], 6).to_i
        caps = settings.fetch('closed_caps', true)
        top = ellipse(0.5, 0.23, 0.13, 0.10)
        bottom = ellipse(0.5, 0.73, 0.27, 0.14)
        outline = [[:result, [[0.37, 0.23], [0.23, 0.73]]], [:result, [[0.63, 0.23], [0.77, 0.73]]]]
        sections = caps ? [[:result, top], [:result, bottom]] : [[:axis, top], [:axis, bottom]]

        preview('Loft', "#{segments} seg · #{caps ? 'Capped' : 'Open ends'}", sections + outline)
      end

      def deform(settings)
        mode = settings.fetch('mode', 'taper')
        axis = settings.fetch('axis', 'Z')
        amount = number(settings['amount'], 8)
        stretch = number(settings['stretch_mm'], 20)
        bend = (amount / 90.0).clamp(-1.0, 1.0) * 0.23
        taper = 0.19 - (amount / 45.0).clamp(-1.0, 1.0) * 0.08
        delta = (stretch / 100.0).clamp(-1.0, 1.0) * 0.11
        left, right, top, bottom = 0.31, 0.69, 0.20, 0.80

        paths = [box(:source, left, top, right, bottom)]
        case mode
        when 'bend'
          levels = (0..8).map do |index|
            t = index / 8.0
            [bend * t**2, bottom - t * (bottom - top)]
          end
          left_edge = levels.map { |shift, y| [left + shift, y] }
          right_edge = levels.reverse.map { |shift, y| [right + shift, y] }
          paths << [:result, closed(left_edge + right_edge)]
        when 'shear'
          shift = (amount / 45.0).clamp(-1.0, 1.0) * 0.23
          paths << [:result, closed([[left + shift, top], [right + shift, top], [right, bottom], [left, bottom]])]
        when 'twist'
          paths.concat(twist_paths(amount))
        when 'stretch'
          paths << box(:result, left, top - delta, right, bottom + delta)
          paths << [:axis, [[0.24, 0.5], [0.76, 0.5]]]
        else
          paths << [:result, closed([[0.5 - taper, top], [0.5 + taper, top], [right, bottom], [left, bottom]])]
        end

        value = mode == 'stretch' ? "#{display(stretch)} mm" : "#{display(amount)}°"
        preview(mode.capitalize, "#{axis} · #{value}", paths)
      end

      def twist_paths(amount)
        angle = (amount / 45.0).clamp(-1.0, 1.0)
        rise = angle * 0.11
        inset = angle.abs * 0.06
        top_left = [0.31 + inset, 0.20 + rise]
        top_right = [0.69 - inset, 0.20 - rise]
        bottom_left = [0.31, 0.80]
        bottom_right = [0.69, 0.80]

        [[:result, closed([top_left, top_right, bottom_right, bottom_left])],
         [:axis, [top_left, [0.5 + rise, 0.48], bottom_right]]]
      end

      def boolean(settings, selection_count)
        operation = settings.fetch('operation', 'subtract')
        return slice(settings, selection_count) if operation == 'slice'

        a = box(:source, 0.15, 0.18, 0.64, 0.83)
        b = box(:source, 0.46, 0.34, 0.85, 0.68)
        overlap = box(:result, 0.46, 0.34, 0.64, 0.68)
        result = case operation
                 when 'union'
                   [[:result, closed([[0.15, 0.18], [0.64, 0.18], [0.64, 0.34], [0.85, 0.34],
                                      [0.85, 0.68], [0.64, 0.68], [0.64, 0.83], [0.15, 0.83]])]]
                 when 'intersect'
                   [overlap]
                 when 'split'
                   [box(:result, 0.15, 0.18, 0.64, 0.83),
                    [:result, [[0.64, 0.34], [0.46, 0.34], [0.46, 0.68], [0.64, 0.68]]]]
                 else
                   [[:result, closed([[0.15, 0.18], [0.64, 0.18], [0.64, 0.34], [0.46, 0.34],
                                      [0.46, 0.68], [0.64, 0.68], [0.64, 0.83], [0.15, 0.83]])]]
                 end

        preview(operation.capitalize, pair_status(settings), [a, b] + result,
                [['A', 0.29, 0.48], ['B', 0.75, 0.48]])
      end

      def pair_status(settings)
        return settings['keep_cutter'] ? 'A + B · Keep cutter' : 'A + B selected' if settings['ready']
        return 'Pick B · Cutter' if settings['target_name'] && !settings['cutter_name']
        return 'Pick A · Target' if settings['cutter_name'] && !settings['target_name']

        'Pick A and B'
      end

      def slice(settings, selection_count)
        axis = settings.fetch('slice_axis', 'X')
        position = number(settings['slice_pos'], 50).clamp(2.0, 98.0)
        keep = settings.fetch('slice_keep', 'both')
        left, top, right, bottom = 0.18, 0.24, 0.82, 0.76
        cut = left + (right - left) * position / 100.0
        paths = [box(:source, left, top, right, bottom),
                 [:axis, [[cut, 0.13], [cut, 0.87]]]]
        paths << box(:result, left, top, cut, bottom) unless keep == 'positive'
        paths << box(:result, cut, top, right, bottom) unless keep == 'negative'

        # In this section, X runs across the diagram. For Y/Z sections the
        # selected axis runs upward, with increasing percentages toward the top.
        if axis != 'X'
          paths = paths.map { |role, points| [role, points.map { |x, y| [y, 1 - x] }] }
        end

        suffix = if selection_count.to_i != 1
                   ' · Pick target'
                 elsif keep == 'negative'
                   ' · Keep −'
                 elsif keep == 'positive'
                   ' · Keep +'
                 else
                   ' · Keep both'
                 end
        preview('Slice', "#{axis} · #{display(position)}%#{suffix}", paths)
      end

      def tools(settings, inspection)
        mesh = inspection['mesh'] || {}
        case settings['action']
        when 'mirror'
          mirror(settings, inspection)
        when 'clean'
          candidates = mesh['stray_edges'].to_i
          candidates += mesh['coplanar_redundant_edges'].to_i if settings.fetch('remove_coplanar', true)
          detail = mesh.key?('stray_edges') ? "#{candidates} candidate edges" : 'Pick one object'
          preview('Clean', detail, [box(:result, 0.25, 0.21, 0.75, 0.79),
                                    [:source, [[0.09, 0.64], [0.20, 0.53]]],
                                    [:source, [[0.80, 0.48], [0.92, 0.36]]]])
        when 'lock_bom'
          metadata = inspection['metadata'] || {}
          detail = if metadata['raw_stock_locked']
                     'Stock locked'
                   elsif inspection['target']
                     'Lock stock dimensions'
                   else
                     'Pick one object'
                   end
          preview('Lock BOM', detail,
                  [box(:source, 0.20, 0.19, 0.80, 0.79),
                   [:result, [[0.43, 0.50], [0.43, 0.40], [0.46, 0.35], [0.54, 0.35], [0.57, 0.40], [0.57, 0.50]]],
                   box(:result, 0.39, 0.50, 0.61, 0.67)])
        else
          detail = mesh.key?('open_boundary_edges') ? "#{mesh['open_boundary_edges']} boundary edges" : 'Pick one object'
          preview('Close Hole', detail,
                  [box(:source, 0.21, 0.16, 0.79, 0.84),
                   box(:result, 0.38, 0.32, 0.62, 0.68),
                   [:result, [[0.38, 0.57], [0.56, 0.32]]],
                   [:result, [[0.44, 0.68], [0.62, 0.43]]]])
        end
      end

      def mirror(settings, inspection)
        axis = settings.fetch('mirror_axis', 'X')
        source = closed([[0.16, 0.23], [0.34, 0.23], [0.34, 0.56], [0.42, 0.56], [0.42, 0.78], [0.16, 0.78]])
        reflected = source.map { |x, y| [1 - x, y] }
        mode = settings.fetch('mirror_copy', true) ? 'Keep original' : 'In place'
        detail = inspection['target'] ? "#{axis} · #{mode}" : "#{axis} · Pick object"

        preview('Mirror', detail,
                [[:source, source], [:axis, [[0.5, 0.13], [0.5, 0.87]]], [:result, reflected]])
      end

      def preview(title, detail, paths, labels = [])
        { title: title, detail: detail, paths: paths, labels: labels }
      end

      def box(role, left, top, right, bottom)
        [role, closed([[left, top], [right, top], [right, bottom], [left, bottom]])]
      end

      def closed(points)
        points + [points.first]
      end

      def ellipse(cx, cy, rx, ry)
        (0..16).map do |index|
          angle = Math::PI * index / 8.0
          [cx + rx * Math.cos(angle), cy + ry * Math.sin(angle)]
        end
      end

      def number(value, fallback)
        numeric = Float(value, exception: false)
        numeric&.finite? ? numeric : fallback
      end

      def display(value)
        format('%.4g', value)
      end
    end
  end
end
