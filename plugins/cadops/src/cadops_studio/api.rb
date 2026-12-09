# frozen_string_literal: true

require_relative 'config/constants'
require_relative 'core/instance_resolver'
require_relative 'core/metadata_manager'
require_relative 'core/transaction_guard'
require_relative 'core/geometry_writer'
require_relative 'core/semantic_selector'
require_relative 'core/preflight_validator'
require_relative 'core/mesh_sanitizer'
require_relative 'core/boolean_kernel'
require_relative 'core/forma_bridge'
require_relative 'engines/bevel_profiles'
require_relative 'engines/bevel_engine'
require_relative 'engines/deform_engine'
require_relative 'engines/boolean_engine'
require_relative 'engines/mirror_engine'
require_relative 'engines/slice_engine'
require_relative 'engines/shell_engine'
require_relative 'engines/thicken_engine'
require_relative 'engines/loft_engine'

module Bima
  module CadOps
    module API
      module_function

      def capabilities
        CadOps.capabilities.merge(
          'ok' => true,
          'rust_kernel' => Core::BooleanKernel.capabilities,
          'forma' => Core::FormaBridge.capabilities
        )
      end

      def forma_status(forma_path: nil)
        Core::FormaBridge.capabilities(forma_path: forma_path).merge('ok' => true)
      end

      def forma_inspect_selection(model, target_path: nil, target_name: nil,
                                  timeout_s: Core::FormaBridge::DEFAULT_TIMEOUT_S, forma_path: nil)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        triangles_mm = extract_definition_triangles_mm(ctx.entity.definition, ctx.world_transform)
        if triangles_mm.empty?
          raise ArgumentError, "#{ctx.name} tidak memiliki segitiga geometri untuk diperiksa oleh Forma."
        end

        report = Core::FormaBridge.inspect_mesh_triangles(
          triangles_mm,
          timeout_s: timeout_s,
          forma_path: forma_path
        )
        report.merge(
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path,
          'bounds_mm' => ctx.world_bounds_mm
        )
      end

      def forma_generate_group(model, script:, group_name: 'Forma_Part', origin_mm: [0.0, 0.0, 0.0],
                               unit: 'mm', timeout_s: Core::FormaBridge::DEFAULT_TIMEOUT_S,
                               manage_operation: true, forma_path: nil)
        raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model && model.valid?

        origin = parse_origin_mm(origin_mm)
        clean_name = group_name.to_s.strip
        clean_name = 'Forma_Part' if clean_name.empty?

        eval_res = Core::FormaBridge.eval_pipe_to_mesh(
          script,
          unit: unit,
          timeout_s: timeout_s,
          forma_path: forma_path
        )
        specs = build_forma_face_specs(eval_res.fetch('triangles'))
        raise ArgumentError, 'Mesh hasil Forma tidak menghasilkan bidang segitiga yang valid.' if specs.empty?

        created_grp = nil
        face_count = 0
        manifold = false
        bounds_mm = [0.0, 0.0, 0.0]

        TransactionGuard.run(model, "#{NAME}: Forma Generate", manage_operation: manage_operation) do
          container = model.respond_to?(:active_entities) ? model.active_entities : model.entities
          created_grp = container.add_group
          created_grp.name = clean_name if created_grp.respond_to?(:name=)
          unless origin.all? { |v| v.abs < 1e-9 }
            vec_in = Geom::Vector3d.new(origin[0] / MM_PER_INCH, origin[1] / MM_PER_INCH, origin[2] / MM_PER_INCH)
            created_grp.transformation = Geom::Transformation.translation(vec_in)
          end

          ents = created_grp.definition.entities
          created_faces = GeometryWriter.write_faces(ents, specs, with_indices: true)
          created_faces.each do |spec_idx, face|
            next unless face.valid? && specs[spec_idx] && specs[spec_idx][:normal]

            face.reverse! if face.respond_to?(:reverse!) && face.normal.dot(specs[spec_idx][:normal]) < 0.0
          end
          soften_forma_seams!(ents)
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
            'forma_generate',
            {
              'unit' => eval_res['unit'],
              'triangle_count' => eval_res['triangle_count'],
              'runtime_ms' => eval_res['runtime_ms'].round(3)
            }
          )
        end

        pid = created_grp.respond_to?(:persistent_id) ? created_grp.persistent_id.to_s : created_grp.entityID.to_s
        {
          'ok' => true,
          'created_id' => pid,
          'created_name' => clean_name,
          'bounds_mm' => bounds_mm,
          'origin_mm' => origin,
          'triangle_count' => eval_res['triangle_count'],
          'face_count' => face_count,
          'manifold' => manifold,
          'invariants' => eval_res['invariants'],
          'warnings' => eval_res['warnings'],
          'runtime_ms' => eval_res['runtime_ms'],
          'metadata' => MetadataManager.read_meta(created_grp)
        }
      end

      def inspect_target(model, target_path: nil, target_name: nil)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        mesh = MeshSanitizer.public_report(MeshSanitizer.inspect_mesh(ctx.entity.definition))
        meta = MetadataManager.read_meta(ctx.entity)
        max_safe = PreflightValidator.compute_max_safe_bevel_mm(ctx)

        {
          'ok' => true,
          'target' => {
            'name' => ctx.name,
            'definition_name' => ctx.definition_name,
            'kind' => ctx.kind,
            'persistent_id_path' => ctx.persistent_id_path,
            'local_bounds_mm' => ctx.local_bounds_mm,
            'world_bounds_mm' => ctx.world_bounds_mm,
            'min_thickness_mm' => ctx.min_thickness_mm,
            'min_edge_mm' => ctx.min_edge_mm,
            'max_safe_bevel_mm' => max_safe,
            'locked' => ctx.locked,
            'in_edit_mode' => ctx.in_edit_mode,
            'shared_definition' => ctx.shared_definition,
            'instance_count' => ctx.instance_count,
            'manifold' => ctx.manifold,
            'non_uniform_scale' => ctx.non_uniform_scale,
            'dominant_material' => ctx.dominant_material
          },
          'mesh' => mesh,
          'metadata' => meta
        }
      end

      def select_topology(model, predicate:, target_path: nil, target_name: nil, options: {})
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        result = SemanticSelector.query(ctx.entity.definition, predicate: predicate, options: options)

        {
          'ok' => true,
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path,
          'kind' => result['kind'],
          'predicate' => result['predicate'],
          'count' => result['count'],
          'summary' => result['summary']
        }
      end

      def preflight_check(model, operation:, params: {}, component_mode: 'reject', target_path: nil, target_name: nil)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        result = PreflightValidator.check(
          ctx,
          operation: operation,
          params: params,
          component_mode: component_mode
        )
        result.merge(
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path
        )
      end

      def lock_raw_stock(model, target_path: nil, target_name: nil, force: false, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        raise ArgumentError, "#{ctx.name} is locked." if ctx.locked

        meta = nil
        TransactionGuard.run(model, "#{NAME}: Lock BOM", manage_operation: manage_operation) do
          meta = MetadataManager.lock_raw_stock!(
            ctx.entity,
            bounds_mm: ctx.world_bounds_mm,
            dominant_material: ctx.dominant_material,
            force: !!force
          )
        end

        {
          'ok' => true,
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path,
          'metadata' => meta
        }
      end

      def sanitize_mesh(model, target_path: nil, target_name: nil, component_mode: 'reject',
                        remove_coplanar: true, lock_raw_stock: true, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        MeshSanitizer.sanitize!(
          model,
          ctx,
          'component_mode' => component_mode,
          'remove_coplanar' => remove_coplanar,
          'lock_raw_stock' => lock_raw_stock,
          'manage_operation' => manage_operation
        )
      end

      def apply_bevel(model, profile_id: 'fillet', width_mm: 2.0, height_mm: nil, segments: 6,
                      flip: false, invert: false, soften: true, corner_mode: 'round',
                      predicate: 'top_perimeter', target_path: nil, target_name: nil,
                      component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        pred = predicate.to_s.strip
        pred = 'top_perimeter' if pred.empty?
        edges = SemanticSelector.select_edges(ctx.entity.definition, pred)
        edges = Engines::BevelEngine.sharp_edges_in_entities(ctx.entity.definition.entities) if edges.empty? && pred == 'hard_edges'

        w_mm = Float(width_mm)
        h_mm = height_mm.nil? ? w_mm : Float(height_mm)
        raise ArgumentError, 'Width and Height must be greater than 0 mm.' unless w_mm.positive? && h_mm.positive?

        params = {
          profile_id: profile_id.to_s,
          offset_w: w_mm / MM_PER_INCH,
          offset_h: h_mm / MM_PER_INCH,
          link_offsets: height_mm.nil? || (w_mm - h_mm).abs < 1e-6,
          segments: segments.to_i,
          flip: !!flip,
          invert: !!invert,
          soften: !!soften,
          corner_mode: corner_mode.to_s
        }

        res = Engines::BevelEngine.apply!(
          model,
          ctx.entity.definition.entities,
          edges,
          params,
          target_instance: ctx.entity,
          component_mode: component_mode,
          manage_operation: manage_operation,
          bounds_mm: ctx.world_bounds_mm,
          dominant_material: ctx.dominant_material
        )
        res.merge('target_name' => ctx.name, 'persistent_id_path' => ctx.persistent_id_path)
      end

      def apply_deform(model, mode: 'taper', axis: 'Z', amount: 8.0, stretch_mm: 0.0, segments: 12,
                       target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::DeformEngine.apply!(
          model,
          ctx,
          mode: mode,
          axis: axis,
          amount: amount,
          stretch_mm: stretch_mm,
          segments: segments,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_boolean(model, operation: 'subtract', keep_cutter: true,
                        target_path: nil, target_name: nil,
                        cutter_path: nil, cutter_name: nil,
                        component_mode: 'reject', manage_operation: true)
        if target_path.nil? && target_name.nil? && cutter_path.nil? && cutter_name.nil?
          containers = Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
          raise ArgumentError, 'Select 2 objects (Target then Cutter) to run Boolean.' unless containers.length >= 2

          active = model.respond_to?(:active_path) ? Array(model.active_path).select(&:valid?) : []
          target_ctx = InstanceResolver.build_context(model, active + [containers[0]])
          cutter_ctx = InstanceResolver.build_context(model, active + [containers[1]])
        else
          target_ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
          cutter_ctx = InstanceResolver.resolve(model, target_path: cutter_path, target_name: cutter_name)
        end

        Engines::BooleanEngine.apply!(
          model,
          target_ctx,
          cutter_ctx,
          operation: operation,
          keep_cutter: keep_cutter,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_mirror(model, axis: 'X', keep_original: true, target_path: nil, target_name: nil, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::MirrorEngine.apply!(
          model,
          ctx,
          axis: axis,
          keep_original: keep_original,
          manage_operation: manage_operation
        )
      end

      def close_holes(model, target_path: nil, target_name: nil, component_mode: 'reject',
                      lock_raw_stock: true, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        MeshSanitizer.close_holes!(
          model,
          ctx,
          'component_mode' => component_mode,
          'lock_raw_stock' => lock_raw_stock,
          'manage_operation' => manage_operation
        )
      end

      def apply_slice(model, axis: 'X', position_pct: 50.0, keep_mode: 'both',
                      target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::SliceEngine.apply!(
          model,
          ctx,
          axis: axis,
          position_pct: position_pct,
          keep_mode: keep_mode,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_shell(model, thickness_mm: 5.0, open_face: 'top',
                      target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::ShellEngine.apply!(
          model,
          ctx,
          thickness_mm: thickness_mm,
          open_face: open_face,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_thicken(model, thickness_mm: 18.0, direction: 'out',
                        target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        if target_path.nil? && target_name.nil?
          containers = Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
          faces = Array(model.selection).select { |e| e.is_a?(Sketchup::Face) && e.valid? }
          if containers.empty? && !faces.empty?
            return Engines::ThickenEngine.apply_to_faces!(
              model,
              faces,
              thickness_mm: thickness_mm,
              direction: direction,
              manage_operation: manage_operation
            )
          end
        end

        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::ThickenEngine.apply!(
          model,
          ctx,
          thickness_mm: thickness_mm,
          direction: direction,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_loft(model, profile_paths: nil, segments: 6, closed_caps: true, soften: true, manage_operation: true)
        sources = if profile_paths && !Array(profile_paths).empty?
                    Array(profile_paths).map do |p|
                      InstanceResolver.resolve(model, target_path: p.to_s).entity
                    end
                  else
                    faces = Array(model.selection).select { |e| e.is_a?(Sketchup::Face) && e.valid? }
                    faces.length >= 2 ? faces : Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
                  end

        Engines::LoftEngine.apply!(
          model,
          sources,
          segments: segments,
          closed_caps: closed_caps,
          soften: soften,
          manage_operation: manage_operation
        )
      end

      def extract_definition_triangles_mm(definition, world_tr, visited = {})
        return [] unless definition && definition.respond_to?(:entities)

        def_id = definition.respond_to?(:entityID) ? definition.entityID : definition.object_id
        return [] if visited[def_id]

        visited[def_id] = true
        tris = []
        flip_winding = transform_determinant(world_tr) < 0.0

        definition.entities.each do |ent|
          next unless ent.valid?

          if ent.is_a?(Sketchup::Face)
            extract_face_triangles(ent).each do |p0, p1, p2|
              w0 = pt_to_mm(p0.transform(world_tr))
              w1 = pt_to_mm(p1.transform(world_tr))
              w2 = pt_to_mm(p2.transform(world_tr))
              tris << (flip_winding ? [w0, w2, w1] : [w0, w1, w2])
            end
          elsif InstanceResolver.container?(ent)
            tris.concat(extract_definition_triangles_mm(ent.definition, world_tr * ent.transformation, visited))
          end
        end

        visited.delete(def_id)
        tris
      end
      private_class_method :extract_definition_triangles_mm

      def extract_face_triangles(face)
        if face.respond_to?(:mesh) || face.respond_to?(:outer_loop)
          tris = Engines::BooleanEngine.face_tris(face)
          return tris unless tris.empty?
        end

        verts = face.vertices.map(&:position)
        return [] if verts.length < 3

        (1...(verts.length - 1)).map { |i| [verts[0], verts[i], verts[i + 1]] }
      end
      private_class_method :extract_face_triangles

      def pt_to_mm(pt)
        [pt.x.to_f * MM_PER_INCH, pt.y.to_f * MM_PER_INCH, pt.z.to_f * MM_PER_INCH]
      end
      private_class_method :pt_to_mm

      def transform_determinant(tr)
        m = tr.to_a
        (m[0] * ((m[5] * m[10]) - (m[6] * m[9]))) -
          (m[4] * ((m[1] * m[10]) - (m[2] * m[9]))) +
          (m[8] * ((m[1] * m[6]) - (m[2] * m[5])))
      end
      private_class_method :transform_determinant

      def parse_origin_mm(origin_mm)
        return [0.0, 0.0, 0.0] if origin_mm.nil?

        arr = Array(origin_mm).map { |v| Float(v) }
        unless arr.length == 3 && arr.all?(&:finite?)
          raise ArgumentError, 'origin_mm harus berupa array [x, y, z] dalam mm.'
        end

        arr
      rescue TypeError, ArgumentError
        raise ArgumentError, 'origin_mm harus berupa array 3 angka finite dalam mm.'
      end
      private_class_method :parse_origin_mm

      def build_forma_face_specs(triangles_mm)
        point_cache = {}
        specs = []
        triangles_mm.each do |tri|
          pts = tri[0, 3].map do |coord|
            x = coord[0].to_f / MM_PER_INCH
            y = coord[1].to_f / MM_PER_INCH
            z = coord[2].to_f / MM_PER_INCH
            key = [x.round(6), y.round(6), z.round(6)]
            point_cache[key] ||= Geom::Point3d.new(x, y, z)
          end
          p0, p1, p2 = pts
          next if p0.distance(p1) < 1e-5 || p1.distance(p2) < 1e-5 || p2.distance(p0) < 1e-5

          cross = (p1 - p0) * (p2 - p0)
          next if cross.length <= 1e-10

          specs << { outer: pts, normal: cross.normalize }
        end
        specs
      end
      private_class_method :build_forma_face_specs

      def soften_forma_seams!(ents)
        ents.grep(Sketchup::Edge).each do |edge|
          next unless edge.valid? && edge.faces.length == 2

          fa, fb = edge.faces
          next unless fa.valid? && fb.valid?

          dot = [[fa.normal.dot(fb.normal), -1.0].max, 1.0].min
          ang_deg = Math.acos(dot) * 180.0 / Math::PI
          if ang_deg <= 35.0
            edge.soft = true if edge.respond_to?(:soft=)
            edge.smooth = true if edge.respond_to?(:smooth=)
          end
        end
      end
      private_class_method :soften_forma_seams!
    end
  end
end
