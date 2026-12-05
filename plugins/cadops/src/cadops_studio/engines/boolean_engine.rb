# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'
require_relative '../core/geometry_writer'
require_relative '../core/boolean_kernel'

module Bima
  module CadOps
    module Engines
      module BooleanEngine
        OPERATIONS = %w[subtract union intersect split].freeze unless const_defined?(:OPERATIONS, false)
        TOL = 1e-4 unless const_defined?(:TOL, false)
        COPLANAR_TOL = 1e-3 unless const_defined?(:COPLANAR_TOL, false)
        RAY_DIRS = [
          [0.5773502691896257, 0.5773502691896257, 0.5773502691896257],
          [-0.7310552645526478, 0.48737017636843185, 0.47737017636843185],
          [0.3713906763541037, -0.5570860145311556, 0.7427813527082074]
        ].freeze unless const_defined?(:RAY_DIRS, false)

        module_function

        def apply!(model, target_ctx, cutter_ctx, operation: 'subtract', keep_cutter: true,
                   component_mode: 'reject', manage_operation: true)
          op = operation.to_s.strip.downcase
          raise ArgumentError, "Unknown boolean operation: #{operation.inspect}." unless OPERATIONS.include?(op)
          raise ArgumentError, 'Target and cutter must be two different objects.' if target_ctx.entity == cutter_ctx.entity
          raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
          raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

          if target_ctx.shared_definition && component_mode.to_s == 'reject'
            raise ArgumentError, "Shared component (#{target_ctx.instance_count} copies): choose Unique or Shared."
          end

          target = target_ctx.entity
          cutter = cutter_ctx.entity
          made_unique = false
          auto_healed = false
          method_used = 'solid_tools_sandbox'
          @last_classifier_backend = nil
          created_ids = []
          created_names = []

          TransactionGuard.run(model, "#{NAME}: #{op.capitalize}", manage_operation: manage_operation) do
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
            cutter_tr = cutter_ctx.world_transform
            dom_mat = find_material_by_name(model, target_ctx.dominant_material) || target.material
            parent_entities, parent_world_tr = resolve_parent_context(model, target, target_ctx)

            work_tr, work_inv = compute_sandbox_transforms(target, target_tr, cutter, cutter_tr, target_ctx, cutter_ctx)

            sandbox = model.entities.add_group
            sandbox.name = '__CadOps_Boolean_Sandbox__' if sandbox.respond_to?(:name=)
            begin
              a_tr = work_tr * target_tr
              b_tr = work_tr * cutter_tr

              a_grp = bake_into_group!(sandbox, target.definition, a_tr)
              b_grp = bake_into_group!(sandbox, cutter.definition, b_tr)

              healed_a = heal_sandbox_solid!(a_grp)
              healed_b = heal_sandbox_solid!(b_grp)
              auto_healed = healed_a || healed_b

              unless op == 'union'
                unless bounds_overlap?(a_grp.definition.bounds, b_grp.definition.bounds)
                  raise ArgumentError, 'Objects do not overlap. Move Cutter so it intersects Target.'
                end
              end

              both_manifold = solid?(a_grp) && solid?(b_grp) && a_grp.respond_to?(:subtract)

              if both_manifold
                if op == 'split'
                  method_used = 'solid_split'
                  split_groups = run_solid_split!(sandbox, target.definition, a_tr, cutter.definition, b_tr, a_grp, b_grp)
                  write_split_pieces!(
                    split_groups, target, target_tr, parent_entities, parent_world_tr,
                    work_inv, dom_mat, target_ctx, op, created_ids, created_names
                  )
                else
                  result_grp = execute_solid_op(op, a_grp, b_grp)
                  replace_target_geometry!(target, target_tr, work_inv, result_grp, dom_mat)
                end
              else
                method_used = 'mesh_csg_fallback'
                if op == 'split'
                  split_groups = mesh_split_in_sandbox(sandbox, a_grp, b_grp)
                  write_split_pieces!(
                    split_groups, target, target_tr, parent_entities, parent_world_tr,
                    work_inv, dom_mat, target_ctx, op, created_ids, created_names
                  )
                else
                  result_grp = mesh_boolean_in_sandbox(sandbox, op, a_grp, b_grp)
                  replace_target_geometry!(target, target_tr, work_inv, result_grp, dom_mat)
                end
              end

              if !keep_cutter && cutter.valid? && !(cutter.respond_to?(:locked?) && cutter.locked?)
                cutter.erase! if cutter.respond_to?(:erase!)
              end
            ensure
              sandbox.erase! if sandbox && sandbox.respond_to?(:valid?) && sandbox.valid?
            end

            MetadataManager.record_operation!(
              target,
              "boolean_#{op}",
              {
                'cutter' => cutter_ctx.name,
                'method' => method_used,
                'keep_cutter' => !!keep_cutter,
                'made_unique' => made_unique,
                'auto_healed' => auto_healed,
                'created_ids' => created_ids
              }
            )
          end

          {
            'ok' => true,
            'operation' => op,
            'method' => method_used,
            'classifier_backend' => (method_used == 'mesh_csg_fallback' ? (@last_classifier_backend || 'ruby') : 'sketchup_solid_tools'),
            'target_name' => target_ctx.name,
            'cutter_name' => cutter_ctx.name,
            'made_unique' => made_unique,
            'auto_healed' => auto_healed,
            'created_ids' => created_ids,
            'created_names' => created_names
          }
        end

        def bounds_overlap?(bb1, bb2, eps = TOL)
          return true unless bb1 && bb2
          return true if bb1.respond_to?(:valid?) && !bb1.valid?
          return true if bb2.respond_to?(:valid?) && !bb2.valid?

          (bb1.min.x.to_f <= bb2.max.x.to_f + eps) &&
            (bb2.min.x.to_f <= bb1.max.x.to_f + eps) &&
            (bb1.min.y.to_f <= bb2.max.y.to_f + eps) &&
            (bb2.min.y.to_f <= bb1.max.y.to_f + eps) &&
            (bb1.min.z.to_f <= bb2.max.z.to_f + eps) &&
            (bb2.min.z.to_f <= bb1.max.z.to_f + eps)
        end

        def point_in_triangles?(pt, tris, bounds = nil)
          return false if tris.nil? || tris.empty?

          if bounds && bounds.respond_to?(:valid?) && bounds.valid?
            eps = COPLANAR_TOL
            return false if pt.x < bounds.min.x.to_f - eps || pt.x > bounds.max.x.to_f + eps
            return false if pt.y < bounds.min.y.to_f - eps || pt.y > bounds.max.y.to_f + eps
            return false if pt.z < bounds.min.z.to_f - eps || pt.z > bounds.max.z.to_f + eps
          end

          odd_votes = 0
          RAY_DIRS.each do |dx, dy, dz|
            hits = 0
            tris.each do |tri|
              hits += 1 if ray_hits_triangle?(pt, dx, dy, dz, tri)
            end
            odd_votes += 1 if hits.odd?
          end
          odd_votes >= 2
        end

        def ray_hits_triangle?(orig, dx, dy, dz, tri)
          v0, v1, v2 = tri[0], tri[1], tri[2]
          e1x = v1.x - v0.x; e1y = v1.y - v0.y; e1z = v1.z - v0.z
          e2x = v2.x - v0.x; e2y = v2.y - v0.y; e2z = v2.z - v0.z

          px = (dy * e2z) - (dz * e2y)
          py = (dz * e2x) - (dx * e2z)
          pz = (dx * e2y) - (dy * e2x)
          det = (e1x * px) + (e1y * py) + (e1z * pz)
          return false if det.abs < 1e-11

          inv_det = 1.0 / det
          tx = orig.x - v0.x; ty = orig.y - v0.y; tz = orig.z - v0.z
          u = ((tx * px) + (ty * py) + (tz * pz)) * inv_det
          return false if u < -1e-6 || u > 1.0 + 1e-6

          qx = (ty * e1z) - (tz * e1y)
          qy = (tz * e1x) - (tx * e1z)
          qz = (tx * e1y) - (ty * e1x)
          v = ((dx * qx) + (dy * qy) + (dz * qz)) * inv_det
          return false if v < -1e-6 || (u + v) > 1.0 + 1e-6

          t = ((e2x * qx) + (e2y * qy) + (e2z * qz)) * inv_det
          t > 1e-5
        end

        def solid?(group)
          return false unless group && group.valid?
          return group.manifold? if group.respond_to?(:manifold?)

          group.definition.respond_to?(:manifold?) && group.definition.manifold?
        end

        def compute_sandbox_transforms(target, target_tr, cutter, cutter_tr, target_ctx, cutter_ctx)
          bb = Geom::BoundingBox.new
          add_transformed_bounds(bb, target.definition.bounds, target_tr)
          add_transformed_bounds(bb, cutter.definition.bounds, cutter_tr)
          pivot = bb.valid? ? bb.center : Geom::Point3d.new(0, 0, 0)

          shift_tr = Geom::Transformation.translation(Geom::Vector3d.new(-pivot.x, -pivot.y, -pivot.z))
          micro = target_ctx.min_thickness_mm.to_f < 50.0 || cutter_ctx.min_thickness_mm.to_f < 50.0
          scale_factor = micro ? AUTO_SCALE_FACTOR : 1.0
          work_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), scale_factor) * shift_tr
          [work_tr, work_tr.inverse]
        end

        def add_transformed_bounds(bb, local_bb, tr)
          return unless local_bb && (!local_bb.respond_to?(:valid?) || local_bb.valid?)

          pts = [local_bb.min, local_bb.max]
          pts.each { |p| bb.add(p.transform(tr)) }
        end

        def bake_into_group!(sandbox, definition, world_tr)
          grp = sandbox.entities.add_group
          inst = grp.entities.add_instance(definition, world_tr)
          inst.explode if inst && inst.respond_to?(:explode) && inst.valid?

          6.times do
            nested = grp.entities.select do |ent|
              ent.valid? && (ent.is_a?(Sketchup::Group) || ent.is_a?(Sketchup::ComponentInstance))
            end
            break if nested.empty?

            nested.each do |child|
              child.explode if child.valid? && child.respond_to?(:explode)
            end
          end

          grp
        end

        def heal_sandbox_solid!(grp)
          return false unless grp && grp.valid?

          ents = grp.definition.entities
          stray = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          ents.erase_entities(stray) unless stray.empty?

          open_before = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.length == 1 }
          healed = false
          unless open_before.empty?
            open_before.each do |edge|
              next unless edge.valid? && edge.faces.length == 1 && edge.respond_to?(:find_faces)

              found = edge.find_faces
              healed = true if found && found.to_i.positive?
            end
            stray_after = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
            ents.erase_entities(stray_after) unless stray_after.empty?
          end

          if solid?(grp)
            orient_solid_outward!(grp)
          end
          healed
        end

        def orient_solid_outward!(grp)
          faces = grp.definition.entities.grep(Sketchup::Face).select(&:valid?)
          return if faces.empty?

          vol6 = 0.0
          faces.each do |face|
            face_tris(face).each do |p0, p1, p2|
              cx = (p1.y * p2.z) - (p1.z * p2.y)
              cy = (p1.z * p2.x) - (p1.x * p2.z)
              cz = (p1.x * p2.y) - (p1.y * p2.x)
              vol6 += (p0.x * cx) + (p0.y * cy) + (p0.z * cz)
            end
          end

          return unless vol6 < -1e-6

          faces.each { |face| face.reverse! if face.valid? && face.respond_to?(:reverse!) }
        end

        def has_faces?(grp)
          grp && grp.valid? && !grp.definition.entities.grep(Sketchup::Face).select(&:valid?).empty?
        end

        def execute_solid_op(op, a_grp, b_grp)
          result = case op
                   when 'subtract' then b_grp.subtract(a_grp)
                   when 'union' then a_grp.union(b_grp)
                   when 'intersect' then a_grp.intersect(b_grp)
                   end
          return result if has_faces?(result)

          msg = case op
                when 'subtract' then 'Subtract left nothing (Cutter covers entire Target).'
                when 'union' then 'Union produced an empty result.'
                else 'Objects do not share an overlapping volume.'
                end
          raise ArgumentError, msg
        end

        def run_solid_split!(sandbox, target_def, a_tr, cutter_def, b_tr, a_grp, b_grp)
          a_sub = bake_into_group!(sandbox, target_def, a_tr)
          b_sub = bake_into_group!(sandbox, cutter_def, b_tr)
          heal_sandbox_solid!(a_sub)
          heal_sandbox_solid!(b_sub)

          outside_grp = begin
                          g = b_sub.subtract(a_sub)
                          has_faces?(g) ? g : nil
                        rescue StandardError
                          nil
                        end
          inside_grp = begin
                         g = a_grp.intersect(b_grp)
                         has_faces?(g) ? g : nil
                       rescue StandardError
                         nil
                       end

          pieces = []
          pieces.concat(extract_connected_shells(sandbox, outside_grp)) if outside_grp
          pieces.concat(extract_connected_shells(sandbox, inside_grp)) if inside_grp
          raise ArgumentError, 'Split produced no valid pieces.' if pieces.empty?

          pieces
        end

        def extract_connected_shells(sandbox, grp)
          return [] unless has_faces?(grp)

          faces = grp.definition.entities.grep(Sketchup::Face).select(&:valid?)
          return [] if faces.empty?

          visited = {}
          shells = []
          faces.each do |seed|
            next if visited[seed]

            comp = []
            queue = [seed]
            visited[seed] = true
            until queue.empty?
              cur = queue.shift
              comp << cur
              cur.edges.each do |edge|
                next unless edge.valid?

                edge.faces.each do |nbr|
                  next unless nbr.valid? && !visited[nbr]

                  visited[nbr] = true
                  queue << nbr
                end
              end
            end
            shells << comp
          end

          return [grp] if shells.length <= 1

          grp_tr = grp.transformation
          shells.map do |comp_faces|
            specs = comp_faces.map do |face|
              outer_pts = face.outer_loop.vertices.map { |v| v.position.transform(grp_tr) }
              hole_pts = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map { |v| v.position.transform(grp_tr) } }
              {
                outer: outer_pts,
                holes: hole_pts,
                material: face.material,
                back_material: face.back_material,
                normal: face.normal.transform(grp_tr).normalize
              }
            end
            build_group_from_face_specs!(sandbox, specs)
          end.compact
        end

        def write_split_pieces!(pieces, target, target_tr, parent_entities, parent_world_tr,
                                work_inv, dom_mat, target_ctx, _op, created_ids, created_names)
          primary = pieces.first
          replace_target_geometry!(target, target_tr, work_inv, primary, dom_mat)

          base_name = target_ctx.name.to_s.strip
          base_name = 'Part' if base_name.empty?
          pieces[1..].each_with_index do |piece_grp, idx|
            next unless has_faces?(piece_grp)

            split_name = "#{base_name}_Split_#{idx + 1}"
            new_grp = spawn_split_group!(
              parent_entities, parent_world_tr, work_inv, piece_grp,
              split_name, dom_mat, target_ctx
            )
            next unless new_grp && new_grp.valid?

            pid = new_grp.respond_to?(:persistent_id) ? new_grp.persistent_id.to_s : new_grp.entityID.to_s
            created_ids << pid
            created_names << split_name
          end
        end

        def spawn_split_group!(parent_entities, parent_world_tr, work_inv, shell_grp, split_name, dom_mat, target_ctx)
          new_grp = parent_entities.add_group
          new_grp.name = split_name if new_grp.respond_to?(:name=)
          local_tr = parent_world_tr.inverse * work_inv * shell_grp.transformation
          inst = new_grp.entities.add_instance(shell_grp.definition, local_tr)
          inst.explode if inst && inst.respond_to?(:explode) && inst.valid?

          stray = new_grp.definition.entities.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          new_grp.definition.entities.erase_entities(stray) unless stray.empty?
          inherit_dominant_material!(new_grp.definition.entities, dom_mat) if dom_mat
          new_grp.definition.invalidate_bounds if new_grp.definition.respond_to?(:invalidate_bounds)

          MetadataManager.lock_raw_stock!(
            new_grp,
            bounds_mm: target_ctx.world_bounds_mm,
            dominant_material: target_ctx.dominant_material
          )
          new_grp
        end

        def replace_target_geometry!(target, target_tr, work_inv, result_grp, dom_mat)
          result_world_tr = work_inv * result_grp.transformation
          local_tr = target_tr.inverse * result_world_tr
          target_ents = target.definition.entities
          old_ents = target_ents.to_a
          inserted = target_ents.add_instance(result_grp.definition, local_tr)
          target_ents.erase_entities(old_ents) unless old_ents.empty?
          inserted.explode if inserted && inserted.respond_to?(:valid?) && inserted.valid? && inserted.respond_to?(:explode)

          stray = target_ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          target_ents.erase_entities(stray) unless stray.empty?
          inherit_dominant_material!(target_ents, dom_mat) if dom_mat
          target.definition.invalidate_bounds if target.definition.respond_to?(:invalidate_bounds)
        end

        def resolve_parent_context(model, target, target_ctx)
          parent = target.respond_to?(:parent) ? target.parent : nil
          parent_entities = if parent && parent.respond_to?(:entities)
                              parent.entities
                            else
                              model.entities
                            end
          ancestors = target_ctx.path.length > 1 ? target_ctx.path[0...-1] : []
          parent_tr = ancestors.reduce(Geom::Transformation.new) { |acc, node| acc * node.transformation }
          [parent_entities, parent_tr]
        end

        def mesh_boolean_in_sandbox(sandbox, op, a_grp, b_grp)
          a_cut = bake_into_group!(sandbox, a_grp.definition, a_grp.transformation)
          b_cut = bake_into_group!(sandbox, b_grp.definition, b_grp.transformation)
          intersect_pair!(a_cut, b_grp, b_cut, a_grp)

          a_tris = triangulate_group(a_grp)
          b_tris = triangulate_group(b_grp)
          a_bb = a_grp.definition.bounds
          b_bb = b_grp.definition.bounds

          specs = select_csg_face_specs(op, a_cut, b_tris, b_bb, b_cut, a_tris, a_bb)
          raise ArgumentError, "Mesh boolean '#{op}' produced an empty result." if specs.empty?

          res_grp = build_group_from_face_specs!(sandbox, specs)
          raise ArgumentError, "Mesh boolean '#{op}' failed to build faces." unless has_faces?(res_grp)

          heal_sandbox_solid!(res_grp)
          res_grp
        end

        def mesh_split_in_sandbox(sandbox, a_grp, b_grp)
          a_cut = bake_into_group!(sandbox, a_grp.definition, a_grp.transformation)
          b_cut = bake_into_group!(sandbox, b_grp.definition, b_grp.transformation)
          intersect_pair!(a_cut, b_grp, b_cut, a_grp)

          b_faces = b_grp.definition.entities.grep(Sketchup::Face).select(&:valid?)
          if planar_sheet?(b_faces)
            pieces = planar_sheet_split!(sandbox, a_cut, b_faces.first)
            return pieces unless pieces.empty?
          end

          a_tris = triangulate_group(a_grp)
          b_tris = triangulate_group(b_grp)
          a_bb = a_grp.definition.bounds
          b_bb = b_grp.definition.bounds

          a_faces, a_queries = build_face_queries(a_cut)
          b_faces, b_queries = build_face_queries(b_cut, id_offset: a_faces.length)
          a_classes, b_classes, engine_used = classify_pair(
            a_queries, b_tris, b_bb,
            b_queries, a_tris, a_bb
          )
          @last_classifier_backend = engine_used

          sub_specs = build_csg_face_specs('subtract', a_faces, a_classes, b_faces, b_classes)
          int_specs = build_csg_face_specs('intersect', a_faces, a_classes, b_faces, b_classes)

          pieces = []
          [sub_specs, int_specs].each do |specs|
            next if specs.empty?

            g = build_group_from_face_specs!(sandbox, specs)
            next unless has_faces?(g)

            heal_sandbox_solid!(g)
            pieces << g
          end
          raise ArgumentError, 'Split produced no overlapping pieces.' if pieces.empty?

          pieces
        end

        def intersect_pair!(a_cut, b_ref, b_cut, a_ref)
          id_tr = Geom::Transformation.new
          a_ents = a_cut.definition.entities
          b_ents = b_cut.definition.entities
          if a_ents.respond_to?(:intersect_with)
            a_ents.intersect_with(false, id_tr, a_ents, id_tr, false, b_ref.definition.entities.to_a)
            b_ents.intersect_with(false, id_tr, b_ents, id_tr, false, a_ref.definition.entities.to_a)
          end
        end

        def planar_sheet?(faces)
          return false if faces.empty?

          ref = faces.first
          ref_n = ref.normal.normalize
          ref_p = ref.vertices.first.position
          faces.all? do |f|
            next false if f.normal.normalize.dot(ref_n).abs < 0.999

            d = (f.vertices.first.position - ref_p).dot(ref_n).abs
            d <= COPLANAR_TOL
          end
        end

        def planar_sheet_split!(sandbox, a_cut, sheet_face)
          plane_n = sheet_face.normal.normalize
          plane_p = sheet_face.vertices.first.position
          pos_specs = []
          neg_specs = []

          a_cut.definition.entities.grep(Sketchup::Face).select(&:valid?).each do |face|
            pt = face_interior_point(face)
            signed = (pt - plane_p).dot(plane_n)
            spec = face_to_spec(face)
            if signed >= 0.0
              pos_specs << spec
            else
              neg_specs << spec
            end
          end

          return [] if pos_specs.empty? || neg_specs.empty?

          [pos_specs, neg_specs].filter_map do |specs|
            g = build_group_from_face_specs!(sandbox, specs)
            next unless has_faces?(g)

            heal_sandbox_solid!(g)
            g
          end
        end

        def select_csg_face_specs(op, a_cut, b_tris, b_bb, b_cut, a_tris, a_bb, backend: :auto, worker_path: nil)
          a_faces, a_queries = build_face_queries(a_cut)
          b_faces, b_queries = build_face_queries(b_cut, id_offset: a_faces.length)
          a_classes, b_classes, engine_used = classify_pair(
            a_queries, b_tris, b_bb,
            b_queries, a_tris, a_bb,
            backend: backend,
            worker_path: worker_path
          )
          @last_classifier_backend = engine_used
          build_csg_face_specs(op, a_faces, a_classes, b_faces, b_classes)
        end

        def build_face_queries(cut_grp, id_offset: 0)
          faces = cut_grp.definition.entities.grep(Sketchup::Face).select(&:valid?)
          queries = faces.each_with_index.map do |face, idx|
            {
              face_id: id_offset + idx,
              point: face_interior_point(face),
              normal: face.normal.normalize
            }
          end
          [faces, queries]
        end

        def classify_pair(a_queries, b_tris, b_bb, b_queries, a_tris, a_bb, backend: :auto, worker_path: nil)
          mode = backend.to_sym
          work_units = (a_queries.length * b_tris.length) + (b_queries.length * a_tris.length)
          use_rust = case mode
                     when :rust then true
                     when :ruby then false
                     else
                       work_units >= Core::BooleanKernel::RUST_WORK_THRESHOLD &&
                         Core::BooleanKernel.available?(worker_path: worker_path)
                     end

          if use_rust
            begin
              res = Core::BooleanKernel.classify_boolean(
                a_tris: a_tris,
                a_bounds: a_bb,
                b_tris: b_tris,
                b_bounds: b_bb,
                a_queries: a_queries,
                b_queries: b_queries,
                worker_path: worker_path
              )
              return [res['a_classes'], res['b_classes'], 'rust_kernel']
            rescue Core::BooleanKernel::Error
              raise if mode == :rust
            end
          end

          a_classes = {}
          a_queries.each do |q|
            a_classes[q[:face_id]] = classify_point_normal_ruby(q[:point], q[:normal], b_tris, b_bb)
          end

          b_classes = {}
          b_queries.each do |q|
            b_classes[q[:face_id]] = classify_point_normal_ruby(q[:point], q[:normal], a_tris, a_bb)
          end

          [a_classes, b_classes, 'ruby']
        end

        def build_csg_face_specs(op, a_faces, a_classes, b_faces, b_classes)
          specs = []

          a_faces.each_with_index do |face, idx|
            cls = a_classes.fetch(idx)
            keep = case op
                   when 'subtract' then cls == :outside || cls == :coplanar_opp
                   when 'union' then cls == :outside || cls == :coplanar_same
                   when 'intersect' then cls == :inside || cls == :coplanar_same
                   else false
                   end
            specs << face_to_spec(face) if keep
          end

          offset = a_faces.length
          b_faces.each_with_index do |face, idx|
            cls = b_classes.fetch(offset + idx)
            keep, flip = case op
                         when 'subtract' then [cls == :inside, true]
                         when 'union' then [cls == :outside, false]
                         when 'intersect' then [cls == :inside, false]
                         else [false, false]
                         end
            specs << face_to_spec(face, reverse: flip) if keep
          end

          specs
        end

        def classify_face_against_mesh(face, other_tris, other_bb)
          pt = face_interior_point(face)
          fn = face.normal.normalize
          classify_point_normal_ruby(pt, fn, other_tris, other_bb)
        end

        def classify_point_normal_ruby(pt, fn, other_tris, other_bb)
          other_tris.each do |tri|
            tn = tri[3]
            dot = fn.dot(tn)
            next unless dot.abs >= 0.995

            dist = (pt - tri[0]).dot(tn).abs
            next unless dist <= COPLANAR_TOL
            next unless point_in_triangle_3d?(pt, tri[0], tri[1], tri[2], tn)

            return dot >= 0.0 ? :coplanar_same : :coplanar_opp
          end

          point_in_triangles?(pt, other_tris, other_bb) ? :inside : :outside
        end

        def face_to_spec(face, reverse: false)
          outer_pts = face.outer_loop.vertices.map(&:position)
          hole_pts = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map(&:position) }
          normal = face.normal.normalize
          if reverse
            outer_pts = outer_pts.reverse
            hole_pts = hole_pts.map(&:reverse)
            normal = normal.reverse
          end
          {
            outer: outer_pts,
            holes: hole_pts,
            material: face.material,
            back_material: face.back_material,
            normal: normal
          }
        end

        def build_group_from_face_specs!(sandbox, specs)
          grp = sandbox.entities.add_group
          ents = grp.definition.entities
          created = GeometryWriter.write_faces(ents, specs)
          created.each_with_index do |face, idx|
            next unless face.valid? && specs[idx] && specs[idx][:normal]

            face.reverse! if face.normal.dot(specs[idx][:normal]) < 0.0
          end
          stray = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          ents.erase_entities(stray) unless stray.empty?
          grp
        end

        def triangulate_group(grp)
          tris = []
          grp.definition.entities.grep(Sketchup::Face).select(&:valid?).each do |face|
            tn = face.normal.normalize
            face_tris(face).each { |p0, p1, p2| tris << [p0, p1, p2, tn] }
          end
          tris
        end

        def face_tris(face)
          if face.respond_to?(:mesh)
            pm = face.mesh(0)
            pts = pm.points
            out = []
            pm.polygons.each do |poly|
              next unless poly.length >= 3

              p0 = pts[poly[0].abs - 1]
              (1...(poly.length - 1)).each do |i|
                p1 = pts[poly[i].abs - 1]
                p2 = pts[poly[i + 1].abs - 1]
                out << [p0, p1, p2] if p0 && p1 && p2
              end
            end
            return out unless out.empty?
          end

          verts = face.outer_loop.vertices.map(&:position)
          return [] if verts.length < 3

          (1...(verts.length - 1)).map { |i| [verts[0], verts[i], verts[i + 1]] }
        end

        def face_interior_point(face)
          tris = face_tris(face)
          if !tris.empty?
            best = tris.max_by { |p0, p1, p2| ((p1 - p0) * (p2 - p0)).length }
            return Geom::Point3d.new(
              (best[0].x + best[1].x + best[2].x) / 3.0,
              (best[0].y + best[1].y + best[2].y) / 3.0,
              (best[0].z + best[1].z + best[2].z) / 3.0
            )
          end

          verts = face.vertices
          n = [verts.length, 1].max.to_f
          Geom::Point3d.new(
            verts.sum { |v| v.position.x } / n,
            verts.sum { |v| v.position.y } / n,
            verts.sum { |v| v.position.z } / n
          )
        end

        def point_in_triangle_3d?(pt, a, b, c, normal)
          [
            [a, b],
            [b, c],
            [c, a]
          ].all? do |p0, p1|
            ((p1 - p0) * (pt - p0)).dot(normal) >= -1e-4
          end
        end

        def inherit_dominant_material!(entities, material)
          entities.grep(Sketchup::Face).each do |face|
            next unless face.valid?

            face.material = material if face.material.nil?
          end
        end

        def find_material_by_name(model, name)
          return nil if name.nil? || name.to_s.strip.empty? || !model.respond_to?(:materials)

          model.materials.find do |mat|
            mat_name = mat.respond_to?(:display_name) ? mat.display_name : mat.name
            mat_name.to_s == name.to_s
          end
        end
      end
    end
  end
end
