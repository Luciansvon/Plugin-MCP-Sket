# frozen_string_literal: true

# Identical group finder/merger and prefix-to-Tag synchronization for Sket Namer.
module PulginNamer
  module Core
    module GeometryTools
      SIZE_TOLERANCE_MM = 0.5
      DEFAULT_NAME_PATTERN = /\A(?:group|grup|component(?:#\d+)?|komponen(?:#\d+)?|grup tanpa nama)\z/i.freeze
      PREFIX_SPLIT_PATTERN = /[\s_-]+/.freeze

      module_function

      def find_identical_groups(model, reference_entity_or_path = nil)
        return { ok: false, error: 'no_active_model', message: 'Buka model SketchUp terlebih dahulu.' } unless model && model.valid?

        ref, target_set, prefix = resolve_reference_context(model, reference_entity_or_path)
        unless ref && ref.valid? && Inspector.container_entity?(ref)
          return { ok: false, error: 'not_found', message: 'Pilih satu grup atau komponen acuan di SketchUp terlebih dahulu.' }
        end

        ref_sig = signature_for(ref)
        ref_local = local_sizes_mm(ref)

        matches = []
        rotated_count = 0
        target_set.each do |ent|
          next unless ent && ent.valid? && ent.is_a?(Sketchup::Group)
          next if ent.respond_to?(:locked?) && ent.locked?
          next unless signature_for(ent) == ref_sig

          ent_local = local_sizes_mm(ent)
          same_orientation = local_sizes_match?(ref_local, ent_local)
          rotated_count += 1 unless same_orientation

          pid_path = (prefix + [ent]).map(&:persistent_id).join('.')
          matches << {
            id: ent.persistent_id.to_s,
            path: pid_path,
            name: Inspector.display_name(ent),
            same_orientation: same_orientation
          }
        end

        {
          ok: true,
          reference_name: Inspector.display_name(ref),
          match_count: matches.length,
          mergeable_count: matches.count { |m| m[:same_orientation] },
          rotated_count: rotated_count,
          paths: matches.map { |m| m[:path] },
          groups: matches
        }
      end

      def merge_identical_groups(model, reference_entity_or_path = nil, component_name: nil, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model SketchUp terlebih dahulu.' } unless model && model.valid?

        ref, target_set, _prefix = resolve_reference_context(model, reference_entity_or_path)
        unless ref && ref.valid? && ref.is_a?(Sketchup::Group)
          return { ok: false, error: 'invalid_arguments', message: 'Pilih satu grup acuan (bukan komponen) yang ingin digabung.' }
        end
        if ref.respond_to?(:locked?) && ref.locked?
          return { ok: false, error: 'group_locked', message: 'Grup acuan terkunci. Buka kunci terlebih dahulu.' }
        end

        ref_sig = signature_for(ref)
        ref_local = local_sizes_mm(ref)

        candidates = []
        skipped_rotated = 0
        target_set.each do |ent|
          next unless ent && ent.valid? && ent.is_a?(Sketchup::Group)
          next if ent.respond_to?(:locked?) && ent.locked?
          next unless signature_for(ent) == ref_sig

          if local_sizes_match?(ref_local, local_sizes_mm(ent))
            candidates << ent
          else
            skipped_rotated += 1
          end
        end

        if candidates.length < 2
          msg = if skipped_rotated.positive?
                  "Ditemukan #{skipped_rotated} grup mirip tetapi orientasi sumbu lokalnya berbeda sehingga dilewati agar bentuk model aman."
                else
                  'Minimal harus ada 2 grup kembar dengan orientasi sama di konteks aktif untuk digabung.'
                end
          return { ok: false, error: 'not_enough_matches', message: msg }
        end

        ordered = [ref] + candidates.reject { |g| g.equal?(ref) }
        clean_def_name = component_name.to_s.strip
        clean_def_name = Inspector.display_name(ref) if clean_def_name.empty?
        clean_def_name = 'Komponen_Gabungan' if DEFAULT_NAME_PATTERN.match?(clean_def_name)

        merged_count = 0
        target_def = nil

        Namer.run_operation(model, 'Sket Namer: Gabung Grup Kembar', manage_operation) do
          primary = ordered.first
          primary_name = primary.name.to_s
          primary_vis_state = Inspector.read_vis_state(primary)
          primary_visible = primary.respond_to?(:visible?) ? primary.visible? : true
          instance = primary.to_component
          target_def = instance.definition
          target_def.name = clean_def_name if target_def.respond_to?(:name=)
          instance.name = primary_name if instance.respond_to?(:name=) && !primary_name.empty?
          instance.visible = primary_visible if instance.respond_to?(:visible=)
          if primary_vis_state == 'ghost'
            Inspector.mark_ghost_explicit(instance)
          else
            Inspector.clear_ghost_tracking(instance)
          end
          target_bb = target_def.respond_to?(:bounds) ? target_def.bounds : Inspector.local_bounds(instance)
          merged_count = 1

          ordered.drop(1).each do |other|
            next unless other.valid?

            other_bb = Inspector.local_bounds(other)
            copy_tr = other.transformation
            if target_bb && target_bb.valid? && !target_bb.empty? && other_bb && other_bb.valid? && !other_bb.empty?
              delta = Geom::Vector3d.new(
                other_bb.min.x - target_bb.min.x,
                other_bb.min.y - target_bb.min.y,
                other_bb.min.z - target_bb.min.z
              )
              if delta.x.abs > 1e-6 || delta.y.abs > 1e-6 || delta.z.abs > 1e-6
                copy_tr = copy_tr * Geom::Transformation.translation(delta)
              end
            end

            other_name = other.name.to_s
            other_layer = other.respond_to?(:layer) ? other.layer : nil
            other_mat = other.respond_to?(:material) ? other.material : nil
            other_vis_state = Inspector.read_vis_state(other)
            other_visible = other.respond_to?(:visible?) ? other.visible? : true
            saved_attrs = copy_dictionaries(other)

            new_inst = target_set.add_instance(target_def, copy_tr)
            if new_inst
              new_inst.name = other_name unless other_name.empty?
              new_inst.layer = other_layer if other_layer && new_inst.respond_to?(:layer=)
              new_inst.material = other_mat if other_mat && new_inst.respond_to?(:material=)
              restore_dictionaries(new_inst, saved_attrs)
              new_inst.visible = other_visible if new_inst.respond_to?(:visible=)
              if other_vis_state == 'ghost'
                new_inst.set_attribute(Inspector::VIS_DICT, 'vis_state', 'ghost') if new_inst.respond_to?(:set_attribute)
                Inspector.mark_ghost_explicit(new_inst)
              else
                Inspector.clear_ghost_tracking(new_inst)
              end
              other.erase! if other.respond_to?(:erase!)
              merged_count += 1
            end
          end
        end

        {
          ok: true,
          merged_count: merged_count,
          skipped_rotated_count: skipped_rotated,
          component_name: target_def ? target_def.name.to_s : clean_def_name
        }
      end

      def sync_names_to_tags(model, scope: 'all', manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model SketchUp terlebih dahulu.' } unless model && model.valid?

        scope_str = scope.to_s.downcase
        unless %w[all selection].include?(scope_str)
          return { ok: false, error: 'invalid_arguments', message: 'scope harus all atau selection.' }
        end

        targets = []
        if scope_str == 'selection'
          model.selection.each do |ent|
            targets << ent if ent && ent.valid? && Inspector.container_entity?(ent)
          end
          if targets.empty?
            return { ok: false, error: 'not_found', message: 'Pilih minimal satu grup atau komponen di layar terlebih dahulu.' }
          end
        else
          collect_all_containers(model.entities, targets, {})
        end

        updated_count = 0
        skipped_locked = 0
        created_tags = []
        layers = model.respond_to?(:layers) ? model.layers : nil
        return { ok: false, error: 'unsupported_action', message: 'API Tag tidak tersedia di host ini.' } unless layers

        Namer.run_operation(model, 'Sket Namer: Sinkron Nama ke Tag', manage_operation) do
          targets.each do |ent|
            next unless ent && ent.valid?

            if ent.respond_to?(:locked?) && ent.locked?
              skipped_locked += 1
              next
            end

            prefix = extract_tag_prefix(ent)
            next unless prefix

            existing = layers[prefix]
            unless existing
              existing = layers.add(prefix)
              created_tags << prefix if existing
            end
            next unless existing && ent.respond_to?(:layer=)

            if !ent.layer.equal?(existing)
              ent.layer = existing
              updated_count += 1
            end
          end
        end

        {
          ok: true,
          updated_count: updated_count,
          created_tags: created_tags.uniq,
          skipped_locked_count: skipped_locked
        }
      end

      def extract_tag_prefix(entity)
        raw = entity.respond_to?(:name) ? entity.name.to_s.strip : ''
        if raw.empty? && entity.respond_to?(:definition) && entity.definition
          raw = entity.definition.name.to_s.strip
        end
        return nil if raw.empty? || DEFAULT_NAME_PATTERN.match?(raw)

        token = raw.split(PREFIX_SPLIT_PATTERN).first.to_s.strip
        # Strip trailing digits from sequential names without separator (e.g., "Pintu01" -> "Pintu")
        token = token.sub(/\d+\z/, '').strip if token.match?(/\A[A-Za-z]+\d+\z/)
        return nil if token.length < 2 || /\A\d+\z/.match?(token) || DEFAULT_NAME_PATTERN.match?(token)

        token[0, 40]
      end

      def signature_for(entity)
        dims = local_sizes_mm(entity).sort.map { |v| (v * 2.0).round }
        defn = entity.respond_to?(:definition) ? entity.definition : nil
        return [dims, 0, 0, 0.0, 0] unless defn

        faces = defn.entities.grep(Sketchup::Face)
        edges = defn.entities.grep(Sketchup::Edge)
        children = defn.entities.count { |c| c.valid? && Inspector.container_entity?(c) }
        area = faces.sum { |f| f.respond_to?(:area) ? f.area.to_f : 0.0 }.round(2)
        [dims, faces.length, edges.length, area, children]
      end

      def local_sizes_mm(entity)
        bb = Inspector.local_bounds(entity)
        return [0.0, 0.0, 0.0] unless bb && bb.valid? && !bb.empty?

        sx, sy, sz = Inspector.scale_factors(entity.transformation)
        [
          ((bb.max.x - bb.min.x).abs * sx * Inspector::MM_PER_INCH).round(2),
          ((bb.max.y - bb.min.y).abs * sy * Inspector::MM_PER_INCH).round(2),
          ((bb.max.z - bb.min.z).abs * sz * Inspector::MM_PER_INCH).round(2)
        ]
      end

      def local_sizes_match?(a, b)
        a.zip(b).all? { |va, vb| (va - vb).abs <= SIZE_TOLERANCE_MM }
      end

      def resolve_reference(model, ref)
        if ref.nil? || ref.to_s.strip.empty?
          return model.selection.find { |e| e.valid? && Inspector.container_entity?(e) }
        end

        return ref if Inspector.container_entity?(ref)

        ent, _path = Inspector.resolve_target(model, entity_path: ref.to_s)
        ent
      end

      def resolve_reference_context(model, ref)
        active_set = model.respond_to?(:active_entities) ? model.active_entities : model.entities
        active_prefix = model.respond_to?(:active_path) && model.active_path ? model.active_path.to_a : []

        if ref.nil? || ref.to_s.strip.empty?
          ent = model.selection.find { |e| e.valid? && Inspector.container_entity?(e) }
          return [ent, active_set, active_prefix]
        end

        if ref.respond_to?(:to_a) && !ref.is_a?(String)
          nodes = ref.to_a
          ent = nodes.last
          parent_set = nodes.length > 1 ? container_entities_for(nodes[-2]) : model.entities
          return [ent, parent_set || active_set, nodes[0...-1]]
        end

        if Inspector.container_entity?(ref)
          if active_set.include?(ref)
            return [ref, active_set, active_prefix]
          end
          if ref.respond_to?(:parent) && ref.parent && ref.parent.respond_to?(:entities)
            return [ref, ref.parent.entities, find_prefix_for(model.entities, ref, [], {}) || []]
          end
          found_set, found_prefix = find_parent_entities(model.entities, ref, [], {})
          return [ref, found_set || active_set, found_prefix || []]
        end

        ent, inst_path = Inspector.resolve_target(model, entity_path: ref.to_s)
        nodes = inst_path.respond_to?(:to_a) ? inst_path.to_a : Array(inst_path)
        parent_set = nodes.length > 1 ? container_entities_for(nodes[-2]) : model.entities
        [ent, parent_set || model.entities, nodes[0...-1]]
      end

      def container_entities_for(container)
        return container.entities if container.is_a?(Sketchup::Group)
        return container.definition.entities if container.respond_to?(:definition) && container.definition

        nil
      end

      def find_parent_entities(entities, target, prefix, visited_defs)
        return [entities, prefix] if entities.include?(target)

        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          res_set, res_prefix = find_parent_entities(defn.entities, target, prefix + [ent], visited_defs)
          visited_defs.delete(defn.entityID)
          return [res_set, res_prefix] if res_set
        end
        [nil, nil]
      end

      def find_prefix_for(entities, target, prefix, visited_defs)
        return prefix if entities.include?(target)

        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          res = find_prefix_for(defn.entities, target, prefix + [ent], visited_defs)
          visited_defs.delete(defn.entityID)
          return res if res
        end
        nil
      end

      def collect_all_containers(entities, out, visited_defs)
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          out << ent
          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          collect_all_containers(defn.entities, out, visited_defs)
        end
      end

      def copy_dictionaries(entity)
        result = {}
        %w[pulgin_namer bima_bom].each do |dict_name|
          next unless entity.respond_to?(:attribute_dictionary)

          dict = entity.attribute_dictionary(dict_name)
          next unless dict

          result[dict_name] = dict.each_with_object({}) { |(k, v), acc| acc[k] = v }
        end
        result
      end

      def restore_dictionaries(entity, saved)
        return unless saved.is_a?(Hash) && entity.respond_to?(:set_attribute)

        saved.each do |dict_name, pairs|
          pairs.each { |k, v| entity.set_attribute(dict_name, k, v) }
        end
      end
    end
  end
end
