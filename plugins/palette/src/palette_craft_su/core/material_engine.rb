# frozen_string_literal: true

require 'set'
require_relative 'color_harmony'
require_relative 'grain_engine'
require_relative 'role_mapper'
require_relative 'selection_context'

module Luciansvon
  module PaletteCraftSU
    module MaterialEngine
      DICTIONARY = 'palette_craft_meta'
      SOLID_KEY = 'solid_hex'
      OWNED_KEY = 'owned_by'
      PLUGIN_OWNER = 'palette_craft_su'
      RENDER_FINISHES = %w[Matte Satin Gloss].freeze
      META_KEYS = %w[bom_code category price_tier edging_code render_finish role solid_hex].freeze

      InputError = Class.new(StandardError)

      module_function

      def apply_solid(model, targets, color, options: {}, manage_operation: true)
        raise InputError, 'Model SketchUp belum tersedia.' unless model
        raise InputError, 'Keluar dari mode edit grup untuk menerapkan warna.' if model.active_path

        resolved = normalize_paintable_targets(model, targets)
        raise InputError, 'Pilih satu atau beberapa grup/komponen yang bisa diedit.' if resolved.empty?

        unless ColorHarmony.valid_hex?(color)
          raise InputError, 'Pilih warna dengan kode HEX enam digit.'
        end

        hex = ColorHarmony.normalize_hex(color)
        opts = stringify_keys(options)
        meta = build_meta(opts, role: opts['role'] || 'solid', solid_hex: hex)
        material = find_solid(model.materials, hex, meta: meta)

        if material && resolved.all? { |target| target.instance.material == material }
          return :unchanged
        end

        run_operation(model, "#{NAME} · Terapkan warna", manage_operation) do
          material ||= create_solid_material(model.materials, hex, meta)
          resolved.each { |target| target.instance.material = material }
        end

        :applied
      end

      def apply_palette(model, targets, spec, options: {}, manage_operation: true)
        raise InputError, 'Model SketchUp belum tersedia.' unless model
        raise InputError, 'Keluar dari mode edit grup untuk menerapkan palet.' if model.active_path

        resolved = normalize_paintable_targets(model, targets)
        raise InputError, 'Pilih satu atau beberapa grup/komponen yang bisa diedit.' if resolved.empty?

        parsed = normalize_palette_spec(spec, options)
        validate_palette_spec!(parsed)

        assigned_targets = ensure_roles(resolved, parsed['mapping'])
        paint_plan = []
        skipped_locked = 0

        assigned_targets.each do |target|
          role = target.role || 'primary'
          slot_spec = resolve_slot_for_role(role, parsed)
          next unless slot_spec

          if slot_spec['locked']
            skipped_locked += 1
            next
          end
          paint_plan << [target, role, slot_spec]
        end

        if paint_plan.empty?
          return {
            'ok' => true,
            'status' => 'unchanged',
            'applied_count' => 0,
            'skipped_locked' => skipped_locked,
            'roles' => {}
          }
        end

        role_counts = Hash.new(0)
        painted_targets = []
        changed = false

        run_operation(model, "#{NAME} · Terapkan palet", manage_operation) do
          slot_material_cache = {}
          paint_plan.each do |target, role, slot_spec|
            cache_key = [role, slot_spec].inspect
            material = slot_material_cache[cache_key] ||= resolve_or_create_slot_material(model.materials, role, slot_spec)
            if target.instance.material != material
              target.instance.material = material
              changed = true
            end
            painted_targets << target
            role_counts[role] += 1
          end

          apply_post_grain!(model, painted_targets, parsed['grain'])
        end

        {
          'ok' => true,
          'status' => changed ? 'applied' : 'unchanged',
          'applied_count' => painted_targets.length,
          'skipped_locked' => skipped_locked,
          'roles' => role_counts
        }
      end

      def purge_unused_drafts(model, manage_operation: true)
        raise InputError, 'Model SketchUp belum tersedia.' unless model

        used = collect_used_materials(model)
        candidates = model.materials.to_a.select do |material|
          plugin_owned?(material) && !used.include?(material)
        end

        return { 'ok' => true, 'removed_count' => 0, 'removed_names' => [] } if candidates.empty?

        removed_names = []
        run_operation(model, "#{NAME} · Bersihkan material tak terpakai", manage_operation) do
          candidates.each do |material|
            name = material.name.to_s
            if model.materials.respond_to?(:remove)
              model.materials.remove(material)
            elsif model.materials.respond_to?(:delete)
              model.materials.delete(material)
            end
            removed_names << name
          end
        end

        {
          'ok' => true,
          'removed_count' => removed_names.length,
          'removed_names' => removed_names
        }
      end

      def plugin_owned?(material)
        return false unless material.respond_to?(:get_attribute)

        owner = material.get_attribute(DICTIONARY, OWNED_KEY)
        solid = material.get_attribute(DICTIONARY, SOLID_KEY)
        owner == PLUGIN_OWNER || !solid.nil?
      end

      def find_solid(materials, hex, rgb = nil, meta: nil)
        target_rgb = rgb || ColorHarmony.hex_to_rgb(hex)
        materials.find do |material|
          next false unless material.get_attribute(DICTIONARY, SOLID_KEY) == hex
          next false unless material.texture.nil? && material.alpha == 1.0

          color = material.color
          next false unless [color.red, color.green, color.blue] == target_rgb

          if meta
            next false unless meta_matches?(material, meta)
          end
          true
        end
      end

      def create_solid_material(materials, hex, meta = {})
        rgb = ColorHarmony.hex_to_rgb(hex)
        material = materials.add("#{NAME} #{hex}")
        material.color = Sketchup::Color.new(*rgb)
        write_meta(material, meta.merge('solid_hex' => hex))
        material
      end

      def resolve_or_create_slot_material(materials, role, slot_spec)
        texture_path = slot_spec['texture_path'].to_s.strip
        hex = slot_spec['hex']
        auto_tint = !!slot_spec['auto_tint']
        meta = build_meta(slot_spec, role: role, solid_hex: hex)

        if !texture_path.empty?
          return create_textured_material(
            materials,
            texture_path,
            hex,
            auto_tint,
            meta,
            texture_size_mm: slot_spec['texture_size_mm']
          )
        end

        existing = find_solid(materials, hex, meta: meta)
        return existing if existing

        create_solid_material(materials, hex, meta)
      end

      def create_textured_material(materials, texture_path, hex, auto_tint, meta, texture_size_mm: nil)
        ext = File.extname(texture_path).downcase
        material = if ext == '.skm' && materials.respond_to?(:load)
                     materials.load(texture_path)
                   else
                     mat = materials.add("#{NAME} #{File.basename(texture_path, ext)}")
                     mat.texture = texture_path
                     mat
                   end

        size_mm = texture_size_mm.to_f
        if size_mm > 0.0 && material.texture.respond_to?(:size=)
          size_in = size_mm / 25.4
          material.texture.size = [size_in, size_in]
        end

        if auto_tint && ColorHarmony.valid_hex?(hex)
          rgb = ColorHarmony.hex_to_rgb(hex)
          material.color = Sketchup::Color.new(*rgb)
        end
        write_meta(material, meta.merge('texture_path' => texture_path, 'auto_tint' => auto_tint))
        material
      end

      def write_meta(material, meta)
        material.set_attribute(DICTIONARY, OWNED_KEY, PLUGIN_OWNER)
        meta.each do |key, value|
          next if value.nil?

          material.set_attribute(DICTIONARY, key.to_s, value)
        end
      end

      def build_meta(source, role:, solid_hex:)
        finish = source['render_finish'].to_s
        finish = 'Matte' unless RENDER_FINISHES.include?(finish)
        {
          'bom_code' => source['bom_code'].to_s,
          'category' => source['category'].to_s,
          'price_tier' => source['price_tier'].to_s,
          'edging_code' => source['edging_code'].to_s,
          'render_finish' => finish,
          'role' => role.to_s,
          'solid_hex' => solid_hex
        }
      end

      def meta_matches?(material, meta)
        %w[bom_code category price_tier edging_code render_finish role].all? do |key|
          material.get_attribute(DICTIONARY, key).to_s == meta[key].to_s
        end
      end

      def normalize_paintable_targets(_model, targets)
        list = targets.is_a?(Array) ? targets : [targets]
        list.compact.filter_map do |item|
          if item.is_a?(SelectionContext::Target)
            next nil if item.locked
            next nil if item.instance.respond_to?(:valid?) && !item.instance.valid?

            item
          elsif SelectionContext.container?(item)
            next nil if item.respond_to?(:locked?) && item.locked?

            SelectionContext.build_target(item, SelectionContext.instance_transform(item), false)
          end
        end
      end

      def ensure_roles(targets, mapping_opts = {})
        has_mapping_opts = mapping_opts.is_a?(Hash) && !mapping_opts.empty?
        return targets if !has_mapping_opts && targets.all? { |t| t.role && !t.role.empty? }

        opts = RoleMapper.stringify_hash(mapping_opts)
        roles = RoleMapper.assign_roles(
          targets.map(&:to_h),
          mode: opts['mode'] || opts['mapping_mode'] || 'smart',
          detect_special: opts.key?('detect_special') ? opts['detect_special'] : true,
          family_overrides: opts['family_overrides'] || {}
        )
        targets.each_with_index do |target, idx|
          target.role = roles[idx].fetch('role')
          target.family_id = roles[idx]['family_id'] if target.respond_to?(:family_id=)
        end
        targets
      end

      def normalize_palette_spec(spec, options)
        raw = stringify_keys(spec)
        opts = stringify_keys(options)
        locks = stringify_keys(raw['locks'] || opts['locks'])
        global_finish = raw['render_finish'] || opts['render_finish'] || 'Matte'

        slots = {}
        if spec.is_a?(Array)
          RoleMapper::CORE_ROLES.each_with_index do |role, idx|
            slots[role] = normalize_slot_entry(spec[idx], locks[role], global_finish)
          end
        elsif raw['slots'].is_a?(Array)
          RoleMapper::CORE_ROLES.each_with_index do |role, idx|
            slots[role] = normalize_slot_entry(raw['slots'][idx], locks[role], global_finish)
          end
        elsif raw['slots'].is_a?(Hash)
          raw['slots'].each do |role, entry|
            r = role.to_s
            slots[r] = normalize_slot_entry(entry, locks[r], global_finish)
          end
        else
          RoleMapper::ALL_ROLES.each do |role|
            next unless raw.key?(role)

            slots[role] = normalize_slot_entry(raw[role], locks[role], global_finish)
          end
        end

        if raw['interior_hex'] || opts['interior_hex']
          slots['backing'] ||= normalize_slot_entry(raw['interior_hex'] || opts['interior_hex'], locks['backing'], global_finish)
        end
        if raw['backing_hex'] || opts['backing_hex']
          slots['backing'] = normalize_slot_entry(raw['backing_hex'] || opts['backing_hex'], locks['backing'], global_finish)
        end
        if raw['edging_hex'] || opts['edging_hex']
          slots['edging'] = normalize_slot_entry(
            { 'hex' => raw['edging_hex'] || opts['edging_hex'], 'edging_code' => raw['edging_code'] || opts['edging_code'] },
            locks['edging'],
            global_finish
          )
        end

        grain = stringify_keys(raw['grain'] || opts['grain'])
        mapping = {}
        mapping['mode'] = raw['mapping_mode'] || opts['mapping_mode'] if raw['mapping_mode'] || opts['mapping_mode']
        if raw.key?('detect_special') || opts.key?('detect_special')
          mapping['detect_special'] = raw.key?('detect_special') ? raw['detect_special'] : opts['detect_special']
        end
        overrides = raw['family_overrides'] || opts['family_overrides']
        mapping['family_overrides'] = stringify_keys(overrides) if overrides.is_a?(Hash) && !overrides.empty?
        { 'slots' => slots, 'grain' => grain, 'mapping' => mapping, 'render_finish' => global_finish }
      end

      def normalize_slot_entry(entry, locked_flag, default_finish)
        if entry.is_a?(Hash)
          item = stringify_keys(entry)
          item['locked'] = !!(item['locked'] || locked_flag)
          item['render_finish'] = default_finish if item['render_finish'].to_s.empty?
          item
        else
          {
            'hex' => entry,
            'locked' => !!locked_flag,
            'render_finish' => default_finish
          }
        end
      end

      def resolve_slot_for_role(role, parsed)
        slots = parsed['slots']
        return slots[role] if slots[role]
        return slots['detail'] || slots['primary'] if role == 'backing'
        return slots['primary'] if role == 'edging'

        slots['primary'] || slots.values.first
      end

      def validate_palette_spec!(parsed)
        slots = parsed['slots']
        raise InputError, 'Palet harus memiliki minimal slot primary.' if slots.empty?

        slots.each do |role, slot_spec|
          next if slot_spec['locked']

          tex = slot_spec['texture_path'].to_s.strip
          if !tex.empty?
            ext = File.extname(tex).downcase
            raise InputError, "Format tekstur tidak didukung untuk #{role}: #{ext}" unless %w[.jpg .jpeg .png .skm].include?(ext)
            raise InputError, "File tekstur tidak ditemukan: #{tex}" unless File.file?(tex)

            if slot_spec['auto_tint'] && !ColorHarmony.valid_hex?(slot_spec['hex'])
              raise InputError, "Warna Auto-Tint tidak valid untuk #{role}."
            end
          else
            unless ColorHarmony.valid_hex?(slot_spec['hex'])
              raise InputError, "Kode HEX tidak valid untuk slot #{role}."
            end
            slot_spec['hex'] = ColorHarmony.normalize_hex(slot_spec['hex'])
          end
        end
      end

      def apply_post_grain!(model, painted_targets, grain_opts)
        return if painted_targets.empty? || grain_opts.empty?

        GrainEngine.auto_grain(model, painted_targets, manage_operation: false) if grain_opts['auto_grain']
        GrainEngine.uv_jitter(model, painted_targets, manage_operation: false) if grain_opts['uv_jitter']
        GrainEngine.continuous_grain(model, painted_targets, manage_operation: false) if grain_opts['continuous_grain']
      end

      def collect_used_materials(model)
        used = Set.new
        seen_entities = Set.new

        collect_from_entities = lambda do |entities|
          Array(entities).each do |entity|
            next if seen_entities.include?(entity.object_id)

            seen_entities << entity.object_id
            used << entity.material if entity.respond_to?(:material) && entity.material
            used << entity.back_material if entity.respond_to?(:back_material) && entity.back_material

            if entity.respond_to?(:entities) && entity.entities
              collect_from_entities.call(entity.entities)
            elsif entity.respond_to?(:definition) && entity.definition&.respond_to?(:entities)
              collect_from_entities.call(entity.definition.entities)
            end
          end
        end

        collect_from_entities.call(model.entities) if model.respond_to?(:entities)
        if model.respond_to?(:definitions)
          Array(model.definitions).each do |definition|
            collect_from_entities.call(definition.entities) if definition.respond_to?(:entities)
          end
        end
        used
      end

      def run_operation(model, label, manage_operation)
        if manage_operation
          unless model.start_operation(label, true)
            raise 'SketchUp gagal memulai transaksi warna.'
          end
        end

        begin
          result = yield
          if manage_operation && !model.commit_operation
            raise 'SketchUp gagal menyimpan transaksi warna.'
          end
          result
        rescue StandardError
          model.abort_operation if manage_operation
          raise
        end
      end

      def stringify_keys(hash)
        return {} unless hash.is_a?(Hash)

        hash.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end
    end
  end
end
