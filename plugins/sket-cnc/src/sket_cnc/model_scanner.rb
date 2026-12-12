# frozen_string_literal: true

module BimaPlugin_sket_cnc
  module ModelScanner
    MM_PER_INCH = 25.4 unless const_defined?(:MM_PER_INCH, false)
    PREVIEW_GROUP_NAME = 'SketCNC_Pratinjau_Jalur' unless const_defined?(:PREVIEW_GROUP_NAME, false)

    module_function

    def scan(model, scope: 'auto')
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      candidates = collect_candidates(model, scope)
      parts = []
      candidates.each_with_index do |entry, idx|
        entity, parent_tr = entry
        part = extract_part(entity, idx + 1, parent_tr)
        parts << part if part
      end

      {
        'model_title' => model_label(model),
        'scope' => scope,
        'part_count' => parts.length,
        'parts' => parts
      }
    end

    def model_label(model)
      title = model.title.to_s.strip
      return title unless title.empty?

      path = model.respond_to?(:path) ? model.path.to_s.strip : ''
      return File.basename(path, '.*') unless path.empty?

      'Model Aktif'
    end

    def collect_candidates(model, scope)
      sel = model.respond_to?(:selection) ? model.selection.to_a : []
      raw = if scope == 'selection' || (scope == 'auto' && !sel.empty?)
              sel
            else
              model.active_entities.to_a
            end

      parts = []
      raw.each do |ent|
        next unless component_or_group?(ent)
        next if ent.respond_to?(:name) && ent.name == PREVIEW_GROUP_NAME

        nested = nested_leaf_parts(ent, nil)
        if nested.empty?
          parts << [ent, nil]
        else
          parts.concat(nested)
        end
      end
      parts
    end

    # Kembalikan pasangan [leaf, parent_world_tr] agar skala/rotasi induk tidak hilang.
    def nested_leaf_parts(container, parent_tr)
      ents = definition_entities(container)
      return [] unless ents

      has_faces = ents.any? { |e| e.is_a?(Sketchup::Face) }
      return [] if has_faces

      world_tr = compose(parent_tr, transformation_of(container))
      leaves = []
      ents.each do |child|
        next unless component_or_group?(child)
        next if child.respond_to?(:name) && child.name == PREVIEW_GROUP_NAME

        sub = nested_leaf_parts(child, world_tr)
        if sub.empty?
          leaves << [child, world_tr]
        else
          leaves.concat(sub)
        end
      end
      leaves
    end

    def component_or_group?(ent)
      ent.is_a?(Sketchup::Group) || ent.is_a?(Sketchup::ComponentInstance)
    end

    def definition_entities(ent)
      return ent.definition.entities if ent.respond_to?(:definition) && ent.definition
      return ent.entities if ent.respond_to?(:entities)

      nil
    end

    def transformation_of(entity)
      entity.respond_to?(:transformation) ? entity.transformation : nil
    end

    def compose(parent, local)
      return local if parent.nil?
      return parent if local.nil?

      parent * local
    end

    # Terapkan matriks 4x4 lengkap; pembagian oleh t[15] menangani skala homogen.
    def transform_point(matrix, point)
      x, y, z = point.first(3).map { |value| Float(value) }
      w = matrix[3] * x + matrix[7] * y + matrix[11] * z + matrix[15]
      w = 1.0 if w.abs < 1e-12
      transformed = [
        (matrix[0] * x + matrix[4] * y + matrix[8] * z + matrix[12]) / w,
        (matrix[1] * x + matrix[5] * y + matrix[9] * z + matrix[13]) / w,
        (matrix[2] * x + matrix[6] * y + matrix[10] * z + matrix[14]) / w
      ].map { |value| value * MM_PER_INCH }
      raise ArgumentError, 'Koordinat papan harus bernilai finite.' unless transformed.all?(&:finite?)

      transformed
    rescue ArgumentError, TypeError
      raise ArgumentError, 'Koordinat papan harus bernilai finite.'
    end

    # Normal bidang memakai inverse transpose agar tetap tegak lurus setelah
    # rotasi dan skala nonuniform pada grup atau komponen induk.
    def transform_normal(matrix, normal)
      values = matrix.first(16).map { |value| Float(value) }
      nx, ny, nz = normal.first(3).map { |value| Float(value) }
      raise ArgumentError, 'Orientasi bidang harus bernilai finite.' unless (values + [nx, ny, nz]).all?(&:finite?)

      a, b, c = values[0], values[4], values[8]
      d, e, f = values[1], values[5], values[9]
      g, h, i = values[2], values[6], values[10]

      c00 = e * i - f * h
      c01 = f * g - d * i
      c02 = d * h - e * g
      c10 = c * h - b * i
      c11 = a * i - c * g
      c12 = b * g - a * h
      c20 = b * f - c * e
      c21 = c * d - a * f
      c22 = a * e - b * d
      determinant = a * c00 + b * c01 + c * c02
      raise ArgumentError, 'Transformasi papan tidak dapat membalik normal bidang.' unless determinant.finite? && determinant.abs > 1e-12

      transformed = [
        (c00 * nx + c01 * ny + c02 * nz) / determinant,
        (c10 * nx + c11 * ny + c12 * nz) / determinant,
        (c20 * nx + c21 * ny + c22 * nz) / determinant
      ]
      magnitude = Math.sqrt(transformed.sum { |value| value * value })
      raise ArgumentError, 'Orientasi bidang harus bernilai finite.' unless magnitude.finite? && magnitude > 1e-12

      transformed.map { |value| value / magnitude }
    rescue ArgumentError, TypeError
      raise ArgumentError, 'Orientasi bidang harus bernilai finite.'
    end

    def extract_part(entity, index, parent_tr = nil)
      ents = definition_entities(entity)
      return nil unless ents

      faces = ents.grep(Sketchup::Face)
      return nil if faces.empty?

      world = compose(parent_tr, transformation_of(entity))
      matrix = world.respond_to?(:to_a) ? world.to_a : nil
      return nil unless matrix.is_a?(Array) && matrix.length >= 16

      pts_mm = []
      faces.each do |face|
        face.vertices.each do |v|
          pts_mm << transform_point(matrix, v.position.to_a)
        end
      end
      return nil if pts_mm.empty?

      mins = [0, 1, 2].map { |ax| pts_mm.map { |p| p[ax] }.min }
      maxs = [0, 1, 2].map { |ax| pts_mm.map { |p| p[ax] }.max }
      dims = [maxs[0] - mins[0], maxs[1] - mins[1], maxs[2] - mins[2]]
      return nil if dims.any? { |d| d <= 0.1 }

      # Axis paling tipis adalah ketebalan (lokal Z untuk CNC).
      thick_axis = (0..2).min_by { |ax| dims[ax] }
      u_axis = (thick_axis + 1) % 3
      v_axis = (thick_axis + 2) % 3
      thickness_mm = dims[thick_axis].round(3)
      width_mm = dims[u_axis].round(2)
      height_mm = dims[v_axis].round(2)

      top_val = maxs[thick_axis]
      bot_val = mins[thick_axis]

      proj = lambda do |pt3|
        p = transform_point(matrix, pt3)
        [p[0] - mins[0], p[1] - mins[1], p[2] - mins[2]]
      end
      proj2 = lambda do |pt3|
        p = proj.call(pt3)
        [p[u_axis].round(4), p[v_axis].round(4)]
      end

      world_normals = {}
      faces.each { |face| world_normals[face.object_id] = transform_normal(matrix, face.normal.to_a) }

      # Dinding vertikal (|nz| <= 0.05) bukan flat dan bukan bidang 3D.
      flat_faces = []
      sloped_faces = []
      faces.each do |face|
        nz = world_normals.fetch(face.object_id)[thick_axis].abs
        if nz >= 0.92
          flat_faces << face
        elsif nz > 0.05
          sloped_faces << face
        end
      end

      # Lantai di antara atas/bawah menandakan kantong buta, bukan lubang tembus.
      intermediate = []
      flat_faces.each do |face|
        z = transform_point(matrix, face.vertices.first.position.to_a)[thick_axis]
        depth_from_top = top_val - z
        depth_from_bottom = z - bot_val
        next unless depth_from_top > 0.2 && depth_from_bottom > 0.2

        ring = face.outer_loop.vertices.map { |v| proj2.call(v.position.to_a) }
        next if polygon_area(ring).abs < 2.0

        side = world_normals.fetch(face.object_id)[thick_axis] >= 0 ? 'top' : 'bottom'
        depth = side == 'top' ? depth_from_top : depth_from_bottom
        intermediate << { ring: ring, side: side, depth: depth.round(3) }
      end

      outline = nil
      through_holes = []
      pockets = []
      drills = []
      surface_triangles = []
      primary_side = 'top'

      boundary_faces = flat_faces.select do |face|
        z = transform_point(matrix, face.vertices.first.position.to_a)[thick_axis]
        (z - top_val).abs < 0.25 || (z - bot_val).abs < 0.25
      end
      primary_face = boundary_faces.max_by do |face|
        polygon_area(face.outer_loop.vertices.map { |v| proj2.call(v.position.to_a) }).abs
      end
      if primary_face
        primary_side = world_normals.fetch(primary_face.object_id)[thick_axis] >= 0 ? 'top' : 'bottom'
        outline = primary_face.outer_loop.vertices.map { |v| proj2.call(v.position.to_a) }
        primary_face.loops.each do |lp|
          next if lp.outer?

          ring = lp.vertices.map { |v| proj2.call(v.position.to_a) }
          next if intermediate.any? { |floor| same_footprint?(ring, floor[:ring]) }

          if (circ = circle_fit(ring)) && circ[:radius] * 2.0 <= 25.0
            drills << {
              'center' => circ[:center],
              'diameter_mm' => (circ[:radius] * 2.0).round(3),
              'depth_mm' => thickness_mm,
              'side' => primary_side
            }
          else
            through_holes << ring
          end
        end
      end

      outline ||= [[0.0, 0.0], [width_mm, 0.0], [width_mm, height_mm], [0.0, height_mm]]

      intermediate.each do |floor|
        if (circ = circle_fit(floor[:ring])) && circ[:radius] * 2.0 <= 25.0
          drills << {
            'center' => circ[:center],
            'diameter_mm' => (circ[:radius] * 2.0).round(3),
            'depth_mm' => floor[:depth],
            'side' => floor[:side]
          }
        else
          pockets << {
            'points' => floor[:ring],
            'depth_mm' => floor[:depth],
            'side' => floor[:side],
            'kind' => 'pocket'
          }
        end
      end

      # Hanya bidang miring yang dipetakan untuk Phase 4; dinding vertikal dilewati.
      if sloped_faces.length >= 2 && entity.respond_to?(:definition)
        faces.each do |face|
          next unless face.respond_to?(:mesh)

          pm = face.mesh(0)
          pm.polygons.each do |poly|
            next unless poly.length >= 3

            tri = poly[0, 3].map do |pt_idx|
              pt = pm.point_at(pt_idx.abs).to_a
              p = proj.call(pt)
              [p[u_axis].round(3), p[v_axis].round(3), (p[thick_axis] - thickness_mm).round(3)]
            end
            surface_triangles << tri
            break if surface_triangles.length >= 4000
          end
          break if surface_triangles.length >= 4000
        end
      end

      part_name = resolve_name(entity, index)
      grain = resolve_grain(entity)

      {
        'id' => "part_#{index}",
        'name' => part_name,
        'qty' => 1,
        'thickness_mm' => thickness_mm,
        'width_mm' => width_mm,
        'height_mm' => height_mm,
        'grain' => grain,
        'side' => primary_side,
        'outline' => outline,
        'through_holes' => through_holes,
        'pockets' => pockets,
        'drills' => drills,
        'v_carve_contours' => [],
        'surface_triangles' => surface_triangles,
        'has_3d_surface' => !surface_triangles.empty?
      }
    end

    def resolve_name(entity, index)
      n = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
      return n unless n.empty?

      if entity.respond_to?(:definition) && entity.definition
        dn = entity.definition.name.to_s.strip
        return dn unless dn.empty?
      end
      "Papan_#{index}"
    end

    def resolve_grain(entity)
      return 'none' unless entity.respond_to?(:get_attribute)

      val = entity.get_attribute('bima_bom', 'grain') || entity.get_attribute('sket_cnc', 'grain')
      %w[x y none].include?(val.to_s) ? val.to_s : 'none'
    end

    def ring_bounds(ring)
      xs = ring.map { |p| p[0].to_f }
      ys = ring.map { |p| p[1].to_f }
      [xs.min || 0.0, xs.max || 0.0, ys.min || 0.0, ys.max || 0.0]
    end

    def same_footprint?(ring, floor_ring, tolerance = 1.0)
      bounds = ring_bounds(ring)
      other = ring_bounds(floor_ring)
      bounds.each_with_index.all? { |value, i| (value - other[i]).abs <= tolerance }
    end

    def polygon_area(pts)
      return 0.0 if pts.length < 3

      area = 0.0
      pts.each_with_index do |a, i|
        b = pts[(i + 1) % pts.length]
        area += a[0] * b[1] - b[0] * a[1]
      end
      0.5 * area
    end

    def circle_fit(pts)
      return nil if pts.length < 12

      n = pts.length
      p1 = pts[0]
      p2 = pts[n / 3]
      p3 = pts[(2 * n) / 3]
      d = 2.0 * (p1[0] * (p2[1] - p3[1]) + p2[0] * (p3[1] - p1[1]) + p3[0] * (p1[1] - p2[1]))
      return nil if d.abs <= 1e-6

      sq1 = p1[0]**2 + p1[1]**2
      sq2 = p2[0]**2 + p2[1]**2
      sq3 = p3[0]**2 + p3[1]**2
      cx = (sq1 * (p2[1] - p3[1]) + sq2 * (p3[1] - p1[1]) + sq3 * (p1[1] - p2[1])) / d
      cy = (sq1 * (p3[0] - p2[0]) + sq2 * (p1[0] - p3[0]) + sq3 * (p2[0] - p1[0])) / d
      r = Math.hypot(p1[0] - cx, p1[1] - cy)
      return nil if r <= 0.1

      tol = [[r * 0.02, 0.05].max, 0.35].min
      ok = pts.all? { |p| (Math.hypot(p[0] - cx, p[1] - cy) - r).abs <= tol }
      ok ? { center: [cx.round(4), cy.round(4)], radius: r } : nil
    end
  end
end
