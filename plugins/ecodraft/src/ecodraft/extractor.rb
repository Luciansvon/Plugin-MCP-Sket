
# frozen_string_literal: true

require_relative 'metadata_reader'

module BimaPlugin_ecodraft
  module Extractor
    INCH_TO_MM = 25.4
    LIMIT = 320_000
    TAU = 2.0 * Math::PI

    module_function

    def model_key(model)
      name = model.path.to_s
      name.empty? ? "unsaved:#{model.object_id}" : File.expand_path(name).tr('\\', '/').downcase
    end

    def camera_data(camera)
      return nil unless camera && %i[eye target up].all? { |method| camera.respond_to?(method) }

      eye = camera.eye.to_a.map(&:to_f)
      target = camera.target.to_a.map(&:to_f)
      up = camera.up.to_a.map(&:to_f)
      return nil unless [eye, target, up].all? { |vec| vec.length == 3 && vec.all?(&:finite?) }

      dx = eye[0] - target[0]
      dy = eye[1] - target[1]
      dz = eye[2] - target[2]
      length = Math.hypot(dx, Math.hypot(dy, dz))
      return nil unless length.finite? && length > 1e-9

      up_length = Math.hypot(up[0], Math.hypot(up[1], up[2]))
      up_vec = up_length.finite? && up_length > 1e-9 ? up.map { |v| v / up_length } : [0.0, 0.0, 1.0]
      perspective = camera.respond_to?(:perspective?) ? !camera.perspective?.nil? && !!camera.perspective? : false
      { 'direction' => [dx / length, dy / length, dz / length], 'up' => up_vec, 'perspective' => perspective }
    end

    def scenes(model)
      list = []
      if model.respond_to?(:pages) && model.pages
        model.pages.each_with_index do |page, index|
          next if page.respond_to?(:use_camera?) && !page.use_camera?

          camera = page.respond_to?(:camera) ? camera_data(page.camera) : nil
          next unless camera

          pid = page.respond_to?(:persistent_id) ? page.persistent_id : nil
          name = page.respond_to?(:name) ? page.name.to_s.strip : ''
          name = "Scene #{index + 1}" if name.empty?
          list << { 'id' => "scene:#{pid || index}", 'name' => name, 'camera' => camera }
        end
      end
      if model.respond_to?(:active_view) && model.active_view&.respond_to?(:camera)
        active_cam = camera_data(model.active_view.camera)
        list << { 'id' => 'scene:active', 'name' => 'Tampak terakhir', 'camera' => active_cam } if active_cam
      end
      list
    end

    def world_point(point, transform)
      point.transform(transform).to_a.map { |coordinate| coordinate.to_f * INCH_TO_MM }
    end

    def world_vector(vector, transform, length)
      vector.transform(transform).to_a.map { |coordinate| coordinate.to_f * length * INCH_TO_MM }
    end

    def visible?(entity)
      return false if entity.respond_to?(:hidden?) && entity.hidden?
      layer = entity.layer if entity.respond_to?(:layer)
      return true unless layer
      return false if layer.respond_to?(:visible?) && !layer.visible?

      folder = layer.folder if layer.respond_to?(:folder)
      while folder
        return false unless folder.visible?
        folder = folder.respond_to?(:folder) ? folder.folder : nil
      end
      true
    end

    def snapshot(model, scope: 'model')
      unless %w[model selection].include?(scope)
        raise Backend::Error.new('invalid_scope', 'Pilih Model atau Pilihan.')
      end
      active_path = Array(model.active_path)
      if scope == 'model' && !active_path.empty?
        raise Backend::Error.new('open_edit_context', 'Tutup edit grup sebelum mengambil seluruh model, atau gunakan Pilihan.')
      end
      root = scope == 'selection' ? model.selection.to_a : model.entities.to_a
      if root.empty?
        raise Backend::Error.new('empty_snapshot', 'Model atau pilihan belum mempunyai geometri.')
      end

      title = model.title.to_s.strip
      result = {
        'model_key' => model_key(model), 'name' => title.empty? ? 'Model tanpa nama' : title,
        'model_source' => { 'key' => model_key(model), 'path' => model.path.to_s, 'title' => title },
        'scenes' => scenes(model),
        'segments' => [], 'curves' => [], 'triangles' => [], 'parts' => [], 'joints' => [], 'warnings' => []
      }
      paths = {}
      state = { result: result, paths: paths, visits: 0 }
      active_ids = active_path.map(&:persistent_id)
      parent = if scope == 'selection' && !active_path.empty? && model.respond_to?(:edit_transform)
                 model.edit_transform
               else
                 Geom::Transformation.new
               end
      visit(root, active_ids, parent, nil, state, selection_context: scope == 'selection' && !active_path.empty?)
      if result['segments'].empty? && result['curves'].empty? && result['triangles'].empty?
        raise Backend::Error.new('empty_snapshot', 'Geometri yang terlihat tidak ditemukan.')
      end
      result['joints'] = MetadataReader.joint_rows(model, paths)
      result['parts'] = merge_bom(result['parts'], MetadataReader.bom_rows(model, scope))
      result
    end

    def visit(entities, path, transform, inherited_material, state, selection_context: false)
      return if path.size > 64

      shown = entities.select { |entity| visible?(entity) }
      result = state.fetch(:result)
      reversed = transform.xaxis.cross(transform.yaxis).dot(transform.zaxis) < 0.0
      part = path.join('.')
      seen_curves = {}
      shown.each do |entity|
        state[:visits] += 1
        if state[:visits] > LIMIT || result.values_at('segments', 'curves', 'triangles').sum(&:size) > LIMIT
          raise Backend::Error.new('scene_too_large', 'Model melebihi 320.000 elemen snapshot. Pilih bagian yang ingin digambar.')
        end
        case entity
        when Sketchup::Face
          add_face(entity, transform, reversed, inherited_material, part, result)
        when Sketchup::Edge
          add_edge(entity, transform, part, seen_curves, result)
        when Sketchup::SectionPlane
          result['plane'] ||= plane(entity, transform) if entity.active?
        when Sketchup::Group, Sketchup::ComponentInstance
          instance_transform = selection_context ? entity.transformation : transform * entity.transformation
          identity = path + [entity.persistent_id]
          id = identity.join('.')
          material = entity.material || inherited_material
          definition = entity.definition
          children = definition.entities.to_a
          state.fetch(:paths)[id] = instance_transform
          if children.any? { |child| child.is_a?(Sketchup::Face) }
            result['parts'] << MetadataReader.read(entity, id, dimensions(definition.bounds, instance_transform))
          end
          visit(children, identity, instance_transform, material, state)
        end
      end
    end

    def dimensions(bounds, transform)
      return [0.0, 0.0, 0.0] unless bounds.valid?

      [bounds.width, bounds.height, bounds.depth].zip([transform.xaxis, transform.yaxis, transform.zaxis])
        .map { |length, axis| length.to_f * axis.length.to_f * INCH_TO_MM }.sort.reverse.map { |value| value.round(4) }
    end

    def add_face(face, transform, reversed, material, part, result)
      mesh = face.mesh
      points = mesh.points.map { |point| world_point(point, transform) }
      color = (face.material || material)&.color
      back = (face.back_material || material)&.color
      rgb = [color.red, color.green, color.blue] if color
      back_rgb = [back.red, back.green, back.blue] if back
      mesh.polygons.each do |polygon|
        indexes = polygon.map { |position| position.abs - 1 }
        indexes = indexes.reverse if reversed
        indexes.drop(1).each_cons(2) do |b, c|
          item = { 'points' => [points.fetch(indexes.first), points.fetch(b), points.fetch(c)], 'part' => part }
          item['color'] = rgb if rgb
          item['back_color'] = back_rgb if back_rgb
          result['triangles'] << item
        end
      end
    end

    def add_edge(edge, transform, part, seen_curves, result)
      curve = edge.curve
      if curve.is_a?(Sketchup::ArcCurve)
        return if seen_curves[edge.persistent_id]

        ids = curve.edges.map(&:persistent_id)
        ids.each { |id| seen_curves[id] = true }
        key = ids.min
        radius = curve.radius.to_f
        start = curve.start_angle.to_f
        sweep = curve.end_angle.to_f - start
        sweep += TAU while sweep < 0.0
        sweep = TAU if sweep.abs < 1e-9
        result['curves'] << {
          'id' => key.to_s, 'part' => part, 'center' => world_point(curve.center, transform),
          'u' => world_vector(curve.xaxis.normalize, transform, radius), 'v' => world_vector(curve.yaxis.normalize, transform, radius),
          'start' => start, 'sweep' => sweep
        }
        return
      end

      return if edge.soft? || edge.smooth?
      # Facet lines from curved faces are not part of the drafting geometry.
      # They make a shop drawing look like a tessellated model instead of the
      # real silhouette, so drop short segments and near-coplanar face joins.
      return if edge.length < 0.6.m
      first, second = edge.faces
      return if second && first.material == second.material &&
                (first.normal.parallel?(second.normal) || first.normal.angle(second.normal) < 0.12)

      result['segments'] << {
        'id' => edge.persistent_id.to_s, 'part' => part,
        'a' => world_point(edge.start.position, transform), 'b' => world_point(edge.end.position, transform)
      }
    end

    def plane(entity, transform)
      a, b, c, d = entity.get_plane
      normal = Geom::Vector3d.new(a, b, c)
      return nil unless normal.valid?

      offset = -d / normal.dot(normal)
      base = Geom::Point3d.new(a * offset, b * offset, c * offset)
      reference = normal.parallel?(Geom::Vector3d.new(0, 0, 1)) ? Geom::Vector3d.new(1, 0, 0) : Geom::Vector3d.new(0, 0, 1)
      u = normal.cross(reference)
      v = normal.cross(u)
      normal_world = u.transform(transform).cross(v.transform(transform))
      return nil unless normal_world.valid?

      normal_world.reverse! if normal_world.dot(normal.transform(transform)) < 0.0
      normal_world.normalize!
      p = world_point(base, transform)
      n = normal_world.to_a
      n + [-n.zip(p).sum { |axis, position| axis * position }]
    end

    def merge_bom(parts, rows)
      by_id = parts.to_h { |part| [part['id'], part] }
      consumed = {}
      merged = rows.filter_map do |row|
        ids = Array(row['ids']).map(&:to_s)
        source = ids.find { |id| by_id.key?(id) }
        next unless source

        ids.each { |id| consumed[id] = true }
        original = by_id.fetch(source)
        dimensions = %w[x y thickness].map { |key| row[key] }
        original.merge(
          'label' => MetadataReader.safe_string(row['name'] || original['label']),
          'material' => MetadataReader.safe_string(row['material'] || original['material']),
          'dimensions' => dimensions.all? { |value| value.is_a?(Numeric) && value.finite? } ? dimensions : original['dimensions'],
          'count' => [row['quantity'] || row['qty'] || ids.size, 1].map(&:to_i).max
        )
      end
      merged + parts.reject { |part| consumed[part.fetch('id')] }
    end
  end
end
