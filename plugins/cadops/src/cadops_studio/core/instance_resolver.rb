# frozen_string_literal: true

require_relative '../config/constants'

module Bima
  module CadOps
    module InstanceResolver
      TargetContext = Struct.new(
        :entity,
        :path,
        :persistent_id_path,
        :name,
        :definition_name,
        :kind,
        :world_transform,
        :local_bounds_mm,
        :world_bounds_mm,
        :min_thickness_mm,
        :min_edge_mm,
        :locked,
        :in_edit_mode,
        :shared_definition,
        :instance_count,
        :manifold,
        :face_count,
        :edge_count,
        :non_uniform_scale,
        :dominant_material,
        keyword_init: true
      ) unless const_defined?(:TargetContext, false)

      module_function

      def container?(entity)
        return false unless entity

        entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
      end

      # Resolve a target from persistent_id_path, target_name, or current selection.
      def resolve(model, target_path: nil, target_name: nil)
        raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model && model.valid?

        path = if target_path && !target_path.to_s.strip.empty?
                 find_by_persistent_id_path(model, target_path.to_s.strip)
               elsif target_name && !target_name.to_s.strip.empty?
                 find_by_name(model, target_name.to_s.strip)
               else
                 from_selection(model)
               end

        build_context(model, path)
      end

      def from_selection(model)
        containers = Array(model.selection).select { |entity| entity.valid? && container?(entity) }
        if containers.empty?
          raise ArgumentError, 'Pilih satu grup atau komponen di model SketchUp terlebih dahulu.'
        end
        if containers.length > 1
          raise ArgumentError, 'Pilih tepat satu grup atau komponen target untuk pemeriksaan ini.'
        end

        active = model.respond_to?(:active_path) ? Array(model.active_path).select(&:valid?) : []
        active + [containers.first]
      end

      def find_by_persistent_id_path(model, id_path_str)
        segments = id_path_str.split('.').map(&:strip)
        if segments.empty? || segments.any? { |seg| !/\A[0-9]+\z/.match?(seg) }
          raise ArgumentError, "Format jalur ID tidak valid: #{id_path_str.inspect}."
        end

        target_ids = segments.map(&:to_i)
        current_entities = model.entities
        resolved = []

        target_ids.each_with_index do |pid, idx|
          match = current_entities.find do |entity|
            entity.valid? && container?(entity) && entity_id_value(entity) == pid
          end
          unless match
            raise ArgumentError, "Objek dengan jalur ID #{id_path_str} tidak ditemukan di model."
          end

          resolved << match
          break if idx == target_ids.length - 1

          defn = match.respond_to?(:definition) ? match.definition : nil
          unless defn && defn.respond_to?(:entities)
            raise ArgumentError, "Wadah pada jalur ID #{id_path_str} tidak memiliki sub-entitas."
          end
          current_entities = defn.entities
        end

        resolved
      end

      def find_by_name(model, target_name)
        matches = []
        collect_paths_by_name(model.entities, [], target_name, matches, {})
        if matches.empty?
          raise ArgumentError, "Objek bernama #{target_name.inspect} tidak ditemukan."
        end
        if matches.length > 1
          paths = matches.first(5).map { |path| path_string(path) }.join(', ')
          raise ArgumentError, "Ditemukan #{matches.length} objek bernama #{target_name.inspect} (#{paths}). Gunakan persistent_id_path yang spesifik."
        end

        matches.first
      end

      def collect_paths_by_name(entities, parent_path, target_name, matches, visited_defs)
        entities.each do |entity|
          next unless entity.valid? && container?(entity)

          path = parent_path + [entity]
          raw_name = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
          def_name = entity.respond_to?(:definition) && entity.definition ? entity.definition.name.to_s.strip : ''
          matches << path if raw_name == target_name || def_name == target_name

          defn = entity.respond_to?(:definition) ? entity.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          collect_paths_by_name(defn.entities, path, target_name, matches, visited_defs)
          visited_defs.delete(defn.entityID)
        end
      end

      def build_context(model, path)
        raise ArgumentError, 'Jalur objek tidak valid.' if path.nil? || path.empty? || path.any? { |e| !e.valid? }

        leaf = path.last
        defn = leaf.definition
        world_tr = accumulate_transform(path)
        sx, sy, sz = extract_scales(world_tr)
        non_uniform = non_uniform_scale?(sx, sy, sz)

        local_bb = defn.bounds
        local_dims = bounds_to_mm(local_bb, [1.0, 1.0, 1.0])
        world_dims = bounds_to_mm(local_bb, [sx, sy, sz])
        positive_dims = world_dims.select { |v| v > 0.0 }
        min_thickness = positive_dims.empty? ? 0.0 : positive_dims.min.round(3)

        faces = defn.entities.grep(Sketchup::Face)
        edges = defn.entities.grep(Sketchup::Edge)
        min_edge = compute_min_edge_mm(edges, sx, sy, sz)

        active_path = model.respond_to?(:active_path) ? Array(model.active_path) : []
        in_edit = active_path.include?(leaf)
        instances = defn.respond_to?(:instances) ? defn.instances : [leaf]
        inst_count = instances.length
        shared_def = leaf.is_a?(Sketchup::ComponentInstance) && inst_count > 1

        manifold = if defn.respond_to?(:manifold?)
                     !!defn.manifold?
                   elsif leaf.respond_to?(:manifold?)
                     !!leaf.manifold?
                   else
                     false
                   end

        raw_name = leaf.respond_to?(:name) ? leaf.name.to_s.strip : ''
        def_name = defn.respond_to?(:name) ? defn.name.to_s.strip : ''
        display = raw_name.empty? ? (def_name.empty? ? "Objek #{entity_id_value(leaf)}" : def_name) : raw_name

        TargetContext.new(
          entity: leaf,
          path: path,
          persistent_id_path: path_string(path),
          name: display,
          definition_name: def_name,
          kind: leaf.is_a?(Sketchup::ComponentInstance) ? 'component' : 'group',
          world_transform: world_tr,
          local_bounds_mm: local_dims,
          world_bounds_mm: world_dims,
          min_thickness_mm: min_thickness,
          min_edge_mm: min_edge,
          locked: path.any? { |node| node.respond_to?(:locked?) && node.locked? },
          in_edit_mode: in_edit,
          shared_definition: shared_def,
          instance_count: inst_count,
          manifold: manifold,
          face_count: faces.length,
          edge_count: edges.length,
          non_uniform_scale: non_uniform,
          dominant_material: detect_dominant_material(leaf, faces)
        )
      end

      def entity_id_value(entity)
        return entity.persistent_id.to_i if entity.respond_to?(:persistent_id) && entity.persistent_id

        entity.entityID.to_i
      end

      def path_string(path)
        path.map { |node| entity_id_value(node) }.join('.')
      end

      def accumulate_transform(path)
        if defined?(Sketchup::InstancePath) && path.length > 1
          begin
            ip = Sketchup::InstancePath.new(path)
            return ip.transformation if ip.respond_to?(:transformation)
          rescue StandardError
            # Fallback to manual multiplication for stub/edge cases.
          end
        end

        path.reduce(Geom::Transformation.new) do |acc, node|
          node.respond_to?(:transformation) ? (acc * node.transformation) : acc
        end
      end

      def extract_scales(transform)
        arr = transform.to_a
        sx = Math.sqrt((arr[0]**2) + (arr[1]**2) + (arr[2]**2))
        sy = Math.sqrt((arr[4]**2) + (arr[5]**2) + (arr[6]**2))
        sz = Math.sqrt((arr[8]**2) + (arr[9]**2) + (arr[10]**2))
        [sx, sy, sz]
      end

      def non_uniform_scale?(sx, sy, sz)
        scales = [sx, sy, sz]
        return true if scales.any? { |s| s <= LINEAR_EPSILON }

        (scales.max - scales.min).abs > 1e-4
      end

      def bounds_to_mm(bounds, scales)
        return [0.0, 0.0, 0.0] unless bounds && bounds.valid?

        w = (bounds.max.x - bounds.min.x).abs * scales[0] * MM_PER_INCH
        d = (bounds.max.y - bounds.min.y).abs * scales[1] * MM_PER_INCH
        h = (bounds.max.z - bounds.min.z).abs * scales[2] * MM_PER_INCH
        [w.round(3), d.round(3), h.round(3)]
      end

      def compute_min_edge_mm(edges, sx, sy, sz)
        return 0.0 if edges.empty?

        avg_scale = (sx + sy + sz) / 3.0
        lengths = edges.filter_map do |edge|
          next unless edge.respond_to?(:length)

          val = edge.length.to_f * avg_scale * MM_PER_INCH
          val if val.finite? && val > 0.0
        end
        lengths.empty? ? 0.0 : lengths.min.round(3)
      end

      def detect_dominant_material(entity, faces)
        counts = Hash.new(0.0)
        faces.each do |face|
          mat = face.respond_to?(:material) ? face.material : nil
          next unless mat

          name = mat.respond_to?(:display_name) ? mat.display_name.to_s : mat.name.to_s
          next if name.strip.empty?

          area = face.respond_to?(:area) ? face.area.to_f : 1.0
          counts[name] += area
        end

        return counts.max_by { |_, area| area }&.first unless counts.empty?

        ent_mat = entity.respond_to?(:material) ? entity.material : nil
        return nil unless ent_mat

        name = ent_mat.respond_to?(:display_name) ? ent_mat.display_name.to_s.strip : ent_mat.name.to_s.strip
        name.empty? ? nil : name
      end
    end
  end
end
