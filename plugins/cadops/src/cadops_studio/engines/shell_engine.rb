# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'
require_relative '../core/geometry_writer'
require_relative 'boolean_engine'

module Bima
  module CadOps
    module Engines
      module ShellEngine
        OPEN_FACES = %w[top bottom front back left right none].freeze unless const_defined?(:OPEN_FACES, false)

        module_function

        def clamp_wall_thickness(wall_in, min_dim_in)
          w = Float(wall_in)
          min_d = Float(min_dim_in)
          return [w, false] if min_d <= 1e-6

          max_safe = min_d * 0.45
          w > max_safe ? [max_safe, true] : [w, false]
        end

        def compute_vertex_miter_normals(faces)
          vert_faces = Hash.new { |h, k| h[k] = [] }
          faces.each do |face|
            next unless face.valid?

            face.vertices.each { |v| vert_faces[v] << face }
          end

          out = {}
          vert_faces.each do |vert, inc|
            nx = 0.0; ny = 0.0; nz = 0.0
            normals = []
            inc.each do |f|
              n = f.normal.normalize
              area = f.respond_to?(:area) ? [f.area.to_f, 1e-6].max : 1.0
              nx += n.x * area; ny += n.y * area; nz += n.z * area
              normals << n
            end
            avg = Geom::Vector3d.new(nx, ny, nz)
            avg = avg.length > 1e-8 ? avg.normalize : normals.first
            min_dot = normals.map { |n| avg.dot(n) }.min || 1.0
            scale = 1.0 / [[min_dot, 0.35].max, 1.0].min
            out[vert] = Geom::Vector3d.new(avg.x * scale, avg.y * scale, avg.z * scale)
          end
          out
        end

        def apply!(model, target_ctx, thickness_mm: 5.0, open_face: 'top',
                   component_mode: 'reject', manage_operation: true)
          t_mm = Float(thickness_mm)
          op_face = open_face.to_s.strip.downcase
          raise ArgumentError, 'Wall thickness must be greater than 0 mm.' unless t_mm.positive?
          raise ArgumentError, "Unknown open_face: #{open_face.inspect}." unless OPEN_FACES.include?(op_face)
          raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
          raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

          if target_ctx.shared_definition && component_mode.to_s == 'reject'
            raise ArgumentError, "Shared component (#{target_ctx.instance_count} copies): choose Unique or Shared."
          end

          wall_in_req = t_mm / MM_PER_INCH
          min_dim_in = target_ctx.min_thickness_mm.to_f / MM_PER_INCH
          wall_in, clamped = clamp_wall_thickness(wall_in_req, min_dim_in)
          warnings = []
          if clamped
            warnings << "Wall thickness clamped to #{(wall_in * MM_PER_INCH).round(2)} mm to avoid wall collapse."
          end

          target = target_ctx.entity
          made_unique = false
          face_count = 0
          manifold = false

          TransactionGuard.run(model, "#{NAME}: Shell", manage_operation: manage_operation) do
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

            work_tr, work_inv = compute_shell_transforms(target, target_tr, target_ctx, wall_in)
            scale_factor = work_tr.to_a[0].abs
            wall_scaled = wall_in * scale_factor

            sandbox = model.entities.add_group
            sandbox.name = '__CadOps_Shell_Sandbox__' if sandbox.respond_to?(:name=)
            begin
              a_tr = work_tr * target_tr
              outer_grp = BooleanEngine.bake_into_group!(sandbox, target.definition, a_tr)
              BooleanEngine.heal_sandbox_solid!(outer_grp)
              raise ArgumentError, 'Shell requires a closed 3D solid.' unless BooleanEngine.solid?(outer_grp)

              outer_faces = outer_grp.definition.entities.grep(Sketchup::Face).select(&:valid?)
              open_set = select_opening_faces(outer_faces, op_face)
              if op_face != 'none' && open_set.empty?
                warnings << "No #{op_face} face matched; created closed hollow shell."
                op_face = 'none'
              end

              inner_grp = build_inner_cavity_group!(sandbox, outer_faces, open_set, wall_scaled)
              BooleanEngine.heal_sandbox_solid!(inner_grp)
              raise ArgumentError, 'Shell inner core could not form a solid.' unless BooleanEngine.solid?(inner_grp)

              if op_face != 'none' && inner_grp.respond_to?(:subtract)
                result_grp = inner_grp.subtract(outer_grp)
                raise ArgumentError, 'Shell subtraction produced no geometry.' unless BooleanEngine.has_faces?(result_grp)
              else
                # Closed hollow shell: add reversed inner faces inside outer group
                inner_specs = inner_grp.definition.entities.grep(Sketchup::Face).select(&:valid?).map do |face|
                  outer_pts = face.outer_loop.vertices.map(&:position).reverse
                  hole_pts = (face.loops - [face.outer_loop]).map { |lp| lp.vertices.map(&:position).reverse }
                  { outer: outer_pts, holes: hole_pts, material: face.material, back_material: face.back_material, normal: face.normal.reverse }
                end
                created = GeometryWriter.write_faces(outer_grp.definition.entities, inner_specs)
                created.each_with_index do |f, i|
                  f.reverse! if f.valid? && inner_specs[i] && f.normal.dot(inner_specs[i][:normal]) < 0.0
                end
                result_grp = outer_grp
              end

              BooleanEngine.replace_target_geometry!(target, target_tr, work_inv, result_grp, dom_mat)
            ensure
              sandbox.erase! if sandbox && sandbox.respond_to?(:valid?) && sandbox.valid?
            end

            face_count = target.definition.entities.grep(Sketchup::Face).count(&:valid?)
            manifold = target.definition.respond_to?(:manifold?) ? !!target.definition.manifold? : face_count > 4

            MetadataManager.record_operation!(
              target,
              'shell',
              {
                'thickness_mm' => (wall_in * MM_PER_INCH).round(2),
                'open_face' => op_face,
                'made_unique' => made_unique
              }
            )
          end

          {
            'ok' => true,
            'thickness_mm' => (wall_in * MM_PER_INCH).round(2),
            'open_face' => op_face,
            'face_count' => face_count,
            'manifold' => manifold,
            'warnings' => warnings,
            'target_name' => target_ctx.name,
            'made_unique' => made_unique
          }
        end

        def compute_shell_transforms(target, target_tr, target_ctx, wall_in)
          bb = Geom::BoundingBox.new
          BooleanEngine.add_transformed_bounds(bb, target.definition.bounds, target_tr)
          pivot = bb.valid? ? bb.center : Geom::Point3d.new(0, 0, 0)
          shift_tr = Geom::Transformation.translation(Geom::Vector3d.new(-pivot.x, -pivot.y, -pivot.z))
          micro = wall_in < 0.1 || target_ctx.min_thickness_mm.to_f < 50.0
          scale_factor = micro ? AUTO_SCALE_FACTOR : 1.0
          work_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), scale_factor) * shift_tr
          [work_tr, work_tr.inverse]
        end

        def select_opening_faces(faces, open_face)
          axis_dir = case open_face
                     when 'top' then Geom::Vector3d.new(0, 0, 1)
                     when 'bottom' then Geom::Vector3d.new(0, 0, -1)
                     when 'front' then Geom::Vector3d.new(0, -1, 0)
                     when 'back' then Geom::Vector3d.new(0, 1, 0)
                     when 'left' then Geom::Vector3d.new(-1, 0, 0)
                     when 'right' then Geom::Vector3d.new(1, 0, 0)
                     else return {}
                     end

          matched = {}
          faces.each do |face|
            matched[face] = true if face.normal.normalize.dot(axis_dir) >= 0.85
          end
          matched
        end

        def build_inner_cavity_group!(sandbox, outer_faces, open_set, wall_scaled)
          vert_map = {}
          outer_faces.each do |face|
            face.vertices.each do |v|
              next if vert_map.key?(v)

              vert_map[v] = compute_inner_vertex_position(v, open_set, wall_scaled)
            end
          end

          specs = outer_faces.map do |face|
            outer_pts = face.outer_loop.vertices.map { |v| vert_map[v] || v.position }
            hole_pts = (face.loops - [face.outer_loop]).map do |lp|
              lp.vertices.map { |v| vert_map[v] || v.position }
            end
            {
              outer: outer_pts,
              holes: hole_pts,
              material: face.material,
              back_material: face.back_material,
              normal: face.normal.normalize
            }
          end

          grp = BooleanEngine.build_group_from_face_specs!(sandbox, specs)
          grp
        end

        def compute_inner_vertex_position(vertex, open_set, wall_scaled)
          pos = vertex.position
          inc_faces = vertex.faces.select(&:valid?)
          return pos if inc_faces.empty?

          closed_faces = inc_faces.reject { |f| open_set[f] }
          open_faces = inc_faces.select { |f| open_set[f] }

          # Collect distinct normal clusters with signed offset (-wall for closed, +0.5*wall for open)
          constraints = []
          closed_faces.each do |f|
            n = f.normal.normalize
            add_unique_plane_constraint(constraints, n, -wall_scaled, f.respond_to?(:area) ? f.area.to_f : 1.0)
          end
          open_faces.each do |f|
            n = f.normal.normalize
            add_unique_plane_constraint(constraints, n, wall_scaled * 0.5, f.respond_to?(:area) ? f.area.to_f : 1.0)
          end

          disp = solve_least_squares_offset(constraints)
          Geom::Point3d.new(pos.x + disp.x, pos.y + disp.y, pos.z + disp.z)
        end

        def add_unique_plane_constraint(list, n, d, area)
          existing = list.find { |item| item[:n].dot(n) > 0.995 }
          if existing
            existing[:weight] += [area, 1e-6].max
            existing[:d] = d if d > existing[:d] # ensure opening punch-out wins on slight bevel seams
          else
            list << { n: n, d: d, weight: [area, 1e-6].max }
          end
        end

        def solve_least_squares_offset(constraints)
          return Geom::Vector3d.new(0, 0, 0) if constraints.empty?

          if constraints.length == 1
            c = constraints.first
            return Geom::Vector3d.new(c[:n].x * c[:d], c[:n].y * c[:d], c[:n].z * c[:d])
          end

          # Weighted normal equations: (N^T W N) x = N^T W d (+ tiny ridge regularization for rank<3)
          m = Array.new(3) { [0.0, 0.0, 0.0] }
          rhs = [0.0, 0.0, 0.0]

          constraints.each do |c|
            nx = c[:n].x; ny = c[:n].y; nz = c[:n].z
            w = 1.0
            d = c[:d]
            arr = [nx, ny, nz]
            3.times do |i|
              rhs[i] += w * arr[i] * d
              3.times { |j| m[i][j] += w * arr[i] * arr[j] }
            end
          end

          3.times { |i| m[i][i] += 1e-5 }
          sol = solve_3x3(m, rhs)
          return sol if sol

          avg_n = constraints.reduce(Geom::Vector3d.new(0, 0, 0)) do |acc, c|
            acc + Geom::Vector3d.new(c[:n].x * c[:d], c[:n].y * c[:d], c[:n].z * c[:d])
          end
          Geom::Vector3d.new(avg_n.x / constraints.length, avg_n.y / constraints.length, avg_n.z / constraints.length)
        end

        def solve_3x3(m, b)
          a00, a01, a02 = m[0]
          a10, a11, a12 = m[1]
          a20, a21, a22 = m[2]
          b0, b1, b2 = b

          det = (a00 * ((a11 * a22) - (a12 * a21))) -
                (a01 * ((a10 * a22) - (a12 * a20))) +
                (a02 * ((a10 * a21) - (a11 * a20)))
          return nil if det.abs < 1e-8

          dx = (b0 * ((a11 * a22) - (a12 * a21))) -
               (a01 * ((b1 * a22) - (a12 * b2))) +
               (a02 * ((b1 * a21) - (a11 * b2)))
          dy = (a00 * ((b1 * a22) - (a12 * b2))) -
               (b0 * ((a10 * a22) - (a12 * a20))) +
               (a02 * ((a10 * b2) - (b1 * a20)))
          dz = (a00 * ((a11 * b2) - (b1 * a21))) -
               (a01 * ((a10 * b2) - (b1 * a20))) +
               (b0 * ((a10 * a21) - (a11 * a20)))

          Geom::Vector3d.new(dx / det, dy / det, dz / det)
        end
      end
    end
  end
end
