# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/instance_resolver'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'
require_relative '../core/geometry_writer'
require_relative 'boolean_engine'

module Bima
  module CadOps
    module Engines
      module LoftEngine
        TOL = 1e-4 unless const_defined?(:TOL, false)

        module_function

        def resample_closed_loop(pts, count)
          return pts if pts.nil? || pts.length < 3 || count < 3

          ring = pts + [pts.first]
          cum = [0.0]
          (0...pts.length).each do |i|
            cum << (cum.last + ring[i].distance(ring[i + 1]).to_f)
          end
          total = cum.last
          return pts if total <= 1e-8

          step = total / count.to_f
          res = []
          seg_idx = 0
          count.times do |k|
            target_d = k * step
            while seg_idx < pts.length - 1 && cum[seg_idx + 1] < target_d
              seg_idx += 1
            end
            seg_len = cum[seg_idx + 1] - cum[seg_idx]
            t = seg_len > 1e-9 ? ((target_d - cum[seg_idx]) / seg_len) : 0.0
            a = ring[seg_idx]
            b = ring[seg_idx + 1]
            res << Geom::Point3d.new(
              a.x + ((b.x - a.x) * t),
              a.y + ((b.y - a.y) * t),
              a.z + ((b.z - a.z) * t)
            )
          end
          res
        end

        def align_loop_seam(prev_loop, curr_loop)
          n = prev_loop.length
          return curr_loop if curr_loop.length != n || n < 3

          best_shift = 0
          best_cost = Float::INFINITY
          n.times do |shift|
            cost = 0.0
            n.times do |i|
              a = prev_loop[i]
              b = curr_loop[(i + shift) % n]
              dx = a.x - b.x; dy = a.y - b.y; dz = a.z - b.z
              cost += (dx * dx) + (dy * dy) + (dz * dz)
            end
            if cost < best_cost
              best_cost = cost
              best_shift = shift
            end
          end

          curr_loop.rotate(best_shift)
        end

        def catmull_rom_point(p0, p1, p2, p3, t)
          t2 = t * t
          t3 = t2 * t
          x = 0.5 * ((2.0 * p1.x) + ((-p0.x + p2.x) * t) + (((2.0 * p0.x) - (5.0 * p1.x) + (4.0 * p2.x) - p3.x) * t2) + ((-p0.x + (3.0 * p1.x) - (3.0 * p2.x) + p3.x) * t3))
          y = 0.5 * ((2.0 * p1.y) + ((-p0.y + p2.y) * t) + (((2.0 * p0.y) - (5.0 * p1.y) + (4.0 * p2.y) - p3.y) * t2) + ((-p0.y + (3.0 * p1.y) - (3.0 * p2.y) + p3.y) * t3))
          z = 0.5 * ((2.0 * p1.z) + ((-p0.z + p2.z) * t) + (((2.0 * p0.z) - (5.0 * p1.z) + (4.0 * p2.z) - p3.z) * t2) + ((-p0.z + (3.0 * p1.z) - (3.0 * p2.z) + p3.z) * t3))
          Geom::Point3d.new(x, y, z)
        end

        def apply!(model, sources, segments: 6, closed_caps: true, soften: true, manage_operation: true)
          list = Array(sources).select(&:valid?)
          raise ArgumentError, 'Select 2 or more profile faces or objects to Loft.' if list.length < 2

          segs = [[segments.to_i, 1].max, 24].min
          edit_tr = model.respond_to?(:edit_transform) ? model.edit_transform : Geom::Transformation.new
          raw_loops = list.map { |src| extract_profile_loop(model, src, edit_tr) }.compact
          raise ArgumentError, 'Could not extract closed profile loops from selection.' if raw_loops.length < 2

          ordered = sort_loops_along_loft_axis(raw_loops)
          loft_axis = compute_loft_axis(ordered)
          oriented = ordered.map { |lp| ensure_loop_ccw(lp, loft_axis) }

          uniform_low = oriented.map(&:length).uniq.length == 1 && oriented.first.length <= 8
          target_n = uniform_low ? oriented.first.length : [[oriented.map(&:length).max, 24].max, 48].min
          resampled = oriented.map { |lp| lp.length == target_n ? lp : resample_closed_loop(lp, target_n) }

          aligned = [resampled.first]
          (1...resampled.length).each do |i|
            aligned << align_loop_seam(aligned.last, resampled[i])
          end

          slices = interpolate_slices(aligned, segs)

          created_grp = nil
          face_count = 0
          manifold = false

          TransactionGuard.run(model, "#{NAME}: Loft", manage_operation: manage_operation) do
            created_grp = model.active_entities.add_group
            created_grp.name = 'CadOps_Loft' if created_grp.respond_to?(:name=)
            ents = created_grp.definition.entities

            build_loft_mesh!(ents, slices, target_n, closed_caps: !!closed_caps, soften: !!soften)
            BooleanEngine.orient_solid_outward!(created_grp) if closed_caps
            stray = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
            ents.erase_entities(stray) unless stray.empty?

            created_grp.definition.invalidate_bounds if created_grp.definition.respond_to?(:invalidate_bounds)
            face_count = ents.grep(Sketchup::Face).count(&:valid?)
            manifold = created_grp.definition.respond_to?(:manifold?) ? !!created_grp.definition.manifold? : face_count >= 4

            bb = created_grp.definition.bounds
            bounds_mm = [
              (bb.width.to_f * MM_PER_INCH).round(3),
              (bb.height.to_f * MM_PER_INCH).round(3),
              (bb.depth.to_f * MM_PER_INCH).round(3)
            ]
            MetadataManager.lock_raw_stock!(created_grp, bounds_mm: bounds_mm, dominant_material: nil)
            MetadataManager.record_operation!(
              created_grp,
              'loft',
              { 'profiles' => aligned.length, 'segments' => segs, 'closed_caps' => !!closed_caps }
            )
          end

          pid = created_grp.respond_to?(:persistent_id) ? created_grp.persistent_id.to_s : created_grp.entityID.to_s
          {
            'ok' => true,
            'created_id' => pid,
            'created_name' => 'CadOps_Loft',
            'profiles_used' => aligned.length,
            'face_count' => face_count,
            'manifold' => manifold
          }
        end

        def extract_profile_loop(_model, src, edit_tr)
          if src.is_a?(Sketchup::Face)
            return src.outer_loop.vertices.map { |v| v.position.transform(edit_tr) }
          end

          return nil unless InstanceResolver.container?(src)

          tr = src.transformation
          ents = src.definition.entities
          faces = ents.grep(Sketchup::Face).select(&:valid?)

          unless faces.empty?
            chosen = if faces.length == 1
                       faces.first
                     else
                       up_faces = faces.select { |f| f.normal.transform(tr).normalize.z.abs > 0.7 }
                       pool = up_faces.empty? ? faces : up_faces
                       pool.max_by { |f| f.area.to_f }
                     end
            return chosen.outer_loop.vertices.map { |v| v.position.transform(tr) }
          end

          edges = ents.grep(Sketchup::Edge).select(&:valid?)
          trace_edge_loop_points(edges, tr)
        end

        def trace_edge_loop_points(edges, tr)
          return nil if edges.length < 3

          adj = Hash.new { |h, k| h[k] = [] }
          edges.each do |e|
            adj[e.start] << e
            adj[e.end] << e
          end
          visited = {}
          seed = edges.first
          visited[seed] = true
          verts = [seed.start, seed.end]
          loop do
            cur = verts.last
            nxt = adj[cur].find { |e| !visited[e] }
            break unless nxt

            visited[nxt] = true
            nv = nxt.start == cur ? nxt.end : nxt.start
            break if nv == verts.first

            verts << nv
          end
          return nil if verts.length < 3

          verts.map { |v| v.position.transform(tr) }
        end

        def loop_centroid(pts)
          n = [pts.length, 1].max.to_f
          Geom::Point3d.new(pts.sum(&:x) / n, pts.sum(&:y) / n, pts.sum(&:z) / n)
        end

        def compute_loft_axis(loops)
          c_start = loop_centroid(loops.first)
          c_end = loop_centroid(loops.last)
          dir = c_end - c_start
          dir.length > 1e-6 ? dir.normalize : Geom::Vector3d.new(0, 0, 1)
        end

        def sort_loops_along_loft_axis(loops)
          cents = loops.map { |lp| loop_centroid(lp) }
          span_x = cents.map(&:x).max - cents.map(&:x).min
          span_y = cents.map(&:y).max - cents.map(&:y).min
          span_z = cents.map(&:z).max - cents.map(&:z).min

          ax = if span_z >= span_x && span_z >= span_y
                 ->(c) { c.z }
               elsif span_y >= span_x
                 ->(c) { c.y }
               else
                 ->(c) { c.x }
               end
          loops.each_with_index.sort_by { |_, idx| ax.call(cents[idx]) }.map(&:first)
        end

        def ensure_loop_ccw(pts, axis)
          nx = 0.0; ny = 0.0; nz = 0.0
          pts.each_with_index do |p1, i|
            p2 = pts[(i + 1) % pts.length]
            nx += (p1.y - p2.y) * (p1.z + p2.z)
            ny += (p1.z - p2.z) * (p1.x + p2.x)
            nz += (p1.x - p2.x) * (p1.y + p2.y)
          end
          dot = (nx * axis.x) + (ny * axis.y) + (nz * axis.z)
          dot < 0.0 ? pts.reverse : pts
        end

        def interpolate_slices(aligned, segs)
          return aligned if segs <= 1

          out = []
          k_loops = aligned.length
          if k_loops == 2
            a, b = aligned[0], aligned[1]
            (0..segs).each do |step|
              t = step / segs.to_f
              out << a.each_with_index.map do |pa, i|
                pb = b[i]
                Geom::Point3d.new(pa.x + ((pb.x - pa.x) * t), pa.y + ((pb.y - pa.y) * t), pa.z + ((pb.z - pa.z) * t))
              end
            end
            return out
          end

          (0...(k_loops - 1)).each do |seg|
            p0_arr = aligned[[seg - 1, 0].max]
            p1_arr = aligned[seg]
            p2_arr = aligned[seg + 1]
            p3_arr = aligned[[seg + 2, k_loops - 1].min]
            end_step = seg == (k_loops - 2) ? segs : (segs - 1)
            (0..end_step).each do |step|
              t = step / segs.to_f
              out << p1_arr.each_with_index.map do |p1, i|
                catmull_rom_point(p0_arr[i], p1, p2_arr[i], p3_arr[i], t)
              end
            end
          end
          out
        end

        def build_loft_mesh!(ents, slices, n, closed_caps:, soften:)
          side_faces = []
          diag_edges = []
          seam_edges = []

          (0...(slices.length - 1)).each do |row|
            r0 = slices[row]
            r1 = slices[row + 1]
            n.times do |col|
              nxt = (col + 1) % n
              p00 = r0[col]
              p10 = r0[nxt]
              p11 = r1[nxt]
              p01 = r1[col]
              norm = (p10 - p00) * (p01 - p00)
              planar = norm.length > 1e-7 && (p11 - p00).dot(norm.normalize).abs < 1e-4

              if planar
                f = safe_face(ents, [p00, p10, p11, p01])
                side_faces << f if f
              else
                f1 = safe_face(ents, [p00, p10, p11])
                f2 = safe_face(ents, [p00, p11, p01])
                side_faces << f1 if f1
                side_faces << f2 if f2
                if f1&.valid? && f2&.valid?
                  diag = (f1.edges & f2.edges).first
                  diag_edges << diag if diag
                end
              end
            end
          end

          if closed_caps
            bot = safe_face(ents, slices.first.reverse)
            top = safe_face(ents, slices.last)
          end

          if soften
            diag_edges.uniq.each do |edge|
              next unless edge&.valid?

              edge.soft = true if edge.respond_to?(:soft=)
              edge.smooth = true if edge.respond_to?(:smooth=)
            end

            side_set = side_faces.each_with_object({}) { |f, h| h[f] = true }
            side_faces.each do |f|
              next unless f.valid?

              f.edges.each { |e| seam_edges << e if e.valid? }
            end
            seam_edges.uniq.each do |edge|
              next unless edge.valid? && edge.faces.length == 2

              fa, fb = edge.faces
              next unless side_set[fa] && side_set[fb]

              dot = [[fa.normal.dot(fb.normal), -1.0].max, 1.0].min
              ang = Math.acos(dot) * 180.0 / Math::PI
              if ang <= 50.0
                edge.soft = true if edge.respond_to?(:soft=)
                edge.smooth = true if edge.respond_to?(:smooth=)
              end
            end
          end
        end

        def safe_face(ents, pts)
          return nil if pts.length < 3

          ents.add_face(pts)
        rescue StandardError
          nil
        end
      end
    end
  end
end
