# frozen_string_literal: true

# Geometry inspection helpers for hover HUD, Eye panel, and MCP ecosystem tools.
module PulginNamer
  module Core
    module Inspector
      MM_PER_INCH = 25.4
      VIS_DICT = 'pulgin_namer'.freeze
      VALID_STATES = %w[solid ghost hidden].freeze
      GROUNDED_TOLERANCE_IN = 1.0 / MM_PER_INCH # ~1.0 mm

      @ghost_cleared_ids = {}

      module_function

      def container_entity?(entity)
        entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
      end

      def mark_ghost_explicit(entity)
        return unless entity && entity.respond_to?(:entityID)

        @ghost_cleared_ids.delete(entity.entityID)
      end

      def clear_ghost_tracking(entity)
        return unless entity && entity.respond_to?(:entityID)

        @ghost_cleared_ids[entity.entityID] = true
      end

      def inspect_entity(entity, instance_path: nil, world_tr: nil, context_names: nil, vis_override: nil)
        return nil unless entity && entity.valid?

        tr = effective_transformation(entity, instance_path, world_tr)
        bb = local_bounds(entity)
        sx, sy, sz = scale_factors(tr)

        if bb && bb.valid? && !bb.empty?
          width_in = (bb.max.x - bb.min.x).abs * sx
          depth_in = (bb.max.y - bb.min.y).abs * sy
          height_in = (bb.max.z - bb.min.z).abs * sz
        else
          width_in = 0.0
          depth_in = 0.0
          height_in = 0.0
        end

        width_mm = (width_in * MM_PER_INCH).round(2)
        depth_mm = (depth_in * MM_PER_INCH).round(2)
        height_mm = (height_in * MM_PER_INCH).round(2)

        raw_name = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
        def_name = entity.respond_to?(:definition) && entity.definition ? entity.definition.name.to_s.strip : ''
        unnamed = raw_name.empty?
        name = display_name(entity)
        pid = entity.respond_to?(:persistent_id) ? entity.persistent_id.to_s : entity.entityID.to_s
        path_str = instance_path_string(instance_path, pid)

        vis_state = vis_override || read_vis_state(entity)
        shared_def = entity.is_a?(Sketchup::ComponentInstance) &&
                     entity.definition &&
                     entity.definition.instances.length > 1

        layer = entity.respond_to?(:layer) ? entity.layer : nil
        layer_name = layer && layer.respond_to?(:name) ? layer.name.to_s : ''
        layer_hidden = layer && layer.respond_to?(:visible?) ? !layer.visible? : false

        defn = entity.respond_to?(:definition) ? entity.definition : nil
        has_children = !!(defn && defn.entities.any? { |child| child.valid? && container_entity?(child) })

        {
          id: pid,
          entity_id: entity.entityID,
          path: path_str,
          name: name,
          raw_name: raw_name,
          definition_name: def_name,
          unnamed: unnamed,
          type: entity.is_a?(Sketchup::ComponentInstance) ? 'component' : (entity.is_a?(Sketchup::Group) ? 'group' : 'geometry'),
          locked: entity.respond_to?(:locked?) ? !!entity.locked? : false,
          material: entity.respond_to?(:material) && entity.material ? entity.material.display_name : nil,
          context: context_names ? context_names.join(' / ') : '',
          width: format_length_safe(width_in),
          depth: format_length_safe(depth_in),
          height: format_length_safe(height_in),
          width_mm: width_mm,
          depth_mm: depth_mm,
          height_mm: height_mm,
          non_uniform_scale: non_uniform?(sx, sy, sz),
          odd_dimension: odd_mm?(width_mm) || odd_mm?(depth_mm) || odd_mm?(height_mm),
          shared_definition: shared_def,
          vis_state: vis_state,
          layer_name: layer_name,
          layer_hidden: layer_hidden,
          has_children: has_children
        }
      end

      def display_name(entity)
        raw = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
        return raw unless raw.empty?
        if entity.respond_to?(:definition) && entity.definition
          def_name = entity.definition.name.to_s.strip
          return def_name unless def_name.empty?
        end

        'Grup Tanpa Nama'
      end

      def read_vis_state(entity)
        return 'solid' unless entity && entity.valid?

        stored = entity.get_attribute(VIS_DICT, 'vis_state', nil)
        if entity.visible?
          clear_ghost_tracking(entity) if stored == 'ghost'
          return 'solid'
        end
        return 'ghost' if stored == 'ghost' && !@ghost_cleared_ids[entity.entityID]

        'hidden'
      end

      def collect_hierarchy(model)
        return [] unless model && model.valid?

        items = []
        traverse_entities(
          model.entities,
          [],
          Geom::Transformation.new,
          [],
          false,
          false,
          items,
          {}
        )
        items
      end

      def path_valid?(path)
        return false unless path

        nodes = path.respond_to?(:to_a) ? path.to_a : Array(path)
        !nodes.empty? && nodes.all? { |ent| ent && ent.respond_to?(:valid?) && ent.valid? }
      rescue StandardError
        false
      end

      def path_leaf(path)
        return nil unless path

        nodes = path.respond_to?(:to_a) ? path.to_a : Array(path)
        nodes.last
      rescue StandardError
        nil
      end

      def path_transformation(path)
        return Geom::Transformation.new unless path

        if path.respond_to?(:transformation)
          begin
            return path.transformation
          rescue StandardError
            nil
          end
        end
        nodes = path.respond_to?(:to_a) ? path.to_a : Array(path)
        nodes.reduce(Geom::Transformation.new) do |acc, ent|
          ent.respond_to?(:transformation) ? (acc * ent.transformation) : acc
        end
      end

      def build_instance_path(chain)
        return nil if chain.empty?
        return Sketchup::InstancePath.new(chain) if defined?(Sketchup::InstancePath)

        chain
      rescue StandardError
        chain
      end

      def resolve_path(model, path_str)
        return nil unless model && model.valid?
        return nil unless path_str.is_a?(String) && /\A[0-9]+(?:\.[0-9]+)*\z/.match?(path_str)

        parts = path_str.split('.')
        return nil if parts.empty?

        entities = model.entities
        chain = []
        parts.each_with_index do |pid_str, idx|
          target_pid = pid_str.to_i
          found = entities.find { |ent| ent.valid? && container_entity?(ent) && ent.persistent_id == target_pid }
          return nil unless found

          chain << found
          break if idx == parts.length - 1

          entities = found.is_a?(Sketchup::Group) ? found.entities : found.definition.entities
        end
        build_instance_path(chain)
      rescue StandardError
        nil
      end

      def resolve_target(model, entity_path: nil, group_id: nil)
        if entity_path && !entity_path.to_s.strip.empty?
          path = resolve_path(model, entity_path.to_s.strip)
          leaf = path_leaf(path)
          return [leaf, path] if leaf
        end

        if group_id && /\A[0-9]+\z/.match?(group_id.to_s)
          target_pid = group_id.to_i
          found = model.entities.find { |ent| ent.valid? && container_entity?(ent) && ent.persistent_id == target_pid }
          if found
            path = build_instance_path([found])
            return [found, path]
          end
        end

        [nil, nil]
      end

      def effective_transformation(entity, instance_path, world_tr = nil)
        return world_tr if world_tr
        return path_transformation(instance_path) if instance_path
        return entity.transformation if entity.respond_to?(:transformation)

        Geom::Transformation.new
      end

      def local_bounds(entity)
        return entity.definition.bounds if entity.respond_to?(:definition) && entity.definition
        return entity.bounds if entity.respond_to?(:bounds)

        nil
      end

      def scale_factors(tr)
        m = tr.to_a
        w = m[15].to_f
        w = 1.0 if w.zero?
        sx = Math.sqrt((m[0]**2) + (m[1]**2) + (m[2]**2)) / w
        sy = Math.sqrt((m[4]**2) + (m[5]**2) + (m[6]**2)) / w
        sz = Math.sqrt((m[8]**2) + (m[9]**2) + (m[10]**2)) / w
        [sx, sy, sz]
      end

      def non_uniform?(sx, sy, sz)
        vals = [sx, sy, sz]
        (vals.max - vals.min) > 1e-3
      end

      def odd_mm?(mm)
        return false if mm <= 0.0

        # Allow 0.5 mm metric steps (e.g. 12.5 mm, 18.5 mm) and 1/16 inch imperial steps
        half_mm_diff = ((mm * 2.0) - (mm * 2.0).round).abs
        return false if half_mm_diff <= 0.05

        sixteenth_in = (mm / MM_PER_INCH) * 16.0
        imperial_diff = (sixteenth_in - sixteenth_in.round).abs
        imperial_diff > 0.02
      end

      def format_length_safe(inches)
        Sketchup.format_length(inches.to_f)
      rescue StandardError
        format('%.1f mm', inches.to_f * MM_PER_INCH)
      end

      def world_bounds(entity, instance_path: nil, world_tr: nil)
        bb = local_bounds(entity)
        out = Geom::BoundingBox.new
        return out unless bb && bb.valid? && !bb.empty?

        tr = effective_transformation(entity, instance_path, world_tr)
        8.times { |idx| out.add(bb.corner(idx).transform(tr)) }
        out
      end

      def drop_distance_info(model, entity, instance_path: nil, world_tr: nil)
        return nil unless entity && entity.valid?

        wb = world_bounds(entity, instance_path: instance_path, world_tr: world_tr)
        return nil unless wb && wb.valid? && !wb.empty?

        min_x = wb.min.x
        max_x = wb.max.x
        min_y = wb.min.y
        max_y = wb.max.y
        min_z = wb.min.z
        max_z = wb.max.z
        cx = (min_x + max_x) / 2.0
        cy = (min_y + max_y) / 2.0
        dx = [(max_x - min_x) * 0.12, 0.02].min
        dy = [(max_y - min_y) * 0.12, 0.02].min

        sample_points = [
          [cx, cy],
          [min_x + dx, min_y + dy],
          [max_x - dx, min_y + dy],
          [min_x + dx, max_y - dy],
          [max_x - dx, max_y - dy]
        ]

        height_in = [max_z - min_z, 0.0].max
        overlap_probe_in = [[height_in - 0.002, 0.05].max, 4.0].min
        probe_z = min_z + overlap_probe_in

        highest_z = nil
        if model && model.respond_to?(:raytest)
          down = Geom::Vector3d.new(0, 0, -1)
          sample_points.each do |px, py|
            cursor_z = probe_z
            8.times do
              origin = Geom::Point3d.new(px, py, cursor_z)
              hit = model.raytest([origin, down], true)
              break unless hit && hit[0]

              hit_path = hit[1] || []
              hz = hit[0].z.to_f
              if hit_path.any? { |ent| ent.equal?(entity) }
                next_z = hz - 0.002
                break if next_z >= cursor_z

                cursor_z = next_z
                next
              end

              break if hz > probe_z + 0.004

              highest_z = hz if highest_z.nil? || hz > highest_z
              break
            end
          end
        end

        target_z = highest_z.nil? ? 0.0 : highest_z
        diff_in = min_z - target_z
        abs_in = diff_in.abs
        status = if abs_in <= GROUNDED_TOLERANCE_IN
                   :grounded
                 elsif diff_in > 0.0
                   :floating
                 else
                   :below_ground
                 end

        {
          status: status,
          gap_in: abs_in,
          gap_mm: (abs_in * MM_PER_INCH).round(1),
          target_z: target_z
        }
      rescue StandardError
        nil
      end

      def traverse_entities(
        entities,
        parents,
        parent_tr,
        parent_names,
        ancestor_hidden,
        ancestor_layer_hidden,
        items,
        visited_defs = {}
      )
        entities.each do |entity|
          next unless entity && entity.valid? && container_entity?(entity)

          pid = entity.persistent_id
          path_ids = parents + [pid]
          parent_path = parents.join('.')
          world_tr = entity.respond_to?(:transformation) ? (parent_tr * entity.transformation) : parent_tr
          own_state = read_vis_state(entity)
          effective_hidden = ancestor_hidden || own_state != 'solid'

          info = inspect_entity(
            entity,
            instance_path: nil,
            world_tr: world_tr,
            context_names: parent_names,
            vis_override: own_state
          )

          layer_hidden_here = ancestor_layer_hidden || !!info[:layer_hidden]
          info[:path] = path_ids.join('.')
          info[:parent_path] = parent_path
          info[:tree_depth] = parents.length
          info[:ancestor_hidden] = ancestor_hidden
          info[:layer_hidden] = layer_hidden_here
          info[:effective_visible] = !effective_hidden && !layer_hidden_here
          items << info

          defn = entity.respond_to?(:definition) ? entity.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          next_names = parent_names + [info[:name]]
          traverse_entities(
            defn.entities,
            path_ids,
            world_tr,
            next_names,
            effective_hidden,
            layer_hidden_here,
            items,
            visited_defs
          )
          visited_defs.delete(defn.entityID)
        end
      end

      def instance_path_string(instance_path, fallback_pid)
        if instance_path && instance_path.respond_to?(:to_a)
          pids = instance_path.to_a.select { |e| e.respond_to?(:persistent_id) }.map(&:persistent_id)
          return pids.join('.') unless pids.empty?
        end
        fallback_pid.to_s
      end
    end
  end
end
