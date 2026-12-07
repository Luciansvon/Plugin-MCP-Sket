# frozen_string_literal: true

require_relative 'role_mapper'

module Luciansvon
  module PaletteCraftSU
    module SelectionContext
      INCH_TO_MM = 25.4
      SQ_INCH_TO_SQ_M = 0.00064516
      HARDWARE_PATTERN = /\b(hardware|baut|bolt|bolts|sekrup|skrup|screw|screws|mur|nut|washer|ring\s+baut|pin|dowel|pasak|paku|nail|engsel|hinge|hinges|rel\s+laci|drawer\s+slide|runner|cam\s*lock|minifix|jcbc|ba\d{4,}[a-z0-9]*)\b/i

      Target = Struct.new(
        :instance,
        :transform,
        :id,
        :name,
        :definition_name,
        :definition_id,
        :tag_name,
        :kind,
        :area_sq_m,
        :thickness_mm,
        :dims_mm,
        :face_count,
        :locked,
        :role,
        :family_id
      ) do
        def to_h
          {
            'id' => id,
            'name' => name,
            'definition_name' => definition_name,
            'definition_id' => definition_id,
            'tag_name' => tag_name,
            'kind' => kind,
            'area_sq_m' => area_sq_m,
            'thickness_mm' => thickness_mm,
            'dims_mm' => dims_mm,
            'face_count' => face_count,
            'locked' => locked,
            'role' => role,
            'family_id' => family_id
          }
        end
      end

      module_function

      def container?(entity)
        (entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)) &&
          (!entity.respond_to?(:valid?) || entity.valid?)
      end

      def container_entities(instance)
        return instance.entities if instance.respond_to?(:entities) && instance.entities
        return instance.definition.entities if instance.respond_to?(:definition) && instance.definition&.respond_to?(:entities)

        []
      end

      def selected_roots(model)
        return [] unless model && model.respond_to?(:selection)
        return [] if model.selection.empty?

        items = model.selection.to_a
        return [] unless items.all? { |entity| container?(entity) }

        items
      end

      def selected_instance(model)
        roots = selected_roots(model)
        return nil unless roots.length == 1

        roots.first
      end

      def resolve_targets(model, mapping_options = {}, skipped_counter: nil)
        roots = selected_roots(model)
        return [] if roots.empty?

        collected = []
        roots.each do |root|
          collect_targets(
            root,
            identity_transform,
            root.locked?,
            collected,
            skip_hardware: true,
            skipped_counter: skipped_counter
          )
        end

        if collected.empty?
          skipped_counter[:count] = 0 if skipped_counter
          roots.each do |root|
            collect_targets(root, identity_transform, root.locked?, collected, skip_hardware: false)
          end
        end

        opts = RoleMapper.stringify_hash(mapping_options)
        with_roles = RoleMapper.assign_roles(
          collected.map(&:to_h),
          mode: opts['mode'] || opts['mapping_mode'] || 'smart',
          detect_special: opts.key?('detect_special') ? opts['detect_special'] : true,
          family_overrides: opts['family_overrides'] || {}
        )
        collected.each_with_index do |target, idx|
          target.role = with_roles[idx].fetch('role')
          target.family_id = with_roles[idx]['family_id']
        end
        collected
      end

      def build_snapshot(model, mapping_options = {})
        selection_count = model ? model.selection.length : 0
        current_status = if !model
                           'no_model'
                         elsif model.active_path
                           'edit_context'
                         elsif selected_roots(model).empty?
                           'selection_required'
                         end

        targets = []
        skipped_hw = 0
        if current_status.nil?
          skipped_counter = { count: 0 }
          targets = resolve_targets(model, mapping_options, skipped_counter: skipped_counter)
          skipped_hw = skipped_counter[:count]
          current_status = if targets.empty?
                             'selection_required'
                           elsif targets.all?(&:locked)
                             'locked'
                           else
                             'ready'
                           end
        end

        paintable = targets.reject(&:locked)
        target_hashes = targets.map(&:to_h)
        first = targets.first
        {
          'status' => current_status,
          'count' => selection_count,
          'paintable_count' => paintable.length,
          'target_count' => targets.length,
          'skipped_hardware_count' => skipped_hw,
          'summary' => build_summary(current_status, selection_count, targets, paintable, skipped_hw),
          'role_preview' => RoleMapper.summarize_roles(target_hashes),
          'families' => RoleMapper.summarize_families(target_hashes),
          'target' => first ? { 'id' => first.id, 'name' => first.name, 'kind' => first.kind } : nil,
          'targets' => target_hashes,
          :target_objects => targets
        }
      end

      def paintable_targets(model, mapping_options = {}, snapshot: nil)
        snapshot ||= build_snapshot(model, mapping_options)
        return [] unless snapshot.fetch('status') == 'ready'

        snapshot.fetch(:target_objects).reject(&:locked)
      end

      def status(model, _legacy_instance = nil, snapshot: nil)
        return snapshot.fetch('status') if snapshot
        return 'no_model' unless model

        build_snapshot(model).fetch('status')
      end

      def describe(model, _legacy_instance = nil, mapping_options: {}, snapshot: nil)
        snapshot ||= build_snapshot(model, mapping_options)
        snapshot.reject { |key, _| key == :target_objects }
      end

      def describe_instance(instance)
        build_target(instance, identity_transform, instance.locked?).to_h
      end

      def hardware_container?(instance)
        defn = instance.respond_to?(:definition) ? instance.definition : nil
        haystack = [
          instance.respond_to?(:name) ? instance.name.to_s : '',
          defn ? defn.name.to_s : '',
          extract_tag_name(instance)
        ].join(' ').gsub(/[_-]+/, ' ')
        HARDWARE_PATTERN.match?(haystack)
      end

      def collect_targets(instance, parent_transform, parent_locked, acc, skip_hardware: true, skipped_counter: nil)
        if skip_hardware && hardware_container?(instance)
          skipped_counter[:count] += 1 if skipped_counter
          return
        end

        world_transform = combine_transform(parent_transform, instance_transform(instance))
        is_locked = parent_locked || (instance.respond_to?(:locked?) && !!instance.locked?)
        children = container_entities(instance).select { |entity| container?(entity) }

        if children.empty?
          acc << build_target(instance, world_transform, is_locked)
        else
          children.each do |child|
            collect_targets(
              child,
              world_transform,
              is_locked,
              acc,
              skip_hardware: skip_hardware,
              skipped_counter: skipped_counter
            )
          end
        end
      end

      def build_target(instance, world_transform, locked)
        component = instance.is_a?(Sketchup::ComponentInstance)
        defn = instance.respond_to?(:definition) ? instance.definition : nil
        def_name = defn ? defn.name.to_s.strip : ''
        def_id = extract_definition_id(defn)
        name = instance.name.to_s.strip
        name = def_name if name.empty? && component
        name = component ? 'Komponen tanpa nama' : 'Grup tanpa nama' if name.empty?

        tag_name = extract_tag_name(instance)
        dims_mm = compute_dims_mm(instance, world_transform)
        thickness_mm = dims_mm.select { |d| d > 0.0 }.min || 0.0
        area_sq_m = compute_area_sq_m(instance, world_transform, dims_mm)
        face_count = count_faces(instance)

        Target.new(
          instance,
          world_transform,
          instance.persistent_id.to_s,
          name,
          def_name,
          def_id,
          tag_name,
          component ? 'component' : 'group',
          area_sq_m.round(4),
          thickness_mm.round(1),
          dims_mm.map { |d| d.round(1) },
          face_count,
          !!locked,
          nil,
          nil
        )
      end

      def extract_definition_id(defn)
        return '' unless defn

        if defn.respond_to?(:guid)
          guid = defn.guid.to_s.strip
          return guid unless guid.empty?
        end
        defn.object_id.to_s
      end

      def count_faces(instance)
        return 0 unless defined?(Sketchup::Face)

        container_entities(instance).count { |entity| entity.is_a?(Sketchup::Face) }
      end

      def extract_tag_name(instance)
        return '' unless instance.respond_to?(:layer) && instance.layer

        layer = instance.layer
        if layer.respond_to?(:display_name)
          layer.display_name.to_s.strip
        elsif layer.respond_to?(:name)
          layer.name.to_s.strip
        else
          ''
        end
      end

      def compute_dims_mm(instance, world_transform)
        local_bounds = if instance.respond_to?(:definition) && instance.definition&.respond_to?(:bounds)
                         instance.definition.bounds
                       elsif instance.respond_to?(:bounds)
                         instance.bounds
                       end

        if local_bounds && (!local_bounds.respond_to?(:empty?) || !local_bounds.empty?)
          dx = local_bounds.width.to_f
          dy = local_bounds.height.to_f
          dz = local_bounds.depth.to_f
          if world_transform && defined?(Geom::Vector3d)
            vx = Geom::Vector3d.new(dx, 0.0, 0.0).transform(world_transform).length
            vy = Geom::Vector3d.new(0.0, dy, 0.0).transform(world_transform).length
            vz = Geom::Vector3d.new(0.0, 0.0, dz).transform(world_transform).length
            return [vx * INCH_TO_MM, vy * INCH_TO_MM, vz * INCH_TO_MM]
          end
          return [dx * INCH_TO_MM, dy * INCH_TO_MM, dz * INCH_TO_MM]
        end

        [0.0, 0.0, 0.0]
      end

      def compute_area_sq_m(instance, world_transform, dims_mm)
        faces = container_entities(instance).select { |entity| defined?(Sketchup::Face) && entity.is_a?(Sketchup::Face) }
        if !faces.empty?
          total_sq_in = faces.sum do |face|
            if world_transform && face.method(:area).arity != 0
              face.area(world_transform).to_f
            else
              face.area.to_f * transform_area_scale(world_transform)
            end
          end
          return total_sq_in * SQ_INCH_TO_SQ_M
        end

        w, d, h = dims_mm
        return 0.0 if w <= 0.0 && d <= 0.0 && h <= 0.0

        2.0 * ((w * d) + (d * h) + (w * h)) / 1_000_000.0
      end

      def identity_transform
        defined?(Geom::Transformation) ? Geom::Transformation.new : nil
      end

      def instance_transform(instance)
        return instance.transformation if instance.respond_to?(:transformation) && instance.transformation

        identity_transform
      end

      def combine_transform(parent, child)
        return child unless parent
        return parent unless child

        parent * child
      end

      def transform_area_scale(transform)
        return 1.0 unless transform && defined?(Geom::Vector3d)

        sx = Geom::Vector3d.new(1.0, 0.0, 0.0).transform(transform).length
        sy = Geom::Vector3d.new(0.0, 1.0, 0.0).transform(transform).length
        sz = Geom::Vector3d.new(0.0, 0.0, 1.0).transform(transform).length
        ((sx * sy) + (sy * sz) + (sx * sz)) / 3.0
      end

      def build_summary(status, root_count, targets, paintable, skipped_hw = 0)
        case status
        when 'no_model'
          'Belum ada model terbuka.'
        when 'edit_context'
          'Keluar dari mode edit grup untuk mewarnai.'
        when 'selection_required'
          'Pilih satu atau beberapa grup/komponen.'
        when 'locked'
          "#{targets.length} target terkunci."
        else
          locked_count = targets.length - paintable.length
          base = if root_count == 1 && targets.length == 1
                   targets.first.name
                 elsif root_count == 1
                   "#{targets.length} panel di dalam seleksi"
                 else
                   "#{root_count} pilihan (#{targets.length} target)"
                 end
          summary = locked_count.positive? ? "#{base} · #{paintable.length} siap, #{locked_count} terkunci" : "#{base} · #{paintable.length} siap"
          skipped_hw.positive? ? "#{summary} · #{skipped_hw} hardware dilewati" : summary
        end
      end
    end
  end
end
