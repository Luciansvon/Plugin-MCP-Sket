# frozen_string_literal: true

module Luciansvon
  module StressTest
    # Extracts watertight triangle meshes, SketchUp Face/Edge picking metadata,
    # multi-part assembly decompositions, automatic/manual joint contacts, and
    # structural connectivity graphs in world millimeter coordinates.
    module SolidExporter
      INCH_TO_MM = 25.4 unless const_defined?(:INCH_TO_MM, false)
      WELD_GRID = 10_000.0 unless const_defined?(:WELD_GRID, false)
      DEFAULT_GAP_TOLERANCE_MM = 1.5 unless const_defined?(:DEFAULT_GAP_TOLERANCE_MM, false)
      MAX_CONTACT_SAMPLES = 160 unless const_defined?(:MAX_CONTACT_SAMPLES, false)

      class ExportError < StandardError
        attr_reader :code

        def initialize(code, message)
          super(message)
          @code = code.to_s
        end
      end

      module_function

      def extract(model:, entity:, support_pick:, load_pick:)
        validate_solid_container!(entity)

        base_tx = base_world_transform(model, entity)
        vertices_mm = []
        vertex_lookup = {}
        triangles = []
        leaf_lookup = {}

        collect_geometry(
          definition_entities(entity),
          base_tx,
          vertices_mm,
          vertex_lookup,
          triangles,
          leaf_lookup
        )

        heal_manifold_triangles!(vertices_mm, triangles)
        validate_closed_manifold!(vertices_mm, triangles)

        support_region = resolve_region(
          pick: support_pick,
          leaf_lookup: leaf_lookup,
          role_label: 'tumpuan',
          require_face: true
        )
        load_region = resolve_region(
          pick: load_pick,
          leaf_lookup: leaf_lookup,
          role_label: 'beban',
          require_face: false
        )

        {
          part_name: extract_part_name(entity),
          target_pid: entity.respond_to?(:persistent_id) ? entity.persistent_id : nil,
          vertices_mm: vertices_mm,
          triangles: triangles,
          support: support_region,
          load: load_region
        }
      end

      # Extracts mesh, sorted bounding dimensions, and clickable Face/Edge regions
      # once for the standalone WebGL2 Studio viewport without keeping SketchUp busy.
      # Automatically promotes wrapper containers without direct faces that contain
      # 2+ solid sub-parts into the multi-part assembly format.
      def extract_studio_model(model:, entity:)
        validate_solid_container!(entity)

        unless direct_faces_present?(entity)
          leaves = collect_leaf_part_containers(entity, base_world_transform(model, entity))
          if leaves.length >= 2
            entity_pid = entity.respond_to?(:persistent_id) ? entity.persistent_id : nil
            return extract_studio_assembly(
              model: model,
              entities: [entity],
              assembly_name: extract_part_name(entity),
              target_pid: entity_pid
            )
          end
        end

        base_tx = base_world_transform(model, entity)
        vertices_mm = []
        vertex_lookup = {}
        triangles = []
        tri_face_indices = []
        leaf_lookup = {}
        pickable_faces = []
        pickable_edges = []
        seen_edges = {}

        collect_geometry(
          definition_entities(entity),
          base_tx,
          vertices_mm,
          vertex_lookup,
          triangles,
          leaf_lookup,
          pickable_faces: pickable_faces,
          pickable_edges: pickable_edges,
          seen_edges: seen_edges,
          tri_face_indices: tri_face_indices
        )

        heal_manifold_triangles!(
          vertices_mm,
          triangles,
          tri_face_indices: tri_face_indices,
          pickable_faces: pickable_faces
        )
        validate_closed_manifold!(vertices_mm, triangles, pickable_faces: pickable_faces)

        part_id = 'part-1'
        part_name = extract_part_name(entity)
        target_pid = entity.respond_to?(:persistent_id) ? entity.persistent_id : nil
        stamp_pickables_with_part!(pickable_faces, pickable_edges, part_id: part_id, part_name: part_name)

        dims = compute_dimensions_mm(vertices_mm, local_axes: extract_local_axes(base_tx))
        bbox = compute_bbox_mm(vertices_mm)
        local_axes = extract_local_axes(base_tx)
        sig = compute_entities_signature([entity], model: model)
        single_part = {
          id: part_id,
          pid: target_pid,
          name: part_name,
          dimensions_mm: dims,
          bbox_mm: bbox,
          local_axes: local_axes,
          vertex_start: 0,
          vertex_count: vertices_mm.length,
          tri_start: 0,
          tri_count: triangles.length,
          vertices_mm: vertices_mm,
          triangles: triangles,
          pickable_faces: pickable_faces,
          pickable_edges: pickable_edges
        }

        {
          source: 'sketchup',
          is_assembly: false,
          part_name: part_name,
          target_pid: target_pid,
          geometry_signature: sig,
          local_axes: local_axes,
          dimensions_mm: dims,
          bbox_mm: bbox,
          vertices_mm: vertices_mm,
          triangles: triangles,
          vertex_part_indices: Array.new(vertices_mm.length, 0),
          tri_part_indices: Array.new(triangles.length, 0),
          pickable_faces: pickable_faces,
          pickable_edges: pickable_edges,
          parts: [single_part],
          joints: []
        }
      end

      # Extracts a multi-part assembly from one or more SketchUp Group/ComponentInstance
      # containers by recursively expanding wrappers that have no direct faces into
      # validated watertight leaf solid parts in world millimeter coordinates.
      def extract_studio_assembly(model:, entities:, assembly_name: nil, target_pid: nil, detect_joints: true)
        leaves = prepare_studio_assembly_leaves(model: model, entities: entities)
        multi_part = leaves.length > 1
        part_records = leaves.each_with_index.map do |(leaf_entity, leaf_tx), idx|
          extract_single_leaf_part(
            leaf_entity: leaf_entity,
            leaf_tx: leaf_tx,
            part_index: idx,
            multi_part: multi_part
          )
        end
        joints = detect_joints && multi_part ? detect_assembly_joints(parts: part_records.map { |r| r[:part] }) : []
        studio = finalize_studio_assembly(
          part_records: part_records,
          assembly_name: assembly_name,
          target_pid: target_pid,
          joints: joints
        )
        studio[:geometry_signature] = compute_entities_signature(entities, model: model)
        studio
      end

      def prepare_studio_assembly_leaves(model:, entities:)
        containers = entities.is_a?(Array) ? entities.compact : Array(entities).compact
        if containers.empty?
          raise ExportError.new('ERR_INVALID_SOLID', 'Pilih minimal satu Grup atau Komponen solid yang tertutup rapat.')
        end

        leaves = []
        containers.each do |entity|
          validate_solid_container!(entity)
          leaves.concat(collect_leaf_part_containers(entity, base_world_transform(model, entity)))
        end

        if leaves.empty?
          raise ExportError.new('ERR_NON_WATERTIGHT_MESH', 'Tidak ditemukan bagian solid tertutup di dalam pilihan.')
        end

        leaves
      end

      def extract_single_leaf_part(leaf_entity:, leaf_tx:, part_index:, multi_part:)
        part_id = "part-#{part_index + 1}"
        part_name = extract_part_name(leaf_entity)
        part_pid = leaf_entity.respond_to?(:persistent_id) ? leaf_entity.persistent_id : nil

        p_verts = []
        p_vlookup = {}
        p_tris = []
        p_tri_faces = []
        p_leaf_lookup = {}
        p_faces = []
        p_edges = []
        p_seen_edges = {}

        collect_geometry(
          definition_entities(leaf_entity),
          leaf_tx,
          p_verts,
          p_vlookup,
          p_tris,
          p_leaf_lookup,
          pickable_faces: p_faces,
          pickable_edges: p_edges,
          seen_edges: p_seen_edges,
          tri_face_indices: p_tri_faces
        )

        begin
          heal_manifold_triangles!(
            p_verts,
            p_tris,
            tri_face_indices: p_tri_faces,
            pickable_faces: p_faces
          )
          validate_closed_manifold!(p_verts, p_tris, pickable_faces: p_faces)
        rescue ExportError => e
          raise ExportError.new(e.code, "Bagian \"#{part_name}\": #{e.message}")
        end

        stamp_pickables_with_part!(
          p_faces,
          p_edges,
          part_id: part_id,
          part_name: part_name,
          prefix_ids: multi_part
        )

        local_axes = extract_local_axes(leaf_tx)
        {
          part_index: part_index,
          part: {
            id: part_id,
            pid: part_pid,
            name: part_name,
            dimensions_mm: compute_dimensions_mm(p_verts, local_axes: local_axes),
            bbox_mm: compute_bbox_mm(p_verts),
            local_axes: local_axes,
            vertex_start: 0,
            vertex_count: p_verts.length,
            tri_start: 0,
            tri_count: p_tris.length,
            vertices_mm: p_verts,
            triangles: p_tris,
            pickable_faces: p_faces,
            pickable_edges: p_edges
          }
        }
      end

      def finalize_studio_assembly(part_records:, assembly_name: nil, target_pid: nil, joints: [])
        multi_part = part_records.length > 1
        global_vertices_mm = []
        global_triangles = []
        vertex_part_indices = []
        tri_part_indices = []
        global_pickable_faces = []
        global_pickable_edges = []
        parts = []

        part_records.each_with_index do |rec, idx|
          part = rec.is_a?(Hash) && rec[:part] ? rec[:part] : rec
          p_verts = part[:vertices_mm] || []
          p_tris = part[:triangles] || []
          p_faces = part[:pickable_faces] || []
          p_edges = part[:pickable_edges] || []

          v_offset = global_vertices_mm.length
          t_offset = global_triangles.length

          p_verts.each do |v|
            global_vertices_mm << v
            vertex_part_indices << idx
          end
          p_tris.each do |a, b, c|
            global_triangles << [a + v_offset, b + v_offset, c + v_offset]
            tri_part_indices << idx
          end

          p_faces.each do |face|
            global_pickable_faces << face.merge(tri_start: t_offset + face[:tri_start])
          end
          p_edges.each { |edge| global_pickable_edges << edge }

          parts << part.merge(
            vertex_start: v_offset,
            vertex_count: p_verts.length,
            tri_start: t_offset,
            tri_count: p_tris.length
          )
        end

        resolved_name = assembly_name.to_s.strip
        if resolved_name.empty?
          resolved_name = multi_part ? "Perakitan #{parts.length} Bagian" : parts[0][:name]
        end

        resolved_pid = target_pid
        if resolved_pid.nil?
          resolved_pid = multi_part ? "assembly:#{parts.map { |p| p[:pid] || p[:id] }.join(',')}" : parts[0][:pid]
        end

        single_axes = (!multi_part && parts[0]) ? parts[0][:local_axes] : nil
        {
          source: 'sketchup',
          is_assembly: multi_part,
          part_name: resolved_name,
          target_pid: resolved_pid,
          local_axes: single_axes,
          dimensions_mm: compute_dimensions_mm(global_vertices_mm, local_axes: single_axes),
          bbox_mm: compute_bbox_mm(global_vertices_mm),
          vertices_mm: global_vertices_mm,
          triangles: global_triangles,
          vertex_part_indices: vertex_part_indices,
          tri_part_indices: tri_part_indices,
          pickable_faces: global_pickable_faces,
          pickable_edges: global_pickable_edges,
          parts: parts,
          joints: Array(joints)
        }
      end

      # Builds a solver-ready export hash from an imported Studio snapshot (SketchUp or STL)
      # without touching SketchUp entities again.
      def extract_from_snapshot(snapshot:, support_pick:, load_pick:)
        unless snapshot.is_a?(Hash)
          raise ExportError.new('ERR_INVALID_SOLID', 'Model Studio belum dimuat.')
        end

        raw_verts = snapshot[:vertices_mm] || snapshot['vertices_mm'] || []
        raw_tris = snapshot[:triangles] || snapshot['triangles'] || []
        vertices_mm = raw_verts.map { |v| [v[0].to_f, v[1].to_f, v[2].to_f] }
        triangles = raw_tris.map { |t| [t[0].to_i, t[1].to_i, t[2].to_i] }

        heal_manifold_triangles!(vertices_mm, triangles)
        validate_closed_manifold!(vertices_mm, triangles)

        support_region = resolve_region(
          pick: support_pick,
          leaf_lookup: {},
          role_label: 'tumpuan',
          require_face: true
        )
        load_region = resolve_region(
          pick: load_pick,
          leaf_lookup: {},
          role_label: 'beban',
          require_face: false
        )

        {
          part_name: (snapshot[:part_name] || snapshot['part_name'] || 'Komponen').to_s,
          target_pid: snapshot[:target_pid] || snapshot['target_pid'],
          vertices_mm: vertices_mm,
          triangles: triangles,
          support: support_region,
          load: load_region
        }
      end

      # Builds a solver-ready multi-part assembly payload from a Studio snapshot without
      # touching SketchUp entities, filtering ignored parts, validating closed manifolds,
      # resolving multi-support/load picks, and detecting/merging assembly joints.
      def extract_assembly_from_snapshot(snapshot:, support_picks:, load_picks:,
                                         part_materials: {}, ignored_part_ids: [],
                                         joint_modes: {}, manual_joints: [],
                                         gap_tolerance_mm: DEFAULT_GAP_TOLERANCE_MM,
                                         joints: nil, skip_heal: false)
        unless snapshot.is_a?(Hash)
          raise ExportError.new('ERR_INVALID_SOLID', 'Model perakitan Studio belum dimuat.')
        end

        ignored_set = build_id_set(ignored_part_ids)
        raw_parts = extract_parts_from_snapshot(snapshot)
        active_parts = raw_parts.reject { |part| ignored_set[part[:id]] }
        if active_parts.empty?
          raise ExportError.new('ERR_INVALID_SOLID', 'Minimal harus ada satu bagian aktif yang dapat dianalisis.')
        end

        combined_verts = []
        combined_tris = []
        exported_parts = []
        mat_map = part_materials.is_a?(Hash) ? part_materials : {}

        active_parts.each do |part|
          p_verts = part[:vertices_mm]
          p_tris = part[:triangles]
          unless skip_heal
            begin
              heal_manifold_triangles!(p_verts, p_tris)
              validate_closed_manifold!(p_verts, p_tris)
            rescue ExportError => e
              raise ExportError.new(e.code, "Bagian \"#{part[:name]}\": #{e.message}")
            end
          end

          v_offset = combined_verts.length
          combined_verts.concat(p_verts)
          p_tris.each { |a, b, c| combined_tris << [a + v_offset, b + v_offset, c + v_offset] }

          mat_override = mat_map[part[:id]] || mat_map[part[:id].to_sym]
          exported_parts << part.merge(
            material: mat_override,
            bbox_mm: part[:bbox_mm] || compute_bbox_mm(p_verts),
            dimensions_mm: part[:dimensions_mm] || compute_dimensions_mm(p_verts)
          )
        end

        s_picks = normalize_pick_array(support_picks)
        l_picks = normalize_pick_array(load_picks)
        raise ExportError.new('ERR_MISSING_PICK', 'Daerah tumpuan belum dipilih.') if s_picks.empty?
        raise ExportError.new('ERR_MISSING_PICK', 'Daerah beban belum dipilih.') if l_picks.empty?

        resolved_supports = s_picks.map do |pick|
          resolve_assembly_pick(
            pick: pick,
            active_parts: exported_parts,
            ignored_set: ignored_set,
            all_parts: raw_parts,
            role_label: 'tumpuan',
            require_face: true
          )
        end

        resolved_loads = l_picks.map do |pick|
          resolve_assembly_pick(
            pick: pick,
            active_parts: exported_parts,
            ignored_set: ignored_set,
            all_parts: raw_parts,
            role_label: 'beban',
            require_face: false
          )
        end

        resolved_joints = if joints.is_a?(Array)
                            apply_joint_modes(joints: joints, joint_modes: joint_modes)
                          else
                            detect_assembly_joints(
                              parts: exported_parts,
                              tolerance_mm: gap_tolerance_mm,
                              ignored_part_ids: ignored_part_ids,
                              joint_modes: joint_modes,
                              manual_joints: manual_joints
                            )
                          end

        connectivity = check_assembly_connectivity(
          parts: exported_parts,
          joints: resolved_joints,
          support_picks: resolved_supports,
          load_picks: resolved_loads,
          ignored_part_ids: ignored_part_ids
        )

        default_name = exported_parts.length > 1 ? "Perakitan #{exported_parts.length} Bagian" : exported_parts[0][:name]
        {
          part_name: (snapshot[:part_name] || snapshot['part_name'] || default_name).to_s,
          target_pid: snapshot[:target_pid] || snapshot['target_pid'],
          is_assembly: exported_parts.length > 1,
          vertices_mm: combined_verts,
          triangles: combined_tris,
          parts: exported_parts,
          joints: resolved_joints,
          supports: resolved_supports,
          loads: resolved_loads,
          support: resolved_supports.first,
          load: resolved_loads.first,
          connectivity: connectivity
        }
      end

      # Detects proximate surface contacts between active assembly parts within
      # `tolerance_mm`, extracts 2..3 knockdown lock points along each contact span,
      # applies `joint_modes`, and merges `manual_joints` (marked `manual: true`).
      def detect_assembly_joints(parts:, tolerance_mm: DEFAULT_GAP_TOLERANCE_MM,
                                 ignored_part_ids: [], joint_modes: {}, manual_joints: [])
        tol = [tolerance_mm.to_f, 0.0].max
        ignored_set = build_id_set(ignored_part_ids)
        modes_hash = joint_modes.is_a?(Hash) ? joint_modes : {}

        _active_parts, part_by_id, candidate_pairs = collect_joint_candidate_pairs(
          parts: parts,
          tolerance_mm: tol,
          ignored_part_ids: ignored_part_ids
        )

        joints_by_pair = {}
        candidate_pairs.each do |part_a, part_b|
          rec = detect_pair_joint(part_a: part_a, part_b: part_b, tol: tol, modes_hash: modes_hash)
          next if rec.nil?

          joints_by_pair[canonical_pair_key(part_a[:id], part_b[:id])] = rec
        end

        finalize_assembly_joints(
          joints_by_pair: joints_by_pair,
          part_by_id: part_by_id,
          tol: tol,
          ignored_set: ignored_set,
          modes_hash: modes_hash,
          manual_joints: manual_joints
        )
      end

      def collect_joint_candidate_pairs(parts:, tolerance_mm: DEFAULT_GAP_TOLERANCE_MM, ignored_part_ids: [])
        tol = [tolerance_mm.to_f, 0.0].max
        ignored_set = build_id_set(ignored_part_ids)

        active_parts = Array(parts).filter_map do |raw|
          norm = normalize_part_for_joints(raw)
          next nil if norm.nil? || ignored_set[norm[:id]]

          norm
        end

        part_by_id = {}
        active_parts.each { |p| part_by_id[p[:id]] = p }

        candidate_pairs = []
        active_parts.each_with_index do |part_a, i|
          ((i + 1)...active_parts.length).each do |j|
            part_b = active_parts[j]
            next if aabb_distance(part_a[:bbox_mm], part_b[:bbox_mm]) > tol + 1e-4

            candidate_pairs << [part_a, part_b]
          end
        end

        [active_parts, part_by_id, candidate_pairs]
      end

      def detect_pair_joint(part_a:, part_b:, tol:, modes_hash: {})
        contact = analyze_pair_contact(part_a, part_b, tol, expand_for_manual: false)
        return nil if contact.nil?

        build_joint_record(
          part_a: part_a,
          part_b: part_b,
          contact: contact,
          tol: tol,
          manual: false,
          mode_override: nil,
          modes_hash: modes_hash
        )
      end

      def finalize_assembly_joints(joints_by_pair:, part_by_id:, tol:, ignored_set:, modes_hash: {}, manual_joints: [])
        Array(manual_joints).each do |raw_mj|
          next unless raw_mj.is_a?(Hash)

          id_a = (raw_mj[:part_a_id] || raw_mj['part_a_id']).to_s.strip
          id_b = (raw_mj[:part_b_id] || raw_mj['part_b_id']).to_s.strip
          next if id_a.empty? || id_b.empty? || id_a == id_b
          next if ignored_set[id_a] || ignored_set[id_b]

          part_a = part_by_id[id_a]
          part_b = part_by_id[id_b]
          next if part_a.nil? || part_b.nil?

          pair_key = canonical_pair_key(id_a, id_b)
          existing = joints_by_pair[pair_key]
          explicit_pts = normalize_points_mm(
            raw_mj[:contact_points_mm] || raw_mj['contact_points_mm'],
            already_mm: true
          )
          explicit_norm = raw_mj[:contact_normal] || raw_mj['contact_normal']
          mj_mode = raw_mj[:mode] || raw_mj['mode']
          mj_id = (raw_mj[:id] || raw_mj['id']).to_s.strip

          if existing
            existing[:manual] = true
            existing[:id] = mj_id unless mj_id.empty?
            existing[:contact_points_mm] = explicit_pts if explicit_pts && !explicit_pts.empty?
            existing[:contact_normal] = normalize_vector(explicit_norm) if explicit_norm.is_a?(Array) && explicit_norm.length >= 3
            existing[:mode_explicit] = mj_mode if mj_mode && !mj_mode.to_s.strip.empty?
            resolved_mode = resolve_joint_mode(
              joint_id: existing[:id],
              part_a_id: existing[:part_a_id],
              part_b_id: existing[:part_b_id],
              explicit_mode: existing[:mode_explicit],
              modes_hash: modes_hash
            )
            existing[:mode] = resolved_mode
          else
            contact = analyze_pair_contact(part_a, part_b, tol, expand_for_manual: true)
            next if contact.nil?

            contact[:contact_points_mm] = explicit_pts if explicit_pts && !explicit_pts.empty?
            contact[:contact_normal] = normalize_vector(explicit_norm) if explicit_norm.is_a?(Array) && explicit_norm.length >= 3
            joints_by_pair[pair_key] = build_joint_record(
              part_a: part_a,
              part_b: part_b,
              contact: contact,
              tol: tol,
              manual: true,
              custom_id: mj_id.empty? ? nil : mj_id,
              mode_override: mj_mode,
              modes_hash: modes_hash
            )
          end
        end

        ordered = joints_by_pair.values.sort_by { |j| [j[:part_a_id], j[:part_b_id]] }
        ordered.each_with_index do |joint, idx|
          if joint[:id].nil? || joint[:id].to_s.empty?
            joint[:id] = "joint-#{idx + 1}"
          end
          joint[:mode] = resolve_joint_mode(
            joint_id: joint[:id],
            part_a_id: joint[:part_a_id],
            part_b_id: joint[:part_b_id],
            explicit_mode: joint[:mode_explicit],
            modes_hash: modes_hash
          )
          joint.delete(:mode_explicit)
        end
        ordered
      end

      def apply_joint_modes(joints:, joint_modes: {})
        modes_hash = joint_modes.is_a?(Hash) ? joint_modes : {}
        Array(joints).map do |joint|
          copy = joint.dup
          copy[:mode] = resolve_joint_mode(
            joint_id: copy[:id],
            part_a_id: copy[:part_a_id],
            part_b_id: copy[:part_b_id],
            explicit_mode: copy[:manual] ? copy[:mode] : nil,
            modes_hash: modes_hash
          )
          copy
        end
      end

      # Checks assembly structural connectivity via BFS starting from every active
      # part that holds at least one support_pick.
      def check_assembly_connectivity(parts:, joints:, support_picks:, load_picks: [], ignored_part_ids: [])
        ignored_set = build_id_set(ignored_part_ids)
        active_parts = Array(parts).filter_map do |raw|
          next unless raw.is_a?(Hash)

          pid_str = (raw[:id] || raw['id']).to_s
          next if pid_str.empty? || ignored_set[pid_str]

          {
            id: pid_str,
            pid: raw[:pid] || raw['pid'],
            name: (raw[:name] || raw['name'] || pid_str).to_s,
            pickable_faces: raw[:pickable_faces] || raw['pickable_faces'] || [],
            pickable_edges: raw[:pickable_edges] || raw['pickable_edges'] || []
          }
        end

        if active_parts.empty?
          return {
            connected: false,
            connected_part_ids: [],
            disconnected_part_ids: [],
            message: 'Tidak ada bagian aktif untuk diperiksa keterhubungannya.'
          }
        end

        active_ids = {}
        active_parts.each { |p| active_ids[p[:id]] = true }

        adj = Hash.new { |h, k| h[k] = [] }
        Array(joints).each do |joint|
          next unless joint.is_a?(Hash)

          a = (joint[:part_a_id] || joint['part_a_id']).to_s
          b = (joint[:part_b_id] || joint['part_b_id']).to_s
          next unless active_ids[a] && active_ids[b] && a != b

          adj[a] << b
          adj[b] << a
        end

        support_part_ids = []
        normalize_pick_array(support_picks).each do |pick|
          pid_ref = find_pick_part_id(pick, active_parts)
          support_part_ids << pid_ref if pid_ref && active_ids[pid_ref]
        end
        support_part_ids.uniq!

        if support_part_ids.empty?
          names = active_parts.map { |p| p[:name] }.join(', ')
          return {
            connected: false,
            connected_part_ids: [],
            disconnected_part_ids: active_parts.map { |p| p[:id] },
            message: "Belum ada bidang tumpuan pada bagian aktif (#{names})."
          }
        end

        visited = {}
        queue = support_part_ids.dup
        support_part_ids.each { |id| visited[id] = true }

        until queue.empty?
          cur = queue.shift
          adj[cur].each do |nxt|
            next if visited[nxt]

            visited[nxt] = true
            queue << nxt
          end
        end

        connected_ids = active_parts.select { |p| visited[p[:id]] }.map { |p| p[:id] }
        disconnected_parts = active_parts.reject { |p| visited[p[:id]] }
        disconnected_ids = disconnected_parts.map { |p| p[:id] }

        if disconnected_parts.empty?
          load_part_ids = normalize_pick_array(load_picks).filter_map { |lp| find_pick_part_id(lp, active_parts) }.select { |id| active_ids[id] }.uniq
          if active_parts.length > 1 && !load_part_ids.empty?
            load_visited = {}
            lq = load_part_ids.dup
            load_part_ids.each { |id| load_visited[id] = true }
            until lq.empty?
              cur = lq.shift
              adj[cur].each do |nxt|
                next if load_visited[nxt]

                load_visited[nxt] = true
                lq << nxt
              end
            end
            isolated_parts = active_parts.reject { |p| load_visited[p[:id]] }
            unless isolated_parts.empty?
              isolated_names = isolated_parts.map { |p| p[:name] }.join(', ')
              return {
                connected: false,
                connected_part_ids: active_parts.select { |p| load_visited[p[:id]] }.map { |p| p[:id] },
                disconnected_part_ids: isolated_parts.map { |p| p[:id] },
                disconnected_part_names: isolated_parts.map { |p| p[:name] },
                message: "Bagian berikut terpisah dari struktur utama berbeban: #{isolated_names}. " \
                         'Rapatkan jarak antar bagian, perbesar toleransi sambungan, tambah sambungan manual, atau abaikan bagian tersebut.'
              }
            end
          end

          return {
            connected: true,
            connected_part_ids: connected_ids,
            disconnected_part_ids: [],
            message: "Semua #{connected_ids.length} bagian aktif terhubung ke tumpuan."
          }
        end

        disconnected_names = disconnected_parts.map { |p| p[:name] }.join(', ')
        load_on_disconnected = normalize_pick_array(load_picks).any? do |lp|
          lp_part = find_pick_part_id(lp, active_parts)
          lp_part && !visited[lp_part]
        end
        extra_hint = load_on_disconnected ? ' (termasuk lokasi beban)' : ''

        {
          connected: false,
          connected_part_ids: connected_ids,
          disconnected_part_ids: disconnected_ids,
          message: "Bagian berikut belum tersambung ke tumpuan#{extra_hint}: #{disconnected_names}. " \
                   'Rapatkan jarak antar bagian, perbesar toleransi sambungan, tambah sambungan manual, atau abaikan bagian tersebut.'
        }
      end

      def extract_local_axes(tx)
        default_axes = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
        return default_axes unless tx && tx.respond_to?(:xaxis) && tx.respond_to?(:yaxis) && tx.respond_to?(:zaxis)

        axes = [tx.xaxis, tx.yaxis, tx.zaxis].map do |vec|
          normalize_vector([vec.x.to_f, vec.y.to_f, vec.z.to_f])
        end
        return default_axes if axes.any? { |a| (a[0]**2 + a[1]**2 + a[2]**2) < 1e-8 }

        axes
      rescue StandardError
        default_axes
      end

      def compute_entities_signature(entities, model: nil)
        items = Array(entities).compact
        model_ref = model&.respond_to?(:guid) ? model.guid.to_s : (model&.respond_to?(:path) ? model.path.to_s : '')
        sigs = items.map do |ent|
          next 'invalid' if ent.respond_to?(:valid?) && !ent.valid?

          pid = ent.respond_to?(:persistent_id) ? ent.persistent_id.to_s : ent.object_id.to_s
          tx_arr = ent.respond_to?(:transformation) ? ent.transformation.to_a.map { |v| v.to_f.round(4) }.join(',') : ''
          bounds_str = if ent.respond_to?(:definition) && ent.definition.respond_to?(:bounds)
                         b = ent.definition.bounds
                         "#{b.min.x.to_f.round(4)},#{b.min.y.to_f.round(4)},#{b.min.z.to_f.round(4)}|" \
                           "#{b.max.x.to_f.round(4)},#{b.max.y.to_f.round(4)},#{b.max.z.to_f.round(4)}|" \
                           "#{ent.definition.entities.length}"
                       else
                         ''
                       end
          "#{pid}[#{tx_arr}|#{bounds_str}]"
        end
        "#{model_ref}::#{sigs.join(';')}"
      rescue StandardError
        ''
      end

      def compute_dimensions_mm(vertices_mm, local_axes: nil)
        return { panjang: 0.0, lebar: 0.0, tebal: 0.0 } if vertices_mm.nil? || vertices_mm.empty?

        axes = if local_axes.is_a?(Array) && local_axes.length == 3
                 local_axes
               else
                 [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
               end
        spans = axes.map do |ax|
          vals = vertices_mm.map { |v| v[0].to_f * ax[0].to_f + v[1].to_f * ax[1].to_f + v[2].to_f * ax[2].to_f }
          vals.max - vals.min
        end.sort.reverse
        {
          panjang: spans[0].round(2),
          lebar: spans[1].round(2),
          tebal: spans[2].round(2)
        }
      end

      def compute_bbox_mm(vertices_mm)
        if vertices_mm.nil? || vertices_mm.empty?
          return { min: [0.0, 0.0, 0.0], max: [0.0, 0.0, 0.0] }
        end

        xs = vertices_mm.map { |v| v[0].to_f }
        ys = vertices_mm.map { |v| v[1].to_f }
        zs = vertices_mm.map { |v| v[2].to_f }
        {
          min: [xs.min.round(4), ys.min.round(4), zs.min.round(4)],
          max: [xs.max.round(4), ys.max.round(4), zs.max.round(4)]
        }
      end

      def format_dim_num(value)
        rounded = value.to_f.round(1)
        format('%.1f', rounded).sub(/0+\z/, '').sub(/\.\z/, '')
      end

      def polygon_centroid_and_area(pts)
        return [[0.0, 0.0, 0.0], 0.0] if pts.nil? || pts.empty?

        n = pts.length.to_f
        centroid = [
          (pts.sum { |p| p[0].to_f } / n).round(3),
          (pts.sum { |p| p[1].to_f } / n).round(3),
          (pts.sum { |p| p[2].to_f } / n).round(3)
        ]
        return [centroid, 0.0] if pts.length < 3

        nx = 0.0
        ny = 0.0
        nz = 0.0
        pts.each_index do |idx|
          curr = pts[idx]
          nxt = pts[(idx + 1) % pts.length]
          nx += (curr[1] - nxt[1]) * (curr[2] + nxt[2])
          ny += (curr[2] - nxt[2]) * (curr[0] + nxt[0])
          nz += (curr[0] - nxt[0]) * (curr[1] + nxt[1])
        end
        area = (0.5 * Math.sqrt(nx * nx + ny * ny + nz * nz)).round(2)
        [centroid, area]
      end

      def format_face_label(polygon_mm, plane_normal = nil)
        return 'Bidang terpilih' if polygon_mm.nil? || polygon_mm.length < 3

        longest_vec = nil
        longest_len = 0.0
        polygon_mm.each_index do |idx|
          p0 = polygon_mm[idx]
          p1 = polygon_mm[(idx + 1) % polygon_mm.length]
          dx = p1[0] - p0[0]
          dy = p1[1] - p0[1]
          dz = p1[2] - p0[2]
          len = Math.sqrt(dx * dx + dy * dy + dz * dz)
          if len > longest_len
            longest_len = len
            longest_vec = [dx / len, dy / len, dz / len] if len > 0.05
          end
        end
        return 'Bidang terpilih' if longest_vec.nil?

        n = normalize_vector(plane_normal || compute_polygon_normal(polygon_mm) || [0.0, 0.0, 1.0])
        u = longest_vec
        vx = n[1] * u[2] - n[2] * u[1]
        vy = n[2] * u[0] - n[0] * u[2]
        vz = n[0] * u[1] - n[1] * u[0]
        v = normalize_vector([vx, vy, vz])

        umin = Float::INFINITY
        umax = -Float::INFINITY
        vmin = Float::INFINITY
        vmax = -Float::INFINITY
        polygon_mm.each do |pt|
          pu = pt[0] * u[0] + pt[1] * u[1] + pt[2] * u[2]
          pv = pt[0] * v[0] + pt[1] * v[1] + pt[2] * v[2]
          umin = pu if pu < umin
          umax = pu if pu > umax
          vmin = pv if pv < vmin
          vmax = pv if pv > vmax
        end
        span_u = umax - umin
        span_v = vmax - vmin
        return 'Bidang terpilih' if span_u <= 0.05 || span_v <= 0.05

        max_span = [span_u, span_v].max
        min_span = [span_u, span_v].min
        "Bidang #{format_dim_num(max_span)} × #{format_dim_num(min_span)} mm"
      end

      def format_edge_label(p0, p1)
        len = Math.sqrt((p1[0] - p0[0])**2 + (p1[1] - p0[1])**2 + (p1[2] - p0[2])**2)
        "Tepi #{format_dim_num(len)} mm"
      end

      def extract_region_from_leaf(leaf, transform, label: nil, mode: nil)
        entity_type = leaf.is_a?(Sketchup::Face) ? 'Face' : 'Edge'
        if entity_type == 'Face'
          polygon_mm = extract_loop_points_mm(leaf.outer_loop, transform)
          holes_mm = extract_hole_loops_mm(leaf, transform)
          plane_normal = transform_face_normal(leaf, transform, polygon_mm)
          {
            mode: mode,
            entity_type: entity_type,
            entity_pid: leaf.respond_to?(:persistent_id) ? leaf.persistent_id : nil,
            label: label,
            polygon_mm: polygon_mm,
            holes_mm: holes_mm,
            plane_normal: plane_normal,
            world_points_mm: polygon_mm
          }
        else
          p0 = point_to_mm(leaf.start.position.transform(transform))
          p1 = point_to_mm(leaf.end.position.transform(transform))
          {
            mode: mode,
            entity_type: entity_type,
            entity_pid: leaf.respond_to?(:persistent_id) ? leaf.persistent_id : nil,
            label: label,
            segment_mm: [p0, p1],
            world_points_mm: [p0, p1]
          }
        end
      end

      def validate_solid_container!(entity)
        if entity.nil? ||
           (entity.respond_to?(:valid?) && !entity.valid?) ||
           (entity.respond_to?(:deleted?) && entity.deleted?)
          raise ExportError.new('ERR_INVALID_SOLID', 'Komponen yang dipilih sudah tidak valid atau terhapus.')
        end

        return if entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        raise ExportError.new(
          'ERR_INVALID_SOLID',
          'Pilih tepat satu Group atau ComponentInstance solid yang tertutup rapat.'
        )
      end

      def base_world_transform(model, entity)
        entity_tx = entity.respond_to?(:transformation) && entity.transformation ? entity.transformation : IDENTITY
        if model && model.respond_to?(:edit_transform) && model.edit_transform
          model.edit_transform * entity_tx
        else
          entity_tx
        end
      end

      def definition_entities(node)
        if node.respond_to?(:definition) && node.definition && node.definition.respond_to?(:entities)
          node.definition.entities
        elsif node.respond_to?(:entities)
          node.entities
        else
          []
        end
      end

      def extract_part_name(entity)
        name = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
        return name unless name.empty?

        if entity.respond_to?(:definition) && entity.definition && entity.definition.respond_to?(:name)
          def_name = entity.definition.name.to_s.strip
          return def_name unless def_name.empty?
        end

        'Komponen'
      end

      def collect_geometry(entities, tx, vertices_mm, vertex_lookup, triangles, leaf_lookup,
                           pickable_faces: nil, pickable_edges: nil, seen_edges: nil, tri_face_indices: nil)
        flip = negative_scale?(tx)

        entities.each do |child|
          next if child.respond_to?(:deleted?) && child.deleted?
          next if child.respond_to?(:hidden?) && child.hidden?

          if child.is_a?(Sketchup::Group) || child.is_a?(Sketchup::ComponentInstance)
            child_tx = tx * child.transformation
            collect_geometry(
              definition_entities(child),
              child_tx,
              vertices_mm,
              vertex_lookup,
              triangles,
              leaf_lookup,
              pickable_faces: pickable_faces,
              pickable_edges: pickable_edges,
              seen_edges: seen_edges,
              tri_face_indices: tri_face_indices
            )
          elsif child.is_a?(Sketchup::Face)
            pid = child.respond_to?(:persistent_id) ? child.persistent_id : child.object_id
            leaf_lookup[['Face', pid.to_s]] ||= { leaf: child, tx: tx }
            tri_start = triangles.length
            face_idx = pickable_faces && tri_face_indices ? pickable_faces.length : nil
            append_face_triangles(
              child,
              tx,
              flip,
              vertices_mm,
              vertex_lookup,
              triangles,
              tri_face_indices: tri_face_indices,
              face_idx: face_idx
            )
            tri_count = triangles.length - tri_start

            if pickable_faces && tri_count.positive?
              region = extract_region_from_leaf(child, tx)
              polygon_mm = region[:polygon_mm] || []
              centroid_mm, area_mm2 = polygon_centroid_and_area(polygon_mm)
              label = format_face_label(polygon_mm, region[:plane_normal])
              pickable_faces << {
                id: "face-#{pid}",
                entity_type: 'Face',
                entity_pid: pid.to_s,
                label: label,
                tri_start: tri_start,
                tri_count: tri_count,
                plane_normal: region[:plane_normal],
                centroid_mm: centroid_mm,
                polygon_mm: polygon_mm,
                holes_mm: region[:holes_mm] || [],
                world_points_mm: polygon_mm,
                area_mm2: area_mm2
              }
            end
          elsif child.is_a?(Sketchup::Edge)
            pid = child.respond_to?(:persistent_id) ? child.persistent_id : child.object_id
            leaf_lookup[['Edge', pid.to_s]] ||= { leaf: child, tx: tx }
            next unless pickable_edges && seen_edges

            p0 = point_to_mm(child.start.position.transform(tx)).map { |c| c.round(4) }
            p1 = point_to_mm(child.end.position.transform(tx)).map { |c| c.round(4) }
            len = Math.sqrt((p1[0] - p0[0])**2 + (p1[1] - p0[1])**2 + (p1[2] - p0[2])**2)
            next if len < 0.05

            k0 = p0.map { |v| (v * 100.0).round }
            k1 = p1.map { |v| (v * 100.0).round }
            edge_key = (k0 <=> k1) <= 0 ? [k0, k1] : [k1, k0]
            next if seen_edges[edge_key]

            seen_edges[edge_key] = true
            mid = [
              ((p0[0] + p1[0]) * 0.5).round(3),
              ((p0[1] + p1[1]) * 0.5).round(3),
              ((p0[2] + p1[2]) * 0.5).round(3)
            ]
            pickable_edges << {
              id: "edge-#{pid}",
              entity_type: 'Edge',
              entity_pid: pid.to_s,
              label: format_edge_label(p0, p1),
              segment_mm: [p0, p1],
              world_points_mm: [p0, p1],
              midpoint_mm: mid,
              length_mm: len.round(2)
            }
          end
        end
      end

      def append_face_triangles(face, tx, flip, vertices_mm, vertex_lookup, triangles,
                                tri_face_indices: nil, face_idx: nil)
        mesh = face.mesh(0)
        return if mesh.nil?

        mesh.polygons.each do |poly|
          abs_indices = poly.map { |raw| raw.to_i.abs }.select { |idx| idx >= 1 }
          next if abs_indices.length < 3

          (1...(abs_indices.length - 1)).each do |offset|
            tri_pts = [abs_indices[0], abs_indices[offset], abs_indices[offset + 1]]
            tri_pts = [tri_pts[0], tri_pts[2], tri_pts[1]] if flip

            v_indices = tri_pts.map do |mesh_idx|
              local_pt = mesh.point_at(mesh_idx)
              next nil if local_pt.nil?

              world_pt = local_pt.transform(tx)
              intern_vertex(point_to_mm(world_pt), vertices_mm, vertex_lookup)
            end
            next if v_indices.any?(&:nil?)

            a, b, c = v_indices
            next if a == b || b == c || c == a

            triangles << [a, b, c]
            tri_face_indices << face_idx if tri_face_indices && !face_idx.nil?
          end
        end
      end

      def heal_manifold_triangles!(vertices_mm, triangles, tri_face_indices: nil, pickable_faces: nil)
        return false if triangles.nil? || triangles.empty?

        alive = Array.new(triangles.length, true)
        any_edit = false

        16.times do
          edge_to_tri = {}
          multi_edges = {}
          triangles.each_with_index do |tri, ti|
            next unless alive[ti]

            a, b, c = tri
            [[a, b], [b, c], [c, a]].each do |e|
              if edge_to_tri.key?(e)
                multi_edges[e] = true
              else
                edge_to_tri[e] = ti
              end
            end
          end

          changed = false
          triangles.each_index do |ti|
            next unless alive[ti]

            a, b, c = triangles[ti]
            pa = vertices_mm[a]
            pb = vertices_mm[b]
            pc = vertices_mm[c]
            next unless pa && pb && pc

            abx = pb[0] - pa[0]; aby = pb[1] - pa[1]; abz = pb[2] - pa[2]
            bcx = pc[0] - pb[0]; bcy = pc[1] - pb[1]; bcz = pc[2] - pb[2]
            cax = pa[0] - pc[0]; cay = pa[1] - pc[1]; caz = pa[2] - pc[2]

            l01 = Math.sqrt(abx * abx + aby * aby + abz * abz)
            l12 = Math.sqrt(bcx * bcx + bcy * bcy + bcz * bcz)
            l20 = Math.sqrt(cax * cax + cay * cay + caz * caz)
            longest = [l01, l12, l20].max
            next if longest <= 1e-12

            acx = pc[0] - pa[0]; acy = pc[1] - pa[1]; acz = pc[2] - pa[2]
            cx = aby * acz - abz * acy
            cy = abz * acx - abx * acz
            cz = abx * acy - aby * acx
            area2 = Math.sqrt(cx * cx + cy * cy + cz * cz)
            next if area2 > 1e-4 && (area2 / longest) >= 1e-3

            if l01 >= l12 && l01 >= l20
              u = b; w = c; v = a
            elsif l12 >= l20
              u = c; w = a; v = b
            else
              u = a; w = b; v = c
            end

            pu = vertices_mm[u]
            pw = vertices_mm[w]
            pv = vertices_mm[v]
            duvx = pv[0] - pu[0]; duvy = pv[1] - pu[1]; duvz = pv[2] - pu[2]
            duwx = pw[0] - pu[0]; duwy = pw[1] - pu[1]; duwz = pw[2] - pu[2]
            t = (duwx * duvx + duwy * duvy + duwz * duvz) / (longest * longest)
            next unless t > 1e-6 && t < (1.0 - 1e-6)
            next if multi_edges[[u, v]]

            tj = edge_to_tri[[u, v]]
            next unless tj && tj != ti && alive[tj]

            ta, tb, tc = triangles[tj]
            d = if ta == u && tb == v
                  tc
                elsif tb == u && tc == v
                  ta
                elsif tc == u && ta == v
                  tb
                end
            next if d.nil? || d == w || d == u || d == v

            alive[ti] = false
            face_owner = tri_face_indices ? tri_face_indices[tj] : nil
            triangles[tj] = [u, w, d]
            triangles << [w, v, d]
            alive << true
            tri_face_indices << face_owner if tri_face_indices
            changed = true
            any_edit = true
            break
          end

          break unless changed
        end

        8.times do
          undirected = Hash.new(0)
          triangles.each_with_index do |tri, ti|
            next unless alive[ti]

            a, b, c = tri
            [[a, b], [b, c], [c, a]].each do |u, v|
              undirected[u < v ? [u, v] : [v, u]] += 1
            end
          end

          open_verts = {}
          undirected.each do |pair, cnt|
            next unless cnt == 1

            open_verts[pair[0]] = true
            open_verts[pair[1]] = true
          end
          break if open_verts.empty?

          changed = false
          triangles.each_index do |tj|
            next unless alive[tj]

            ta, tb, tc = triangles[tj]
            [[ta, tb, tc], [tb, tc, ta], [tc, ta, tb]].each do |u, v, d|
              pair = u < v ? [u, v] : [v, u]
              next unless undirected[pair] == 1

              pu = vertices_mm[u]
              pv = vertices_mm[v]
              next unless pu && pv

              ex = pv[0] - pu[0]; ey = pv[1] - pu[1]; ez = pv[2] - pu[2]
              len_sq = ex * ex + ey * ey + ez * ez
              next if len_sq <= 1e-12

              inv_len = 1.0 / Math.sqrt(len_sq)
              best_w = nil
              best_t = Float::INFINITY
              open_verts.each_key do |w|
                next if w == u || w == v || w == d

                pw = vertices_mm[w]
                next unless pw

                wx = pw[0] - pu[0]; wy = pw[1] - pu[1]; wz = pw[2] - pu[2]
                t = (wx * ex + wy * ey + wz * ez) / len_sq
                next unless t > 1e-4 && t < (1.0 - 1e-4)

                px = pu[0] + ex * t - pw[0]
                py = pu[1] + ey * t - pw[1]
                pz = pu[2] + ez * t - pw[2]
                perp_sq = px * px + py * py + pz * pz
                if perp_sq < 4e-6 && (len_sq * inv_len) > 1e-3 && t < best_t
                  best_w = w
                  best_t = t
                end
              end
              next if best_w.nil?

              face_owner = tri_face_indices ? tri_face_indices[tj] : nil
              triangles[tj] = [u, best_w, d]
              triangles << [best_w, v, d]
              alive << true
              tri_face_indices << face_owner if tri_face_indices
              changed = true
              any_edit = true
              break
            end
            break if changed
          end

          break unless changed
        end

        return false unless any_edit

        kept = []
        alive.each_with_index { |ok, idx| kept << idx if ok }

        if tri_face_indices && pickable_faces && !pickable_faces.empty?
          buckets = Hash.new { |h, k| h[k] = [] }
          kept.each { |idx| buckets[tri_face_indices[idx]] << idx }
          new_tris = []
          new_tri_faces = []
          pickable_faces.each_with_index do |face_meta, fi|
            face_meta[:tri_start] = new_tris.length
            bucket = buckets.delete(fi) || []
            bucket.each do |idx|
              new_tris << triangles[idx]
              new_tri_faces << fi
            end
            face_meta[:tri_count] = bucket.length
          end
          buckets.each do |fi_key, rem|
            rem.each do |idx|
              new_tris << triangles[idx]
              new_tri_faces << fi_key
            end
          end
          triangles.replace(new_tris)
          tri_face_indices.replace(new_tri_faces)
        else
          triangles.replace(kept.map { |idx| triangles[idx] })
        end
        true
      end

      def intern_vertex(pt_mm, vertices_mm, vertex_lookup)
        key = [
          (pt_mm[0] * WELD_GRID).round,
          (pt_mm[1] * WELD_GRID).round,
          (pt_mm[2] * WELD_GRID).round
        ]
        existing = vertex_lookup[key]
        return existing unless existing.nil?

        idx = vertices_mm.length
        vertices_mm << pt_mm.map { |coord| coord.round(6) }
        vertex_lookup[key] = idx
        idx
      end

      def degenerate_triangle?(p0, p1, p2)
        ux = p1[0] - p0[0]
        uy = p1[1] - p0[1]
        uz = p1[2] - p0[2]
        vx = p2[0] - p0[0]
        vy = p2[1] - p0[1]
        vz = p2[2] - p0[2]
        cx = uy * vz - uz * vy
        cy = uz * vx - ux * vz
        cz = ux * vy - uy * vx
        (cx * cx + cy * cy + cz * cz) < 1e-12
      end

      def validate_closed_manifold!(vertices_mm, triangles, pickable_faces: nil)
        if vertices_mm.length < 4 || triangles.length < 4
          raise ExportError.new(
            'ERR_NON_WATERTIGHT_MESH',
            'Geometri terlalu sederhana atau tidak membentuk volume 3D tertutup.'
          )
        end

        if degenerate_count_check(vertices_mm, triangles).positive?
          raise ExportError.new(
            'ERR_NON_WATERTIGHT_MESH',
            'Geometri mengandung segitiga nyaris nol yang tidak bisa membentuk isi 3D. Periksa sudut sempit komponen.'
          )
        end

        directed = Hash.new(0)
        undirected = Hash.new(0)
        triangles.each do |a, b, c|
          [[a, b], [b, c], [c, a]].each do |u, v|
            directed[[u, v]] += 1
            pair = u < v ? [u, v] : [v, u]
            undirected[pair] += 1
          end
        end

        open_edges = undirected.count { |_pair, cnt| cnt == 1 }
        internal_edges = undirected.count { |_pair, cnt| cnt > 2 }
        flipped_edges = undirected.count do |(u, v), cnt|
          cnt == 2 && (directed[[u, v]] != 1 || directed[[v, u]] != 1)
        end

        if open_edges.positive? || internal_edges.positive? || flipped_edges.positive?
          issues = []
          issues << "#{open_edges} tepi terbuka / celah" if open_edges.positive?
          issues << "#{internal_edges} sekat atau garis bertumpuk di dalam" if internal_edges.positive?
          issues << "#{flipped_edges} bidang terbalik arah" if flipped_edges.positive?
          raise ExportError.new(
            'ERR_NON_WATERTIGHT_MESH',
            "Geometri solid belum tertutup rapat (#{issues.join(', ')}). Tutup celah atau rapikan komponen terlebih dahulu lewat SketchUp atau CadOps."
          )
        end

        signed_vol6 = 0.0
        triangles.each do |a, b, c|
          v0 = vertices_mm[a]
          v1 = vertices_mm[b]
          v2 = vertices_mm[c]
          signed_vol6 += v0[0] * (v1[1] * v2[2] - v1[2] * v2[1]) -
                         v0[1] * (v1[0] * v2[2] - v1[2] * v2[0]) +
                         v0[2] * (v1[0] * v2[1] - v1[1] * v2[0])
        end

        if signed_vol6.abs < 1e-3
          raise ExportError.new('ERR_INVALID_SOLID', 'Volume komponen mendekati nol dan tidak dapat dianalisis.')
        end

        return unless signed_vol6.negative?

        triangles.map! { |a, b, c| [a, c, b] }
        if pickable_faces.is_a?(Array)
          pickable_faces.each do |pf|
            n = pf[:plane_normal]
            pf[:plane_normal] = [-n[0], -n[1], -n[2]] if n.is_a?(Array) && n.length >= 3
            if pf[:polygon_mm].is_a?(Array) && pf[:polygon_mm].length >= 3
              pf[:polygon_mm] = pf[:polygon_mm].reverse
              pf[:world_points_mm] = pf[:polygon_mm]
            end
          end
        end
      end

      def degenerate_count_check(vertices_mm, triangles)
        triangles.count do |a, b, c|
          p0 = vertices_mm[a]
          p1 = vertices_mm[b]
          p2 = vertices_mm[c]
          next true unless p0 && p1 && p2

          degenerate_triangle?(p0, p1, p2)
        end
      end
      private_class_method :degenerate_count_check

      def resolve_region(pick:, leaf_lookup:, role_label:, require_face:)
        unless pick.is_a?(Hash)
          raise ExportError.new('ERR_MISSING_PICK', "Daerah #{role_label} belum dipilih.")
        end

        entity_type = (pick[:entity_type] || pick['entity_type']).to_s
        entity_pid = (pick[:entity_pid] || pick['entity_pid']).to_s
        label = (pick[:label] || pick['label']).to_s
        part_id = (pick[:part_id] || pick['part_id']).to_s
        pick_dir = (pick[:load_direction] || pick['load_direction'] || pick[:direction] || pick['direction']).to_s.strip
        pick_force = pick[:force_n] || pick['force_n']

        if require_face && !entity_type.empty? && entity_type != 'Face'
          raise ExportError.new('ERR_INVALID_SUPPORT', 'Tumpuan harus berupa bidang (Face) pada komponen solid.')
        end

        hit = leaf_lookup[[entity_type, entity_pid]]
        if hit
          region = extract_region_from_leaf(hit[:leaf], hit[:tx], label: label.empty? ? nil : label)
          region[:part_id] = part_id unless part_id.empty?
          region[:load_direction] = pick_dir unless pick_dir.empty?
          region[:force_n] = pick_force.to_f if !pick_force.nil? && pick_force.to_f.positive?
          return region
        end

        # Fall back to cached pick coordinates (polygon_mm, segment_mm, or world_points_mm).
        cached_face_mm = normalize_points_mm(pick[:polygon_mm] || pick['polygon_mm'], already_mm: true) ||
                         normalize_points_mm(pick[:world_points_mm] || pick['world_points_mm'], already_mm: true) ||
                         normalize_points_mm(pick[:world_points] || pick['world_points'], already_mm: false)

        if entity_type == 'Face' && cached_face_mm && cached_face_mm.length >= 3
          holes_raw = pick[:holes_mm] || pick['holes_mm'] || []
          holes_mm = holes_raw.filter_map { |loop_pts| normalize_points_mm(loop_pts, already_mm: true) }
          normal = pick[:plane_normal] || pick['plane_normal'] || compute_polygon_normal(cached_face_mm)
          region = {
            entity_type: 'Face',
            entity_pid: entity_pid,
            label: label.empty? ? nil : label,
            polygon_mm: cached_face_mm,
            holes_mm: holes_mm,
            plane_normal: normalize_vector(normal)
          }
          region[:part_id] = part_id unless part_id.empty?
          region[:load_direction] = pick_dir unless pick_dir.empty?
          region[:force_n] = pick_force.to_f if !pick_force.nil? && pick_force.to_f.positive?
          return region
        end

        cached_edge_mm = normalize_points_mm(pick[:segment_mm] || pick['segment_mm'], already_mm: true) ||
                         normalize_points_mm(pick[:world_points_mm] || pick['world_points_mm'], already_mm: true) ||
                         normalize_points_mm(pick[:world_points] || pick['world_points'], already_mm: false)

        if entity_type == 'Edge' && cached_edge_mm && cached_edge_mm.length >= 2
          region = {
            entity_type: 'Edge',
            entity_pid: entity_pid,
            label: label.empty? ? nil : label,
            segment_mm: [cached_edge_mm[0], cached_edge_mm[1]]
          }
          region[:part_id] = part_id unless part_id.empty?
          region[:load_direction] = pick_dir unless pick_dir.empty?
          region[:force_n] = pick_force.to_f if !pick_force.nil? && pick_force.to_f.positive?
          return region
        end

        raise ExportError.new(
          'ERR_MISSING_PICK',
          "Daerah #{role_label} (#{entity_type} #{entity_pid}) tidak ditemukan lagi di dalam komponen terpilih."
        )
      end

      def normalize_points_mm(raw, already_mm:)
        return nil unless raw.is_a?(Array) && !raw.empty?

        scale = already_mm ? 1.0 : INCH_TO_MM
        raw.map do |pt|
          coords = pt.respond_to?(:to_a) ? pt.to_a : pt
          return nil unless coords.is_a?(Array) && coords.length >= 3

          [
            coords[0].to_f * scale,
            coords[1].to_f * scale,
            coords[2].to_f * scale
          ]
        end
      end

      def extract_loop_points_mm(loop_obj, tx)
        return [] unless loop_obj && loop_obj.respond_to?(:vertices)

        loop_obj.vertices.map do |vertex|
          pt = vertex.position.transform(tx)
          point_to_mm(pt)
        end
      end

      def extract_hole_loops_mm(face, tx)
        return [] unless face.respond_to?(:loops)

        face.loops.filter_map do |loop_obj|
          next if loop_obj.respond_to?(:outer?) && loop_obj.outer?

          pts = extract_loop_points_mm(loop_obj, tx)
          pts.length >= 3 ? pts : nil
        end
      end

      def transform_face_normal(face, tx, polygon_mm)
        if face.respond_to?(:normal) && face.normal
          m = tx.to_a
          nx = face.normal.x.to_f
          ny = face.normal.y.to_f
          nz = face.normal.z.to_f

          # Column-major inverse-transpose (cofactor matrix) preserves plane normals under rotation and non-uniform scale.
          c00 = m[5] * m[10] - m[9] * m[6]
          c01 = m[9] * m[2] - m[1] * m[10]
          c02 = m[1] * m[6] - m[5] * m[2]
          c10 = m[8] * m[6] - m[4] * m[10]
          c11 = m[0] * m[10] - m[8] * m[2]
          c12 = m[4] * m[2] - m[0] * m[6]
          c20 = m[4] * m[9] - m[8] * m[5]
          c21 = m[8] * m[1] - m[0] * m[9]
          c22 = m[0] * m[5] - m[4] * m[1]

          tx_nx = c00 * nx + c01 * ny + c02 * nz
          tx_ny = c10 * nx + c11 * ny + c12 * nz
          tx_nz = c20 * nx + c21 * ny + c22 * nz

          norm = normalize_vector([tx_nx, tx_ny, tx_nz])
          return norm if negative_scale?(tx) ? (return norm.map { |v| -v }) : norm
        end

        compute_polygon_normal(polygon_mm)
      end

      def compute_polygon_normal(pts)
        return [0.0, 0.0, 1.0] unless pts.is_a?(Array) && pts.length >= 3

        nx = 0.0
        ny = 0.0
        nz = 0.0
        pts.each_index do |idx|
          curr = pts[idx]
          nxt = pts[(idx + 1) % pts.length]
          nx += (curr[1] - nxt[1]) * (curr[2] + nxt[2])
          ny += (curr[2] - nxt[2]) * (curr[0] + nxt[0])
          nz += (curr[0] - nxt[0]) * (curr[1] + nxt[1])
        end
        normalize_vector([nx, ny, nz])
      end

      def normalize_vector(vec)
        vx = vec[0].to_f
        vy = vec[1].to_f
        vz = vec[2].to_f
        len = Math.sqrt(vx * vx + vy * vy + vz * vz)
        return [0.0, 0.0, 1.0] if len < 1e-12

        [vx / len, vy / len, vz / len]
      end

      def negative_scale?(tx)
        m = tx.to_a
        det = m[0] * (m[5] * m[10] - m[9] * m[6]) -
              m[4] * (m[1] * m[10] - m[9] * m[2]) +
              m[8] * (m[1] * m[6] - m[5] * m[2])
        det.negative?
      end

      def point_to_mm(pt)
        [pt.x.to_f * INCH_TO_MM, pt.y.to_f * INCH_TO_MM, pt.z.to_f * INCH_TO_MM]
      end

      def direct_faces_present?(entity)
        definition_entities(entity).any? do |child|
          next false if child.respond_to?(:deleted?) && child.deleted?
          next false if child.respond_to?(:hidden?) && child.hidden?

          child.is_a?(Sketchup::Face)
        end
      end
      private_class_method :direct_faces_present?

      def collect_leaf_part_containers(entity, tx)
        children = definition_entities(entity).reject do |child|
          (child.respond_to?(:deleted?) && child.deleted?) ||
            (child.respond_to?(:hidden?) && child.hidden?)
        end

        return [[entity, tx]] if children.any? { |c| c.is_a?(Sketchup::Face) }

        sub_containers = children.select do |c|
          c.is_a?(Sketchup::Group) || c.is_a?(Sketchup::ComponentInstance)
        end

        if sub_containers.empty?
          raise ExportError.new(
            'ERR_NON_WATERTIGHT_MESH',
            "Komponen \"#{extract_part_name(entity)}\" tidak memiliki bidang padat."
          )
        end

        leaves = []
        sub_containers.each do |child|
          child_tx = tx * child.transformation
          leaves.concat(collect_leaf_part_containers(child, child_tx))
        end
        leaves
      end
      private_class_method :collect_leaf_part_containers

      def stamp_pickables_with_part!(pickable_faces, pickable_edges, part_id:, part_name:, prefix_ids: false)
        pickable_faces.each do |face|
          face[:part_id] = part_id
          face[:part_name] = part_name
          face[:id] = "#{part_id}-#{face[:id]}" if prefix_ids
        end
        pickable_edges.each do |edge|
          edge[:part_id] = part_id
          edge[:part_name] = part_name
          edge[:id] = "#{part_id}-#{edge[:id]}" if prefix_ids
        end
      end
      private_class_method :stamp_pickables_with_part!

      def extract_parts_from_snapshot(snapshot)
        raw_parts = snapshot[:parts] || snapshot['parts']
        if raw_parts.is_a?(Array) && !raw_parts.empty?
          return raw_parts.each_with_index.map do |p, idx|
            verts = (p[:vertices_mm] || p['vertices_mm'] || []).map { |v| [v[0].to_f, v[1].to_f, v[2].to_f] }
            tris = (p[:triangles] || p['triangles'] || []).map { |t| [t[0].to_i, t[1].to_i, t[2].to_i] }
            {
              id: (p[:id] || p['id'] || "part-#{idx + 1}").to_s,
              pid: p[:pid] || p['pid'],
              name: (p[:name] || p['name'] || "Bagian #{idx + 1}").to_s,
              dimensions_mm: p[:dimensions_mm] || p['dimensions_mm'] || compute_dimensions_mm(verts, local_axes: p[:local_axes] || p['local_axes']),
              bbox_mm: normalize_bbox(p[:bbox_mm] || p['bbox_mm']) || compute_bbox_mm(verts),
              local_axes: p[:local_axes] || p['local_axes'],
              vertices_mm: verts,
              triangles: tris,
              pickable_faces: p[:pickable_faces] || p['pickable_faces'] || [],
              pickable_edges: p[:pickable_edges] || p['pickable_edges'] || []
            }
          end
        end

        raw_verts = snapshot[:vertices_mm] || snapshot['vertices_mm'] || []
        raw_tris = snapshot[:triangles] || snapshot['triangles'] || []
        verts = raw_verts.map { |v| [v[0].to_f, v[1].to_f, v[2].to_f] }
        tris = raw_tris.map { |t| [t[0].to_i, t[1].to_i, t[2].to_i] }
        part_name = (snapshot[:part_name] || snapshot['part_name'] || 'Komponen').to_s

        [
          {
            id: 'part-1',
            pid: snapshot[:target_pid] || snapshot['target_pid'],
            name: part_name,
            dimensions_mm: compute_dimensions_mm(verts),
            bbox_mm: compute_bbox_mm(verts),
            vertices_mm: verts,
            triangles: tris,
            pickable_faces: snapshot[:pickable_faces] || snapshot['pickable_faces'] || [],
            pickable_edges: snapshot[:pickable_edges] || snapshot['pickable_edges'] || []
          }
        ]
      end
      private_class_method :extract_parts_from_snapshot

      def resolve_assembly_pick(pick:, active_parts:, ignored_set:, all_parts:, role_label:, require_face:)
        unless pick.is_a?(Hash)
          raise ExportError.new('ERR_MISSING_PICK', "Daerah #{role_label} belum dipilih.")
        end

        explicit_pid = (pick[:part_id] || pick['part_id']).to_s.strip
        if !explicit_pid.empty? && ignored_set[explicit_pid]
          ignored_part = all_parts.find { |p| p[:id] == explicit_pid }
          ignored_name = ignored_part ? ignored_part[:name] : explicit_pid
          raise ExportError.new(
            'ERR_INVALID_SOLID',
            "Daerah #{role_label} berada pada bagian yang diabaikan (#{ignored_name})."
          )
        end

        region = resolve_region(pick: pick, leaf_lookup: {}, role_label: role_label, require_face: require_face)
        inferred_part_id = find_pick_part_id(pick, active_parts)
        if !inferred_part_id.nil? && !inferred_part_id.empty?
          region[:part_id] = inferred_part_id
        end
        region
      end
      private_class_method :resolve_assembly_pick

      def find_pick_part_id(pick, parts)
        return nil unless pick.is_a?(Hash) && !parts.empty?

        explicit = (pick[:part_id] || pick['part_id']).to_s.strip
        if !explicit.empty? && parts.any? { |p| p[:id].to_s == explicit }
          return explicit
        end

        pick_id = (pick[:id] || pick['id']).to_s.strip
        unless pick_id.empty?
          exact_id_match = parts.find do |p|
            faces = p[:pickable_faces] || []
            edges = p[:pickable_edges] || []
            faces.any? { |f| (f[:id] || f['id']).to_s == pick_id } ||
              edges.any? { |e| (e[:id] || e['id']).to_s == pick_id }
          end
          return exact_id_match[:id] if exact_id_match
        end

        part_pid = (pick[:part_pid] || pick['part_pid']).to_s.strip
        unless part_pid.empty?
          by_part_pid = parts.find { |p| p[:pid].to_s == part_pid }
          return by_part_pid[:id] if by_part_pid
        end

        path_pids = Array(pick[:path_pids] || pick['path_pids']).map(&:to_s).reject(&:empty?)
        unless path_pids.empty?
          by_path = parts.find { |p| !p[:pid].to_s.empty? && path_pids.include?(p[:pid].to_s) }
          return by_path[:id] if by_path
        end

        candidates = []
        owner_pid = (pick[:owner_pid] || pick['owner_pid']).to_s.strip
        unless owner_pid.empty?
          pid_matches = parts.select { |p| p[:pid].to_s == owner_pid }
          candidates = pid_matches unless pid_matches.empty?
        end

        entity_pid = (pick[:entity_pid] || pick['entity_pid']).to_s.strip
        if candidates.empty? && !entity_pid.empty?
          ent_matches = parts.select do |p|
            faces = p[:pickable_faces] || []
            edges = p[:pickable_edges] || []
            faces.any? { |f| (f[:entity_pid] || f['entity_pid']).to_s == entity_pid } ||
              edges.any? { |e| (e[:entity_pid] || e['entity_pid']).to_s == entity_pid }
          end
          candidates = ent_matches unless ent_matches.empty?
        end

        return candidates[0][:id] if candidates.length == 1

        pool = candidates.empty? ? parts : candidates
        centroid = pick_centroid_mm(pick)
        if centroid
          best = pool.min_by { |p| point_to_part_bbox_dist_sq(centroid, p) }
          return best[:id] if best
        end

        !explicit.empty? ? explicit : (parts.length == 1 ? parts[0][:id] : nil)
      end

      def pick_centroid_mm(pick)
        pts = pick[:polygon_mm] || pick['polygon_mm'] ||
              pick[:segment_mm] || pick['segment_mm'] ||
              pick[:world_points_mm] || pick['world_points_mm']
        scale = 1.0
        if !pts.is_a?(Array) || pts.empty?
          pts = pick[:world_points] || pick['world_points']
          scale = INCH_TO_MM
        end
        return nil unless pts.is_a?(Array) && !pts.empty?

        sum = [0.0, 0.0, 0.0]
        cnt = 0
        pts.each do |pt|
          coords = pt.respond_to?(:to_a) ? pt.to_a : pt
          next unless coords.is_a?(Array) && coords.length >= 3

          sum[0] += coords[0].to_f * scale
          sum[1] += coords[1].to_f * scale
          sum[2] += coords[2].to_f * scale
          cnt += 1
        end
        return nil if cnt.zero?

        [sum[0] / cnt, sum[1] / cnt, sum[2] / cnt]
      end
      private_class_method :pick_centroid_mm

      def point_to_part_bbox_dist_sq(pt, part)
        bbox = normalize_bbox(part[:bbox_mm] || part['bbox_mm']) || compute_bbox_mm(part[:vertices_mm] || part['vertices_mm'] || [])
        min_b = bbox[:min]
        max_b = bbox[:max]
        d2 = 0.0
        3.times do |k|
          v = pt[k]
          if v < min_b[k]
            d2 += (min_b[k] - v)**2
          elsif v > max_b[k]
            d2 += (v - max_b[k])**2
          end
        end
        d2
      end
      private_class_method :point_to_part_bbox_dist_sq

      def normalize_pick_array(raw)
        if raw.is_a?(Array)
          raw.compact
        elsif raw.is_a?(Hash)
          [raw]
        else
          []
        end
      end
      private_class_method :normalize_pick_array

      def build_id_set(ids)
        set = {}
        Array(ids).each do |val|
          key = val.to_s.strip
          set[key] = true unless key.empty?
        end
        set
      end
      private_class_method :build_id_set

      def normalize_bbox(raw)
        return nil unless raw.is_a?(Hash)

        min_pt = raw[:min] || raw['min']
        max_pt = raw[:max] || raw['max']
        return nil unless min_pt.is_a?(Array) && max_pt.is_a?(Array) && min_pt.length >= 3 && max_pt.length >= 3

        {
          min: [min_pt[0].to_f, min_pt[1].to_f, min_pt[2].to_f],
          max: [max_pt[0].to_f, max_pt[1].to_f, max_pt[2].to_f]
        }
      end
      private_class_method :normalize_bbox

      def normalize_part_for_joints(raw)
        return nil unless raw.is_a?(Hash)

        id = (raw[:id] || raw['id']).to_s.strip
        return nil if id.empty?

        name = (raw[:name] || raw['name'] || id).to_s
        raw_verts = raw[:vertices_mm] || raw['vertices_mm'] || []
        raw_tris = raw[:triangles] || raw['triangles'] || []
        verts = raw_verts.map { |v| [v[0].to_f, v[1].to_f, v[2].to_f] }
        tris = raw_tris.map { |t| [t[0].to_i, t[1].to_i, t[2].to_i] }
        bbox = normalize_bbox(raw[:bbox_mm] || raw['bbox_mm'])

        if (verts.empty? || tris.empty?) && bbox
          verts, tris = synthesize_box_mesh_from_bbox(bbox)
        end
        return nil if verts.empty? || tris.empty?

        bbox ||= compute_bbox_mm(verts)
        {
          id: id,
          name: name,
          vertices_mm: verts,
          triangles: tris,
          bbox_mm: bbox
        }
      end
      private_class_method :normalize_part_for_joints

      def synthesize_box_mesh_from_bbox(bbox)
        x0, y0, z0 = bbox[:min]
        x1, y1, z1 = bbox[:max]
        verts = [
          [x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0],
          [x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1]
        ]
        tris = [
          [0, 2, 1], [0, 3, 2],
          [4, 5, 6], [4, 6, 7],
          [0, 1, 5], [0, 5, 4],
          [2, 3, 7], [2, 7, 6],
          [0, 4, 7], [0, 7, 3],
          [1, 2, 6], [1, 6, 5]
        ]
        [verts, tris]
      end
      private_class_method :synthesize_box_mesh_from_bbox

      def canonical_pair_key(id_a, id_b)
        id_a <= id_b ? [id_a, id_b] : [id_b, id_a]
      end
      private_class_method :canonical_pair_key

      def aabb_distance(bbox_a, bbox_b)
        min_a = bbox_a[:min]
        max_a = bbox_a[:max]
        min_b = bbox_b[:min]
        max_b = bbox_b[:max]

        sum_sq = 0.0
        3.times do |k|
          gap = if max_a[k] < min_b[k]
                  min_b[k] - max_a[k]
                elsif max_b[k] < min_a[k]
                  min_a[k] - max_b[k]
                else
                  0.0
                end
          sum_sq += gap * gap
        end
        Math.sqrt(sum_sq)
      end
      private_class_method :aabb_distance

      def analyze_pair_contact(part_a, part_b, tol, expand_for_manual: false)
        d_box = aabb_distance(part_a[:bbox_mm], part_b[:bbox_mm])
        pad = expand_for_manual ? (d_box + 2.0) : tol
        ov_min = [
          [part_a[:bbox_mm][:min][0], part_b[:bbox_mm][:min][0]].max - pad,
          [part_a[:bbox_mm][:min][1], part_b[:bbox_mm][:min][1]].max - pad,
          [part_a[:bbox_mm][:min][2], part_b[:bbox_mm][:min][2]].max - pad
        ]
        ov_max = [
          [part_a[:bbox_mm][:max][0], part_b[:bbox_mm][:max][0]].min + pad,
          [part_a[:bbox_mm][:max][1], part_b[:bbox_mm][:max][1]].min + pad,
          [part_a[:bbox_mm][:max][2], part_b[:bbox_mm][:max][2]].min + pad
        ]

        tris_a = triangles_in_aabb(part_a[:vertices_mm], part_a[:triangles], ov_min, ov_max)
        tris_b = triangles_in_aabb(part_b[:vertices_mm], part_b[:triangles], ov_min, ov_max)
        if expand_for_manual && (tris_a.empty? || tris_b.empty?)
          tris_a = triangles_in_aabb(part_a[:vertices_mm], part_a[:triangles], nil, nil) if tris_a.empty?
          tris_b = triangles_in_aabb(part_b[:vertices_mm], part_b[:triangles], nil, nil) if tris_b.empty?
        end
        return nil if tris_a.empty? || tris_b.empty?

        samples_a = sample_points_from_triangles(tris_a, ov_min, ov_max)
        samples_b = sample_points_from_triangles(tris_b, ov_min, ov_max)
        return nil if samples_a.empty? || samples_b.empty?

        hits = []
        min_dist = Float::INFINITY
        limit = expand_for_manual ? Float::INFINITY : (tol + 1e-4)
        limit_sq = expand_for_manual ? Float::INFINITY : (limit * limit)

        samples_a.each do |pt_a, n_a|
          px, py, pz = pt_a
          best_d_sq = limit_sq
          best_q = nil
          tris_b.each do |q0, q1, q2, _nb, minx, maxx, miny, maxy, minz, maxz|
            dx = px < minx ? (minx - px) : (px > maxx ? (px - maxx) : 0.0)
            dy = py < miny ? (miny - py) : (py > maxy ? (py - maxy) : 0.0)
            dz = pz < minz ? (minz - pz) : (pz > maxz ? (pz - maxz) : 0.0)
            next if (dx * dx + dy * dy + dz * dz) > best_d_sq

            d, q = closest_point_on_triangle(pt_a, q0, q1, q2)
            d_sq = d * d
            if d_sq <= best_d_sq
              best_d_sq = d_sq
              best_q = q
            end
          end
          next unless best_q

          best_d = Math.sqrt(best_d_sq)
          min_dist = best_d if best_d < min_dist
          next unless best_d <= limit

          dir_ab = if best_d > 1e-4
                     normalize_vector([best_q[0] - px, best_q[1] - py, best_q[2] - pz])
                   else
                     n_a
                   end
          hits << {
            dist: best_d,
            mid: [(px + best_q[0]) * 0.5, (py + best_q[1]) * 0.5, (pz + best_q[2]) * 0.5],
            normal_ab: dir_ab
          }
        end

        samples_b.each do |pt_b, n_b|
          px, py, pz = pt_b
          best_d_sq = limit_sq
          best_p = nil
          tris_a.each do |p0, p1, p2, _na, minx, maxx, miny, maxy, minz, maxz|
            dx = px < minx ? (minx - px) : (px > maxx ? (px - maxx) : 0.0)
            dy = py < miny ? (miny - py) : (py > maxy ? (py - maxy) : 0.0)
            dz = pz < minz ? (minz - pz) : (pz > maxz ? (pz - maxz) : 0.0)
            next if (dx * dx + dy * dy + dz * dz) > best_d_sq

            d, p = closest_point_on_triangle(pt_b, p0, p1, p2)
            d_sq = d * d
            if d_sq <= best_d_sq
              best_d_sq = d_sq
              best_p = p
            end
          end
          next unless best_p

          best_d = Math.sqrt(best_d_sq)
          min_dist = best_d if best_d < min_dist
          next unless best_d <= limit

          dir_ab = if best_d > 1e-4
                     normalize_vector([px - best_p[0], py - best_p[1], pz - best_p[2]])
                   else
                     [-n_b[0], -n_b[1], -n_b[2]]
                   end
          hits << {
            dist: best_d,
            mid: [(best_p[0] + px) * 0.5, (best_p[1] + py) * 0.5, (best_p[2] + pz) * 0.5],
            normal_ab: dir_ab
          }
        end

        return nil if hits.empty?

        core_cutoff = expand_for_manual ? (min_dist + 2.0) : [min_dist + 0.6, tol + 1e-4].min
        core_hits = hits.select { |h| h[:dist] <= core_cutoff }
        core_hits = hits if core_hits.length < 3 && hits.length >= 3
        core_hits = hits.sort_by { |h| h[:dist] }.first([hits.length, 3].min) if core_hits.empty?

        avg_n = [0.0, 0.0, 0.0]
        core_hits.each do |h|
          avg_n[0] += h[:normal_ab][0]
          avg_n[1] += h[:normal_ab][1]
          avg_n[2] += h[:normal_ab][2]
        end
        contact_normal = normalize_vector(avg_n).map { |v| v.round(6) }

        core_pts = deduplicate_points(core_hits.map { |h| h[:mid] }, grid_mm: 0.2)
        area_mm2 = compute_projected_hull_area(core_pts, contact_normal)
        contact_points_mm = extract_spread_lock_points(core_pts)

        {
          gap_mm: min_dist.round(3),
          area_mm2: area_mm2.round(2),
          contact_normal: contact_normal,
          contact_points_mm: contact_points_mm
        }
      end
      private_class_method :analyze_pair_contact

      def triangles_in_aabb(verts, tris, min_b, max_b)
        result = []
        tris.each do |a, b, c|
          p0 = verts[a]
          p1 = verts[b]
          p2 = verts[c]
          next unless p0 && p1 && p2

          tx_min = [p0[0], p1[0], p2[0]].min
          tx_max = [p0[0], p1[0], p2[0]].max
          ty_min = [p0[1], p1[1], p2[1]].min
          ty_max = [p0[1], p1[1], p2[1]].max
          tz_min = [p0[2], p1[2], p2[2]].min
          tz_max = [p0[2], p1[2], p2[2]].max

          if min_b && max_b
            next if tx_max < min_b[0] || tx_min > max_b[0]
            next if ty_max < min_b[1] || ty_min > max_b[1]
            next if tz_max < min_b[2] || tz_min > max_b[2]
          end

          n = compute_triangle_unit_normal(p0, p1, p2)
          result << [p0, p1, p2, n, tx_min, tx_max, ty_min, ty_max, tz_min, tz_max]
        end
        result
      end
      private_class_method :triangles_in_aabb

      def sample_points_from_triangles(tri_list, ov_min, ov_max)
        samples = []
        seen = {}
        grid_steps = [0.0, 0.25, 0.5, 0.75, 1.0]

        tri_list.each do |p0, p1, p2, n, tx_min, tx_max, ty_min, ty_max, tz_min, tz_max|
          candidates = [
            p0,
            p1,
            p2,
            [(p0[0] + p1[0]) * 0.5, (p0[1] + p1[1]) * 0.5, (p0[2] + p1[2]) * 0.5],
            [(p1[0] + p2[0]) * 0.5, (p1[1] + p2[1]) * 0.5, (p1[2] + p2[2]) * 0.5],
            [(p2[0] + p0[0]) * 0.5, (p2[1] + p0[1]) * 0.5, (p2[2] + p0[2]) * 0.5],
            [(p0[0] + p1[0] + p2[0]) / 3.0, (p0[1] + p1[1] + p2[1]) / 3.0, (p0[2] + p1[2] + p2[2]) / 3.0]
          ]

          # Clip triangle AABB against the overlap region and project a 5x5 grid onto
          # large faces so large faces touching small parts produce dense interior hits.
          tri_min = tx_min ? [tx_min, ty_min, tz_min] : [[p0[0], p1[0], p2[0]].min, [p0[1], p1[1], p2[1]].min, [p0[2], p1[2], p2[2]].min]
          tri_max = tx_max ? [tx_max, ty_max, tz_max] : [[p0[0], p1[0], p2[0]].max, [p0[1], p1[1], p2[1]].max, [p0[2], p1[2], p2[2]].max]
          c_min = [0, 1, 2].map { |k| [tri_min[k], ov_min[k]].max }
          c_max = [0, 1, 2].map { |k| [tri_max[k], ov_max[k]].min }

          max_span = [c_max[0] - c_min[0], c_max[1] - c_min[1], c_max[2] - c_min[2]].max
          if max_span > 5.0 && c_min[0] <= c_max[0] && c_min[1] <= c_max[1] && c_min[2] <= c_max[2]
            abs_n = n.map(&:abs)
            dom_axis = abs_n.each_with_index.max_by { |val, _idx| val }[1]
            if abs_n[dom_axis] > 1e-4
              ax1, ax2 = ([0, 1, 2] - [dom_axis])
              d_plane = n[0] * p0[0] + n[1] * p0[1] + n[2] * p0[2]
              grid_steps.each do |u|
                c1 = c_min[ax1] + (c_max[ax1] - c_min[ax1]) * u
                grid_steps.each do |v|
                  c2 = c_min[ax2] + (c_max[ax2] - c_min[ax2]) * v
                  pt = [0.0, 0.0, 0.0]
                  pt[ax1] = c1
                  pt[ax2] = c2
                  pt[dom_axis] = (d_plane - n[ax1] * c1 - n[ax2] * c2) / n[dom_axis]
                  next unless point_in_triangle_3d?(pt, p0, p1, p2, n)

                  candidates << pt
                end
              end
            end
          end

          candidates.each do |pt|
            next if pt[0] < ov_min[0] - 1e-4 || pt[0] > ov_max[0] + 1e-4
            next if pt[1] < ov_min[1] - 1e-4 || pt[1] > ov_max[1] + 1e-4
            next if pt[2] < ov_min[2] - 1e-4 || pt[2] > ov_max[2] + 1e-4

            key = [(pt[0] * 5.0).round, (pt[1] * 5.0).round, (pt[2] * 5.0).round]
            next if seen[key]

            seen[key] = true
            samples << [pt, n]
          end
        end
        return samples if samples.length <= MAX_CONTACT_SAMPLES

        stride = (samples.length.to_f / MAX_CONTACT_SAMPLES).ceil
        downsampled = []
        samples.each_with_index { |s, idx| downsampled << s if (idx % stride).zero? }
        downsampled
      end
      private_class_method :sample_points_from_triangles

      def point_in_triangle_3d?(pt, a, b, c, unit_n)
        [[a, b], [b, c], [c, a]].all? do |u, v|
          ex = v[0] - u[0]
          ey = v[1] - u[1]
          ez = v[2] - u[2]
          px = pt[0] - u[0]
          py = pt[1] - u[1]
          pz = pt[2] - u[2]
          cx = ey * pz - ez * py
          cy = ez * px - ex * pz
          cz = ex * py - ey * px
          (cx * unit_n[0] + cy * unit_n[1] + cz * unit_n[2]) >= -1e-4
        end
      end
      private_class_method :point_in_triangle_3d?

      def compute_triangle_unit_normal(p0, p1, p2)
        ux = p1[0] - p0[0]
        uy = p1[1] - p0[1]
        uz = p1[2] - p0[2]
        vx = p2[0] - p0[0]
        vy = p2[1] - p0[1]
        vz = p2[2] - p0[2]
        normalize_vector([uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx])
      end
      private_class_method :compute_triangle_unit_normal

      # Ericson's Voronoi-region exact closest point on triangle in 3D.
      def closest_point_on_triangle(p, a, b, c)
        ab = [b[0] - a[0], b[1] - a[1], b[2] - a[2]]
        ac = [c[0] - a[0], c[1] - a[1], c[2] - a[2]]
        ap = [p[0] - a[0], p[1] - a[1], p[2] - a[2]]

        d1 = ab[0] * ap[0] + ab[1] * ap[1] + ab[2] * ap[2]
        d2 = ac[0] * ap[0] + ac[1] * ap[1] + ac[2] * ap[2]
        if d1 <= 0.0 && d2 <= 0.0
          return [Math.sqrt(ap[0]**2 + ap[1]**2 + ap[2]**2), a]
        end

        bp = [p[0] - b[0], p[1] - b[1], p[2] - b[2]]
        d3 = ab[0] * bp[0] + ab[1] * bp[1] + ab[2] * bp[2]
        d4 = ac[0] * bp[0] + ac[1] * bp[1] + ac[2] * bp[2]
        if d3 >= 0.0 && d4 <= d3
          return [Math.sqrt(bp[0]**2 + bp[1]**2 + bp[2]**2), b]
        end

        vc = d1 * d4 - d3 * d2
        if vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0
          v = d1 / (d1 - d3)
          q = [a[0] + v * ab[0], a[1] + v * ab[1], a[2] + v * ab[2]]
          return [Math.sqrt((p[0] - q[0])**2 + (p[1] - q[1])**2 + (p[2] - q[2])**2), q]
        end

        cp = [p[0] - c[0], p[1] - c[1], p[2] - c[2]]
        d5 = ab[0] * cp[0] + ab[1] * cp[1] + ab[2] * cp[2]
        d6 = ac[0] * cp[0] + ac[1] * cp[1] + ac[2] * cp[2]
        if d6 >= 0.0 && d5 <= d6
          return [Math.sqrt(cp[0]**2 + cp[1]**2 + cp[2]**2), c]
        end

        vb = d5 * d2 - d1 * d6
        if vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0
          w = d2 / (d2 - d6)
          q = [a[0] + w * ac[0], a[1] + w * ac[1], a[2] + w * ac[2]]
          return [Math.sqrt((p[0] - q[0])**2 + (p[1] - q[1])**2 + (p[2] - q[2])**2), q]
        end

        va = d3 * d6 - d5 * d4
        if va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0
          w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
          q = [b[0] + w * (c[0] - b[0]), b[1] + w * (c[1] - b[1]), b[2] + w * (c[2] - b[2])]
          return [Math.sqrt((p[0] - q[0])**2 + (p[1] - q[1])**2 + (p[2] - q[2])**2), q]
        end

        denom = 1.0 / (va + vb + vc)
        v = vb * denom
        w = vc * denom
        q = [
          a[0] + ab[0] * v + ac[0] * w,
          a[1] + ab[1] * v + ac[1] * w,
          a[2] + ab[2] * v + ac[2] * w
        ]
        [Math.sqrt((p[0] - q[0])**2 + (p[1] - q[1])**2 + (p[2] - q[2])**2), q]
      end
      private_class_method :closest_point_on_triangle

      def deduplicate_points(pts, grid_mm: 0.2)
        seen = {}
        out = []
        inv = 1.0 / grid_mm
        pts.each do |pt|
          key = [(pt[0] * inv).round, (pt[1] * inv).round, (pt[2] * inv).round]
          next if seen[key]

          seen[key] = true
          out << [pt[0].round(3), pt[1].round(3), pt[2].round(3)]
        end
        out
      end
      private_class_method :deduplicate_points

      def compute_projected_hull_area(pts, normal)
        return 0.0 if pts.length < 3

        ref = normal[0].abs < 0.9 ? [1.0, 0.0, 0.0] : [0.0, 1.0, 0.0]
        u = normalize_vector([
          normal[1] * ref[2] - normal[2] * ref[1],
          normal[2] * ref[0] - normal[0] * ref[2],
          normal[0] * ref[1] - normal[1] * ref[0]
        ])
        v = normalize_vector([
          normal[1] * u[2] - normal[2] * u[1],
          normal[2] * u[0] - normal[0] * u[2],
          normal[0] * u[1] - normal[1] * u[0]
        ])

        pts_2d = pts.map do |p|
          [
            p[0] * u[0] + p[1] * u[1] + p[2] * u[2],
            p[0] * v[0] + p[1] * v[1] + p[2] * v[2]
          ]
        end
        hull = convex_hull_2d(pts_2d)
        return 0.0 if hull.length < 3

        area2 = 0.0
        hull.each_index do |i|
          a = hull[i]
          b = hull[(i + 1) % hull.length]
          area2 += a[0] * b[1] - b[0] * a[1]
        end
        area2.abs * 0.5
      end
      private_class_method :compute_projected_hull_area

      def convex_hull_2d(pts)
        sorted = pts.uniq { |p| [(p[0] * 100.0).round, (p[1] * 100.0).round] }.sort_by { |p| [p[0], p[1]] }
        return sorted if sorted.length <= 2

        cross = ->(o, a, b) { (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]) }
        lower = []
        sorted.each do |p|
          lower.pop while lower.length >= 2 && cross.call(lower[-2], lower[-1], p) <= 0.0
          lower << p
        end
        upper = []
        sorted.reverse_each do |p|
          upper.pop while upper.length >= 2 && cross.call(upper[-2], upper[-1], p) <= 0.0
          upper << p
        end
        lower.pop
        upper.pop
        lower + upper
      end
      private_class_method :convex_hull_2d

      # Extracts 2 to 3 fastener lock points distributed end-middle-end along the
      # contact interface to support knockdown joint simulation.
      def extract_spread_lock_points(pts)
        return [] if pts.empty?
        return [pts.first] if pts.length == 1

        center = [
          pts.sum { |p| p[0] } / pts.length.to_f,
          pts.sum { |p| p[1] } / pts.length.to_f,
          pts.sum { |p| p[2] } / pts.length.to_f
        ]
        end_a = pts.max_by { |p| dist_sq(p, center) }
        end_b = pts.max_by { |p| dist_sq(p, end_a) }
        span = Math.sqrt(dist_sq(end_a, end_b))
        return [center.map { |v| v.round(3) }] if span < 1.0

        dir = normalize_vector([end_b[0] - end_a[0], end_b[1] - end_a[1], end_b[2] - end_a[2]])
        ts = pts.map do |p|
          t = ((p[0] - end_a[0]) * dir[0] + (p[1] - end_a[1]) * dir[1] + (p[2] - end_a[2]) * dir[2]) / span
          [p, t]
        end

        targets = span >= 30.0 ? [0.08, 0.50, 0.92] : [0.15, 0.85]
        selected = targets.map do |t_target|
          slice = ts.select { |(_p, t)| (t - t_target).abs <= 0.14 }.map(&:first)
          slice = [ts.min_by { |(_p, t)| (t - t_target).abs }.first] if slice.empty?
          slice_mean = [
            slice.sum { |p| p[0] } / slice.length.to_f,
            slice.sum { |p| p[1] } / slice.length.to_f,
            slice.sum { |p| p[2] } / slice.length.to_f
          ]
          chosen = slice.min_by { |p| dist_sq(p, slice_mean) }
          chosen.map { |v| v.round(3) }
        end

        deduplicate_points(selected, grid_mm: 0.5)
      end
      private_class_method :extract_spread_lock_points

      def dist_sq(a, b)
        (a[0] - b[0])**2 + (a[1] - b[1])**2 + (a[2] - b[2])**2
      end
      private_class_method :dist_sq

      def build_joint_record(part_a:, part_b:, contact:, tol:, manual:, modes_hash:, mode_override: nil, custom_id: nil)
        a_first = part_a[:id] <= part_b[:id]
        pa, pb = a_first ? [part_a, part_b] : [part_b, part_a]
        normal = a_first ? contact[:contact_normal] : contact[:contact_normal].map { |v| (-v).round(6) }

        {
          id: custom_id,
          part_a_id: pa[:id],
          part_b_id: pb[:id],
          part_a_name: pa[:name],
          part_b_name: pb[:name],
          mode_explicit: mode_override,
          mode: resolve_joint_mode(
            joint_id: custom_id,
            part_a_id: pa[:id],
            part_b_id: pb[:id],
            explicit_mode: mode_override,
            modes_hash: modes_hash
          ),
          manual: manual,
          contact_points_mm: contact[:contact_points_mm],
          contact_normal: normal,
          area_mm2: contact[:area_mm2],
          gap_mm: contact[:gap_mm],
          tolerance_mm: tol.round(3)
        }
      end
      private_class_method :build_joint_record

      def resolve_joint_mode(joint_id:, part_a_id:, part_b_id:, explicit_mode:, modes_hash:)
        candidate_keys = []
        if joint_id && !joint_id.to_s.empty?
          candidate_keys << joint_id.to_s << joint_id.to_s.to_sym
        end
        [
          "#{part_a_id}|#{part_b_id}", "#{part_b_id}|#{part_a_id}",
          "#{part_a_id}:#{part_b_id}", "#{part_b_id}:#{part_a_id}",
          "#{part_a_id}__#{part_b_id}", "#{part_b_id}__#{part_a_id}"
        ].each { |k| candidate_keys << k << k.to_sym }

        from_map = nil
        candidate_keys.each do |key|
          val = modes_hash[key]
          if val && !val.to_s.strip.empty?
            from_map = val.to_s.strip
            break
          end
        end

        chosen = from_map || (explicit_mode && !explicit_mode.to_s.strip.empty? ? explicit_mode.to_s.strip : nil)
        chosen || 'bonded'
      end
      private_class_method :resolve_joint_mode
    end
  end
end
