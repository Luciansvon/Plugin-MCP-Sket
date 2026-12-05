# frozen_string_literal: true

require 'json'
require 'time'
require_relative 'color_harmony'
require_relative 'material_engine'
require_relative 'selection_context'

module Luciansvon
  module PaletteCraftSU
    module SnapshotManager
      DICTIONARY = 'palette_craft_snapshots'
      SLOTS = (1..5).freeze

      module_function

      def valid_slot?(slot)
        SLOTS.include?(slot.to_i) && slot.to_s == slot.to_i.to_s
      end

      def list(model)
        SLOTS.map do |slot|
          raw = read_slot_raw(model, slot)
          if raw
            {
              'slot' => slot,
              'occupied' => true,
              'name' => raw['name'].to_s,
              'created_at' => raw['created_at'].to_s,
              'target_count' => Array(raw['entries']).length,
              'palette' => raw['palette']
            }
          else
            {
              'slot' => slot,
              'occupied' => false,
              'name' => "Slot #{slot}",
              'created_at' => '',
              'target_count' => 0,
              'palette' => nil
            }
          end
        end
      end

      def save(model, slot, targets, name: nil, palette: nil, manage_operation: true)
        raise MaterialEngine::InputError, 'Model SketchUp belum tersedia.' unless model

        slot_num = normalize_slot!(slot)
        resolved = resolve_snapshot_targets(model, targets)
        raise MaterialEngine::InputError, 'Pilih minimal satu objek untuk menyimpan snapshot.' if resolved.empty?

        entries = resolved.map { |target| serialize_target_material(target.id, target.instance.material) }
        record = {
          'slot' => slot_num,
          'name' => (name && !name.to_s.strip.empty?) ? name.to_s.strip : "Snapshot #{slot_num}",
          'created_at' => Time.now.utc.iso8601,
          'palette' => palette,
          'entries' => entries
        }

        MaterialEngine.run_operation(model, "#{NAME} · Simpan Snapshot #{slot_num}", manage_operation) do
          model.set_attribute(DICTIONARY, "slot_#{slot_num}", JSON.generate(record))
        end

        {
          'ok' => true,
          'slot' => slot_num,
          'name' => record['name'],
          'target_count' => entries.length,
          'snapshots' => list(model)
        }
      end

      def restore(model, slot, manage_operation: true)
        raise MaterialEngine::InputError, 'Model SketchUp belum tersedia.' unless model
        raise MaterialEngine::InputError, 'Keluar dari mode edit grup untuk memulihkan snapshot.' if model.active_path

        slot_num = normalize_slot!(slot)
        record = read_slot_raw(model, slot_num)
        raise MaterialEngine::InputError, "Snapshot slot #{slot_num} masih kosong." unless record

        entries = Array(record['entries'])
        index = index_containers_by_id(model)
        restored_count = 0
        missing_count = 0

        MaterialEngine.run_operation(model, "#{NAME} · Pulihkan Snapshot #{slot_num}", manage_operation) do
          entries.each do |entry|
            entity = index[entry['id'].to_s]
            unless entity && (!entity.respond_to?(:valid?) || entity.valid?)
              missing_count += 1
              next
            end
            next if entity.respond_to?(:locked?) && entity.locked?

            entity.material = resolve_saved_material(model, entry)
            restored_count += 1
          end
        end

        {
          'ok' => true,
          'slot' => slot_num,
          'restored_count' => restored_count,
          'missing_count' => missing_count,
          'palette' => record['palette'],
          'snapshots' => list(model)
        }
      end

      def delete(model, slot, manage_operation: true)
        raise MaterialEngine::InputError, 'Model SketchUp belum tersedia.' unless model

        slot_num = normalize_slot!(slot)
        MaterialEngine.run_operation(model, "#{NAME} · Hapus Snapshot #{slot_num}", manage_operation) do
          key = "slot_#{slot_num}"
          if model.respond_to?(:attribute_dictionaries) && model.attribute_dictionaries &&
             model.attribute_dictionaries[DICTIONARY]&.respond_to?(:delete_key)
            model.attribute_dictionaries[DICTIONARY].delete_key(key)
          else
            model.set_attribute(DICTIONARY, key, nil)
          end
        end

        {
          'ok' => true,
          'slot' => slot_num,
          'snapshots' => list(model)
        }
      end

      def normalize_slot!(slot)
        num = slot.to_i
        raise MaterialEngine::InputError, 'Nomor snapshot harus antara 1 dan 5.' unless SLOTS.include?(num) && slot.to_s.strip == num.to_s

        num
      end

      def read_slot_raw(model, slot)
        return nil unless model && model.respond_to?(:get_attribute)

        payload = model.get_attribute(DICTIONARY, "slot_#{slot}")
        return nil if payload.nil? || payload.to_s.strip.empty?

        parsed = JSON.parse(payload.to_s)
        parsed.is_a?(Hash) ? parsed : nil
      rescue JSON::ParserError
        nil
      end

      def resolve_snapshot_targets(model, targets)
        return SelectionContext.resolve_targets(model) if targets.nil?

        list = targets.is_a?(Array) ? targets : [targets]
        list.filter_map do |item|
          if item.is_a?(SelectionContext::Target)
            item
          elsif SelectionContext.container?(item)
            SelectionContext.build_target(item, SelectionContext.instance_transform(item), item.locked?)
          end
        end
      end

      def serialize_target_material(id, material)
        if material.nil?
          return { 'id' => id.to_s, 'material_name' => nil }
        end

        meta = {}
        if material.respond_to?(:get_attribute)
          (MaterialEngine::META_KEYS + [MaterialEngine::OWNED_KEY, 'texture_path', 'auto_tint']).each do |key|
            val = material.get_attribute(MaterialEngine::DICTIONARY, key)
            meta[key] = val unless val.nil?
          end
        end

        rgb = if material.respond_to?(:color) && material.color
                [material.color.red, material.color.green, material.color.blue]
              end

        tex_path = if material.respond_to?(:texture) && material.texture
                     if material.texture.respond_to?(:filename)
                       material.texture.filename.to_s
                     else
                       material.texture.to_s
                     end
                   else
                     meta['texture_path'].to_s
                   end

        {
          'id' => id.to_s,
          'material_name' => material.name.to_s,
          'solid_hex' => meta['solid_hex'] || (rgb ? ColorHarmony.rgb_to_hex(*rgb) : nil),
          'rgb' => rgb,
          'texture_path' => tex_path.empty? ? nil : tex_path,
          'meta' => meta
        }
      end

      def resolve_saved_material(model, entry)
        name = entry['material_name']
        return nil if name.nil?

        by_name = model.materials.find { |mat| mat.name.to_s == name.to_s }
        return by_name if by_name

        tex = entry['texture_path'].to_s.strip
        meta = entry['meta'].is_a?(Hash) ? entry['meta'] : {}
        hex = entry['solid_hex']

        if !tex.empty? && File.file?(tex)
          return MaterialEngine.create_textured_material(model.materials, tex, hex, !!meta['auto_tint'], meta)
        end

        if ColorHarmony.valid_hex?(hex)
          existing = MaterialEngine.find_solid(model.materials, hex, entry['rgb'], meta: meta.empty? ? nil : meta)
          return existing if existing

          return MaterialEngine.create_solid_material(model.materials, hex, meta)
        end

        nil
      end

      def index_containers_by_id(model)
        index = {}
        seen = {}
        walk = lambda do |entities|
          Array(entities).each do |entity|
            next unless SelectionContext.container?(entity)
            next if seen[entity.object_id]

            seen[entity.object_id] = true
            index[entity.persistent_id.to_s] = entity if entity.respond_to?(:persistent_id)
            walk.call(SelectionContext.container_entities(entity))
          end
        end

        walk.call(model.entities) if model.respond_to?(:entities)
        if model.respond_to?(:definitions)
          Array(model.definitions).each do |defn|
            walk.call(defn.entities) if defn.respond_to?(:entities)
          end
        end
        walk.call(model.selection) if model.respond_to?(:selection)
        index
      end
    end
  end
end
