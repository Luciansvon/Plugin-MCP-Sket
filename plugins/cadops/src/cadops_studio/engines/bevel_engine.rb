# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'
require_relative 'bevel_profiles'

module Bima
  module CadOps
    module Engines
      module BevelEngine
        TOL = 1e-4 unless const_defined?(:TOL, false)
        MIN_DIHEDRAL_RAD = 1.0 * Math::PI / 180.0 unless const_defined?(:MIN_DIHEDRAL_RAD, false)
        OBJECT_SHARP_RAD = 10.0 * Math::PI / 180.0 unless const_defined?(:OBJECT_SHARP_RAD, false)

        class << self
          def bevelable_edge?(edge, min_angle: MIN_DIHEDRAL_RAD)
            return false unless edge.is_a?(Sketchup::Edge) && edge.valid?
            return false unless edge.faces.length == 2

            f1, f2 = edge.faces
            return false unless f1.valid? && f2.valid?

            angle = f1.normal.angle_between(f2.normal)
            angle > min_angle && angle < (Math::PI - 0.005)
          end

          def in_face_vector(edge, face)
            v_dir = edge.end.position - edge.start.position
            loop_dir = edge.reversed_in?(face) ? v_dir.reverse : v_dir
            vec = face.normal * loop_dir
            vec.length > 1e-6 ? vec.normalize : nil
          end

          def sharp_edges_in_entities(entities, min_angle: OBJECT_SHARP_RAD)
            return [] unless entities

            entities.grep(Sketchup::Edge).select do |edge|
              bevelable_edge?(edge, min_angle: min_angle) && !edge.soft?
            end
          end

          def trace_edge_loop(seed_edge)
            return [] unless bevelable_edge?(seed_edge)

            visited = { seed_edge => true }
            result = [seed_edge]

            [seed_edge.start, seed_edge.end].each do |start_vertex|
              current_edge = seed_edge
              current_vertex = start_vertex

              loop do
                next_edge = pick_loop_continuation(current_edge, current_vertex, visited)
                break unless next_edge

                visited[next_edge] = true
                result << next_edge
                current_vertex = next_edge.other_vertex(current_vertex)
                current_edge = next_edge
              end
            end

            result
          end

          def edges_for_face(face)
            return [] unless face.is_a?(Sketchup::Face) && face.valid?

            face.outer_loop.edges.select { |edge| bevelable_edge?(edge) }
          end

          def orient_edge_faces(edges, preferred_face = nil)
            orientations = {}
            edge_set = edges.each_with_object({}) { |e, h| h[e] = true }

            edges.each do |seed|
              next if orientations.key?(seed)

              f_a, f_b = seed.faces
              if preferred_face && (f_a == preferred_face || f_b == preferred_face)
                f1 = preferred_face
                f2 = f1 == f_a ? f_b : f_a
              elsif f_a.normal.z >= f_b.normal.z
                f1 = f_a
                f2 = f_b
              else
                f1 = f_b
                f2 = f_a
              end

              orientations[seed] = [f1, f2]
              queue = [seed]

              until queue.empty?
                cur = queue.shift
                cur_f1, cur_f2 = orientations[cur]

                cur.vertices.each do |vert|
                  vert.edges.each do |nbr|
                    next unless edge_set[nbr] && !orientations.key?(nbr)

                    nf_a, nf_b = nbr.faces
                    if nf_a == cur_f1 || nf_b == cur_f1
                      nf1 = cur_f1
                      nf2 = nf1 == nf_a ? nf_b : nf_a
                    elsif nf_a == cur_f2 || nf_b == cur_f2
                      nf2 = cur_f2
                      nf1 = nf2 == nf_a ? nf_b : nf_a
                    elsif nf_a.normal.dot(cur_f1.normal) >= nf_b.normal.dot(cur_f1.normal)
                      nf1 = nf_a
                      nf2 = nf_b
                    else
                      nf1 = nf_b
                      nf2 = nf_a
                    end

                    orientations[nbr] = [nf1, nf2]
                    queue << nbr
                  end
                end
              end
            end

            orientations
          end

          def compute_plan(edges, params, preferred_face: nil)
            valid_edges = Array(edges).select { |e| bevelable_edge?(e) }.uniq
            return empty_plan if valid_edges.empty?

            profile_id = (params[:profile_id] || 'fillet').to_s
            invert_flag = !!params[:invert]
            corner_mode = (params[:corner_mode] || 'round').to_s
            link_offsets = params.fetch(:link_offsets, true)

            profile_pts = BevelProfiles.points_for(
              profile_id,
              segments: params[:segments] || 6,
              flip: !!params[:flip],
              invert: invert_flag
            )

            orientations = orient_edge_faces(valid_edges, preferred_face)
            edge_set = valid_edges.each_with_object({}) { |e, h| h[e] = true }

            req_w = params[:offset_w].to_f
            req_h = link_offsets ? req_w : params[:offset_h].to_f
            return empty_plan if req_w <= TOL || req_h <= TOL

            edge_frames = {}
            over_offset_edges = []
            warnings = []

            valid_edges.each do |edge|
              f1, f2 = orientations[edge]
              d1 = in_face_vector(edge, f1)
              d2 = in_face_vector(edge, f2)
              next unless d1 && d2

              exp_n = f1.normal + f2.normal
              exp_n = exp_n.length > 1e-5 ? exp_n.normalize : (d1 + d2).normalize

              edge_frames[edge] = {
                edge: edge,
                v_start: edge.start,
                v_end: edge.end,
                f1: f1,
                f2: f2,
                d1: d1,
                d2: d2,
                off1: req_w,
                off2: req_h,
                expected_normal: exp_n,
                sections: {},
                corner_anchors: {}
              }

              max_off = [req_w, req_h].max
              over_offset_edges << edge if max_off > edge_length_f(edge) * 0.48
            end

            valid_edges = edge_frames.keys
            return empty_plan if valid_edges.empty?

            vertex_edges = Hash.new { |h, k| h[k] = [] }
            valid_edges.each do |e|
              vertex_edges[e.start] << e
              vertex_edges[e.end] << e
            end

            safe_w, safe_h = compute_safe_offset_limits(edge_frames, edge_set, vertex_edges)
            eff_w = [req_w, safe_w].min
            eff_h = [req_h, safe_h].min
            if link_offsets
              eff_both = [eff_w, eff_h].min
              eff_w = eff_both
              eff_h = eff_both
            end

            clamped = (eff_w + 1e-6 < req_w) || (eff_h + 1e-6 < req_h)
            if clamped
              edge_frames.each_value do |fr|
                fr[:off1] = eff_w
                fr[:off2] = eff_h
              end
              clamped_mm = ([eff_w, eff_h].min * MM_PER_INCH).round(2)
              warnings << "Auto-clamped to #{clamped_mm} mm to prevent corner overlap."
            elsif !over_offset_edges.empty?
              warnings << "#{over_offset_edges.length} edge(s) exceed safe 48% length."
            end

            corner_faces = []
            vertex_face_pt = {}
            end_cap_polylines = {}
            plan_opts = { profile_id: profile_id, invert: invert_flag }

            vertex_edges.each do |vertex, inc_edges|
              case inc_edges.length
              when 1
                solve_open_end(vertex, inc_edges.first, edge_frames, profile_pts, vertex_face_pt, end_cap_polylines)
              when 2
                solve_two_edge_corner(vertex, inc_edges[0], inc_edges[1], edge_frames, profile_pts, vertex_face_pt)
              else
                solve_multi_edge_corner(
                  vertex, inc_edges, edge_frames, profile_pts,
                  corner_mode, vertex_face_pt, corner_faces, plan_opts
                )
              end
            end

            strip_quads = build_strip_quads(valid_edges, edge_frames, profile_pts)
            face_updates = build_face_updates(valid_edges, edge_set, edge_frames, vertex_edges, vertex_face_pt, end_cap_polylines)

            {
              edges: valid_edges,
              profile_id: profile_id,
              invert: invert_flag,
              corner_mode: corner_mode,
              profile_pts: profile_pts,
              strip_quads: strip_quads,
              corner_faces: corner_faces,
              face_updates: face_updates,
              over_offset_edges: over_offset_edges,
              warnings: warnings,
              sample_section: first_sample_section(valid_edges, edge_frames)
            }
          end

          def apply!(model, target_entities, edges, params, target_instance: nil, preferred_face: nil,
                     component_mode: 'reject', manage_operation: true, bounds_mm: nil, dominant_material: nil)
            raise ArgumentError, 'No bevelable edges selected.' if edges.nil? || edges.empty?

            if target_instance
              raise ArgumentError, 'Target is locked.' if target_instance.respond_to?(:locked?) && target_instance.locked?
              if target_instance.is_a?(Sketchup::ComponentInstance) &&
                 target_instance.definition.instances.length > 1 &&
                 component_mode.to_s == 'reject'
                raise ArgumentError, 'Shared component: choose Unique or Shared before applying.'
              end
            end

            faces_created = 0
            edges_beveled = 0
            warnings = []
            made_unique = false

            TransactionGuard.run(model, "#{NAME}: Bevel", manage_operation: manage_operation) do
              if target_instance && bounds_mm
                MetadataManager.lock_raw_stock!(
                  target_instance,
                  bounds_mm: bounds_mm,
                  dominant_material: dominant_material
                )
              end

              if target_instance &&
                 ((target_instance.is_a?(Sketchup::ComponentInstance) && component_mode.to_s == 'unique' && target_instance.definition.instances.length > 1) ||
                  (target_instance.is_a?(Sketchup::Group) && target_instance.definition.instances.length > 1))
                sig_list = edges.map { |e| [e.start.position.to_a, e.end.position.to_a] }
                target_instance.make_unique
                target_entities = target_instance.definition.entities
                edges = remap_edges(target_entities, sig_list)
                made_unique = true
              end

              entities = target_entities || model.active_entities
              off_w = params[:offset_w].to_f
              off_h = params.fetch(:link_offsets, true) ? off_w : params[:offset_h].to_f
              micro_scale = !target_instance.nil? &&
                            (([off_w, off_h].min < 0.08) || edges.any? { |e| e.valid? && edge_length_f(e) < 0.15 })
              scale_factor = micro_scale ? AUTO_SCALE_FACTOR : 1.0

              scaled_up = false
              plan = nil
              face_roles = {}
              diag_edges = []
              soften_flag = params[:soften] != false
              begin
                if scale_factor > 1.0
                  up_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), scale_factor)
                  raw_ents = entities.select { |e| e.valid? && (e.is_a?(Sketchup::Face) || e.is_a?(Sketchup::Edge)) }
                  entities.transform_entities(up_tr, raw_ents) unless raw_ents.empty?
                  scaled_up = true
                end

                scaled_params = params.merge(
                  offset_w: off_w * scale_factor,
                  offset_h: off_h * scale_factor
                )
                plan = compute_plan(edges, scaled_params, preferred_face: preferred_face)
                raise ArgumentError, 'No valid bevelable edges found.' if plan[:edges].empty?

                edges_beveled = plan[:edges].length
                warnings = plan[:warnings]
                faces_created, face_roles, diag_edges = commit_plan_to_entities!(entities, plan)
              ensure
                if scaled_up
                  down_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), 1.0 / scale_factor)
                  raw_ents = entities.select { |e| e.valid? && (e.is_a?(Sketchup::Face) || e.is_a?(Sketchup::Edge)) }
                  entities.transform_entities(down_tr, raw_ents) unless raw_ents.empty?
                end
              end

              apply_bevel_softening!(face_roles, diag_edges, plan, soften: soften_flag) if plan

              if target_instance
                target_instance.definition.invalidate_bounds if target_instance.definition.respond_to?(:invalidate_bounds)
                MetadataManager.record_operation!(
                  target_instance,
                  'bevel',
                  {
                    'profile' => params[:profile_id],
                    'width_mm' => (off_w * MM_PER_INCH).round(2),
                    'height_mm' => (off_h * MM_PER_INCH).round(2),
                    'edges' => edges_beveled,
                    'made_unique' => made_unique
                  }
                )
              end
            end

            {
              'ok' => true,
              'edges_beveled' => edges_beveled,
              'faces_created' => faces_created,
              'made_unique' => made_unique,
              'warnings' => warnings
            }
          end

          private

          def commit_plan_to_entities!(entities, plan)
            to_erase = []
            plan[:face_updates].each { |fu| to_erase << fu[:face] if fu[:face].valid? }
            plan[:edges].each { |e| to_erase << e if e.valid? }
            entities.erase_entities(to_erase.uniq) unless to_erase.empty?

            faces_created = 0
            face_roles = {}
            plan[:face_updates].each do |fu|
              outer = clean_loop_points(fu[:outer_points])
              next if outer.length < 3

              face = safe_add_face(entities, outer)
              next unless face

              faces_created += 1
              face.reverse! if face.normal.dot(fu[:normal]) < 0.0
              face.material = fu[:material] if fu[:material]
              face.back_material = fu[:back_material] if fu[:back_material]
              face.layer = fu[:layer] if fu[:layer] && face.respond_to?(:layer=)
              face_roles[face] = { kind: :original }

              fu[:inner_loops].each do |hole_pts|
                clean_hole = clean_loop_points(hole_pts)
                next if clean_hole.length < 3

                hole_face = safe_add_face(entities, clean_hole)
                hole_face.erase! if hole_face && hole_face.valid?
              end
            end

            diag_edges = []
            plan[:strip_quads].each do |sq|
              created_faces, diags = add_quad_or_tris(
                entities, sq[:points], sq[:expected_normal], sq[:material], sq[:back_material], sq[:layer]
              )
              faces_created += created_faces.length
              diag_edges.concat(diags)
              created_faces.each do |cf_face|
                face_roles[cf_face] = { kind: :strip, edge_idx: sq[:edge_idx] }
              end
            end

            plan[:corner_faces].each do |cf|
              pts = clean_loop_points(cf[:points])
              next if pts.length < 3 || degenerate_triangle?(pts)

              face = safe_add_face(entities, pts)
              next unless face

              faces_created += 1
              face.reverse! if face.normal.dot(cf[:expected_normal]) < 0.0
              face.material = cf[:material] if cf[:material]
              face.back_material = cf[:back_material] if cf[:back_material]
              face.layer = cf[:layer] if cf[:layer] && face.respond_to?(:layer=)
              face_roles[face] = { kind: :corner }
            end

            stray_leftovers = entities.grep(Sketchup::Edge).select { |e| e.valid? && e.faces.empty? }
            entities.erase_entities(stray_leftovers) unless stray_leftovers.empty?

            [faces_created, face_roles, diag_edges]
          end

          def apply_bevel_softening!(face_roles, diag_edges, plan, soften:)
            diag_edges.uniq.each do |edge|
              next unless edge&.valid?

              edge.soft = true
              edge.smooth = true
            end
            return unless soften

            profile_id = plan[:profile_id].to_s
            corner_mode = plan[:corner_mode].to_s
            smooth_profile = %w[fillet cove ogee bead].include?(profile_id)
            round_corner = corner_mode == 'round'

            bevel_edges = []
            face_roles.each do |face, role|
              next unless face.valid? && role[:kind] != :original

              bevel_edges.concat(face.edges)
            end
            bevel_edges.uniq!

            pair_max_ang = {}
            bevel_edges.each do |edge|
              next unless edge.valid?

              adj = edge.faces.select(&:valid?)
              next unless adj.length == 2

              ra = face_roles[adj[0]] || { kind: :original }
              rb = face_roles[adj[1]] || { kind: :original }
              next unless ra[:kind] == :strip && rb[:kind] == :strip && ra[:edge_idx] != rb[:edge_idx]

              ang = dihedral_deg(adj[0], adj[1])
              pair_key = [ra[:edge_idx], rb[:edge_idx]].sort
              prev = pair_max_ang[pair_key] || 0.0
              pair_max_ang[pair_key] = ang if ang > prev
            end

            bevel_edges.each do |edge|
              next unless edge.valid?

              adj = edge.faces.select(&:valid?)
              next unless adj.length == 2

              f_a, f_b = adj
              ra = face_roles[f_a] || { kind: :original }
              rb = face_roles[f_b] || { kind: :original }
              ang_deg = dihedral_deg(f_a, f_b)

              if ra[:kind] == :strip && rb[:kind] == :strip && ra[:edge_idx] == rb[:edge_idx]
                if (smooth_profile && ang_deg <= 65.0) || (!smooth_profile && ang_deg <= 20.0)
                  edge.soft = true
                  edge.smooth = true
                end
              elsif (ra[:kind] == :corner || rb[:kind] == :corner) && ra[:kind] != :original && rb[:kind] != :original
                if (smooth_profile && round_corner && ang_deg <= 65.0) || ang_deg <= 25.0
                  edge.soft = true
                  edge.smooth = true
                end
              elsif ra[:kind] == :strip && rb[:kind] == :strip && ra[:edge_idx] != rb[:edge_idx]
                pair_key = [ra[:edge_idx], rb[:edge_idx]].sort
                if (pair_max_ang[pair_key] || ang_deg) <= 35.0
                  edge.soft = true
                  edge.smooth = true
                end
              elsif ra[:kind] == :original || rb[:kind] == :original
                if smooth_profile && ang_deg <= 35.0
                  edge.soft = true
                  edge.smooth = false
                end
              end
            end
          end

          def dihedral_deg(face_a, face_b)
            dot = [[face_a.normal.dot(face_b.normal), -1.0].max, 1.0].min
            Math.acos(dot) * 180.0 / Math::PI
          end

          def degenerate_triangle?(pts)
            return false unless pts.length == 3

            cross = (pts[1] - pts[0]) * (pts[2] - pts[0])
            cross.length < 1e-10
          end

          def compute_safe_offset_limits(edge_frames, edge_set, vertex_edges)
            safe_w = Float::INFINITY
            safe_h = Float::INFINITY

            edge_frames.each do |edge, fr|
              elen = edge_length_f(edge)
              if vertex_edges[edge.start].length >= 2 && vertex_edges[edge.end].length >= 2
                lim = elen * 0.46
                safe_w = lim if lim < safe_w
                safe_h = lim if lim < safe_h
              end

              [[fr[:f1], fr[:d1], :w], [fr[:f2], fr[:d2], :h]].each do |face, d_in, which|
                [edge.start, edge.end].each do |v|
                  v.edges.each do |adj|
                    next if adj == edge || !face.edges.include?(adj)

                    vec = adj.other_vertex(v).position - v.position
                    next unless vec.length > 1e-6

                    proj = vec.normalize.dot(d_in)
                    next unless proj > 0.05

                    span = edge_length_f(adj) * proj
                    other_v = adj.other_vertex(v)
                    opp_beveled = other_v.edges.any? { |oe| oe != adj && edge_set[oe] && face.edges.include?(oe) }
                    lim = span * (opp_beveled ? 0.46 : 0.90)
                    if which == :w
                      safe_w = lim if lim < safe_w
                    else
                      safe_h = lim if lim < safe_h
                    end
                  end
                end
              end
            end

            [safe_w, safe_h]
          end

          def pick_loop_continuation(edge, vertex, visited)
            candidates = vertex.edges.select { |e| !visited[e] && bevelable_edge?(e) }
            return nil if candidates.empty?

            edge_faces = edge.faces
            edge_dir = (vertex.position - edge.other_vertex(vertex).position).normalize
            shared = candidates.select { |c| !(c.faces & edge_faces).empty? }
            pool = shared.empty? ? candidates : shared

            pool.max_by do |cand|
              cand_dir = (cand.other_vertex(vertex).position - vertex.position).normalize
              edge_dir.dot(cand_dir)
            end
          end

          def empty_plan
            {
              edges: [], profile_id: 'fillet', invert: false, corner_mode: 'round',
              profile_pts: [], strip_quads: [], corner_faces: [],
              face_updates: [], over_offset_edges: [], warnings: [], sample_section: nil
            }
          end

          def solve_open_end(vertex, edge, edge_frames, profile_pts, vertex_face_pt, end_cap_polylines)
            frame = edge_frames[edge]
            pos = vertex.position
            f1 = frame[:f1]
            f2 = frame[:f2]

            u_vec = open_end_offset_vector(vertex, edge, f1, frame[:d1], frame[:off1])
            v_vec = open_end_offset_vector(vertex, edge, f2, frame[:d2], frame[:off2])

            section = profile_pts.map { |a, b| offset_point(pos, u_vec, a, v_vec, b) }
            frame[:sections][vertex] = section

            vertex_face_pt[[vertex, f1]] = section.first
            vertex_face_pt[[vertex, f2]] = section.last

            vertex.faces.each do |cap_face|
              next if cap_face == f1 || cap_face == f2

              end_cap_polylines[[vertex, cap_face]] = {
                section: section, p_f1: section.first, p_f2: section.last, f1: f1, f2: f2
              }
            end
          end

          def open_end_offset_vector(vertex, edge, face, d_in, offset)
            pos = vertex.position
            adj = vertex.edges.find { |e| e != edge && face.edges.include?(e) }
            if adj
              dir = adj.other_vertex(vertex).position - pos
              if dir.length > 1e-6
                dir.normalize!
                proj = dir.dot(d_in)
                return scale_vec(dir, offset / proj) if proj > 0.05
              end
            end
            scale_vec(d_in, offset)
          end

          def solve_two_edge_corner(vertex, e_a, e_b, edge_frames, profile_pts, vertex_face_pt)
            fa = edge_frames[e_a]
            fb = edge_frames[e_b]
            shared_faces = e_a.faces & e_b.faces

            if shared_faces.empty?
              solve_open_end(vertex, e_a, edge_frames, profile_pts, vertex_face_pt, {})
              solve_open_end(vertex, e_b, edge_frames, profile_pts, vertex_face_pt, {})
              return
            end

            f_shared = shared_faces.first
            pos = vertex.position

            off_a_shared, d_a_shared = face_offset_for(fa, f_shared)
            off_b_shared, d_b_shared = face_offset_for(fb, f_shared)
            m_shared = intersect_offset_lines(pos, e_a, d_a_shared, off_a_shared, e_b, d_b_shared, off_b_shared)

            f_other_a = fa[:f1] == f_shared ? fa[:f2] : fa[:f1]
            f_other_b = fb[:f1] == f_shared ? fb[:f2] : fb[:f1]
            off_a_other, d_a_other = face_offset_for(fa, f_other_a)
            off_b_other, d_b_other = face_offset_for(fb, f_other_b)

            m_other =
              if f_other_a == f_other_b
                intersect_offset_lines(pos, e_a, d_a_other, off_a_other, e_b, d_b_other, off_b_other)
              else
                miter_edge = (f_other_a.edges & f_other_b.edges).find { |e| e.vertices.include?(vertex) }
                if miter_edge
                  p_a = intersect_offset_with_edge(pos, e_a, d_a_other, off_a_other, miter_edge)
                  p_b = intersect_offset_with_edge(pos, e_b, d_b_other, off_b_other, miter_edge)
                  if p_a && p_b
                    Geom::Point3d.linear_combination(0.5, p_a, 0.5, p_b)
                  else
                    p_a || p_b || intersect_offset_lines(pos, e_a, d_a_other, off_a_other, e_b, d_b_other, off_b_other)
                  end
                else
                  intersect_offset_lines(pos, e_a, d_a_other, off_a_other, e_b, d_b_other, off_b_other)
                end
              end

            [e_a, e_b].each do |edge|
              fr = edge_frames[edge]
              u_pt = fr[:f1] == f_shared ? m_shared : m_other
              v_pt = fr[:f2] == f_shared ? m_shared : m_other
              u_vec = u_pt - pos
              v_vec = v_pt - pos
              fr[:sections][vertex] = profile_pts.map { |a, b| offset_point(pos, u_vec, a, v_vec, b) }
            end

            vertex_face_pt[[vertex, f_shared]] = m_shared
            vertex_face_pt[[vertex, f_other_a]] = m_other
            vertex_face_pt[[vertex, f_other_b]] = m_other
          end

          def solve_multi_edge_corner(vertex, inc_edges, edge_frames, profile_pts, corner_mode, vertex_face_pt, corner_faces, plan_opts = {})
            ordered_sectors = order_edges_around_vertex(vertex, inc_edges)
            if ordered_sectors.nil?
              inc_edges.each { |e| solve_open_end(vertex, e, edge_frames, profile_pts, vertex_face_pt, {}) }
              return
            end

            pos = vertex.position
            k = ordered_sectors.length
            sector_points = []
            edge_sector_pts = Hash.new { |h, key| h[key] = {} }

            ordered_sectors.each do |sector|
              e_left = sector[:edge_a]
              e_right = sector[:edge_b]
              face = sector[:face]

              if face
                off_l, d_l = face_offset_for(edge_frames[e_left], face)
                off_r, d_r = face_offset_for(edge_frames[e_right], face)
                c_pt = intersect_offset_lines(pos, e_left, d_l, off_l, e_right, d_r, off_r)
                edge_sector_pts[e_left][face] = c_pt
                edge_sector_pts[e_right][face] = c_pt
                vertex_face_pt[[vertex, face]] = c_pt
                sector_points << c_pt
              else
                fr_l = edge_frames[e_left]
                f_l = sector[:face_a]
                off_l, d_l = face_offset_for(fr_l, f_l)
                c_l = pos + open_end_offset_vector(vertex, e_left, f_l, d_l, off_l)
                edge_sector_pts[e_left][f_l] = c_l
                vertex_face_pt[[vertex, f_l]] = c_l
                sector_points << c_l
              end
            end

            curves = []
            m_steps = [profile_pts.length - 1, 1].max
            inc_edges.each do |edge|
              fr = edge_frames[edge]
              c1 = edge_sector_pts[edge][fr[:f1]] || (pos + scale_vec(fr[:d1], fr[:off1]))
              c2 = edge_sector_pts[edge][fr[:f2]] || (pos + scale_vec(fr[:d2], fr[:off2]))
              e_vec = edge.other_vertex(vertex).position - pos
              if e_vec.length > 1e-6
                e_dir = e_vec.normalize
                s1 = (c1 - pos).dot(e_dir)
                s2 = (c2 - pos).dot(e_dir)
                u_perp = (c1 - pos) - scale_vec(e_dir, s1)
                v_perp = (c2 - pos) - scale_vec(e_dir, s2)
                sec = profile_pts.each_with_index.map do |(a, b), idx|
                  t_i = idx.to_f / m_steps
                  s_i = (s1 * (1.0 - t_i)) + (s2 * t_i)
                  Geom::Point3d.new(
                    pos.x + (e_dir.x * s_i) + (u_perp.x * a) + (v_perp.x * b),
                    pos.y + (e_dir.y * s_i) + (u_perp.y * a) + (v_perp.y * b),
                    pos.z + (e_dir.z * s_i) + (u_perp.z * a) + (v_perp.z * b)
                  )
                end
                anchor_s = 0.5 * (s1 + s2)
                fr[:corner_anchors][vertex] = { dir: e_dir, anchor: pos + scale_vec(e_dir, anchor_s) }
              else
                u_vec = c1 - pos
                v_vec = c2 - pos
                sec = profile_pts.map { |a, b| offset_point(pos, u_vec, a, v_vec, b) }
              end
              fr[:sections][vertex] = sec
              curves << { edge: edge, c1: c1, c2: c2, section: sec, frame: fr }
            end

            avg_n = Geom::Vector3d.new(0, 0, 0)
            curves.each { |c| avg_n += c[:frame][:expected_normal] }
            corner_normal = avg_n.length > 1e-5 ? avg_n.normalize : Geom::Vector3d.new(0, 0, 1)

            rep_frame = curves.first[:frame]
            mat = rep_frame[:f1].material
            bmat = rep_frame[:f1].back_material
            layer = rep_frame[:f1].layer

            if profile_pts.length == 2
              ordered_pts = order_polygon_ccw(sector_points.uniq { |p| point_key(p) }, corner_normal)
              if ordered_pts.length >= 3
                corner_faces << {
                  points: ordered_pts, expected_normal: corner_normal,
                  material: mat, back_material: bmat, layer: layer, soft_edges: []
                }
              end
              return
            end

            if k == 3 && corner_mode.to_s == 'round'
              build_spherical_tri_corner(
                vertex, ordered_sectors, vertex_face_pt, edge_frames, profile_pts,
                corner_normal, mat, bmat, layer, corner_faces, plan_opts
              )
            else
              build_fan_corner(curves, corner_normal, mat, bmat, layer, corner_faces)
            end
          end

          def build_spherical_tri_corner(vertex, ordered_sectors, vertex_face_pt, edge_frames, profile_pts,
                                         corner_normal, mat, bmat, layer, corner_faces, plan_opts = {})
            m = profile_pts.length - 1
            e0 = ordered_sectors[0][:edge_a]
            e1 = ordered_sectors[1][:edge_a]
            e2 = ordered_sectors[2][:edge_a]
            f01 = ordered_sectors[0][:face]
            f12 = ordered_sectors[1][:face]
            f20 = ordered_sectors[2][:face]
            unless f01 && f12 && f20
              return build_fan_corner(
                [e0, e1, e2].map { |e| { section: edge_frames[e][:sections][vertex] || edge_frames[e][:sections].values.last, frame: edge_frames[e] } },
                corner_normal, mat, bmat, layer, corner_faces
              )
            end

            c0 = vertex_face_pt[[vertex, f20]]
            c1 = vertex_face_pt[[vertex, f01]]
            c2 = vertex_face_pt[[vertex, f12]]

            s0 = orient_section_from_to(edge_frames[e0][:sections][vertex], edge_frames[e0], f20, f01, c0, c1)
            s1 = orient_section_from_to(edge_frames[e1][:sections][vertex], edge_frames[e1], f01, f12, c1, c2)
            s2 = orient_section_from_to(edge_frames[e2][:sections][vertex], edge_frames[e2], f12, f20, c2, c0)
            return unless s0 && s1 && s2

            c0 ||= s0.first
            c1 ||= s1.first
            c2 ||= s2.first

            use_sphere = plan_opts[:profile_id].to_s == 'fillet' && !plan_opts[:invert]
            center_o = nil
            radii = nil
            if use_sphere
              a0 = edge_frames[e0][:corner_anchors][vertex]
              a1 = edge_frames[e1][:corner_anchors][vertex]
              a2 = edge_frames[e2][:corner_anchors][vertex]
              if a0 && a1 && a2
                center_o = solve_three_planes(a0[:dir], a0[:anchor], a1[:dir], a1[:anchor], a2[:dir], a2[:anchor])
                if center_o
                  r0 = point_distance(c0, center_o)
                  r1 = point_distance(c1, center_o)
                  r2 = point_distance(c2, center_o)
                  radii = [r0, r1, r2] if r0 > TOL && r1 > TOL && r2 > TOL
                end
              end
            end

            grid = Array.new(m + 1) { [] }
            (0..m).each do |i|
              (0..(m - i)).each do |j|
                if j == 0
                  grid[i][j] = s0[i]
                elsif i == 0
                  grid[i][j] = s2[m - j]
                elsif i + j == m
                  grid[i][j] = s1[j]
                else
                  coons_pt = triangular_coons_point(s0, s1, s2, c0, c1, c2, i, j, m)
                  if radii
                    u = i / m.to_f
                    v = j / m.to_f
                    w = (m - i - j) / m.to_f
                    r_target = (w * radii[0]) + (u * radii[1]) + (v * radii[2])
                    vec = coons_pt - center_o
                    grid[i][j] = vec.length > 1e-6 ? (center_o + scale_vec(vec.normalize, r_target)) : coons_pt
                  else
                    grid[i][j] = coons_pt
                  end
                end
              end
            end

            flip_winding = ((c1 - c0) * (c2 - c0)).dot(corner_normal) < 0.0

            (0...m).each do |i|
              (0...(m - i)).each do |j|
                p00 = grid[i][j]
                p10 = grid[i + 1][j]
                p01 = grid[i][j + 1]
                tri1_raw = flip_winding ? [p00, p01, p10] : [p00, p10, p01]
                tri1 = clean_loop_points(tri1_raw)
                if tri1.length == 3 && !degenerate_triangle?(tri1)
                  tri1_n = (tri1[1] - tri1[0]) * (tri1[2] - tri1[0])
                  exp_tri1_n = tri1_n.length > 1e-10 ? tri1_n.normalize : corner_normal
                  corner_faces << {
                    points: tri1, expected_normal: exp_tri1_n,
                    material: mat, back_material: bmat, layer: layer,
                    soft_edges: [[p00, p10], [p10, p01], [p01, p00]]
                  }
                end
                next unless i + j + 1 < m

                p11 = grid[i + 1][j + 1]
                tri2_raw = flip_winding ? [p10, p01, p11] : [p10, p11, p01]
                tri2 = clean_loop_points(tri2_raw)
                if tri2.length == 3 && !degenerate_triangle?(tri2)
                  tri2_n = (tri2[1] - tri2[0]) * (tri2[2] - tri2[0])
                  exp_tri2_n = tri2_n.length > 1e-10 ? tri2_n.normalize : corner_normal
                  corner_faces << {
                    points: tri2, expected_normal: exp_tri2_n,
                    material: mat, back_material: bmat, layer: layer,
                    soft_edges: [[p10, p11], [p11, p01], [p01, p10]]
                  }
                end
              end
            end
          end

          def triangular_coons_point(s0, s1, s2, c0, c1, c2, i, j, m)
            k = m - i - j
            u = i / m.to_f
            v = j / m.to_f
            w = k / m.to_f

            l_i = Geom::Point3d.linear_combination(k / (j + k).to_f, s0[i], j / (j + k).to_f, s1[m - i])
            l_j = Geom::Point3d.linear_combination(k / (i + k).to_f, s2[m - j], i / (i + k).to_f, s1[j])
            l_k = Geom::Point3d.linear_combination(i / (i + j).to_f, s0[i + j], j / (i + j).to_f, s2[m - (i + j)])

            tx = (w * c0.x) + (u * c1.x) + (v * c2.x)
            ty = (w * c0.y) + (u * c1.y) + (v * c2.y)
            tz = (w * c0.z) + (u * c1.z) + (v * c2.z)

            Geom::Point3d.new(
              0.5 * (l_i.x + l_j.x + l_k.x - tx),
              0.5 * (l_i.y + l_j.y + l_k.y - ty),
              0.5 * (l_i.z + l_j.z + l_k.z - tz)
            )
          end

          def solve_three_planes(n0, p0, n1, p1, n2, p2)
            a00 = n0.x.to_f; a01 = n0.y.to_f; a02 = n0.z.to_f; b0 = (n0.x * p0.x) + (n0.y * p0.y) + (n0.z * p0.z)
            a10 = n1.x.to_f; a11 = n1.y.to_f; a12 = n1.z.to_f; b1 = (n1.x * p1.x) + (n1.y * p1.y) + (n1.z * p1.z)
            a20 = n2.x.to_f; a21 = n2.y.to_f; a22 = n2.z.to_f; b2 = (n2.x * p2.x) + (n2.y * p2.y) + (n2.z * p2.z)

            det = (a00 * ((a11 * a22) - (a12 * a21))) -
                  (a01 * ((a10 * a22) - (a12 * a20))) +
                  (a02 * ((a10 * a21) - (a11 * a20)))
            return nil if det.abs < 1e-5

            dx = (b0 * ((a11 * a22) - (a12 * a21))) -
                 (a01 * ((b1 * a22) - (a12 * b2))) +
                 (a02 * ((b1 * a21) - (a11 * b2)))
            dy = (a00 * ((b1 * a22) - (a12 * b2))) -
                 (b0 * ((a10 * a22) - (a12 * a20))) +
                 (a02 * ((a10 * b2) - (b1 * a20)))
            dz = (a00 * ((a11 * b2) - (b1 * a21))) -
                 (a01 * ((a10 * b2) - (b1 * a20))) +
                 (b0 * ((a10 * a21) - (a11 * a20)))

            Geom::Point3d.new(dx / det, dy / det, dz / det)
          end

          def build_fan_corner(curves, corner_normal, mat, bmat, layer, corner_faces)
            mids = curves.map do |c|
              sec = c[:section]
              sec[sec.length / 2]
            end
            apex = Geom::Point3d.new(
              mids.sum(&:x) / mids.length.to_f,
              mids.sum(&:y) / mids.length.to_f,
              mids.sum(&:z) / mids.length.to_f
            )

            curves.each do |c|
              sec = c[:section]
              (0...(sec.length - 1)).each do |idx|
                p0 = sec[idx]
                p1 = sec[idx + 1]
                next if point_distance(p0, p1) < TOL || point_distance(p0, apex) < TOL || point_distance(p1, apex) < TOL

                tri = clean_loop_points([p0, p1, apex])
                next if tri.length < 3 || degenerate_triangle?(tri)

                corner_faces << {
                  points: tri, expected_normal: corner_normal,
                  material: mat, back_material: bmat, layer: layer,
                  soft_edges: [[p0, apex], [p1, apex]]
                }
              end
            end
          end

          def orient_section_from_to(section, frame, from_face, to_face, start_pt = nil, end_pt = nil)
            return nil unless section && frame

            if start_pt && end_pt
              d_fwd = point_distance(section.first, start_pt) + point_distance(section.last, end_pt)
              d_rev = point_distance(section.last, start_pt) + point_distance(section.first, end_pt)
              return d_rev < d_fwd ? section.reverse : section
            end

            if frame[:f1] == from_face && frame[:f2] == to_face
              section
            elsif frame[:f2] == from_face && frame[:f1] == to_face
              section.reverse
            else
              section
            end
          end

          def order_edges_around_vertex(vertex, inc_edges)
            inc_set = inc_edges.each_with_object({}) { |e, h| h[e] = true }
            start_edge = inc_edges.first
            cur_edge = start_edge
            cur_face = start_edge.faces.first
            sectors = []

            32.times do
              walk_edge = cur_edge
              walk_face = cur_face
              direct_face = walk_face
              found_edge = nil
              steps = 0

              loop do
                steps += 1
                break if steps > 24

                other_edge = walk_face.edges.find { |e| e != walk_edge && e.vertices.include?(vertex) }
                break unless other_edge

                if inc_set[other_edge]
                  found_edge = other_edge
                  break
                end

                direct_face = nil
                next_face = other_edge.faces.find { |f| f != walk_face }
                break unless next_face

                walk_edge = other_edge
                walk_face = next_face
              end

              return nil unless found_edge

              sectors << {
                edge_a: cur_edge, edge_b: found_edge,
                face: direct_face, face_a: cur_face, face_b: walk_face
              }
              break if found_edge == start_edge

              cur_edge = found_edge
              cur_face = found_edge.faces.find { |f| f != walk_face }
              return nil unless cur_face
            end

            sectors.length == inc_edges.length ? sectors : nil
          end

          def build_strip_quads(valid_edges, edge_frames, profile_pts)
            quads = []
            m = profile_pts.length - 1

            valid_edges.each_with_index do |edge, edge_idx|
              fr = edge_frames[edge]
              sec_s = fr[:sections][fr[:v_start]]
              sec_e = fr[:sections][fr[:v_end]]
              next unless sec_s && sec_e

              mat = fr[:f1].material || fr[:f2].material
              bmat = fr[:f1].back_material || fr[:f2].back_material
              layer = fr[:f1].layer

              chord_n = (sec_e.first - sec_s.first) * (sec_s.last - sec_s.first)
              sign = chord_n.dot(fr[:expected_normal]) >= 0.0 ? 1.0 : -1.0

              (0...m).each do |i|
                seg_n = (sec_e[i] - sec_s[i]) * (sec_s[i + 1] - sec_s[i])
                exp_n = seg_n.length > 1e-7 ? scale_vec(seg_n.normalize, sign) : fr[:expected_normal]
                quads << {
                  edge_idx: edge_idx,
                  points: [sec_s[i], sec_e[i], sec_e[i + 1], sec_s[i + 1]],
                  expected_normal: exp_n,
                  material: mat, back_material: bmat, layer: layer,
                  soft_edge_a: i > 0, soft_edge_b: (i + 1) < m
                }
              end
            end
            quads
          end

          def build_face_updates(valid_edges, edge_set, edge_frames, vertex_edges, vertex_face_pt, end_cap_polylines)
            affected_faces = []
            valid_edges.each do |e|
              affected_faces.concat(e.faces)
              e.vertices.each { |v| affected_faces.concat(v.faces) }
            end
            affected_faces.uniq!

            affected_faces.filter_map do |face|
              next unless face.valid?

              outer_pts = remap_face_loop(face, face.outer_loop, edge_set, edge_frames, vertex_edges, vertex_face_pt, end_cap_polylines)
              inner_loops = (face.loops - [face.outer_loop]).map do |loop_obj|
                remap_face_loop(face, loop_obj, edge_set, edge_frames, vertex_edges, vertex_face_pt, end_cap_polylines)
              end

              {
                face: face, normal: face.normal.clone, material: face.material,
                back_material: face.back_material, layer: face.layer,
                outer_points: outer_pts, inner_loops: inner_loops
              }
            end
          end

          def remap_face_loop(face, loop_obj, edge_set, _edge_frames, vertex_edges, vertex_face_pt, end_cap_polylines)
            edgeuses = loop_obj.edgeuses
            pts = []

            edgeuses.each_with_index do |eu, idx|
              prev_eu = edgeuses[(idx - 1) % edgeuses.length]
              v = eu.edge.reversed_in?(face) ? eu.edge.end : eu.edge.start

              e_prev = prev_eu.edge
              e_curr = eu.edge
              if edge_set[e_prev] || edge_set[e_curr]
                pts << (vertex_face_pt[[v, face]] || v.position)
              elsif end_cap_polylines.key?([v, face])
                cap = end_cap_polylines[[v, face]]
                if e_prev.faces.include?(cap[:f1]) && e_curr.faces.include?(cap[:f2])
                  pts.concat(cap[:section])
                elsif e_prev.faces.include?(cap[:f2]) && e_curr.faces.include?(cap[:f1])
                  pts.concat(cap[:section].reverse)
                else
                  p_prev_other = e_prev.other_vertex(v).position
                  pts.concat(point_distance(p_prev_other, cap[:p_f1]) <= point_distance(p_prev_other, cap[:p_f2]) ? cap[:section] : cap[:section].reverse)
                end
              elsif vertex_edges[v].length >= 2 && vertex_face_pt.key?([v, face])
                pts << vertex_face_pt[[v, face]]
              else
                pts << v.position
              end
            end

            clean_loop_points(pts)
          end

          def face_offset_for(frame, face)
            frame[:f1] == face ? [frame[:off1], frame[:d1]] : [frame[:off2], frame[:d2]]
          end

          def intersect_offset_lines(origin, e_a, d_a, off_a, e_b, d_b, off_b)
            p_a = origin + scale_vec(d_a, off_a)
            p_b = origin + scale_vec(d_b, off_b)
            pt = Geom.intersect_line_line([p_a, e_a.line[1]], [p_b, e_b.line[1]])
            return pt if pt && point_distance(pt, origin) < ([off_a, off_b].max * 12.0 + 10.0)

            avg = scale_vec(d_a, off_a) + scale_vec(d_b, off_b)
            origin + scale_vec(avg, 0.5)
          end

          def intersect_offset_with_edge(origin, edge, d_in, offset, target_edge)
            p_off = origin + scale_vec(d_in, offset)
            Geom.intersect_line_line([p_off, edge.line[1]], target_edge.line)
          end

          def point_distance(p1, p2)
            p1.distance(p2).to_f
          end

          def edge_length_f(edge)
            edge.length.to_f
          end

          def scale_vec(vec, scalar)
            Geom::Vector3d.new(vec.x * scalar, vec.y * scalar, vec.z * scalar)
          end

          def offset_point(origin, u_vec, a, v_vec, b)
            Geom::Point3d.new(
              origin.x + (u_vec.x * a) + (v_vec.x * b),
              origin.y + (u_vec.y * a) + (v_vec.y * b),
              origin.z + (u_vec.z * a) + (v_vec.z * b)
            )
          end

          def clean_loop_points(pts)
            cleaned = []
            pts.each do |pt|
              next unless pt.is_a?(Geom::Point3d)
              next if !cleaned.empty? && point_distance(cleaned.last, pt) < TOL

              cleaned << pt
            end
            cleaned.pop if cleaned.length > 1 && point_distance(cleaned.first, cleaned.last) < TOL
            cleaned
          end

          def safe_add_face(entities, pts)
            return nil if pts.length < 3

            entities.add_face(pts)
          rescue StandardError
            nil
          end

          def add_quad_or_tris(entities, pts, expected_normal, mat, bmat, layer)
            p0, p1, p2, p3 = pts
            n = (p1 - p0) * (p2 - p0)
            is_planar = n.length > 1e-7 ? ((p3 - p0).dot(n.normalize).abs < 1e-4) : false

            created_faces = []
            diag_edges = []

            if is_planar
              clean = clean_loop_points(pts)
              if clean.length >= 3 && !degenerate_triangle?(clean)
                face = safe_add_face(entities, clean)
                if face
                  face.reverse! if face.normal.dot(expected_normal) < 0.0
                  face.material = mat if mat
                  face.back_material = bmat if bmat
                  face.layer = layer if layer && face.respond_to?(:layer=)
                  created_faces << face
                end
              end
            else
              [[p0, p1, p2], [p0, p2, p3]].each do |tri|
                clean = clean_loop_points(tri)
                next if clean.length < 3 || degenerate_triangle?(clean)

                face = safe_add_face(entities, clean)
                next unless face

                face.reverse! if face.normal.dot(expected_normal) < 0.0
                face.material = mat if mat
                face.back_material = bmat if bmat
                face.layer = layer if layer && face.respond_to?(:layer=)
                created_faces << face
              end
              diag = find_edge_in_faces(created_faces, p0, p2)
              diag_edges << diag if diag
            end

            [created_faces, diag_edges]
          end

          def find_edge_in_faces(faces, p1, p2)
            return nil unless p1 && p2 && point_distance(p1, p2) >= TOL

            faces.each do |face|
              next unless face.valid?

              edge = face.edges.find do |e|
                next false unless e.valid?

                s = e.start.position
                t = e.end.position
                (point_distance(s, p1) < TOL && point_distance(t, p2) < TOL) ||
                  (point_distance(s, p2) < TOL && point_distance(t, p1) < TOL)
              end
              return edge if edge
            end
            nil
          end

          def order_polygon_ccw(pts, normal)
            return pts if pts.length < 3

            center = Geom::Point3d.new(
              pts.sum(&:x) / pts.length.to_f,
              pts.sum(&:y) / pts.length.to_f,
              pts.sum(&:z) / pts.length.to_f
            )
            u = pts.first - center
            return pts if u.length < 1e-6

            u.normalize!
            v = (normal * u).normalize
            pts.sort_by do |p|
              rel = p - center
              Math.atan2(rel.dot(v), rel.dot(u))
            end
          end

          def point_key(pt)
            [(pt.x * 1000).round, (pt.y * 1000).round, (pt.z * 1000).round]
          end

          def remap_edges(entities, sig_list)
            all_edges = entities.grep(Sketchup::Edge)
            sig_list.filter_map do |p1_arr, p2_arr|
              p1 = Geom::Point3d.new(p1_arr)
              p2 = Geom::Point3d.new(p2_arr)
              all_edges.find do |e|
                s = e.start.position
                t = e.end.position
                (point_distance(s, p1) < TOL && point_distance(t, p2) < TOL) ||
                  (point_distance(s, p2) < TOL && point_distance(t, p1) < TOL)
              end
            end
          end

          def first_sample_section(valid_edges, edge_frames)
            first_edge = valid_edges.first
            return nil unless first_edge

            fr = edge_frames[first_edge]
            sec_s = fr[:sections][fr[:v_start]]
            sec_e = fr[:sections][fr[:v_end]]
            return nil unless sec_s && sec_e

            sec_s.zip(sec_e).map { |a, b| Geom::Point3d.linear_combination(0.5, a, 0.5, b) }
          end
        end
      end
    end
  end
end
