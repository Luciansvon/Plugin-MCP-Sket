# frozen_string_literal: true

require 'json'

# 3-stage visibility controller (Solid, Ghost Wireframe, Hidden), isolation, presets, A/B switcher, and loose radar.
module PulginNamer
  module Core
    module VisibilityManager
      DICT_NAME = 'pulgin_namer'.freeze
      STATES = %w[solid ghost hidden].freeze
      MAX_PRESETS = 4

      module_function

      def cycle_state(model, entity_or_path, manage_operation: true)
        entity = resolve_entity(model, entity_or_path)
        return { ok: false, error: 'not_found', message: 'Objek tidak ditemukan.' } unless entity && entity.valid?

        current = Inspector.read_vis_state(entity)
        next_idx = (STATES.index(current).to_i + 1) % STATES.length
        next_state = STATES[next_idx]
        apply_state(model, entity, next_state, manage_operation: manage_operation)
      end

      def apply_state(model, entity_or_path, state, manage_operation: true)
        state_str = state.to_s.downcase
        unless STATES.include?(state_str)
          return { ok: false, error: 'invalid_arguments', message: 'Status tampilan harus solid, ghost, atau hidden.' }
        end

        entity = resolve_entity(model, entity_or_path)
        return { ok: false, error: 'not_found', message: 'Objek tidak ditemukan.' } unless entity && entity.valid?
        if entity.respond_to?(:locked?) && entity.locked?
          return { ok: false, error: 'group_locked', message: 'Grup terkunci. Buka kunci sebelum mengubah tampilan.' }
        end

        run_operation(model, 'Sket Namer: Ubah Tampilan', manage_operation) do
          write_state(entity, state_str)
        end

        {
          ok: true,
          id: entity.respond_to?(:persistent_id) ? entity.persistent_id.to_s : entity.entityID.to_s,
          vis_state: state_str,
          visible: state_str == 'solid'
        }
      end

      def apply_bulk_state(model, paths, state, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        state_str = state.to_s.downcase
        unless STATES.include?(state_str)
          return { ok: false, error: 'invalid_arguments', message: 'Status tampilan harus solid, ghost, atau hidden.' }
        end

        path_list = Array(paths).map(&:to_s).reject(&:empty?).uniq
        return { ok: false, error: 'invalid_arguments', message: 'Tidak ada objek yang dipilih untuk diubah.' } if path_list.empty?

        updated = 0
        skipped_locked = 0
        seen_ids = {}

        run_operation(model, 'Sket Namer: Ubah Tampilan Massal', manage_operation) do
          path_list.each do |path_str|
            entity = resolve_entity(model, path_str)
            next unless entity && entity.valid?
            next if seen_ids[entity.entityID]

            seen_ids[entity.entityID] = true
            if entity.respond_to?(:locked?) && entity.locked?
              skipped_locked += 1
              next
            end

            write_state(entity, state_str)
            updated += 1
          end
        end

        {
          ok: true,
          vis_state: state_str,
          updated_count: updated,
          skipped_locked_count: skipped_locked
        }
      end

      # Use within an existing SketchUp undo operation, such as an MCP command.
      def write_state(entity, state)
        entity.set_attribute(DICT_NAME, 'vis_state', state)
        entity.visible = (state == 'solid')
        if state == 'ghost'
          Inspector.mark_ghost_explicit(entity)
        else
          Inspector.clear_ghost_tracking(entity)
        end
      end

      def unhide_all_deep(model, include_layers: false, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        count = 0
        hidden_layers = {}
        layers_revealed = 0

        run_operation(model, 'Sket Namer: Tampilkan Semua', manage_operation) do
          clear_isolation_snapshot(model)
          clear_loose_radar_snapshot(model)
          count = unhide_recursive(model.entities, {}, hidden_layers, include_layers)
          if include_layers
            hidden_layers.each_value do |layer|
              next unless layer && layer.respond_to?(:visible=) && !layer.visible?

              layer.visible = true
              layers_revealed += 1
            end
          end
        end

        remaining_hidden_layers = include_layers ? [] : hidden_layers.keys
        {
          ok: true,
          revealed_count: count,
          hidden_layers_count: remaining_hidden_layers.length,
          hidden_layers: remaining_hidden_layers,
          layers_revealed_count: layers_revealed
        }
      end

      def unhide_recursive(entities, visited_defs = {}, hidden_layers = {}, include_layers = false)
        count = 0
        entities.each do |ent|
          next unless ent && ent.valid?

          if Inspector.container_entity?(ent)
            if ent.respond_to?(:layer) && ent.layer && ent.layer.respond_to?(:visible?) && !ent.layer.visible?
              hidden_layers[ent.layer.name.to_s] = ent.layer
            end
            locked = ent.respond_to?(:locked?) && ent.locked?
            state = Inspector.read_vis_state(ent)
            if !locked && (!ent.visible? || state != 'solid')
              write_state(ent, 'solid')
              count += 1
            end
            defn = ent.respond_to?(:definition) ? ent.definition : nil
            if defn && !visited_defs[defn.entityID]
              visited_defs[defn.entityID] = true
              count += unhide_recursive(defn.entities, visited_defs, hidden_layers, include_layers)
            end
          elsif !ent.visible? && !(ent.respond_to?(:locked?) && ent.locked?)
            ent.visible = true
            count += 1
          end
        end
        count
      end

      def count_hidden_layer_containers(model)
        return 0 unless model && model.valid?

        hidden = {}
        collect_hidden_layers_recursive(model.entities, hidden, {})
        hidden.length
      end

      def collect_ghost_paths(model)
        return [] unless model && model.valid?

        ghosts = []
        collect_ghosts_recursive(model.entities, [], ghosts, {})
        ghosts
      end

      def isolation_active?(model)
        return false unless model && model.valid?

        raw = model.get_attribute(DICT_NAME, 'isolation_snapshot', nil)
        raw.is_a?(String) && !raw.empty?
      end

      def isolate_targets(model, target_entities_or_paths, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        resolved_paths = resolve_isolation_paths(model, target_entities_or_paths)
        if resolved_paths.empty?
          return { ok: false, error: 'invalid_arguments', message: 'Pilih minimal satu grup atau komponen untuk diisolasi.' }
        end

        keep_paths = {}
        parent_scopes = {}

        resolved_paths.each do |inst_path|
          chain = inst_path.to_a
          chain.each_with_index do |node, idx|
            sub_pids = chain[0..idx].map(&:persistent_id).join('.')
            keep_paths[sub_pids] = true
            parent_chain = idx.zero? ? [] : chain[0...idx]
            parent_key = parent_chain.map(&:persistent_id).join('.')
            parent_entities = idx.zero? ? model.entities : container_entities(parent_chain.last)
            parent_scopes[parent_key] ||= [parent_chain, parent_entities] if parent_entities
          end
        end

        existing_snapshot = parse_preset(model.get_attribute(DICT_NAME, 'isolation_snapshot', nil))
        snapshot = existing_snapshot.is_a?(Hash) ? existing_snapshot.dup : {}
        run_operation(model, 'Sket Namer: Isolasi Pilihan', manage_operation) do
          parent_scopes.each do |parent_key, (_parent_chain, entities)|
            entities.each do |ent|
              next unless ent && ent.valid? && Inspector.container_entity?(ent)

              full_key = parent_key.empty? ? ent.persistent_id.to_s : "#{parent_key}.#{ent.persistent_id}"
              snapshot[full_key] ||= Inspector.read_vis_state(ent)
              next if ent.respond_to?(:locked?) && ent.locked?

              next_state = keep_paths[full_key] ? 'solid' : 'hidden'
              write_state(ent, next_state)
            end
          end
          model.set_attribute(DICT_NAME, 'isolation_snapshot', JSON.generate(snapshot))
        end

        { ok: true, isolated_count: resolved_paths.length }
      end

      def restore_isolation(model, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        raw = model.get_attribute(DICT_NAME, 'isolation_snapshot', nil)
        return { ok: false, error: 'not_found', message: 'Mode isolasi tidak sedang aktif.' } unless raw.is_a?(String) && !raw.empty?

        snapshot = JSON.parse(raw)
        restored = 0
        run_operation(model, 'Sket Namer: Kembalikan Isolasi', manage_operation) do
          snapshot.each do |pid_path, prev_state|
            next unless STATES.include?(prev_state)

            path = Inspector.resolve_path(model, pid_path.to_s)
            ent = Inspector.path_leaf(path)
            next unless ent && ent.valid?
            next if ent.respond_to?(:locked?) && ent.locked?

            write_state(ent, prev_state)
            restored += 1
          end
          clear_isolation_snapshot(model)
        end

        { ok: true, restored_count: restored }
      rescue JSON::ParserError
        clear_isolation_snapshot(model)
        { ok: false, error: 'invalid_state', message: 'Data isolasi sebelumnya rusak dan telah dibersihkan.' }
      end

      def loose_radar_active?(model)
        return false unless model && model.valid?

        raw = model.get_attribute(DICT_NAME, 'loose_radar_snapshot', nil)
        raw.is_a?(String) && !raw.empty?
      end

      def toggle_loose_radar(model, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        raw = model.get_attribute(DICT_NAME, 'loose_radar_snapshot', nil)
        if raw.is_a?(String) && !raw.empty?
          snapshot = JSON.parse(raw)
          restored = 0
          run_operation(model, 'Sket Namer: Matikan Radar Geometri Lepas', manage_operation) do
            model.entities.each do |ent|
              next unless ent && ent.valid? && Inspector.container_entity?(ent)
              next if ent.respond_to?(:locked?) && ent.locked?

              prev = snapshot[ent.persistent_id.to_s]
              if STATES.include?(prev)
                write_state(ent, prev)
                restored += 1
              end
            end
            clear_loose_radar_snapshot(model)
          end
          return { ok: true, active: false, restored_count: restored }
        end

        snapshot = {}
        hidden_count = 0
        run_operation(model, 'Sket Namer: Aktifkan Radar Geometri Lepas', manage_operation) do
          model.entities.each do |ent|
            next unless ent && ent.valid? && Inspector.container_entity?(ent)

            snapshot[ent.persistent_id.to_s] = Inspector.read_vis_state(ent)
            next if ent.respond_to?(:locked?) && ent.locked?

            write_state(ent, 'hidden')
            hidden_count += 1
          end
          model.set_attribute(DICT_NAME, 'loose_radar_snapshot', JSON.generate(snapshot))
        end
        { ok: true, active: true, hidden_count: hidden_count }
      rescue JSON::ParserError
        clear_loose_radar_snapshot(model)
        { ok: false, error: 'invalid_state', message: 'Data radar sebelumnya rusak dan telah dibersihkan.' }
      end

      def list_presets(model)
        return default_presets unless model && model.valid?

        (1..MAX_PRESETS).map do |slot|
          raw = model.get_attribute(DICT_NAME, "preset_#{slot}", nil)
          parsed = parse_preset(raw)
          if parsed
            {
              slot: slot,
              label: parsed['label'].to_s,
              count: parsed['states'].is_a?(Hash) ? parsed['states'].length : 0,
              saved: true
            }
          else
            {
              slot: slot,
              label: default_preset_label(slot),
              count: 0,
              saved: false
            }
          end
        end
      end

      def save_preset(model, slot, label = nil, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        slot_num = slot.to_i
        unless (1..MAX_PRESETS).cover?(slot_num)
          return { ok: false, error: 'invalid_arguments', message: 'Slot setelan harus antara 1 dan 4.' }
        end

        states = {}
        collect_state_map(model.entities, [], states, {})
        existing = parse_preset(model.get_attribute(DICT_NAME, "preset_#{slot_num}", nil))
        clean_label = label.to_s.strip
        clean_label = existing['label'].to_s.strip if clean_label.empty? && existing && existing['label']
        clean_label = default_preset_label(slot_num) if clean_label.empty?
        payload = { 'label' => clean_label[0, 32], 'states' => states }

        run_operation(model, "Sket Namer: Simpan Setelan #{slot_num}", manage_operation) do
          model.set_attribute(DICT_NAME, "preset_#{slot_num}", JSON.generate(payload))
        end

        { ok: true, slot: slot_num, label: payload['label'], count: states.length }
      end

      def rename_preset(model, slot, new_label, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        slot_num = slot.to_i
        unless (1..MAX_PRESETS).cover?(slot_num)
          return { ok: false, error: 'invalid_arguments', message: 'Slot setelan harus antara 1 dan 4.' }
        end

        raw = model.get_attribute(DICT_NAME, "preset_#{slot_num}", nil)
        parsed = parse_preset(raw)
        unless parsed && parsed['states'].is_a?(Hash)
          return { ok: false, error: 'not_found', message: "Setelan #{slot_num} belum disimpan." }
        end

        clean_label = new_label.to_s.strip[0, 32]
        if clean_label.empty?
          return { ok: false, error: 'invalid_arguments', message: 'Nama setelan tidak boleh kosong.' }
        end

        parsed['label'] = clean_label
        run_operation(model, "Sket Namer: Ubah Nama Setelan #{slot_num}", manage_operation) do
          model.set_attribute(DICT_NAME, "preset_#{slot_num}", JSON.generate(parsed))
        end

        { ok: true, slot: slot_num, label: clean_label }
      end

      def delete_preset(model, slot, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        slot_num = slot.to_i
        unless (1..MAX_PRESETS).cover?(slot_num)
          return { ok: false, error: 'invalid_arguments', message: 'Slot setelan harus antara 1 dan 4.' }
        end

        run_operation(model, "Sket Namer: Hapus Setelan #{slot_num}", manage_operation) do
          model.set_attribute(DICT_NAME, "preset_#{slot_num}", nil)
        end

        { ok: true, slot: slot_num }
      end

      def apply_preset(model, slot, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        slot_num = slot.to_i
        unless (1..MAX_PRESETS).cover?(slot_num)
          return { ok: false, error: 'invalid_arguments', message: 'Slot setelan harus antara 1 dan 4.' }
        end

        raw = model.get_attribute(DICT_NAME, "preset_#{slot_num}", nil)
        parsed = parse_preset(raw)
        unless parsed && parsed['states'].is_a?(Hash)
          return { ok: false, error: 'not_found', message: "Setelan #{slot_num} belum pernah disimpan pada model ini." }
        end

        states = parsed['states']
        applied = 0
        applied_entity_ids = {}
        run_operation(model, "Sket Namer: Terapkan Setelan #{slot_num}", manage_operation) do
          apply_state_map(model.entities, [], states, {}, applied_entity_ids) { applied += 1 }
        end

        { ok: true, slot: slot_num, label: parsed['label'], applied_count: applied }
      end

      def list_ab_options(model)
        return [] unless model && model.valid?

        groups = {}
        collect_ab_recursive(model.entities, [], [], groups, {})

        options = []
        groups.each do |key, entry|
          next unless entry[:a] && entry[:b]

          state_a = Inspector.read_vis_state(entry[:a][:entity])
          state_b = Inspector.read_vis_state(entry[:b][:entity])
          active = if state_a == 'solid' && state_b != 'solid'
                     'A'
                   elsif state_b == 'solid' && state_a != 'solid'
                     'B'
                   elsif state_a == 'solid' && state_b == 'solid'
                     'both'
                   else
                     'none'
                   end

          options << {
            key: key,
            label: entry[:label],
            context: entry[:context],
            path_a: entry[:a][:path],
            path_b: entry[:b][:path],
            active: active
          }
        end
        options
      end

      def switch_ab_option(model, key, choice, manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model terlebih dahulu.' } unless model && model.valid?

        choice_up = choice.to_s.strip.upcase
        unless %w[A B].include?(choice_up)
          return { ok: false, error: 'invalid_arguments', message: 'Pilihan desain harus A atau B.' }
        end

        pair = list_ab_options(model).find { |opt| opt[:key] == key.to_s || opt[:label].casecmp?(key.to_s) }
        unless pair
          return { ok: false, error: 'not_found', message: 'Pasangan Opsi A/B tidak ditemukan.' }
        end

        ent_a = resolve_entity(model, pair[:path_a])
        ent_b = resolve_entity(model, pair[:path_b])
        return { ok: false, error: 'not_found', message: 'Salah satu objek Opsi A/B hilang.' } unless ent_a && ent_b

        if (ent_a.respond_to?(:locked?) && ent_a.locked?) || (ent_b.respond_to?(:locked?) && ent_b.locked?)
          return { ok: false, error: 'group_locked', message: 'Salah satu objek Opsi A/B terkunci.' }
        end

        run_operation(model, "Sket Namer: Pilih Opsi #{choice_up}", manage_operation) do
          write_state(ent_a, choice_up == 'A' ? 'solid' : 'hidden')
          write_state(ent_b, choice_up == 'B' ? 'solid' : 'hidden')
        end

        { ok: true, key: pair[:key], label: pair[:label], active: choice_up }
      end

      def resolve_entity(model, entity_or_path)
        return entity_or_path if entity_or_path.respond_to?(:visible=) && entity_or_path.valid?

        if entity_or_path.is_a?(String)
          path = Inspector.resolve_path(model, entity_or_path)
          leaf = Inspector.path_leaf(path)
          return leaf if leaf

          ent, _p = Inspector.resolve_target(model, group_id: entity_or_path)
          return ent
        end

        if entity_or_path.is_a?(Integer)
          ent, _p = Inspector.resolve_target(model, group_id: entity_or_path.to_s)
          return ent
        end

        nil
      end

      def resolve_isolation_paths(model, targets)
        active_prefix = model.respond_to?(:active_path) && model.active_path ? model.active_path.to_a : []
        active_entities = model.respond_to?(:active_entities) ? model.active_entities : model.entities

        out = []
        Array(targets).each do |item|
          if item.is_a?(Sketchup::InstancePath)
            leaf = Inspector.path_leaf(item)
            out << item if Inspector.path_valid?(item) && Inspector.container_entity?(leaf)
          elsif item.is_a?(String)
            p = Inspector.resolve_path(model, item)
            out << p if Inspector.path_valid?(p)
          elsif item && item.valid? && Inspector.container_entity?(item)
            if active_prefix.any? && active_entities.include?(item)
              out << Inspector.build_instance_path(active_prefix + [item])
            elsif model.entities.include?(item)
              out << Inspector.build_instance_path([item])
            else
              root = top_level_ancestor(model, item)
              out << Inspector.build_instance_path([root]) if root
            end
          end
        end
        out
      end

      def container_entities(container)
        return container.entities if container.is_a?(Sketchup::Group)
        return container.definition.entities if container.respond_to?(:definition) && container.definition

        nil
      end

      def clear_isolation_snapshot(model)
        model.set_attribute(DICT_NAME, 'isolation_snapshot', nil)
      end

      def clear_loose_radar_snapshot(model)
        model.set_attribute(DICT_NAME, 'loose_radar_snapshot', nil)
      end

      def top_level_ancestor(model, entity)
        return entity if model.entities.include?(entity)

        model.entities.find do |root|
          root.valid? && Inspector.container_entity?(root) && contains_entity?(root, entity, {})
        end
      end

      def contains_entity?(container, target, visited_defs)
        defn = container.respond_to?(:definition) ? container.definition : nil
        return false unless defn && !visited_defs[defn.entityID]

        visited_defs[defn.entityID] = true
        defn.entities.each do |ent|
          return true if ent.equal?(target)
          next unless Inspector.container_entity?(ent)
          return true if contains_entity?(ent, target, visited_defs)
        end
        false
      end

      def collect_ghosts_recursive(entities, chain, ghosts, visited_defs)
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          next_chain = chain + [ent]
          if Inspector.read_vis_state(ent) == 'ghost'
            ghosts << Sketchup::InstancePath.new(next_chain)
          end

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          collect_ghosts_recursive(defn.entities, next_chain, ghosts, visited_defs)
          visited_defs.delete(defn.entityID)
        end
      end

      def collect_hidden_layers_recursive(entities, hidden_layers, visited_defs)
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          if ent.respond_to?(:layer) && ent.layer && ent.layer.respond_to?(:visible?) && !ent.layer.visible?
            hidden_layers[ent.layer.name.to_s] = true
          end
          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          collect_hidden_layers_recursive(defn.entities, hidden_layers, visited_defs)
          visited_defs.delete(defn.entityID)
        end
      end

      def collect_state_map(entities, parents, out, visited_defs)
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          path_ids = parents + [ent.persistent_id]
          out[path_ids.join('.')] = Inspector.read_vis_state(ent)

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          collect_state_map(defn.entities, path_ids, out, visited_defs)
          visited_defs.delete(defn.entityID)
        end
      end

      def apply_state_map(entities, parents, states, visited_defs, applied_ids = {}, &on_apply)
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          path_ids = parents + [ent.persistent_id]
          key = path_ids.join('.')
          if STATES.include?(states[key]) && !applied_ids[ent.entityID] && !(ent.respond_to?(:locked?) && ent.locked?)
            applied_ids[ent.entityID] = true
            write_state(ent, states[key])
            on_apply&.call
          end

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          apply_state_map(defn.entities, path_ids, states, visited_defs, applied_ids, &on_apply)
          visited_defs.delete(defn.entityID)
        end
      end

      def collect_ab_recursive(entities, parents, parent_names, groups, visited_defs)
        parent_key = parents.join('.')
        context_str = parent_names.join(' / ')
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          path_ids = parents + [ent.persistent_id]
          raw = ent.respond_to?(:name) ? ent.name.to_s.strip : ''
          name = raw.empty? ? Inspector.display_name(ent) : raw
          if (m = /\A(.+)_(A|B)\z/i.match(name))
            base = m[1].strip
            side = m[2].downcase.to_sym
            group_key = "#{parent_key}|#{base.downcase}"
            groups[group_key] ||= { label: base, context: context_str, a: nil, b: nil }
            groups[group_key][side] ||= { entity: ent, path: path_ids.join('.') }
          end

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          collect_ab_recursive(defn.entities, path_ids, parent_names + [name], groups, visited_defs)
          visited_defs.delete(defn.entityID)
        end
      end

      def parse_preset(raw)
        return nil unless raw.is_a?(String) && !raw.empty?

        JSON.parse(raw)
      rescue JSON::ParserError
        nil
      end

      def default_preset_label(slot)
        case slot
        when 1 then 'Struktur'
        when 2 then 'Furnitur'
        when 3 then 'Tanpa Plafon'
        else "Setelan #{slot}"
        end
      end

      def default_presets
        (1..MAX_PRESETS).map do |slot|
          { slot: slot, label: default_preset_label(slot), count: 0, saved: false }
        end
      end

      def run_operation(model, label, manage_operation)
        return yield unless manage_operation && model

        started = model.start_operation(label, true)
        committed = false
        result = yield
        committed = model.commit_operation if started
        result
      ensure
        if manage_operation && model && started && !committed
          begin
            model.abort_operation
          rescue StandardError
            nil
          end
        end
      end
    end
  end
end
