# frozen_string_literal: true

module BimaPlugin_sket_cnc
  module ModelScanner
    MM_PER_INCH = 25.4 unless const_defined?(:MM_PER_INCH, false)
    PREVIEW_GROUP_NAME = 'SketCNC_Pratinjau_Jalur' unless const_defined?(:PREVIEW_GROUP_NAME, false)
    MAX_SCAN_FACES = 50_000 unless const_defined?(:MAX_SCAN_FACES, false)
    MAX_SURFACE_TRIANGLES = 4_000 unless const_defined?(:MAX_SURFACE_TRIANGLES, false)

    module_function

    def scan(model, scope: 'auto')
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      @diagnostics = []
      candidates = collect_candidates(model, scope)
      parts = []
      candidates.each_with_index do |entry, idx|
        entity, parent_tr = entry
        begin
          part = extract_part(entity, idx + 1, parent_tr)
          if part
            parts << part
          else
            @diagnostics << diagnostic(entity, 'no_board_geometry', 'Komponen tidak memiliki bidang papan yang dapat dipindai.', parent_tr)
          end
        rescue StandardError => e
          @diagnostics << diagnostic(entity, 'scan_failed', e.message, parent_tr)
        end
      end

      {
        'model_title' => model_label(model),
        'scope' => scope,
        'part_count' => parts.length,
        'parts' => parts,
        'diagnostics' => @diagnostics.dup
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

      context = model.respond_to?(:edit_transform) ? model.edit_transform : nil
      parts = []
      raw.each do |ent|
        next unless component_or_group?(ent)
        unless visible_entity?(ent)
          @diagnostics << diagnostic(ent, 'hidden_entity_skipped', 'Komponen atau tag tersembunyi tidak dipindai.')
          next
        end
        next if ent.respond_to?(:name) && ent.name == PREVIEW_GROUP_NAME

        nested = nested_leaf_parts(ent, context)
        if nested.empty?
          parts << [ent, context]
        else
          parts.concat(nested)
        end
      end
      parts
    end

    # Kembalikan pasangan [leaf, parent_world_tr] agar skala/rotasi induk tidak hilang.
    def nested_leaf_parts(container, parent_tr)
      return [] unless visible_entity?(container)

      ents = definition_entities(container)
      return [] unless ents

      children = ents.select do |e|
        next false unless component_or_group?(e)
        unless visible_entity?(e)
          @diagnostics << diagnostic(e, 'hidden_entity_skipped', 'Komponen atau tag tersembunyi tidak dipindai.')
          next false
        end

        true
      end
      has_faces = ents.any? { |e| e.is_a?(Sketchup::Face) }
      return [] if has_faces && children.empty?

      # A container with its own faces AND sub-components is two candidates:
      # the parent faces stay a separate part and every child is still visited.
      leaves = []
      leaves << [container, parent_tr] if has_faces

      world_tr = compose(parent_tr, transformation_of(container))
      children.each do |child|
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

    def visible_entity?(entity)
      return false if entity.respond_to?(:hidden?) && entity.hidden?
      return false if entity.respond_to?(:visible?) && !entity.visible?

      layer = entity.respond_to?(:layer) ? entity.layer : nil
      return false if layer && layer.respond_to?(:visible?) && !layer.visible?

      true
    rescue StandardError
      false
    end

    def entity_size_mm(entity, parent_tr = nil)
      bounds = if entity.respond_to?(:definition) && entity.definition&.respond_to?(:bounds)
                 entity.definition.bounds
               elsif entity.respond_to?(:bounds)
                 entity.bounds
               end
      return nil unless bounds && bounds.respond_to?(:width) && bounds.respond_to?(:depth) && bounds.respond_to?(:height)

      scales = [1.0, 1.0, 1.0]
      world = compose(parent_tr, transformation_of(entity))
      if world.respond_to?(:to_a)
        matrix = world.to_a
        if matrix.is_a?(Array) && matrix.length >= 16
          matrix = matrix.first(16).map { |v| Float(v) }
          return nil unless matrix.all?(&:finite?)

          w = matrix[15].abs
          return nil if w <= 1e-12

          scales = [
            Math.sqrt(matrix[0]**2 + matrix[1]**2 + matrix[2]**2) / w,
            Math.sqrt(matrix[4]**2 + matrix[5]**2 + matrix[6]**2) / w,
            Math.sqrt(matrix[8]**2 + matrix[9]**2 + matrix[10]**2) / w
          ]
          return nil if scales.any? { |s| !s.finite? || s <= 1e-12 }
        end
      end

      dims = [
        Float(bounds.width) * scales[0],
        Float(bounds.height) * scales[1],
        Float(bounds.depth) * scales[2]
      ].map { |v| (v * MM_PER_INCH).round(1) }
      return nil unless dims.all? { |v| v.finite? && v > 0.0 }

      dims.sort.reverse
    rescue StandardError
      nil
    end

    def diagnostic(entity, code, message, parent_tr = nil)
      entry = { 'entity' => resolve_name(entity, 0), 'code' => code, 'message' => message.to_s[0, 240] }
      size = entity_size_mm(entity, parent_tr)
      entry['size_mm'] = size if size
      entry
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
      if faces.length > MAX_SCAN_FACES
        raise ArgumentError, "Papan melampaui batas pemindaian #{MAX_SCAN_FACES} bidang."
      end

      world = compose(parent_tr, transformation_of(entity))
      matrix = world.respond_to?(:to_a) ? world.to_a : nil
      raise ArgumentError, 'Transformasi papan tidak valid.' unless matrix.is_a?(Array) && matrix.length >= 16

      matrix = matrix.first(16).map { |v| Float(v) }
      raise ArgumentError, 'Transformasi papan harus bernilai finite.' unless matrix.all?(&:finite?)
      homogeneous_w = matrix[15]
      raise ArgumentError, 'Transformasi papan singular atau terlalu kecil.' if homogeneous_w.abs <= 1e-12
      axis_scale = [
        Math.sqrt(matrix[0]**2 + matrix[1]**2 + matrix[2]**2),
        Math.sqrt(matrix[4]**2 + matrix[5]**2 + matrix[6]**2),
        Math.sqrt(matrix[8]**2 + matrix[9]**2 + matrix[10]**2)
      ].map { |s| s / homogeneous_w.abs }
      raise ArgumentError, 'Transformasi papan singular atau terlalu kecil.' if axis_scale.any? { |s| !s.finite? || s <= 1e-12 }

      basis = 3.times.map { |i| matrix[i * 4, 3].map { |n| n / (axis_scale[i] * homogeneous_w) } }
      if basis.combination(2).any? { |a, b| a.zip(b).sum { |u, v| u * v }.abs > 1e-6 }
        raise ArgumentError, 'Transformasi papan miring atau singular. Periksa skala grup bertingkat.'
      end

      local_pts = faces.flat_map { |face| face.vertices.map { |v| v.position.to_a.first(3).map { |n| Float(n) } } }
      raise ArgumentError, 'Papan tidak memiliki vertex yang dapat dibaca.' if local_pts.empty?
      raise ArgumentError, 'Vertex papan harus bernilai finite.' unless local_pts.flatten.all?(&:finite?)

      local_normals = faces.to_h do |face|
        normal = face.normal.to_a.first(3).map { |n| Float(n) }
        magnitude = Math.sqrt(normal.sum { |n| n * n })
        raise ArgumentError, 'Normal bidang tidak valid.' unless normal.all?(&:finite?) && magnitude > 1e-12

        [face.object_id, normal.map { |n| n / magnitude }]
      end

      # The largest flat face drives the board frame. When its normal is not
      # parallel to a local axis the panel is tilted inside its own definition
      # frame, so an OBB basis (u, v, w) replaces the local axis bounding box.
      largest_face = faces.max_by do |face|
        outer = face.outer_loop.vertices.map { |v| v.position.to_a.first(3).map { |n| Float(n) } }
        polygon_area_3d(outer)
      end
      largest_normal = local_normals.fetch(largest_face.object_id)
      # Treat any tilt larger than numerical precision from a local axis as tilted
      # so 1-22 degree boards use the face-normal OBB rather than an axis AABB.
      tilted = largest_normal.none? { |component| component.abs >= 1.0 - 1e-7 }

      axes = if tilted
               w_axis = orient_axis(largest_normal)
               outer = largest_face.outer_loop.vertices.map { |v| v.position.to_a.first(3).map { |n| Float(n) } }
               projected_edges = outer.each_with_index.map do |point, i|
                 edge = outer[(i + 1) % outer.length].zip(point).map { |a, b| a - b }
                 depth = dot(edge, w_axis)
                 edge.zip(w_axis).map { |value, w| value - depth * w }
               end
               longest = projected_edges.max_by { |edge| Math.sqrt(edge.sum { |value| value * value }) }
               longest_len = longest ? Math.sqrt(longest.sum { |value| value * value }) : 0.0
               if longest_len <= 1e-9
                 fallback = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]].min_by { |ax| dot(ax, w_axis).abs }
                 depth = dot(fallback, w_axis)
                 longest = fallback.zip(w_axis).map { |value, w| value - depth * w }
               end
               u_axis = orient_axis(longest)
               v_axis = normalize_vector(cross_product(w_axis, u_axis))
               [u_axis, v_axis, w_axis]
             else
               axis_dims = 3.times.map do |ax|
                 values = local_pts.map { |pt| pt[ax] }
                 (values.max - values.min) * axis_scale[ax]
               end
               thick = (0..2).min_by { |ax| axis_dims[ax] }
               u, v = [0, 1, 2] - [thick]
               unit_axes = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
               w_axis = unit_axes[thick]
               outer = largest_face.outer_loop.vertices.map { |pt| pt.position.to_a.first(3).map { |n| Float(n) } }
               projected_edges = outer.each_with_index.map do |point, i|
                 edge = outer[(i + 1) % outer.length].zip(point).map { |a, b| a - b }
                 depth = dot(edge, w_axis)
                 edge.zip(w_axis).map { |value, w| value - depth * w }
               end
               longest = projected_edges.max_by { |edge| Math.sqrt(edge.sum { |value| value * value }) }
               longest_len = longest ? Math.sqrt(longest.sum { |value| value * value }) : 0.0
               if longest_len > 1e-9
                 dir = longest.map { |value| value / longest_len }
                 aligned = [unit_axes[u], unit_axes[v]].any? { |ax_vec| dot(dir, ax_vec).abs >= 1.0 - 1e-6 }
                 if aligned
                   unit_axes.values_at(u, v, thick)
                 else
                   u_vec = orient_axis(longest)
                   v_vec = normalize_vector(cross_product(w_axis, u_vec))
                   [u_vec, v_vec, w_axis]
                 end
               else
                 unit_axes.values_at(u, v, thick)
               end
             end

      frame_mins = axes.map { |axis| local_pts.map { |pt| dot(axis, pt) }.min }
      frame_maxs = axes.map { |axis| local_pts.map { |pt| dot(axis, pt) }.max }
      # Length of a unit board-axis vector after the parent world transform.
      scaled_axes = axes.map do |axis|
        axis.each_with_index.map { |value, i| value * axis_scale[i] }
      end
      frame_scales = scaled_axes.map { |vec| Math.sqrt(vec.sum { |value| value * value }) }
      if frame_scales.any? { |s| !s.finite? || s <= 1e-12 }
        raise ArgumentError, 'Transformasi papan singular atau terlalu kecil.'
      end

      normalized_scaled = scaled_axes.each_with_index.map do |vec, i|
        vec.map { |value| value / frame_scales[i] }
      end
      if normalized_scaled.combination(2).any? { |a, b| dot(a, b).abs > 1e-6 }
        raise ArgumentError, 'Transformasi papan miring atau singular. Periksa skala grup bertingkat.'
      end
      dims = 3.times.map { |ax| (frame_maxs[ax] - frame_mins[ax]) * frame_scales[ax] * MM_PER_INCH }
      return nil if dims.any? { |d| d <= 0.1 }

      # Board coordinates stay in its definition frame; world rotation must not
      # turn an 18 mm panel into a much thicker world-axis bounding box.
      u_axis = 0
      v_axis = 1
      thick_axis = 2
      thickness_mm = dims[thick_axis].round(3)
      width_mm = dims[u_axis].round(2)
      height_mm = dims[v_axis].round(2)

      # A reflection reverses one projection axis; keep its sign instead of
      # collapsing the world basis to magnitudes.
      determinant = matrix_determinant(matrix)
      determinant *= -1.0 if homogeneous_w < 0
      world_dirs = axes.map do |axis|
        3.times.map { |world_ax| axis.each_with_index.sum { |value, i| value * basis[i][world_ax] } }
      end
      mirror_axis = if determinant < 0
                      [u_axis, v_axis].find { |ax| world_dirs[ax].max_by(&:abs).negative? } || u_axis
                    end
      span = ->(ax) { (frame_maxs[ax] - frame_mins[ax]) * frame_scales[ax] * MM_PER_INCH }
      proj_value = lambda do |point, ax|
        value = (dot(axes[ax], point.first(3).map { |n| Float(n) }) - frame_mins[ax]) * frame_scales[ax] * MM_PER_INCH
        ax == mirror_axis ? span.call(ax) - value : value
      end
      proj2 = lambda do |pt3|
        [proj_value.call(pt3, u_axis), proj_value.call(pt3, v_axis)].map { |n| n.round(4) }
      end
      top_val = span.call(thick_axis)
      bot_val = 0.0
      # Preserve local dimensions while orienting the stock normal consistently.
      direction = world_dirs[thick_axis].max_by(&:abs).negative? ? -1 : 1
      height_at = lambda do |point|
        z = (dot(axes[thick_axis], point.first(3).map { |n| Float(n) }) - frame_mins[thick_axis]) *
            frame_scales[thick_axis] * MM_PER_INCH
        direction.negative? ? top_val - z : z
      end
      frame_normals = local_normals.transform_values { |normal| axes.map { |axis| dot(axis, normal) } }

      # Dinding vertikal (|nz| <= 0.05) bukan flat dan bukan bidang 3D.
      flat_faces = []
      sloped_faces = []
      faces.each do |face|
        nz = frame_normals.fetch(face.object_id)[thick_axis].abs
        if nz >= 0.92
          flat_faces << face
        elsif nz > 0.05
          sloped_faces << face
        end
      end

      # Lantai di antara atas/bawah menandakan kantong buta, bukan lubang tembus.
      intermediate = []
      flat_faces.each do |face|
        z = height_at.call(face.vertices.first.position.to_a)
        depth_from_top = top_val - z
        depth_from_bottom = z - bot_val
        next unless depth_from_top > 0.2 && depth_from_bottom > 0.2

        ring = face.outer_loop.vertices.map { |v| proj2.call(v.position.to_a) }
        next if polygon_area(ring).abs < 2.0

        side = frame_normals.fetch(face.object_id)[thick_axis] * direction >= 0 ? 'top' : 'bottom'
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
        z = height_at.call(face.vertices.first.position.to_a)
        (z - top_val).abs < 0.25 || (z - bot_val).abs < 0.25
      end
      primary_side = 'top'
      if boundary_faces.any?
        # Remove shared edges without filling concave notches.
        # Interior loops remain sourced from their owning face exactly once.
        top_faces = boundary_faces.select do |face|
          z = height_at.call(face.vertices.first.position.to_a)
          (z - top_val).abs < 0.25
        end
        primary_faces = top_faces.empty? ? boundary_faces : top_faces
        primary_side = frame_normals.fetch(primary_faces.first.object_id)[thick_axis] * direction >= 0 ? 'top' : 'bottom'
        outline_rings = primary_faces.map { |face| face.outer_loop.vertices.map { |v| proj2.call(v.position.to_a) } }
        outline = joined_boundary(outline_rings)
        # A rebate can remove both ends from the top face. Use the actual
        # opposite boundary only when it accounts for the complete stock
        # and the added area matches the projected rebate floors.
        bounds = ring_bounds(outline)
        full = [0.0, width_mm, 0.0, height_mm]
        covers = ->(box) { box.zip(full).all? { |v, expected| (v - expected).abs <= 0.01 } }
        unless covers.call(bounds)
          opposite = boundary_faces - primary_faces
          if opposite.any?
            other = joined_boundary(opposite.map { |f| f.outer_loop.vertices.map { |v| proj2.call(v.position.to_a) } })
            extensions = intermediate.select do |floor|
              x0, x1, y0, y1 = ring_bounds(floor[:ring])
              x1 <= bounds[0] || x0 >= bounds[1] || y1 <= bounds[2] || y0 >= bounds[3]
            end
            area = polygon_area(outline).abs + extensions.sum { |floor| polygon_area(floor[:ring]).abs }
            if extensions.any? && covers.call(ring_bounds(other)) && (polygon_area(other).abs - area).abs < 0.01
              outline = other
              primary_faces = opposite
            end
          end
        end
        seen_loops = {}
        primary_faces.each do |primary_face|
          primary_face.loops.each do |lp|
          next if lp.outer?

          ring = lp.vertices.map { |v| proj2.call(v.position.to_a) }
          key = canonical_ring(ring)
          next if seen_loops[key]

          seen_loops[key] = true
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
      end

      outline ||= [[0.0, 0.0], [width_mm, 0.0], [width_mm, height_mm], [0.0, height_mm]]
      outline = ccw_ring(outline)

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
              pt = pm.point_at(pt_idx.abs).to_a.first(3).map { |n| Float(n) }
              [proj_value.call(pt, u_axis).round(3),
               proj_value.call(pt, v_axis).round(3),
               (height_at.call(pt) - top_val).round(3)]
            end
            surface_triangles << tri
            if surface_triangles.length > MAX_SURFACE_TRIANGLES
              raise ArgumentError, "Permukaan 3D melampaui batas #{MAX_SURFACE_TRIANGLES} segitiga."
            end
          end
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
      definition = entity.respond_to?(:definition) ? entity.definition : nil
      val = if entity.respond_to?(:get_attribute)
              entity.get_attribute('bima_bom', 'grain') || entity.get_attribute('sket_cnc', 'grain')
            end
      if val.nil? && definition&.respond_to?(:get_attribute)
        val = definition.get_attribute('bima_bom', 'grain') || definition.get_attribute('sket_cnc', 'grain')
      end
      %w[x y none].include?(val.to_s) ? val.to_s : 'none'
    end

    def joined_boundary(rings)
      return rings.first if rings.length == 1

      edges = Hash.new(0)
      rings.each do |ring|
        ring.each_with_index { |a, i| edges[[a, ring[(i + 1) % ring.length]].sort] += 1 }
      end
      graph = Hash.new { |map, k| map[k] = [] }
      edges.each do |(a, b), count|
        next if count == 2
        raise ArgumentError, 'Tepi papan bertumpuk.' unless count == 1

        graph[a] << b
        graph[b] << a
      end
      unless graph.length >= 3 && graph.values.all? { |adjacent| adjacent.size == 2 }
        raise ArgumentError, 'Kontur luar papan terputus atau bercabang.'
      end
      result = [graph.keys.first]
      loop do
        following = graph.fetch(result.last).find { |v| v != result[-2] }
        break if following == result.first

        result << following
      end
      raise ArgumentError, 'Lebih dari satu kontur luar pada papan.' unless result.size == graph.size

      result
    end

    def canonical_ring(ring)
      ring.map { |point| point.map { |n| (n.to_f * 1000).round } }.sort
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

    def dot(a, b)
      a.each_with_index.sum { |value, i| value * b[i] }
    end

    def normalize_vector(vec)
      magnitude = Math.sqrt(vec.sum { |value| value * value })
      raise ArgumentError, 'Basis papan tidak valid.' unless magnitude.finite? && magnitude > 1e-12

      vec.map { |value| value / magnitude }
    end

    def cross_product(a, b)
      [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
    end

    # Deterministik: komponen dominan selalu positif agar sumbu tidak berubah
    # arah hanya karena tanda normal yang sewenang-wenang.
    def orient_axis(vec)
      unit = normalize_vector(vec)
      dominant = unit.each_with_index.max_by { |value, _| value.abs }[0]
      dominant.negative? ? unit.map { |value| -value } : unit
    end

    def matrix_determinant(matrix)
      a, b, c = matrix[0], matrix[4], matrix[8]
      d, e, f = matrix[1], matrix[5], matrix[9]
      g, h, i = matrix[2], matrix[6], matrix[10]
      a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
    end

    def ccw_ring(ring)
      polygon_area(ring).negative? ? ring.reverse : ring
    end

    def polygon_area_3d(pts)
      return 0.0 if pts.length < 3

      origin = pts.first
      sx = 0.0
      sy = 0.0
      sz = 0.0
      pts.each_with_index do |a, i|
        b = pts[(i + 1) % pts.length]
        ax = a[0] - origin[0]
        ay = a[1] - origin[1]
        az = a[2] - origin[2]
        bx = b[0] - origin[0]
        by = b[1] - origin[1]
        bz = b[2] - origin[2]
        sx += ay * bz - az * by
        sy += az * bx - ax * bz
        sz += ax * by - ay * bx
      end
      0.5 * Math.sqrt(sx * sx + sy * sy + sz * sz)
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
      return nil if !r.finite? || r <= 0.1

      tol = [[r * 0.015, 0.05].max, 0.35].min
      return nil unless pts.all? { |p| (Math.hypot(p[0] - cx, p[1] - cy) - r).abs <= tol }

      # Verify each chord matches circular sagitta and reject flat closing sides (e.g. D-shapes).
      n.times do |i|
        a = pts[i]
        b = pts[(i + 1) % n]
        chord = Math.hypot(b[0] - a[0], b[1] - a[1])
        return nil if chord > r * 1.1

        sagitta = r - Math.sqrt([0.0, r * r - (chord * 0.5)**2].max)
        mid_dist = Math.hypot((a[0] + b[0]) * 0.5 - cx, (a[1] + b[1]) * 0.5 - cy)
        return nil if (mid_dist - (r - sagitta)).abs > tol
      end

      # Verify full 2*pi monotone angular progression and evenly spaced vertices.
      angles = pts.map { |p| Math.atan2(p[1] - cy, p[0] - cx) }
      deltas = n.times.map do |i|
        step = angles[(i + 1) % n] - angles[i]
        step -= 2.0 * Math::PI while step > Math::PI
        step += 2.0 * Math::PI while step <= -Math::PI
        step
      end
      return nil if deltas.any? { |g| g.abs <= 1e-9 }
      return nil if deltas.any?(&:positive?) && deltas.any?(&:negative?)
      return nil if (deltas.sum.abs - 2.0 * Math::PI).abs > 0.15

      abs_gaps = deltas.map(&:abs).sort
      median_gap = (abs_gaps[(n - 1) / 2] + abs_gaps[n / 2]) * 0.5
      max_gap = abs_gaps.last
      return nil if max_gap > (Math::PI / 4.0) + 0.05 || max_gap > median_gap * 1.6 + 0.05
      return nil if polygon_area(pts).abs < 0.85 * Math::PI * r * r

      { center: [cx.round(4), cy.round(4)], radius: r }
    end
  end
end
