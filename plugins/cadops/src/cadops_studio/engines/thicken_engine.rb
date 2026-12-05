# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'
require_relative '../core/geometry_writer'
require_relative 'boolean_engine'

module Bima
  module CadOps
    module Engines
      module ThickenEngine
        DIRECTIONS = %w[out center in].freeze unless const_defined?(:DIRECTIONS, false)

        module_function

        def miter_offset_vector(normals, areas = nil)
          return Geom::Vector3d.new(0, 0, 1) if normals.nil? || normals.empty?

          nx = 0.0; ny = 0.0; nz = 0.0
          normals.each_with_index do |n, idx|
            w = areas && areas[idx] ? [areas[idx].to_f, 1e-6].max : 1.0
            un = n.normalize
            nx += un.x * w; ny += un.y * w; nz += un.z * w
          end
          avg = Geom::Vector3d.new(nx, ny, nz)
          avg = avg.length > 1e-8 ? avg.normalize : normals.first.normalize
          min_dot = normals.map { |n| avg.dot(n.normalize) }.min || 1.0
          scale = 1.0 / [[min_dot, 0.35].max, 1.0].min
          Geom::Vector3d.new(avg.x * scale, avg.y * scale, avg.z * scale)
        end

        def apply!(model, target_ctx, thickness_mm: 18.0, direction: 'out',
                   component_mode: 'reject', manage_operation: true)
          t_mm = Float(thickness_mm)
          dir = direction.to_s.strip.downcase
          raise ArgumentError, 'Thickness must be greater than 0 mm.' unless t_mm.positive?
          raise ArgumentError, "Unknown thicken direction: #{direction.inspect}." unless DIRECTIONS.include?(dir)
          raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
          raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

          if target_ctx.shared_definition && component_mode.to_s == 'reject'
            raise ArgumentError, "Shared component (#{target_ctx.instance_count} copies): choose Unique or Shared."
          end

          target = target_ctx.entity
          made_unique = false
          warnings = []
          t_in = t_mm / MM_PER_INCH
          face_count = 0
          manifold = false

          TransactionGuard.run(model, "#{NAME}: Thicken", manage_operation: manage_operation) do
            MetadataManager.lock_raw_stock!(
              target,
              bounds_mm: target_ctx.world_bounds_mm,
              dominant_material: target_ctx.dominant_material
            )

            if (target_ctx.shared_definition && component_mode.to_s == 'unique') ||
               (target.is_a?(Sketchup::Group) && target_ctx.instance_count > 1)
              target.make_unique if target.respond_to?(:make_unique)
              made_unique = true
            end

            target_tr = target_ctx.world_transform
            dom_mat = BooleanEngine.find_material_by_name(model, target_ctx.dominant_material) || target.material

            sandbox = model.entities.add_group
            sandbox.name = '__CadOps_Thicken_Sandbox__' if sandbox.respond_to?(:name=)
            begin
              work_tr, work_inv = compute_thicken_transforms(target, target_tr, t_in)
              scale_factor = work_tr.to_a[0].abs
              t_scaled = t_in * scale_factor

              src_grp = BooleanEngine.bake_into_group!(sandbox, target.definition, work_tr * target_tr)
              src_ents = src_grp.definition.entities
              stray = src_ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
              src_ents.erase_entities(stray) unless stray.empty?

              faces = src_ents.grep(Sketchup::Face).select(&:valid?)
              raise ArgumentError, 'Target contains no faces to thicken.' if faces.empty?

              open_edges = src_ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.length == 1 }
              result_grp = if open_edges.empty?
                             thicken_closed_solid!(sandbox, faces, t_scaled, dir, warnings)
                           else
                             thicken_open_surface!(sandbox, faces, open_edges, t_scaled, dir)
                           end

              BooleanEngine.replace_target_geometry!(target, target_tr, work_inv, result_grp, dom_mat)
            ensure
              sandbox.erase! if sandbox && sandbox.respond_to?(:valid?) && sandbox.valid?
            end

            apply_curved_softening!(target.definition.entities)
            target.definition.invalidate_bounds if target.definition.respond_to?(:invalidate_bounds)
            face_count = target.definition.entities.grep(Sketchup::Face).count(&:valid?)
            manifold = target.definition.respond_to?(:manifold?) ? !!target.definition.manifold? : face_count >= 4

            MetadataManager.record_operation!(
              target,
              'thicken',
              {
                'thickness_mm' => t_mm.round(2),
                'direction' => dir,
                'made_unique' => made_unique
              }
            )
          end

          {
            'ok' => true,
            'thickness_mm' => t_mm.round(2),
            'direction' => dir,
            'face_count' => face_count,
            'manifold' => manifold,
            'warnings' => warnings,
            'target_name' => target_ctx.name,
            'made_unique' => made_unique
          }
        end

        def apply_to_faces!(model, faces, thickness_mm: 18.0, direction: 'out', manage_operation: true)
          valid_faces = Array(faces).select { |f| f.is_a?(Sketchup::Face) && f.valid? }
          raise ArgumentError, 'Select at least 1 valid face or surface group to Thicken.' if valid_faces.empty?

          t_mm = Float(thickness_mm)
          dir = direction.to_s.strip.downcase
          raise ArgumentError, 'Thickness must be greater than 0 mm.' unless t_mm.positive?
          raise ArgumentError, "Unknown thicken direction: #{direction.inspect}." unless DIRECTIONS.include?(dir)

          t_in = t_mm / MM_PER_INCH
          created_grp = nil
          face_count = 0
          manifold = false

          TransactionGuard.run(model, "#{NAME}: Thicken Surface", manage_operation: manage_operation) do
            temp_grp = model.active_entities.add_group
            temp_grp.name = 'CadOps_Thickened' if temp_grp.respond_to?(:name=)
            edit_tr = model.respond_to?(:edit_transform) ? model.edit_transform : Geom::Transformation.new
            specs = valid_faces.map do |face|
              outer_pts = face.outer_loop.vertices.map { |v| v.position.transform(edit_tr) }
              hole_pts = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map { |v| v.position.transform(edit_tr) } }
              { outer: outer_pts, holes: hole_pts, material: face.material, back_material: face.back_material, normal: face.normal.transform(edit_tr).normalize }
            end
            created = GeometryWriter.write_faces(temp_grp.definition.entities, specs)
            created.each_with_index { |f, i| f.reverse! if f.valid? && f.normal.dot(specs[i][:normal]) < 0.0 }

            scale_factor = t_in < 0.08 ? AUTO_SCALE_FACTOR : 1.0
            if scale_factor > 1.0
              temp_grp.transformation = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), scale_factor)
            end

            t_faces = temp_grp.definition.entities.grep(Sketchup::Face).select(&:valid?)
            t_open = temp_grp.definition.entities.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.length == 1 }
            sandbox = model.entities.add_group
            begin
              thick_res = thicken_open_surface!(sandbox, t_faces, t_open, t_in, dir)
              down_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), 1.0 / scale_factor)
              created_grp = model.active_entities.add_group
              created_grp.name = 'CadOps_Thickened' if created_grp.respond_to?(:name=)
              inst = created_grp.entities.add_instance(thick_res.definition, down_tr * thick_res.transformation)
              inst.explode if inst&.valid?
              temp_grp.erase! if temp_grp.valid?
              apply_curved_softening!(created_grp.definition.entities)
              created_grp.definition.invalidate_bounds if created_grp.definition.respond_to?(:invalidate_bounds)
              face_count = created_grp.definition.entities.grep(Sketchup::Face).count(&:valid?)
              manifold = created_grp.definition.respond_to?(:manifold?) ? !!created_grp.definition.manifold? : face_count >= 4
            ensure
              sandbox.erase! if sandbox.valid?
              temp_grp.erase! if temp_grp.valid? && temp_grp != created_grp
            end
          end

          pid = created_grp.respond_to?(:persistent_id) ? created_grp.persistent_id.to_s : created_grp.entityID.to_s
          {
            'ok' => true,
            'thickness_mm' => t_mm.round(2),
            'direction' => dir,
            'created_id' => pid,
            'target_name' => 'CadOps_Thickened',
            'face_count' => face_count,
            'manifold' => manifold
          }
        end

        def compute_thicken_transforms(target, target_tr, t_in)
          bb = Geom::BoundingBox.new
          BooleanEngine.add_transformed_bounds(bb, target.definition.bounds, target_tr)
          pivot = bb.valid? ? bb.center : Geom::Point3d.new(0, 0, 0)
          shift_tr = Geom::Transformation.translation(Geom::Vector3d.new(-pivot.x, -pivot.y, -pivot.z))
          scale_factor = t_in < 0.08 ? AUTO_SCALE_FACTOR : 1.0
          work_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), scale_factor) * shift_tr
          [work_tr, work_tr.inverse]
        end

        def thicken_open_surface!(sandbox, faces, open_edges, t_scaled, dir)
          d_front, d_back = case dir
                            when 'out' then [t_scaled, 0.0]
                            when 'in' then [0.0, -t_scaled]
                            else [t_scaled * 0.5, -t_scaled * 0.5]
                            end

          vert_faces = Hash.new { |h, k| h[k] = [] }
          faces.each do |face|
            face.vertices.each { |v| vert_faces[v] << face }
          end

          p_front = {}
          p_back = {}
          vert_faces.each do |v, inc|
            normals = inc.map { |f| f.normal.normalize }
            areas = inc.map { |f| f.respond_to?(:area) ? f.area.to_f : 1.0 }
            mvec = miter_offset_vector(normals, areas)
            pos = v.position
            p_front[v] = offset_pt(pos, mvec, d_front)
            p_back[v] = offset_pt(pos, mvec, d_back)
          end

          specs = []
          faces.each do |face|
            fn = face.normal.normalize
            f_outer = face.outer_loop.vertices.map { |v| p_front[v] }
            f_holes = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map { |v| p_front[v] } }
            specs << { outer: f_outer, holes: f_holes, material: face.material, back_material: face.back_material, normal: fn }

            b_outer = face.outer_loop.vertices.map { |v| p_back[v] }.reverse
            b_holes = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map { |v| p_back[v] }.reverse }
            specs << { outer: b_outer, holes: b_holes, material: face.back_material || face.material, back_material: face.material, normal: fn.reverse }
          end

          out_grp = BooleanEngine.build_group_from_face_specs!(sandbox, specs)
          out_ents = out_grp.definition.entities

          # Stitch perimeter rim quads and preserve manifold watertight solid
          open_edges.each do |edge|
            adj_face = edge.faces.find(&:valid?)
            next unless adj_face

            v0 = edge.reversed_in?(adj_face) ? edge.end : edge.start
            v1 = edge.reversed_in?(adj_face) ? edge.start : edge.end
            q_pts = [p_back[v0], p_back[v1], p_front[v1], p_front[v0]]
            edge_dir = p_front[v1] - p_front[v0]
            exp_n = edge_dir.length > 1e-6 ? (edge_dir * adj_face.normal.normalize) : adj_face.normal.normalize
            add_rim_quad_or_tris!(out_ents, q_pts, exp_n, adj_face.material, adj_face.back_material)
          end

          BooleanEngine.orient_solid_outward!(out_grp)
          stray = out_ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          out_ents.erase_entities(stray) unless stray.empty?
          out_grp
        end

        def thicken_closed_solid!(sandbox, faces, t_scaled, dir, warnings)
          sign = dir == 'in' ? -1.0 : 1.0
          eff_t = dir == 'center' ? (t_scaled * 0.5) : t_scaled
          if sign.negative?
            warnings << 'Solid closed object offset inward.'
          end

          vert_faces = Hash.new { |h, k| h[k] = [] }
          faces.each { |face| face.vertices.each { |v| vert_faces[v] << face } }

          mapped = {}
          vert_faces.each do |v, inc|
            normals = inc.map { |f| f.normal.normalize }.uniq { |n| [(n.x * 100).round, (n.y * 100).round, (n.z * 100).round] }
            mvec = miter_offset_vector(normals)
            mapped[v] = offset_pt(v.position, mvec, eff_t * sign)
          end

          specs = faces.map do |face|
            outer = face.outer_loop.vertices.map { |v| mapped[v] }
            holes = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map { |v| mapped[v] } }
            { outer: outer, holes: holes, material: face.material, back_material: face.back_material, normal: face.normal.normalize }
          end

          out_grp = BooleanEngine.build_group_from_face_specs!(sandbox, specs)
          BooleanEngine.orient_solid_outward!(out_grp)
          out_grp
        end

        def add_rim_quad_or_tris!(ents, pts, exp_n, mat, bmat)
          p0, p1, p2, p3 = pts
          n = (p1 - p0) * (p2 - p0)
          planar = n.length > 1e-7 && (p3 - p0).dot(n.normalize).abs < 1e-4

          if planar
            f = safe_face(ents, pts)
            if f
              f.reverse! if exp_n.length > 1e-6 && f.normal.dot(exp_n) < 0.0
              f.material = mat if mat
              f.back_material = bmat if bmat
            end
          else
            f1 = safe_face(ents, [p0, p1, p2])
            f2 = safe_face(ents, [p0, p2, p3])
            [f1, f2].compact.each do |f|
              f.reverse! if exp_n.length > 1e-6 && f.normal.dot(exp_n) < 0.0
              f.material = mat if mat
              f.back_material = bmat if bmat
            end
            if f1&.valid? && f2&.valid?
              diag = (f1.edges & f2.edges).first
              if diag&.valid?
                diag.soft = true if diag.respond_to?(:soft=)
                diag.smooth = true if diag.respond_to?(:smooth=)
              end
            end
          end
        end

        def apply_curved_softening!(ents)
          ents.grep(Sketchup::Edge).each do |edge|
            next unless edge.valid? && edge.faces.length == 2

            f1, f2 = edge.faces
            next unless f1.valid? && f2.valid?

            dot = [[f1.normal.dot(f2.normal), -1.0].max, 1.0].min
            ang = Math.acos(dot) * 180.0 / Math::PI
            if ang > 0.5 && ang <= 38.0
              edge.soft = true if edge.respond_to?(:soft=)
              edge.smooth = true if edge.respond_to?(:smooth=)
            end
          end
        end

        def safe_face(ents, pts)
          return nil if pts.length < 3

          ents.add_face(pts)
        rescue StandardError
          nil
        end

        def offset_pt(pt, vec, scalar)
          Geom::Point3d.new(pt.x + (vec.x * scalar), pt.y + (vec.y * scalar), pt.z + (vec.z * scalar))
        end
      end
    end
  end
end
