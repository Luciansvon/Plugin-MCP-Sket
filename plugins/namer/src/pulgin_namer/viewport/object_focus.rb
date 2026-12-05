# frozen_string_literal: true

# Camera framing and viewport overlay for Ghost Wireframe, Unnamed Highlighter, and Focus Callout.
module PulginNamer
  module Viewport
    module ObjectFocus
      module_function

      def focus(view, path)
        bounds = world_bounds(path)
        return false if bounds.empty?

        camera = view.camera
        center = bounds.center
        aspect = camera.aspect_ratio
        aspect = view.vpwidth.to_f / [view.vpheight, 1].max unless aspect.positive?
        aspect = [aspect, 0.01].max
        radius = [bounds.diagonal.to_f / 2.0, 0.1].max
        distance = if camera.perspective?
                     tangent = Math.tan(camera.fov * Math::PI / 360.0)
                     horizontal = camera.fov_is_height? ? tangent * aspect : tangent
                     vertical = camera.fov_is_height? ? tangent : tangent / aspect
                     radius * 1.18 / Math.sin(Math.atan([horizontal, vertical].min))
                   else
                     radius * 3.0
                   end
        camera.set(center.offset(camera.direction.reverse, distance), center, camera.up)
        camera.height = radius * 2.36 / [aspect, 1.0].min unless camera.perspective?
        view.camera = camera
        view.invalidate
        true
      end

      def world_bounds(path)
        leaf = Core::Inspector.path_leaf(path)
        local_bounds = Core::Inspector.local_bounds(leaf)
        bounds = Geom::BoundingBox.new
        return bounds unless local_bounds && !local_bounds.empty?

        transformation = Core::Inspector.path_transformation(path)
        8.times { |index| bounds.add(local_bounds.corner(index).transform(transformation)) }
        bounds
      end

      def text_options(bold: false, size_px: 14, color: 'white')
        opts = { font: 'Segoe UI', bold: bold, color: color }
        scale = UI.respond_to?(:scale_factor) ? UI.scale_factor.to_f : 1.0
        scale = 1.0 if scale <= 0.0
        if Sketchup.respond_to?(:version) && Sketchup.version.to_i >= 25
          opts[:pixel_size] = [(size_px * scale).round, 11].max
        else
          opts[:size] = [size_px.round, 9].max
        end
        opts
      end

      def safe_text_bounds(view, text, options = {})
        bounds_opts = options.reject { |k, _| k == :color }
        tb = view.text_bounds(Geom::Point3d.new(0, 0, 0), text.to_s, bounds_opts)
        [tb.width.ceil, tb.height.ceil]
      rescue StandardError
        [text.to_s.length * 7, 16]
      end

      def draw_line(view, x, y, text, width, options = {})
        point = Geom::Point3d.new(x.round, y.round, 0)
        visible = text.to_s.gsub(/[[:cntrl:]]/, ' ')
        while !visible.empty? && safe_text_bounds(view, visible, options).first > width
          visible = "#{visible.delete_suffix('...')[0...-1]}..."
          return if visible == '...'
        end
        view.draw_text(point, visible, options)
      end
    end

    if defined?(Sketchup::Overlay)
      class EcosystemOverlay < Sketchup::Overlay
        ID = 'com.shint.pulgin_namer.overlay'.freeze
        LEGACY_FOCUS_ID = 'com.shint.pulgin_namer.focus'.freeze
        MAX_EDGES_PER_ENTITY = 2500

        attr_accessor :focus_path, :hover_path, :hover_anchor, :hover_card_enabled, :viewport_context, :highlight_unnamed, :thickness_heatmap, :ghost_paths

        HEATMAP_BANDS = [
          [7.0, '<= 6mm', [34, 197, 94]],
          [10.5, '9mm', [20, 184, 166]],
          [13.5, '12mm', [234, 179, 8]],
          [16.5, '15mm', [249, 115, 22]],
          [20.5, '18mm', [37, 99, 235]],
          [Float::INFINITY, '>= 21mm', [147, 51, 234]]
        ].freeze

        def initialize
          super(ID, 'Sket Namer Overlay')
          @focus_path = nil
          @hover_path = nil
          @hover_anchor = nil
          @hover_card_enabled = true
          @viewport_context = nil
          @highlight_unnamed = false
          @thickness_heatmap = false
          @ghost_paths = []
          @unnamed_paths = []
          @heatmap_entries = []
          @edge_cache = {}
        end

        def active?
          Core::Inspector.path_valid?(@focus_path) ||
            (@hover_card_enabled && Core::Inspector.path_valid?(@hover_path)) ||
            @highlight_unnamed || @thickness_heatmap || !@ghost_paths.empty?
        end

        def invalidate_cache
          @edge_cache.clear
          @unnamed_paths = []
          @heatmap_entries = []
        end

        def refresh_model_data(model)
          invalidate_cache
          if model && model.valid?
            @ghost_paths = Core::VisibilityManager.collect_ghost_paths(model)
            @unnamed_paths = @highlight_unnamed ? collect_unnamed_paths(model) : []
            @heatmap_entries = @thickness_heatmap ? collect_heatmap_entries(model) : []
          else
            @ghost_paths = []
            @unnamed_paths = []
            @heatmap_entries = []
          end
          self.enabled = active?
        end

        def getExtents
          bounds = Geom::BoundingBox.new
          if Core::Inspector.path_valid?(@focus_path)
            fb = ObjectFocus.world_bounds(@focus_path)
            bounds.add(fb.min, fb.max) unless fb.empty?
          end
          if @hover_card_enabled && Core::Inspector.path_valid?(@hover_path)
            hvb = ObjectFocus.world_bounds(@hover_path)
            bounds.add(hvb.min, hvb.max) unless hvb.empty?
          end
          @ghost_paths.each do |path|
            next unless Core::Inspector.path_valid?(path)

            gb = ObjectFocus.world_bounds(path)
            bounds.add(gb.min, gb.max) unless gb.empty?
          end
          @unnamed_paths.each do |path|
            next unless Core::Inspector.path_valid?(path)

            ub = ObjectFocus.world_bounds(path)
            bounds.add(ub.min, ub.max) unless ub.empty?
          end
          @heatmap_entries.each do |entry|
            path = entry[:path]
            next unless Core::Inspector.path_valid?(path)

            hb = ObjectFocus.world_bounds(path)
            bounds.add(hb.min, hb.max) unless hb.empty?
          end
          bounds
        end

        def draw(view)
          draw_thickness_heatmap(view) if @thickness_heatmap
          draw_ghost_wireframes(view)
          draw_unnamed_highlights(view) if @highlight_unnamed
          draw_active_callout(view)
        end

        private

        def draw_ghost_wireframes(view)
          return if @ghost_paths.empty?

          view.line_width = 1
          view.line_stipple = ''
          view.drawing_color = Sketchup::Color.new(40, 130, 240, 145)

          @ghost_paths.each do |path|
            next unless Core::Inspector.path_valid?(path)

            pts = cached_wireframe_points(path)
            view.draw(GL_LINES, pts) unless pts.empty?
          end
        end

        def draw_unnamed_highlights(view)
          return if @unnamed_paths.empty?

          view.line_width = 2
          view.line_stipple = ''
          view.drawing_color = Sketchup::Color.new(215, 48, 66, 200)

          @unnamed_paths.each do |path|
            next unless Core::Inspector.path_valid?(path)

            pts = box_edge_points(Core::Inspector.path_leaf(path), Core::Inspector.path_transformation(path))
            view.draw(GL_LINES, pts) unless pts.empty?
          end
        end

        def draw_active_callout(view)
          target_path = nil
          point_3d = nil
          if Core::Inspector.path_valid?(@focus_path)
            target_path = @focus_path
          elsif @hover_card_enabled && Core::Inspector.path_valid?(@hover_path)
            target_path = @hover_path
            point_3d = @hover_anchor
          end
          return hide_native_callout unless target_path

          bounds = ObjectFocus.world_bounds(target_path)
          return hide_native_callout if bounds.empty?

          anchor_3d = point_3d || bounds.center
          facing = view.camera.eye.vector_to(anchor_3d).dot(view.camera.direction)
          return hide_native_callout unless facing.positive?

          anchor = view.screen_coords(anchor_3d)
          return hide_native_callout unless anchor.x.between?(0, view.vpwidth) && anchor.y.between?(0, view.vpheight)

          leaf = Core::Inspector.path_leaf(target_path)
          nodes = target_path.respond_to?(:to_a) ? target_path.to_a : Array(target_path)
          parent_names = nodes[0...-1].map { |n| Core::Inspector.display_name(n) }
          info = Core::Inspector.inspect_entity(leaf, instance_path: target_path, context_names: parent_names)
          return hide_native_callout unless info

          title = info[:locked] ? "#{info[:name]} [Terkunci]" : info[:name]
          title = title.gsub(/[[:cntrl:]]/, ' ')[0, 40]
          dims = [info[:width], info[:depth], info[:height]].join(' x ')
          dims = "#{dims}  |  #{info[:material]}" if info[:material]

          extra = if info[:non_uniform_scale]
                    { text: 'Peringatan: Skala sumbu tidak seragam', warning: true }
                  elsif info[:unnamed]
                    { text: 'Belum diberi nama (buka Sket Namer untuk menamai)', warning: true }
                  elsif !info[:context].empty?
                    { text: "Jalur: #{info[:context]}", warning: false }
                  elsif info[:layer_name] && !info[:layer_name].empty? && info[:layer_name] != 'Layer0' && info[:layer_name] != 'Untagged'
                    { text: "Tag: #{info[:layer_name]}", warning: false }
                  end

          draw_label(view, anchor, title, dims, extra)
        end

        def hide_native_callout
          NativeCalloutWindow.hide if defined?(NativeCalloutWindow)
          nil
        end

        def draw_label(view, anchor, title, dimensions, extra = nil)
          lines = [
            { text: title, bold: true, size_px: 15, rgb: [255, 255, 255], color: 'white' },
            { text: dimensions, bold: false, size_px: 13, rgb: [218, 232, 252], color: Sketchup::Color.new(212, 228, 250) }
          ]
          if extra && !extra[:text].to_s.empty?
            lines << {
              text: extra[:text],
              bold: false,
              size_px: 12,
              rgb: extra[:warning] ? [255, 218, 112] : [178, 208, 242],
              color: extra[:warning] ? Sketchup::Color.new(255, 218, 112) : Sketchup::Color.new(176, 206, 240)
            }
          end

          if draw_native_label(view, anchor, lines)
            return
          end

          hide_native_callout

          max_tw = 0
          line_heights = lines.map do |line|
            opts = ObjectFocus.text_options(bold: line[:bold], size_px: line[:size_px], color: line[:color])
            tw, th = ObjectFocus.safe_text_bounds(view, line[:text], opts)
            max_tw = tw if tw > max_tw
            [th + 5, line[:size_px] + 6, 18].max
          end

          pad_x = 14
          pad_y = 10
          desired_w = [max_tw + (pad_x * 2), 216].max
          width = [desired_w, 380, view.vpwidth - 16].min.round
          height = ((pad_y * 2) + line_heights.sum).round
          return if width < 80 || view.vpheight < height + 16

          x, y, edge, ax, ay, mid_y = compute_callout_box(view, anchor, width, height)
          draw_callout_leader(view, ax, ay, edge, mid_y)

          view.drawing_color = Sketchup::Color.new(12, 28, 54, 248)
          view.draw2d(GL_QUADS, [[x, y, 0], [x + width, y, 0], [x + width, y + height, 0], [x, y + height, 0]])
          view.line_width = 1
          view.drawing_color = Sketchup::Color.new(72, 148, 252, 235)
          view.draw2d(
            GL_LINE_LOOP,
            [[x, y, 0], [x + width, y, 0], [x + width, y + height, 0], [x, y + height, 0]]
          )

          text_width = width - (pad_x * 2)
          cursor_y = y + pad_y
          lines.each_with_index do |line, idx|
            opts = ObjectFocus.text_options(bold: line[:bold], size_px: line[:size_px], color: line[:color])
            ObjectFocus.draw_line(view, x + pad_x, cursor_y, line[:text], text_width, opts)
            cursor_y += line_heights[idx]
          end
        end

        def draw_native_label(view, anchor, lines)
          return false unless defined?(NativeCalloutWindow) && NativeCalloutWindow.available? && @viewport_context

          vp_hwnd = @viewport_context[:viewport_hwnd]
          root_hwnd = @viewport_context[:root_hwnd]
          div = @viewport_context[:dpi_div].to_f
          div = 1.0 if div <= 0.0

          max_phys_w = ((view.vpwidth - 16) * div).round
          dims_px = NativeCalloutWindow.prepare_card(owner_hwnd: root_hwnd, lines: lines, max_phys_w: max_phys_w)
          return false unless dims_px

          width = (dims_px[0] / div).round
          height = (dims_px[1] / div).round
          return false if width < 60 || view.vpheight < height + 16

          x, y, edge, ax, ay, mid_y = compute_callout_box(view, anchor, width, height)
          screen_pt = NativeCalloutWindow.client_to_screen(vp_hwnd, (x * div).round, (y * div).round)
          return false unless screen_pt

          draw_callout_leader(view, ax, ay, edge, mid_y)
          NativeCalloutWindow.show_at(screen_pt[0], screen_pt[1], dims_px[0], dims_px[1])
          true
        rescue StandardError
          false
        end

        def compute_callout_box(view, anchor, width, height)
          ax = anchor.x.round
          ay = anchor.y.round
          right_side = ax <= view.vpwidth / 2.0
          preferred_x = right_side ? ax + 30 : ax - width - 30
          x = preferred_x.clamp(8, view.vpwidth - width - 8).round
          y = (ay - height - 22).clamp(8, view.vpheight - height - 8).round
          edge = right_side ? x : x + width
          mid_y = (y + (height * 0.55)).round
          [x, y, edge, ax, ay, mid_y]
        end

        def draw_callout_leader(view, ax, ay, edge, mid_y)
          view.line_width = 2
          view.line_stipple = ''
          view.drawing_color = Sketchup::Color.new(72, 148, 252)
          view.draw2d(GL_LINES, [[ax, ay, 0], [edge, mid_y, 0]])
          r = 3
          view.draw2d(
            GL_QUADS,
            [[ax - r, ay - r, 0], [ax + r, ay - r, 0], [ax + r, ay + r, 0], [ax - r, ay + r, 0]]
          )
        end

        def cached_wireframe_points(path)
          leaf = Core::Inspector.path_leaf(path)
          tr = Core::Inspector.path_transformation(path)
          return [] unless leaf

          key = [leaf.entityID, tr.to_a]
          return @edge_cache[key] if @edge_cache.key?(key)

          pts = []
          collect_nested_wireframe_points(leaf, tr, pts, MAX_EDGES_PER_ENTITY, {})
          pts = box_edge_points(leaf, tr) if pts.empty?
          @edge_cache[key] = pts
          pts
        end

        def collect_nested_wireframe_points(entity, tr, pts, max_edges, visited_defs)
          defn = entity.respond_to?(:definition) ? entity.definition : nil
          return unless defn

          edges = defn.entities.grep(Sketchup::Edge)
          if (pts.length / 2) + edges.length <= max_edges
            edges.each do |edge|
              pts << edge.start.position.transform(tr)
              pts << edge.end.position.transform(tr)
            end
          elsif !edges.empty?
            pts.concat(box_edge_points(entity, tr))
          end

          return if visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          defn.entities.each do |child|
            next unless child && child.valid? && Core::Inspector.container_entity?(child)
            next unless child.visible?

            child_tr = child.respond_to?(:transformation) ? (tr * child.transformation) : tr
            if (pts.length / 2) >= max_edges
              pts.concat(box_edge_points(child, child_tr))
            else
              collect_nested_wireframe_points(child, child_tr, pts, max_edges, visited_defs)
            end
          end
          visited_defs.delete(defn.entityID)
        end

        def box_edge_points(entity, tr)
          bb = Core::Inspector.local_bounds(entity)
          return [] unless bb && bb.valid? && !bb.empty?

          corners = (0..7).map { |i| bb.corner(i).transform(tr) }
          pairs = [
            [0, 1], [1, 3], [3, 2], [2, 0],
            [4, 5], [5, 7], [7, 6], [6, 4],
            [0, 4], [1, 5], [2, 6], [3, 7]
          ]
          pairs.flat_map { |a, b| [corners[a], corners[b]] }
        end

        def collect_unnamed_paths(model)
          out = []
          collect_unnamed_recursive(model.entities, [], out, {})
          out
        end

        def collect_unnamed_recursive(entities, chain, out, visited_defs)
          entities.each do |ent|
            next unless ent && ent.valid? && Core::Inspector.container_entity?(ent) && ent.visible?

            next_chain = chain + [ent]
            if ent.name.to_s.strip.empty?
              out << Core::Inspector.build_instance_path(next_chain)
            end
            defn = ent.respond_to?(:definition) ? ent.definition : nil
            next unless defn && !visited_defs[defn.entityID]

            visited_defs[defn.entityID] = true
            collect_unnamed_recursive(defn.entities, next_chain, out, visited_defs)
            visited_defs.delete(defn.entityID)
          end
        end

        def draw_thickness_heatmap(view)
          return if @heatmap_entries.empty?

          @heatmap_entries.each do |entry|
            path = entry[:path]
            next unless Core::Inspector.path_valid?(path)

            leaf = Core::Inspector.path_leaf(path)
            tr = Core::Inspector.path_transformation(path)
            r, g, b = entry[:rgb]
            quads = box_quad_points(leaf, tr)
            next if quads.empty?

            view.drawing_color = Sketchup::Color.new(r, g, b, 118)
            view.draw(GL_QUADS, quads)
            view.line_width = 1
            view.line_stipple = ''
            view.drawing_color = Sketchup::Color.new(r, g, b, 235)
            view.draw(GL_LINES, box_edge_points(leaf, tr))
          end

          draw_heatmap_legend(view)
        end

        def draw_heatmap_legend(view)
          return if view.vpwidth < 220 || view.vpheight < 180

          pad = 10
          row_h = 16
          width = 122
          height = (pad * 2) + (HEATMAP_BANDS.length * row_h) + 18
          x = 12
          y = view.vpheight - height - 14

          view.drawing_color = Sketchup::Color.new(11, 31, 58, 224)
          view.draw2d(GL_QUADS, [[x, y, 0], [x + width, y, 0], [x + width, y + height, 0], [x, y + height, 0]])
          view.line_width = 1
          view.drawing_color = Sketchup::Color.new(53, 129, 241, 180)
          view.draw2d(GL_LINE_LOOP, [[x, y, 0], [x + width, y, 0], [x + width, y + height, 0], [x, y + height, 0]])

          title_opts = ObjectFocus.text_options(bold: true, size_px: 13, color: 'white')
          row_opts = ObjectFocus.text_options(bold: false, size_px: 12, color: Sketchup::Color.new(226, 236, 250))
          view.draw_text(Geom::Point3d.new((x + pad).round, (y + 6).round, 0), 'Tebal Papan', title_opts)
          HEATMAP_BANDS.each_with_index do |(_limit, label, (r, g, b)), idx|
            ry = (y + 26 + (idx * row_h)).round
            view.drawing_color = Sketchup::Color.new(r, g, b, 255)
            view.draw2d(GL_QUADS, [[(x + pad).round, ry + 2, 0], [(x + pad + 11).round, ry + 2, 0], [(x + pad + 11).round, ry + 13, 0], [(x + pad).round, ry + 13, 0]])
            view.draw_text(Geom::Point3d.new((x + pad + 17).round, ry, 0), label, row_opts)
          end
        end

        def box_quad_points(entity, tr)
          bb = Core::Inspector.local_bounds(entity)
          return [] unless bb && bb.valid? && !bb.empty?

          c = (0..7).map { |i| bb.corner(i).transform(tr) }
          faces = [
            [0, 1, 3, 2], [4, 5, 7, 6],
            [0, 1, 5, 4], [2, 3, 7, 6],
            [0, 2, 6, 4], [1, 3, 7, 5]
          ]
          faces.flat_map { |idx| idx.map { |i| c[i] } }
        end

        def collect_heatmap_entries(model)
          out = []
          collect_heatmap_recursive(model.entities, [], Geom::Transformation.new, out, {})
          out
        end

        def collect_heatmap_recursive(entities, chain, parent_tr, out, visited_defs)
          entities.each do |ent|
            next unless ent && ent.valid? && Core::Inspector.container_entity?(ent) && ent.visible?
            next if ent.respond_to?(:layer) && ent.layer && ent.layer.respond_to?(:visible?) && !ent.layer.visible?

            next_chain = chain + [ent]
            world_tr = ent.respond_to?(:transformation) ? (parent_tr * ent.transformation) : parent_tr
            defn = ent.respond_to?(:definition) ? ent.definition : nil
            if defn && defn.entities.any? { |c| c.is_a?(Sketchup::Face) }
              info = Core::Inspector.inspect_entity(ent, world_tr: world_tr)
              dims = [info[:width_mm], info[:depth_mm], info[:height_mm]].map(&:to_f)
              min_mm = dims.min
              max_mm = dims.max
              if min_mm.positive? && min_mm <= 50.0 && max_mm >= min_mm * 2.5
                _limit, _label, rgb = HEATMAP_BANDS.find { |limit, _lbl, _rgb| min_mm <= limit }
                out << { path: Core::Inspector.build_instance_path(next_chain), thickness_mm: min_mm, rgb: rgb }
              end
            end

            next unless defn && !visited_defs[defn.entityID]

            visited_defs[defn.entityID] = true
            collect_heatmap_recursive(defn.entities, next_chain, world_tr, out, visited_defs)
            visited_defs.delete(defn.entityID)
          end
        end
      end
    end
  end
end
