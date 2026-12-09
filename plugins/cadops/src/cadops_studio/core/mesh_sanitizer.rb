# frozen_string_literal: true

require_relative '../config/constants'
require_relative 'metadata_manager'
require_relative 'transaction_guard'
require_relative 'semantic_selector'

module Bima
  module CadOps
    module MeshSanitizer
      module_function

      def inspect_mesh(definition)
        raise ArgumentError, 'Definisi objek tidak valid.' unless definition && definition.respond_to?(:entities)

        faces = definition.entities.grep(Sketchup::Face).select(&:valid?)
        edges = definition.entities.grep(Sketchup::Edge).select(&:valid?)

        stray = []
        open_boundary = []
        internal_partition = []
        coplanar_redundant = []
        reversed_seams = []
        soft_count = 0
        smooth_count = 0

        edges.each do |edge|
          soft_count += 1 if edge.respond_to?(:soft?) && edge.soft?
          smooth_count += 1 if edge.respond_to?(:smooth?) && edge.smooth?
          adj = edge.faces.select(&:valid?)
          case adj.length
          when 0
            stray << edge
          when 1
            open_boundary << edge
          when 2
            f1, f2 = adj
            n1 = SemanticSelector.face_normal_arr(f1)
            n2 = SemanticSelector.face_normal_arr(f2)
            if SemanticSelector.vec_dot(n1, n2) >= 0.9999 && same_materials?(f1, f2)
              coplanar_redundant << edge
            elsif edge.respond_to?(:reversed_in?) && edge.reversed_in?(f1) == edge.reversed_in?(f2)
              reversed_seams << edge
            end
          else
            internal_partition << edge
          end
        end

        manifold = if definition.respond_to?(:manifold?)
                     !!definition.manifold?
                   else
                     !faces.empty? && stray.empty? && open_boundary.empty? && internal_partition.empty?
                   end

        {
          'face_count' => faces.length,
          'edge_count' => edges.length,
          'stray_edges' => stray.length,
          'open_boundary_edges' => open_boundary.length,
          'internal_partition_edges' => internal_partition.length,
          'coplanar_redundant_edges' => coplanar_redundant.length,
          'reversed_face_seams' => reversed_seams.length,
          'soft_edges' => soft_count,
          'smooth_edges' => smooth_count,
          'solid_ready' => manifold && reversed_seams.empty?,
          '_stray_refs' => stray,
          '_internal_refs' => internal_partition,
          '_coplanar_refs' => coplanar_redundant
        }
      end

      def sanitize!(model, target_ctx, options = {})
        opts = normalize_options(options)
        component_mode = opts.fetch('component_mode', 'reject')
        manage_operation = opts.fetch('manage_operation', true)
        remove_coplanar = opts.fetch('remove_coplanar', true)
        lock_stock = opts.fetch('lock_raw_stock', true)

        unless VALID_COMPONENT_MODES.include?(component_mode)
          raise ArgumentError, "Kebijakan komponen tidak valid: #{component_mode.inspect}."
        end
        raise ArgumentError, "#{target_ctx.name} sedang terkunci." if target_ctx.locked
        raise ArgumentError, "#{target_ctx.name} sedang dalam mode edit aktif." if target_ctx.in_edit_mode

        if target_ctx.shared_definition && component_mode == 'reject'
          raise ArgumentError,
                "Komponen ini dipakai oleh #{target_ctx.instance_count} salinan kembar. " \
                "Pilih component_mode 'unique' (jadikan unik) atau 'shared' (semua salinan)."
        end

        entity = target_ctx.entity
        before = public_report(inspect_mesh(entity.definition))
        removed_stray = 0
        removed_partition_faces = 0
        removed_coplanar = 0
        made_unique = false
        stock_meta = nil

        TransactionGuard.run(model, "#{NAME}: Bersihkan Jaring 3D", manage_operation: manage_operation) do
          if lock_stock
            stock_meta = MetadataManager.lock_raw_stock!(
              entity,
              bounds_mm: target_ctx.world_bounds_mm,
              dominant_material: target_ctx.dominant_material
            )
          end

          if (target_ctx.shared_definition && component_mode == 'unique') ||
             (entity.is_a?(Sketchup::Group) && target_ctx.instance_count > 1)
            entity.make_unique if entity.respond_to?(:make_unique)
            made_unique = true
          end

          defn = entity.definition
          diag = inspect_mesh(defn)

          stray_refs = diag['_stray_refs'].select(&:valid?)
          unless stray_refs.empty?
            defn.entities.erase_entities(stray_refs)
            removed_stray = stray_refs.length
          end

          diag_after_stray = inspect_mesh(defn)
          partition_faces = internal_partition_faces(diag_after_stray['_internal_refs'])
          unless partition_faces.empty?
            defn.entities.erase_entities(partition_faces)
            removed_partition_faces = partition_faces.length
          end

          if remove_coplanar
            diag_after_partition = inspect_mesh(defn)
            coplanar_refs = diag_after_partition['_coplanar_refs'].select(&:valid?)
            unless coplanar_refs.empty?
              defn.entities.erase_entities(coplanar_refs)
              removed_coplanar = coplanar_refs.length
            end
          end

          defn.invalidate_bounds if defn.respond_to?(:invalidate_bounds)
          MetadataManager.record_operation!(
            entity,
            'sanitize_mesh',
            {
              'removed_stray_edges' => removed_stray,
              'removed_partition_faces' => removed_partition_faces,
              'removed_coplanar_edges' => removed_coplanar,
              'made_unique' => made_unique
            }
          )
        end

        after = public_report(inspect_mesh(entity.definition))
        {
          'ok' => true,
          'target_name' => target_ctx.name,
          'persistent_id_path' => target_ctx.persistent_id_path,
          'made_unique' => made_unique,
          'removed_stray_edges' => removed_stray,
          'removed_partition_faces' => removed_partition_faces,
          'removed_coplanar_edges' => removed_coplanar,
          'before' => before,
          'after' => after,
          'raw_stock' => stock_meta || MetadataManager.read_meta(entity)
        }
      end

      # Menutup lubang pada permukaan/objek non-solid (planar + loop non-planar) agar siap menjadi solid utuh.
      def close_holes!(model, target_ctx, options = {})
        opts = normalize_options(options)
        component_mode = opts.fetch('component_mode', 'reject')
        manage_operation = opts.fetch('manage_operation', true)
        lock_stock = opts.fetch('lock_raw_stock', true)

        unless VALID_COMPONENT_MODES.include?(component_mode)
          raise ArgumentError, "Kebijakan komponen tidak valid: #{component_mode.inspect}."
        end
        raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
        raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

        if target_ctx.shared_definition && component_mode == 'reject'
          raise ArgumentError, "Shared component (#{target_ctx.instance_count} copies): choose Unique or Shared."
        end

        entity = target_ctx.entity
        before = public_report(inspect_mesh(entity.definition))
        faces_added = 0
        stray_removed = 0
        made_unique = false
        stock_meta = nil

        TransactionGuard.run(model, "#{NAME}: Close Hole", manage_operation: manage_operation) do
          if lock_stock
            stock_meta = MetadataManager.lock_raw_stock!(
              entity,
              bounds_mm: target_ctx.world_bounds_mm,
              dominant_material: target_ctx.dominant_material
            )
          end

          if (target_ctx.shared_definition && component_mode == 'unique') ||
             (entity.is_a?(Sketchup::Group) && target_ctx.instance_count > 1)
            entity.make_unique if entity.respond_to?(:make_unique)
            made_unique = true
          end

          defn = entity.definition
          ents = defn.entities
          stray = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          unless stray.empty?
            ents.erase_entities(stray)
            stray_removed += stray.length
          end

          before_faces = ents.grep(Sketchup::Face).select(&:valid?)
          open_edges = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.length == 1 }
          open_edges.each do |edge|
            next unless edge.valid? && edge.faces.length == 1 && edge.respond_to?(:find_faces)

            edge.find_faces
          end

          remaining_open = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.length == 1 }
          unless remaining_open.empty?
            trace_open_loops(remaining_open).each do |loop_verts|
              cap_non_planar_loop!(ents, loop_verts)
            end
          end

          after_faces = ents.grep(Sketchup::Face).select(&:valid?)
          new_faces = after_faces - before_faces
          faces_added = new_faces.length

          dom_mat = find_material_by_name(model, target_ctx.dominant_material) || entity.material
          if dom_mat
            new_faces.each { |f| f.material = dom_mat if f.valid? && f.material.nil? }
          end

          stray_end = ents.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
          unless stray_end.empty?
            ents.erase_entities(stray_end)
            stray_removed += stray_end.length
          end

          if defn.respond_to?(:manifold?) && defn.manifold?
            orient_closed_solid!(ents)
          end

          defn.invalidate_bounds if defn.respond_to?(:invalidate_bounds)
          MetadataManager.record_operation!(
            entity,
            'close_holes',
            {
              'faces_added' => faces_added,
              'stray_removed' => stray_removed,
              'made_unique' => made_unique
            }
          )
        end

        after = public_report(inspect_mesh(entity.definition))
        manifold = entity.definition.respond_to?(:manifold?) ? !!entity.definition.manifold? : after['solid_ready']
        {
          'ok' => true,
          'target_name' => target_ctx.name,
          'persistent_id_path' => target_ctx.persistent_id_path,
          'faces_added' => faces_added,
          'stray_removed' => stray_removed,
          'manifold' => manifold,
          'made_unique' => made_unique,
          'before' => before,
          'after' => after,
          'raw_stock' => stock_meta || MetadataManager.read_meta(entity)
        }
      end

      def trace_open_loops(open_edges)
        adj = Hash.new { |h, k| h[k] = [] }
        open_edges.each do |e|
          next unless e.valid?

          adj[e.start] << e
          adj[e.end] << e
        end

        visited = {}
        loops = []
        open_edges.each do |seed|
          next if visited[seed] || !seed.valid?

          visited[seed] = true
          verts = [seed.start, seed.end]
          loop do
            cur = verts.last
            nxt_edge = adj[cur].find { |e| !visited[e] && e.valid? }
            break unless nxt_edge

            visited[nxt_edge] = true
            nxt_v = nxt_edge.start == cur ? nxt_edge.end : nxt_edge.start
            break if nxt_v == verts.first

            verts << nxt_v
          end
          loops << verts if verts.length >= 3
        end
        loops
      end

      def cap_non_planar_loop!(ents, loop_verts)
        pts = loop_verts.map(&:position)
        return if pts.length < 3

        created = begin
                    f = ents.add_face(pts)
                    f ? [f] : []
                  rescue StandardError
                    []
                  end

        if created.empty? && pts.length > 3
          n = pts.length.to_f
          center = Geom::Point3d.new(pts.sum(&:x) / n, pts.sum(&:y) / n, pts.sum(&:z) / n)
          fan_edges = []
          pts.each_with_index do |p0, idx|
            p1 = pts[(idx + 1) % pts.length]
            next if p0.distance(p1).to_f < 1e-4 || p0.distance(center).to_f < 1e-4 || p1.distance(center).to_f < 1e-4

            tri_face = begin
                         ents.add_face([p0, p1, center])
                       rescue StandardError
                         nil
                       end
            next unless tri_face

            created << tri_face
            tri_face.edges.each do |e|
              s = e.start.position
              t = e.end.position
              if s.distance(center).to_f < 1e-4 || t.distance(center).to_f < 1e-4
                fan_edges << e
              end
            end
          end
          fan_edges.uniq.each do |edge|
            next unless edge.valid?

            edge.soft = true if edge.respond_to?(:soft=)
            edge.smooth = true if edge.respond_to?(:smooth=)
          end
        end
        created
      end

      def orient_closed_solid!(ents)
        faces = ents.grep(Sketchup::Face).select(&:valid?)
        return if faces.empty?

        vol6 = 0.0
        faces.each do |face|
          pts = face.vertices.map(&:position)
          next if pts.length < 3

          p0 = pts[0]
          (1...(pts.length - 1)).each do |i|
            p1 = pts[i]
            p2 = pts[i + 1]
            cx = (p1.y * p2.z) - (p1.z * p2.y)
            cy = (p1.z * p2.x) - (p1.x * p2.z)
            cz = (p1.x * p2.y) - (p1.y * p2.x)
            vol6 += (p0.x * cx) + (p0.y * cy) + (p0.z * cz)
          end
        end
        return unless vol6 < -1e-6

        faces.each { |f| f.reverse! if f.valid? && f.respond_to?(:reverse!) }
      end

      # Hapus sekat internal (semua tepinya dipakai >=3 face) agar dua ruang menyatu jadi satu solid.
      def internal_partition_faces(partition_edges)
        return [] if partition_edges.nil? || partition_edges.empty?

        candidates = partition_edges.flat_map { |edge| edge.faces.select(&:valid?) }.uniq
        candidates.select do |face|
          edges = face.respond_to?(:edges) ? face.edges.select(&:valid?) : []
          !edges.empty? && edges.all? { |edge| edge.faces.select(&:valid?).length > 2 }
        end
      end

      def find_material_by_name(model, name)
        return nil if name.nil? || name.to_s.strip.empty? || !model.respond_to?(:materials)

        model.materials.find do |mat|
          mat_name = mat.respond_to?(:display_name) ? mat.display_name : mat.name
          mat_name.to_s == name.to_s
        end
      end

      def public_report(diag)
        diag.reject { |k, _| k.start_with?('_') }
      end

      def same_materials?(f1, f2)
        mat_key(f1.material) == mat_key(f2.material) &&
          mat_key(f1.back_material) == mat_key(f2.back_material)
      end

      def mat_key(material)
        return '' unless material

        return material.display_name.to_s if material.respond_to?(:display_name)
        return material.name.to_s if material.respond_to?(:name)

        material.to_s
      end

      def normalize_options(options)
        return {} unless options.is_a?(Hash)

        options.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end
    end
  end
end
