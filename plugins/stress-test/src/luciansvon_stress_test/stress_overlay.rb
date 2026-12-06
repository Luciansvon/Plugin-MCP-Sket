# frozen_string_literal: true

module Luciansvon
  module StressTest
    module StressOverlay
      INCH_TO_MM = 25.4 unless const_defined?(:INCH_TO_MM, false)
      DEFAULT_BINS = 24 unless const_defined?(:DEFAULT_BINS, false)

      PALETTE_STOPS = [
        [29, 78, 216],   # #1d4ed8 (Rendah / Aman)
        [6, 182, 212],   # #06b6d4
        [34, 197, 94],   # #22c55e
        [234, 179, 8],   # #eab308
        [220, 38, 38]    # #dc2626 (Tinggi / Kritis)
      ].freeze unless const_defined?(:PALETTE_STOPS, false)

      METRIC_KEYS = %w[von_mises_mpa displacement_mm safety_factor].freeze unless const_defined?(:METRIC_KEYS, false)
      SCALE_MODES = %w[undeformed true auto].freeze unless const_defined?(:SCALE_MODES, false)

      OverlayBase = defined?(Sketchup::Overlay) ? Sketchup::Overlay : Object unless const_defined?(:OverlayBase, false)

      class ContourOverlay < OverlayBase
        def initialize
          return if OverlayBase == Object

          begin
            super('luciansvon.stress_test.contour', 'StressTest — Kontur 3D')
          rescue ArgumentError
            begin
              super()
            rescue StandardError
              nil
            end
          end
        end

        def getExtents
          StressOverlay.current_extents
        end

        def draw(view)
          StressOverlay.draw_on_view(view)
        end
      end

      module_function

      def color_for_ratio(ratio, invert: false, alpha: 228)
        clamped = [[ratio.to_f, 0.0].max, 1.0].min
        t = invert ? (1.0 - clamped) : clamped

        seg_count = PALETTE_STOPS.length - 1
        scaled = t * seg_count
        idx = [scaled.floor, seg_count - 1].min
        frac = scaled - idx

        c0 = PALETTE_STOPS[idx]
        c1 = PALETTE_STOPS[idx + 1]
        r = (c0[0] + (c1[0] - c0[0]) * frac).round
        g = (c0[1] + (c1[1] - c0[1]) * frac).round
        b = (c0[2] + (c1[2] - c0[2]) * frac).round
        Sketchup::Color.new(r, g, b, alpha)
      end

      def interpolated_points(vertices_mm, displacements_mm, load_factor: 1.0, scale: 1.0)
        eff = load_factor.to_f * scale.to_f
        vertices_mm.each_with_index.map do |v, idx|
          u = displacements_mm[idx] || [0.0, 0.0, 0.0]
          Geom::Point3d.new(
            (v[0].to_f + u[0].to_f * eff) / INCH_TO_MM,
            (v[1].to_f + u[1].to_f * eff) / INCH_TO_MM,
            (v[2].to_f + u[2].to_f * eff) / INCH_TO_MM
          )
        end
      end

      def bin_triangles(scalars, min_val:, max_val:, bins: DEFAULT_BINS, invert: false)
        return [] if scalars.nil? || scalars.empty?

        bin_count = [[bins.to_i, 2].max, 64].min
        span = max_val.to_f - min_val.to_f
        buckets = Array.new(bin_count) { [] }

        scalars.each_with_index do |val, tri_idx|
          ratio = span.abs < 1e-12 ? 0.0 : ((val.to_f - min_val.to_f) / span)
          clamped = [[ratio, 0.0].max, 1.0].min
          b_idx = [(clamped * bin_count).floor, bin_count - 1].min
          buckets[b_idx] << tri_idx
        end

        buckets.each_with_index.filter_map do |indices, b_idx|
          next nil if indices.empty?

          ratio = bin_count > 1 ? (b_idx.to_f / (bin_count - 1)) : 0.0
          {
            bin: b_idx,
            color: color_for_ratio(ratio, invert: invert),
            triangle_indices: indices
          }
        end
      end

      def reset_defaults
        @metric = 'von_mises_mpa' unless defined?(@metric) && @metric
        @scale_mode = 'auto' unless defined?(@scale_mode) && @scale_mode
        @load_factor = 1.0 unless defined?(@load_factor) && !@load_factor.nil?
        @visible = false if @visible.nil?
        @playing = false if @playing.nil?
        @play_direction = 1 if @play_direction.nil?
      end

      def state_snapshot
        reset_defaults
        enabled_state = begin
                          @overlay && @overlay.respond_to?(:enabled?) ? !!@overlay.enabled? : nil
                        rescue StandardError
                          nil
                        end
        {
          visible: @visible && !@result.nil?,
          has_result: !@result.nil?,
          target_pid: @target_pid,
          metric: @metric,
          scale_mode: @scale_mode,
          effective_scale: effective_scale,
          load_factor: @load_factor.round(4),
          playing: @playing,
          overlay_attached: !@overlay.nil?,
          overlay_enabled: enabled_state,
          draw_calls: @draw_calls.to_i,
          last_frame_pts: @last_frame_pts.to_i,
          last_frame_wires: @last_frame_wires.to_i,
          last_error: @last_error
        }
      end

      def active_result
        @result
      end

      def set_result(model:, target_pid:, result:, visible: false)
        reset_defaults
        stop_playback(notify: false)
        @model = model
        @target_pid = target_pid
        @result = result
        @load_factor = 1.0
        @visible = visible ? true : false
        @frame_cache = {}
        @color_bins_cache = {}
        @static_geometry_cache = prepare_static_cache(result)
        ensure_overlay_attached(model)
        invalidate_view(model)
        state_snapshot
      end

      def set_options(metric: nil, visible: nil, scale_mode: nil, load_factor: nil)
        reset_defaults
        unless metric.nil?
          m = metric.to_s
          @metric = m if METRIC_KEYS.include?(m)
        end
        unless visible.nil?
          @visible = visible ? true : false
        end
        unless scale_mode.nil?
          sm = scale_mode.to_s
          @scale_mode = sm if SCALE_MODES.include?(sm)
        end
        unless load_factor.nil?
          @load_factor = [[load_factor.to_f, 0.0].max, 1.0].min
        end

        @frame_cache = {}
        sync_overlay_visibility
        invalidate_view(@model)
        state_snapshot
      end

      def start_playback(&on_tick)
        reset_defaults
        return state_snapshot if @result.nil?

        stop_playback(notify: false)
        @visible = true
        sync_overlay_visibility
        @playing = true
        @play_direction = @load_factor >= 0.99 ? -1 : 1
        @on_tick = on_tick

        if defined?(UI) && UI.respond_to?(:start_timer)
          @play_timer_id = UI.start_timer(0.04, true) do
            step_playback
          end
        end
        state_snapshot
      end

      def stop_playback(notify: true)
        reset_defaults
        if @play_timer_id && defined?(UI) && UI.respond_to?(:stop_timer)
          begin
            UI.stop_timer(@play_timer_id)
          rescue StandardError
            nil
          end
        end
        @play_timer_id = nil
        @playing = false
        @on_tick&.call(state_snapshot) if notify
        state_snapshot
      end

      def step_playback
        return stop_playback(notify: true) unless @playing && @result

        nxt = @load_factor + (@play_direction * 0.025)
        if nxt >= 1.0
          nxt = 1.0
          @play_direction = -1
        elsif nxt <= 0.0
          nxt = 0.0
          @play_direction = 1
        end
        @load_factor = nxt
        @frame_cache = {}
        invalidate_view(@model)
        @on_tick&.call(state_snapshot)
      rescue StandardError
        stop_playback(notify: false)
      end

      def clear!(model = @model)
        stop_playback(notify: false)
        @result = nil
        @target_pid = nil
        @frame_cache = {}
        @color_bins_cache = {}
        @static_geometry_cache = nil
        sync_overlay_visibility
        invalidate_view(model || @model)
        state_snapshot
      end

      def handle_reload(model = nil)
        stop_playback(notify: false)
        @frame_cache = {}
        @overlay = nil
        @overlay_model = nil
        ensure_overlay_attached(model || @model) unless @result.nil?
        sync_overlay_visibility
        invalidate_view(model || @model)
      end

      def effective_scale
        reset_defaults
        base_scale = case @scale_mode
                     when 'undeformed'
                       0.0
                     when 'true'
                       1.0
                     else
                       (@result&.dig('summary', 'recommended_deformation_scale') || 1.0).to_f
                     end
        return 0.0 if base_scale <= 0.0

        max_disp = @result&.dig('summary', 'max_displacement_mm').to_f
        cap_scale = @result&.dig('fracture', 'recommended_visual_cap_scale')&.to_f
        min_sf = @result&.dig('summary', 'min_safety_factor').to_f
        if cap_scale && cap_scale.positive? && (base_scale * max_disp > 1e-6) && (min_sf < 1.0 || cap_scale < 1.0)
          [base_scale, cap_scale].min
        else
          base_scale
        end
      end

      def effective_visual_load_factor
        raw = @load_factor.to_f
        min_sf = @result&.dig('summary', 'min_safety_factor')
        crit_ratio = @result&.dig('fracture', 'critical_load_ratio')
        limit_r = crit_ratio ? crit_ratio.to_f : (min_sf ? min_sf.to_f : 1.0)
        if !min_sf.nil? && min_sf.to_f < 1.0 && limit_r.positive? && limit_r < 1.0
          [raw, limit_r].min
        else
          raw
        end
      end

      def current_extents
        return Geom::BoundingBox.new unless @visible && @result && @static_geometry_cache

        frame = build_or_cached_frame
        (frame && frame[:bounds]) || Geom::BoundingBox.new
      rescue StandardError
        Geom::BoundingBox.new
      end

      def draw_on_view(view)
        return unless @visible && @result && @static_geometry_cache

        @draw_calls = @draw_calls.to_i + 1
        frame = build_or_cached_frame
        return if frame.nil?

        @last_frame_pts = frame[:bins].sum { |b| b[:points].length }
        @last_frame_wires = frame[:wire_points].length
        frame[:bins].each do |bin_draw|
          pts = bin_draw[:points]
          next if pts.empty?

          view.drawing_color = bin_draw[:color]
          view.draw(GL_TRIANGLES, pts)
        end

        unless frame[:wire_points].empty?
          view.drawing_color = Sketchup::Color.new(15, 23, 42, 46)
          view.line_width = 1
          view.draw(GL_LINES, frame[:wire_points])
        end

        draw_marker(view, frame[:max_stress_pt], frame[:max_stress_label], Sketchup::Color.new(220, 38, 38, 255))
        draw_marker(view, frame[:max_disp_pt], frame[:max_disp_label], Sketchup::Color.new(29, 78, 216, 255))
      rescue StandardError => e
        @last_error = "draw_on_view: #{e.class}: #{e.message}"
        nil
      end

      def draw_marker(view, world_pt, label, color)
        return if world_pt.nil? || label.to_s.empty?

        view.draw_points([world_pt], 9, 2, color) if view.respond_to?(:draw_points)
        return unless view.respond_to?(:screen_coords) && view.respond_to?(:draw_text)

        screen_pt = view.screen_coords(world_pt)
        text_pt = Geom::Point3d.new(screen_pt.x + 8, screen_pt.y - 14, 0)
        begin
          view.draw_text(text_pt, label, color: color, size: 11, bold: true)
        rescue ArgumentError
          view.draw_text(text_pt, label)
        end
      end

      def prepare_static_cache(result)
        mesh = result['surface_mesh'] || {}
        verts = mesh['vertices_undeformed_mm'] || []
        disps = mesh['displacements_mm'] || []
        tris = mesh['triangles'] || []

        # Outward unit normal per triangle for tiny 0.05 mm visual lift preventing coplanar z-fighting.
        tri_normals = tris.map do |a, b, c|
          p0 = verts[a]
          p1 = verts[b]
          p2 = verts[c]
          next [0.0, 0.0, 0.0] unless p0 && p1 && p2

          ux = p1[0] - p0[0]
          uy = p1[1] - p0[1]
          uz = p1[2] - p0[2]
          vx = p2[0] - p0[0]
          vy = p2[1] - p0[1]
          vz = p2[2] - p0[2]
          nx = uy * vz - uz * vy
          ny = uz * vx - ux * vz
          nz = ux * vy - uy * vx
          len = Math.sqrt(nx * nx + ny * ny + nz * nz)
          len < 1e-9 ? [0.0, 0.0, 0.0] : [nx / len, ny / len, nz / len]
        end

        edge_pairs = {}
        tris.each do |a, b, c|
          [[a, b], [b, c], [c, a]].each do |u, v|
            key = u < v ? [u, v] : [v, u]
            edge_pairs[key] = true
          end
        end

        markers = result.dig('summary', 'markers') || {}
        max_stress_idx = nearest_vertex_index(verts, markers['max_stress_mm'])
        max_disp_idx = nearest_vertex_index(verts, markers['max_displacement_mm'])

        {
          vertices_mm: verts,
          displacements_mm: disps,
          triangles: tris,
          tri_normals: tri_normals,
          edges: edge_pairs.keys,
          max_stress_idx: max_stress_idx,
          max_disp_idx: max_disp_idx
        }
      end

      def nearest_vertex_index(verts, target_mm)
        return nil if verts.empty? || !target_mm.is_a?(Array) || target_mm.length < 3

        tx, ty, tz = target_mm[0].to_f, target_mm[1].to_f, target_mm[2].to_f
        best_idx = 0
        best_dist = Float::INFINITY
        verts.each_with_index do |v, idx|
          dx = v[0].to_f - tx
          dy = v[1].to_f - ty
          dz = v[2].to_f - tz
          d2 = dx * dx + dy * dy + dz * dz
          if d2 < best_dist
            best_dist = d2
            best_idx = idx
          end
        end
        best_idx
      end

      def build_or_cached_frame
        scale = effective_scale
        vis_lf = effective_visual_load_factor
        cache_key = [@metric, scale.round(6), (@load_factor * 1000.0).round]
        return @frame_cache[cache_key] if @frame_cache[cache_key]

        sc = @static_geometry_cache
        pts = interpolated_points(sc[:vertices_mm], sc[:displacements_mm], load_factor: vis_lf, scale: scale)
        lift_in = 0.05 / INCH_TO_MM

        bins_meta = color_bins_for_metric(@metric, @load_factor)
        tris = sc[:triangles]
        tri_norms = sc[:tri_normals]

        bin_draws = bins_meta.map do |bucket|
          tri_pts = []
          bucket[:triangle_indices].each do |t_idx|
            a, b, c = tris[t_idx]
            n = tri_norms[t_idx]
            dx = n[0] * lift_in
            dy = n[1] * lift_in
            dz = n[2] * lift_in
            pa = pts[a]
            pb = pts[b]
            pc = pts[c]
            next unless pa && pb && pc

            tri_pts << Geom::Point3d.new(pa.x + dx, pa.y + dy, pa.z + dz)
            tri_pts << Geom::Point3d.new(pb.x + dx, pb.y + dy, pb.z + dz)
            tri_pts << Geom::Point3d.new(pc.x + dx, pc.y + dy, pc.z + dz)
          end
          { color: bucket[:color], points: tri_pts }
        end

        wire_pts = []
        sc[:edges].each do |u, v|
          pu = pts[u]
          pv = pts[v]
          next unless pu && pv

          wire_pts << pu << pv
        end

        summary = @result['summary'] || {}
        vm_cur = (summary['max_von_mises_mpa'].to_f * @load_factor).round(2)
        disp_cur = (summary['max_displacement_mm'].to_f * @load_factor).round(2)

        frame_pts_all = pts
        bounds = Geom::BoundingBox.new
        unless frame_pts_all.empty?
          xs = frame_pts_all.map(&:x)
          ys = frame_pts_all.map(&:y)
          zs = frame_pts_all.map(&:z)
          bounds.add(Geom::Point3d.new(xs.min - 0.5, ys.min - 0.5, zs.min - 0.5))
          bounds.add(Geom::Point3d.new(xs.max + 0.5, ys.max + 0.5, zs.max + 0.5))
        end

        frame = {
          bounds: bounds,
          bins: bin_draws,
          wire_points: wire_pts,
          max_stress_pt: sc[:max_stress_idx] ? pts[sc[:max_stress_idx]] : nil,
          max_stress_label: "Max #{vm_cur} MPa",
          max_disp_pt: sc[:max_disp_idx] ? pts[sc[:max_disp_idx]] : nil,
          max_disp_label: "Defl #{disp_cur} mm"
        }
        @frame_cache = { cache_key => frame }
        frame
      end

      def color_bins_for_metric(metric, load_factor = 1.0)
        q_lf = (load_factor.to_f * 100.0).round
        @color_bins_cache ||= {}
        cache_key = [metric, q_lf]
        return @color_bins_cache[cache_key] if @color_bins_cache[cache_key]

        raw_scalars = @result.dig('surface_mesh', 'triangle_scalars', metric) || []
        lf = [[load_factor.to_f, 0.01].max, 1.0].min
        scalars = if metric == 'safety_factor'
                    raw_scalars.map { |v| (v.to_f / lf).clamp(0.0, 999.0) }
                  else
                    raw_scalars.map { |v| v.to_f * load_factor.to_f }
                  end
        range = @result.dig('legend', 'metrics', metric) || {}
        min_val = (range['min'] || raw_scalars.min || 0.0).to_f
        max_val = (range['max'] || raw_scalars.max || 1.0).to_f
        bins_count = (@result.dig('legend', 'color_bins') || DEFAULT_BINS).to_i
        invert = metric == 'safety_factor'

        built = bin_triangles(scalars, min_val: min_val, max_val: max_val, bins: bins_count, invert: invert)
        @color_bins_cache = { cache_key => built }
        built
      end

      def ensure_overlay_attached(model)
        return unless model && model.respond_to?(:overlays) && defined?(Sketchup::Overlay)

        @last_error = nil
        existing = model.overlays.find { |ov| ov.respond_to?(:overlay_id) && ov.overlay_id == 'luciansvon.stress_test.contour' }
        if @overlay && @overlay_model.equal?(model) && existing.equal?(@overlay)
          sync_overlay_visibility
          return
        end

        if existing && model.overlays.respond_to?(:remove)
          begin
            model.overlays.remove(existing)
          rescue StandardError
            nil
          end
        end

        @overlay = ContourOverlay.new
        @overlay_model = model
        model.overlays.add(@overlay)
        sync_overlay_visibility
      rescue StandardError => e
        @last_error = "attach: #{e.class}: #{e.message}"
        nil
      end

      def sync_overlay_visibility
        return unless @overlay && @overlay.respond_to?(:enabled=)

        @overlay.enabled = (@visible && !@result.nil?) ? true : false
      rescue StandardError => e
        @last_error = "sync: #{e.class}: #{e.message}"
        nil
      end

      def invalidate_view(model)
        return unless model && model.respond_to?(:active_view) && model.active_view

        model.active_view.invalidate
      rescue StandardError
        nil
      end
    end
  end
end
