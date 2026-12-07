# frozen_string_literal: true

require_relative 'solid_exporter'

module Luciansvon
  module StressTest
    # Parses binary or ASCII STL files into a watertight Studio mesh with
    # clustered planar regions and merged crease edges for direct 3D picking.
    module StlReader
      MAX_FILE_BYTES = 32 * 1024 * 1024 unless const_defined?(:MAX_FILE_BYTES, false)
      COPLANAR_DOT = 0.9994 unless const_defined?(:COPLANAR_DOT, false)
      PLANE_TOL_MM = 0.05 unless const_defined?(:PLANE_TOL_MM, false)
      CREASE_DOT = 0.985 unless const_defined?(:CREASE_DOT, false)

      module_function

      def load(path)
        clean_path = path.to_s.strip
        if clean_path.empty? || !File.file?(clean_path)
          raise SolidExporter::ExportError.new('ERR_INVALID_SOLID', 'Berkas STL tidak ditemukan.')
        end

        size = File.size(clean_path)
        if size > MAX_FILE_BYTES
          raise SolidExporter::ExportError.new('ERR_INVALID_SOLID', 'Ukuran berkas STL melebihi batas aman 32 MiB.')
        end

        raw = File.binread(clean_path)
        raw_tris = ascii_stl?(raw) ? parse_ascii(raw) : parse_binary(raw)
        if raw_tris.empty?
          raise SolidExporter::ExportError.new('ERR_NON_WATERTIGHT_MESH', 'Berkas STL tidak memiliki segitiga valid.')
        end

        vertices_mm = []
        vertex_lookup = {}
        triangles = []

        raw_tris.each do |pts|
          indices = pts.map { |pt| SolidExporter.intern_vertex(pt, vertices_mm, vertex_lookup) }
          a, b, c = indices
          next if a == b || b == c || c == a
          next if SolidExporter.degenerate_triangle?(vertices_mm[a], vertices_mm[b], vertices_mm[c])

          triangles << [a, b, c]
        end

        if triangles.empty?
          raise SolidExporter::ExportError.new('ERR_NON_WATERTIGHT_MESH', 'Berkas STL tidak memiliki segitiga valid.')
        end

        base_name = File.basename(clean_path, File.extname(clean_path)).strip
        base_name = 'Model STL' if base_name.empty?

        islands = partition_triangle_islands(triangles)
        multi_part = islands.length > 1

        global_vertices_mm = []
        global_triangles = []
        vertex_part_indices = []
        tri_part_indices = []
        global_pickable_faces = []
        global_pickable_edges = []
        parts = []

        islands.each_with_index do |tri_indices, idx|
          part_id = "part-#{idx + 1}"
          part_name = multi_part ? "#{base_name}-#{idx + 1}" : base_name
          part_pid = multi_part ? "stl:#{base_name}:#{idx + 1}" : "stl:#{base_name}"

          island_verts, island_tris = compact_island_mesh(vertices_mm, triangles, tri_indices)
          SolidExporter.heal_manifold_triangles!(island_verts, island_tris)
          SolidExporter.validate_closed_manifold!(island_verts, island_tris)

          reordered_tris, p_faces, p_edges = build_pickable_regions(
            island_verts,
            island_tris,
            part_id: part_id,
            part_name: part_name,
            prefix_ids: multi_part
          )

          v_offset = global_vertices_mm.length
          t_offset = global_triangles.length

          island_verts.each do |v|
            global_vertices_mm << v
            vertex_part_indices << idx
          end
          reordered_tris.each do |a, b, c|
            global_triangles << [a + v_offset, b + v_offset, c + v_offset]
            tri_part_indices << idx
          end

          p_faces.each do |face|
            global_pickable_faces << face.merge(tri_start: t_offset + face[:tri_start])
          end
          p_edges.each { |edge| global_pickable_edges << edge }

          parts << {
            id: part_id,
            pid: part_pid,
            name: part_name,
            dimensions_mm: SolidExporter.compute_dimensions_mm(island_verts),
            bbox_mm: SolidExporter.compute_bbox_mm(island_verts),
            vertex_start: v_offset,
            vertex_count: island_verts.length,
            tri_start: t_offset,
            tri_count: reordered_tris.length,
            vertices_mm: island_verts,
            triangles: reordered_tris,
            pickable_faces: p_faces,
            pickable_edges: p_edges
          }
        end

        bbox = SolidExporter.compute_bbox_mm(global_vertices_mm)
        max_span = bbox ? [bbox[:max][0] - bbox[:min][0], bbox[:max][1] - bbox[:min][1], bbox[:max][2] - bbox[:min][2]].max : 0.0
        unit_hint = if max_span.positive? && max_span < 5.0
                      "Ukuran model STL sangat kecil (bentang maks #{max_span.round(2)} mm). Kemungkinan STL diekspor dalam meter/inci — periksa skala agar hasil dan beban akurat."
                    else
                      nil
                    end

        {
          source: 'stl',
          is_assembly: multi_part,
          part_name: base_name,
          target_pid: "stl:#{base_name}",
          dimensions_mm: SolidExporter.compute_dimensions_mm(global_vertices_mm),
          bbox_mm: bbox,
          unit_hint: unit_hint,
          vertices_mm: global_vertices_mm,
          triangles: global_triangles,
          vertex_part_indices: vertex_part_indices,
          tri_part_indices: tri_part_indices,
          pickable_faces: global_pickable_faces,
          pickable_edges: global_pickable_edges,
          parts: parts,
          joints: multi_part ? SolidExporter.detect_assembly_joints(parts: parts) : []
        }
      end

      def ascii_stl?(raw)
        return false if raw.bytesize < 15

        head = raw.byteslice(0, [raw.bytesize, 256].min)
        return false if head.nil? || !head.lstrip.start_with?('solid'.b)

        expected_bin_size = raw.bytesize >= 84 ? (84 + raw.byteslice(80, 4).unpack1('V') * 50) : -1
        return false if expected_bin_size == raw.bytesize

        raw.include?('facet'.b) && raw.include?('vertex'.b)
      end

      def parse_binary(raw)
        if raw.bytesize < 84
          raise SolidExporter::ExportError.new('ERR_NON_WATERTIGHT_MESH', 'Berkas STL biner rusak atau terlalu pendek.')
        end

        count = raw.byteslice(80, 4).unpack1('V')
        expected = 84 + count * 50
        if raw.bytesize < expected || count.zero?
          raise SolidExporter::ExportError.new('ERR_NON_WATERTIGHT_MESH', 'Jumlah segitiga STL biner tidak sesuai ukuran berkas.')
        end

        tris = []
        offset = 84
        count.times do
          vals = raw.byteslice(offset, 48).unpack('e12')
          offset += 50
          next unless vals.all?(&:finite?)

          tris << [
            [vals[3], vals[4], vals[5]],
            [vals[6], vals[7], vals[8]],
            [vals[9], vals[10], vals[11]]
          ]
        end
        tris
      end

      def parse_ascii(raw)
        text = raw.dup.force_encoding('UTF-8').encode('UTF-8', invalid: :replace, undef: :replace)
        tris = []
        current = []

        text.each_line do |line|
          stripped = line.strip
          if stripped.start_with?('vertex ') || stripped.start_with?("vertex\t")
            parts = stripped.split
            next if parts.length < 4

            pt = [parts[1].to_f, parts[2].to_f, parts[3].to_f]
            next unless pt.all?(&:finite?)

            current << pt
            if current.length == 3
              tris << current
              current = []
            end
          elsif stripped.start_with?('endloop') || stripped.start_with?('endfacet')
            current = []
          end
        end
        tris
      end

      def partition_triangle_islands(triangles)
        edge_to_tris = Hash.new { |h, k| h[k] = [] }
        triangles.each_with_index do |(a, b, c), tri_idx|
          [[a, b], [b, c], [c, a]].each do |u, v|
            key = u < v ? [u, v] : [v, u]
            edge_to_tris[key] << tri_idx
          end
        end

        adj = Array.new(triangles.length) { [] }
        edge_to_tris.each_value do |list|
          next if list.length < 2

          anchor = list[0]
          list[1..].each do |other|
            adj[anchor] << other
            adj[other] << anchor
          end
        end

        visited = Array.new(triangles.length, false)
        islands = []
        triangles.each_index do |seed|
          next if visited[seed]

          visited[seed] = true
          queue = [seed]
          component = []
          until queue.empty?
            cur = queue.shift
            component << cur
            adj[cur].each do |nxt|
              next if visited[nxt]

              visited[nxt] = true
              queue << nxt
            end
          end
          islands << component.sort
        end
        islands
      end

      def compact_island_mesh(vertices_mm, triangles, tri_indices)
        remap = {}
        local_verts = []
        local_tris = []

        tri_indices.each do |t_idx|
          mapped = triangles[t_idx].map do |vi|
            remap[vi] ||= begin
              new_idx = local_verts.length
              local_verts << vertices_mm[vi]
              new_idx
            end
          end
          local_tris << mapped
        end

        [local_verts, local_tris]
      end

      def build_pickable_regions(vertices_mm, triangles, part_id: 'part-1', part_name: 'Model STL', prefix_ids: false)
        tri_normals = triangles.map { |a, b, c| triangle_unit_normal(vertices_mm[a], vertices_mm[b], vertices_mm[c]) }

        edge_to_tris = Hash.new { |h, k| h[k] = [] }
        triangles.each_with_index do |(a, b, c), tri_idx|
          [[a, b], [b, c], [c, a]].each do |u, v|
            key = u < v ? [u, v] : [v, u]
            edge_to_tris[key] << tri_idx
          end
        end

        adj = Array.new(triangles.length) { [] }
        edge_to_tris.each_value do |pair|
          next unless pair.length == 2

          t0, t1 = pair
          adj[t0] << t1
          adj[t1] << t0
        end

        tri_region = Array.new(triangles.length, -1)
        clusters = []

        triangles.each_index do |seed|
          next if tri_region[seed] != -1

          seed_n = tri_normals[seed]
          seed_p = vertices_mm[triangles[seed][0]]
          region_id = clusters.length
          tri_region[seed] = region_id
          queue = [seed]
          members = []

          until queue.empty?
            cur = queue.shift
            members << cur
            adj[cur].each do |nxt|
              next if tri_region[nxt] != -1

              nxt_n = tri_normals[nxt]
              dot = seed_n[0] * nxt_n[0] + seed_n[1] * nxt_n[1] + seed_n[2] * nxt_n[2]
              next if dot < COPLANAR_DOT

              nxt_p = vertices_mm[triangles[nxt][0]]
              plane_delta = (nxt_p[0] - seed_p[0]) * seed_n[0] +
                            (nxt_p[1] - seed_p[1]) * seed_n[1] +
                            (nxt_p[2] - seed_p[2]) * seed_n[2]
              next if plane_delta.abs > PLANE_TOL_MM

              tri_region[nxt] = region_id
              queue << nxt
            end
          end

          clusters << members
        end

        reordered_tris = []
        pickable_faces = []
        clusters.each_with_index do |members, r_idx|
          tri_start = reordered_tris.length
          members.each { |t_idx| reordered_tris << triangles[t_idx] }
          tri_count = members.length
          normal = tri_normals[members.first]
          polygon_mm, holes_mm = extract_cluster_boundary_loops(vertices_mm, triangles, members, normal)
          centroid_mm, outer_area = SolidExporter.polygon_centroid_and_area(polygon_mm)
          hole_area = holes_mm.sum { |hp| SolidExporter.polygon_centroid_and_area(hp)[1].to_f }
          area_mm2 = [outer_area - hole_area, outer_area * 0.05].max.round(2)
          pid = "stl-face-#{r_idx + 1}"
          face_id = prefix_ids ? "#{part_id}-#{pid}" : pid

          pickable_faces << {
            id: face_id,
            part_id: part_id,
            part_name: part_name,
            entity_type: 'Face',
            entity_pid: pid,
            label: SolidExporter.format_face_label(polygon_mm),
            tri_start: tri_start,
            tri_count: tri_count,
            plane_normal: normal.map { |v| v.round(6) },
            centroid_mm: centroid_mm,
            polygon_mm: polygon_mm,
            holes_mm: holes_mm,
            world_points_mm: polygon_mm,
            area_mm2: area_mm2
          }
        end

        pickable_edges = extract_crease_edges(
          vertices_mm,
          edge_to_tris,
          tri_region,
          tri_normals,
          part_id: part_id,
          part_name: part_name,
          prefix_ids: prefix_ids
        )
        [reordered_tris, pickable_faces, pickable_edges]
      end

      def extract_cluster_boundary_loops(vertices_mm, triangles, members, normal)
        edge_set = {}
        members.each do |t_idx|
          a, b, c = triangles[t_idx]
          [[a, b], [b, c], [c, a]].each do |u, v|
            edge_set[[u, v]] = true
          end
        end

        directed_edges = []
        edge_set.each_key do |u, v|
          directed_edges << [u, v] unless edge_set[[v, u]]
        end

        if directed_edges.empty?
          fallback = members.flat_map { |t_idx| triangles[t_idx] }.uniq.map { |vi| vertices_mm[vi] }
          return [fallback, []]
        end

        outgoing = Hash.new { |h, k| h[k] = [] }
        edge_used = {}
        directed_edges.each_with_index do |(u, v), idx|
          outgoing[u] << [v, idx]
          edge_used[idx] = false
        end

        loops = []
        directed_edges.each_with_index do |(start_u, _v), seed_idx|
          next if edge_used[seed_idx]

          ordered_idx = []
          cur_u = start_u
          guard = directed_edges.length + 2
          while guard.positive?
            guard -= 1
            nxt_entry = (outgoing[cur_u] || []).find { |_v, e_idx| !edge_used[e_idx] }
            break unless nxt_entry

            nxt_v, e_idx = nxt_entry
            edge_used[e_idx] = true
            ordered_idx << cur_u
            cur_u = nxt_v
            break if cur_u == start_u
          end
          next if ordered_idx.length < 3

          simplified = simplify_collinear_loop(ordered_idx.map { |vi| vertices_mm[vi] }, normal)
          next if simplified.length < 3

          _cent, area = SolidExporter.polygon_centroid_and_area(simplified)
          loops << [area.to_f, simplified]
        end

        if loops.empty?
          fallback = members.flat_map { |t_idx| triangles[t_idx] }.uniq.map { |vi| vertices_mm[vi] }
          return [fallback, []]
        end

        sorted = loops.sort_by { |area, _pts| -area }
        outer_poly = sorted[0][1]
        holes = sorted[1..].map { |_area, pts| pts }
        [outer_poly, holes]
      end

      def simplify_collinear_loop(pts, _normal)
        return pts if pts.length <= 3

        kept = []
        n = pts.length
        pts.each_index do |i|
          prev_pt = pts[(i - 1) % n]
          curr_pt = pts[i]
          next_pt = pts[(i + 1) % n]
          d1 = unit_diff(curr_pt, prev_pt)
          d2 = unit_diff(next_pt, curr_pt)
          dot = d1[0] * d2[0] + d1[1] * d2[1] + d1[2] * d2[2]
          kept << curr_pt if dot < 0.9999
        end
        kept.length >= 3 ? kept : pts
      end

      def extract_crease_edges(vertices_mm, edge_to_tris, tri_region, tri_normals,
                               part_id: 'part-1', part_name: 'Model STL', prefix_ids: false)
        grouped = Hash.new { |h, k| h[k] = [] }

        edge_to_tris.each do |(u, v), tri_pair|
          next unless tri_pair.length == 2

          r0 = tri_region[tri_pair[0]]
          r1 = tri_region[tri_pair[1]]
          next if r0 == r1

          n0 = tri_normals[tri_pair[0]]
          n1 = tri_normals[tri_pair[1]]
          dot = n0[0] * n1[0] + n0[1] * n1[1] + n0[2] * n1[2]
          next if dot > CREASE_DOT

          pair_key = r0 < r1 ? [r0, r1] : [r1, r0]
          grouped[pair_key] << [u, v]
        end

        edges = []
        grouped.each_value do |seg_pairs|
          merge_collinear_vertex_chains(vertices_mm, seg_pairs).each do |p0, p1|
            len = Math.sqrt((p1[0] - p0[0])**2 + (p1[1] - p0[1])**2 + (p1[2] - p0[2])**2)
            next if len < 0.05

            pid = "stl-edge-#{edges.length + 1}"
            edge_id = prefix_ids ? "#{part_id}-#{pid}" : pid
            mid = [
              ((p0[0] + p1[0]) * 0.5).round(3),
              ((p0[1] + p1[1]) * 0.5).round(3),
              ((p0[2] + p1[2]) * 0.5).round(3)
            ]
            edges << {
              id: edge_id,
              part_id: part_id,
              part_name: part_name,
              entity_type: 'Edge',
              entity_pid: pid,
              label: SolidExporter.format_edge_label(p0, p1),
              segment_mm: [p0, p1],
              world_points_mm: [p0, p1],
              midpoint_mm: mid,
              length_mm: len.round(2)
            }
          end
        end
        edges
      end

      def merge_collinear_vertex_chains(vertices_mm, seg_pairs)
        adj = Hash.new { |h, k| h[k] = [] }
        edge_lookup = {}
        seg_pairs.each do |u, v|
          adj[u] << v
          adj[v] << u
          edge_lookup[[u, v]] = true
          edge_lookup[[v, u]] = true
        end

        visited = {}
        chains = []
        endpoints = adj.keys.select { |v| adj[v].length == 1 }
        starts = endpoints + adj.keys

        starts.each do |start_v|
          adj[start_v].each do |nxt_v|
            ek = start_v < nxt_v ? [start_v, nxt_v] : [nxt_v, start_v]
            next if visited[ek]

            visited[ek] = true
            first_v = start_v
            cur_prev = start_v
            cur_v = nxt_v
            dir = unit_diff(vertices_mm[cur_v], vertices_mm[cur_prev])

            loop do
              candidates = adj[cur_v].reject do |cand|
                cand == cur_prev || visited[cur_v < cand ? [cur_v, cand] : [cand, cur_v]]
              end
              col = candidates.find do |cand|
                d2 = unit_diff(vertices_mm[cand], vertices_mm[cur_v])
                (dir[0] * d2[0] + dir[1] * d2[1] + dir[2] * d2[2]) > 0.9999
              end
              break unless col

              visited[cur_v < col ? [cur_v, col] : [col, cur_v]] = true
              cur_prev = cur_v
              cur_v = col
              break if cur_v == first_v
            end

            chains << [vertices_mm[first_v], vertices_mm[cur_v]]
          end
        end
        chains
      end

      def triangle_unit_normal(p0, p1, p2)
        ux = p1[0] - p0[0]
        uy = p1[1] - p0[1]
        uz = p1[2] - p0[2]
        vx = p2[0] - p0[0]
        vy = p2[1] - p0[1]
        vz = p2[2] - p0[2]
        SolidExporter.normalize_vector([
          uy * vz - uz * vy,
          uz * vx - ux * vz,
          ux * vy - uy * vx
        ])
      end

      def unit_diff(p1, p0)
        SolidExporter.normalize_vector([p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]])
      end
    end
  end
end
