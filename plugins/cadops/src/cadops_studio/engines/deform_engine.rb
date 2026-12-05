# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'

module Bima
  module CadOps
    module Engines
      module DeformEngine
        MODES = %w[taper bend twist shear stretch].freeze unless const_defined?(:MODES, false)
        AXES = %w[X Y Z].freeze unless const_defined?(:AXES, false)

        module_function

        # Pure math point deformation (Alan Barr 1984 + Box Stretch divider) for offline testing & SketchUp execution.
        # pt, bmin, bmax are 3-element numeric arrays [x, y, z] in inches.
        def deform_point(pt, bmin, bmax, mode:, axis: 'Z', amount: 10.0, stretch_mm: 0.0, shear_axis: nil)
          ax_idx = axis_index(axis)
          u_idx, v_idx = ortho_indices(ax_idx)
          span = (bmax[ax_idx] - bmin[ax_idx]).to_f
          return pt.map(&:to_f) if span.abs <= LINEAR_EPSILON

          c_u = (bmin[u_idx] + bmax[u_idx]) * 0.5
          c_v = (bmin[v_idx] + bmax[v_idx]) * 0.5
          c_a = (bmin[ax_idx] + bmax[ax_idx]) * 0.5
          t = (pt[ax_idx].to_f - bmin[ax_idx].to_f) / span

          out = pt.map(&:to_f)
          du = out[u_idx] - c_u
          dv = out[v_idx] - c_v

          case mode.to_s
          when 'taper'
            rad = Float(amount) * Math::PI / 180.0
            delta_scale = Math.tan(rad) * span * 0.5
            half_w = [(bmax[u_idx] - bmin[u_idx]) * 0.5, LINEAR_EPSILON].max
            scale = [1.0 - (t * (delta_scale / half_w)), 0.05].max
            out[u_idx] = c_u + (du * scale)
            out[v_idx] = c_v + (dv * scale)
          when 'twist'
            ang = (Float(amount) * Math::PI / 180.0) * smoothstep(t)
            cos_a = Math.cos(ang)
            sin_a = Math.sin(ang)
            out[u_idx] = c_u + (du * cos_a) - (dv * sin_a)
            out[v_idx] = c_v + (du * sin_a) + (dv * cos_a)
          when 'bend'
            theta_total = Float(amount) * Math::PI / 180.0
            return out if theta_total.abs < 1e-6

            radius = span / theta_total
            bend_idx = shear_axis ? axis_index(shear_axis) : u_idx
            bend_idx = u_idx if bend_idx == ax_idx
            other_idx = ([0, 1, 2] - [ax_idx, bend_idx]).first
            c_b = (bmin[bend_idx] + bmax[bend_idx]) * 0.5
            db = out[bend_idx] - c_b

            theta = (t - 0.5) * theta_total
            r_local = radius - db
            out[ax_idx] = c_a + (r_local * Math.sin(theta))
            out[bend_idx] = c_b + radius - (r_local * Math.cos(theta))
            out[other_idx] = pt[other_idx].to_f
          when 'shear'
            rad = Float(amount) * Math::PI / 180.0
            shift_idx = shear_axis ? axis_index(shear_axis) : u_idx
            shift_idx = u_idx if shift_idx == ax_idx
            out[shift_idx] = out[shift_idx] + ((out[ax_idx] - bmin[ax_idx].to_f) * Math.tan(rad))
          when 'stretch'
            delta_in = Float(stretch_mm) / MM_PER_INCH
            if (out[ax_idx] - c_a).abs > span * 0.02
              out[ax_idx] += out[ax_idx] >= c_a ? (delta_in * 0.5) : (-delta_in * 0.5)
            end
          else
            raise ArgumentError, "Unknown deform mode: #{mode.inspect}."
          end

          out
        end

        def apply!(model, target_ctx, mode:, axis: 'Z', amount: 10.0, stretch_mm: 0.0, segments: 12,
                   component_mode: 'reject', manage_operation: true)
          m = mode.to_s.strip.downcase
          ax = axis.to_s.strip.upcase
          raise ArgumentError, "Unknown deform mode: #{mode.inspect}." unless MODES.include?(m)
          raise ArgumentError, "Invalid axis: #{axis.inspect}. Use X, Y, or Z." unless AXES.include?(ax)
          raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
          raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

          if target_ctx.shared_definition && component_mode.to_s == 'reject'
            raise ArgumentError, "Shared component (#{target_ctx.instance_count} copies): choose Unique or Shared."
          end

          entity = target_ctx.entity
          made_unique = false
          segs = [[segments.to_i, 2].max, 48].min

          TransactionGuard.run(model, "#{NAME}: #{m.capitalize}", manage_operation: manage_operation) do
            MetadataManager.lock_raw_stock!(
              entity,
              bounds_mm: target_ctx.world_bounds_mm,
              dominant_material: target_ctx.dominant_material
            )

            if (target_ctx.shared_definition && component_mode.to_s == 'unique') ||
               (entity.is_a?(Sketchup::Group) && target_ctx.instance_count > 1)
              entity.make_unique if entity.respond_to?(:make_unique)
              made_unique = true
            end

            defn = entity.definition
            entities = defn.entities
            bb = defn.bounds
            bmin = [bb.min.x.to_f, bb.min.y.to_f, bb.min.z.to_f]
            bmax = [bb.max.x.to_f, bb.max.y.to_f, bb.max.z.to_f]

            if %w[bend twist].include?(m)
              auto_subdivide!(entities, bmin, bmax, ax, segs)
            end

            explode_curves!(entities)
            verts = collect_unique_vertices(entities)
            vectors = verts.map do |vert|
              p_arr = [vert.position.x.to_f, vert.position.y.to_f, vert.position.z.to_f]
              next_arr = deform_point(p_arr, bmin, bmax, mode: m, axis: ax, amount: amount, stretch_mm: stretch_mm)
              Geom::Vector3d.new(next_arr[0] - p_arr[0], next_arr[1] - p_arr[1], next_arr[2] - p_arr[2])
            end

            if !verts.empty? && entities.respond_to?(:transform_by_vectors)
              entities.transform_by_vectors(verts, vectors)
            end

            defn.invalidate_bounds if defn.respond_to?(:invalidate_bounds)
            after_bb = defn.bounds
            bounds_after_mm = [
              (after_bb.width.to_f * MM_PER_INCH).round(3),
              (after_bb.height.to_f * MM_PER_INCH).round(3),
              (after_bb.depth.to_f * MM_PER_INCH).round(3)
            ]
            MetadataManager.record_operation!(
              entity,
              "deform_#{m}",
              {
                'axis' => ax,
                'amount' => m == 'stretch' ? Float(stretch_mm).round(2) : Float(amount).round(2),
                'segments' => segs,
                'made_unique' => made_unique
              }
            )
            @last_verts_moved = verts.length
            @last_bounds_after_mm = bounds_after_mm
          end

          {
            'ok' => true,
            'mode' => m,
            'axis' => ax,
            'target_name' => target_ctx.name,
            'persistent_id_path' => target_ctx.persistent_id_path,
            'vertices_moved' => @last_verts_moved,
            'bounds_after_mm' => @last_bounds_after_mm,
            'made_unique' => made_unique
          }
        end

        def auto_subdivide!(entities, bmin, bmax, axis, segs)
          return unless entities.respond_to?(:intersect_with)

          ax_idx = axis_index(axis)
          span = bmax[ax_idx] - bmin[ax_idx]
          return if span <= SKETCHUP_TOLERANCE_IN

          existing_slices = collect_unique_vertices(entities).map { |v| v.position.to_a[ax_idx].round(3) }.uniq.length
          return if existing_slices >= segs + 1

          u_idx, v_idx = ortho_indices(ax_idx)
          pad = [bmax[u_idx] - bmin[u_idx], bmax[v_idx] - bmin[v_idx]].max * 0.5 + 1.0
          u_min = bmin[u_idx] - pad
          u_max = bmax[u_idx] + pad
          v_min = bmin[v_idx] - pad
          v_max = bmax[v_idx] + pad

          cutter = entities.add_group
          begin
            (1...segs).each do |i|
              coord = bmin[ax_idx] + (span * i / segs.to_f)
              quad = [
                point_on_axis(ax_idx, u_idx, v_idx, coord, u_min, v_min),
                point_on_axis(ax_idx, u_idx, v_idx, coord, u_max, v_min),
                point_on_axis(ax_idx, u_idx, v_idx, coord, u_max, v_max),
                point_on_axis(ax_idx, u_idx, v_idx, coord, u_min, v_max)
              ]
              cutter.entities.add_face(quad)
            end

            tr = Geom::Transformation.new
            entities.intersect_with(false, tr, entities, tr, false, cutter)
          ensure
            cutter.erase! if cutter.respond_to?(:valid?) && cutter.valid?
          end
        end

        def explode_curves!(entities)
          entities.grep(Sketchup::Edge).each do |edge|
            next unless edge.valid? && edge.respond_to?(:curve) && edge.curve

            edge.explode_curve if edge.respond_to?(:explode_curve)
          end
        end

        def collect_unique_vertices(entities)
          seen = {}
          verts = []
          entities.grep(Sketchup::Face).each do |face|
            next unless face.valid?

            face.vertices.each do |v|
              next if seen[v]

              seen[v] = true
              verts << v
            end
          end
          return verts unless verts.empty?

          entities.grep(Sketchup::Edge).each do |edge|
            next unless edge.valid?

            [edge.start, edge.end].each do |v|
              next if seen[v]

              seen[v] = true
              verts << v
            end
          end
          verts
        end

        def point_on_axis(ax_idx, u_idx, v_idx, a, u, v)
          arr = [0.0, 0.0, 0.0]
          arr[ax_idx] = a
          arr[u_idx] = u
          arr[v_idx] = v
          Geom::Point3d.new(*arr)
        end

        def axis_index(axis)
          case axis.to_s.upcase
          when 'X' then 0
          when 'Y' then 1
          else 2
          end
        end

        def ortho_indices(ax_idx)
          [0, 1, 2] - [ax_idx]
        end

        def smoothstep(t)
          clamped = [[t, 0.0].max, 1.0].min
          clamped * clamped * (3.0 - (2.0 * clamped))
        end
      end
    end
  end
end
