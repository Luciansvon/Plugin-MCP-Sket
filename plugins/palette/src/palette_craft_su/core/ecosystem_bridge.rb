# frozen_string_literal: true

require_relative 'grain_engine'
require_relative 'material_engine'
require_relative 'preset_store'
require_relative 'selection_context'
require_relative 'snapshot_manager'
require_relative 'texture_generator'

module Luciansvon
  module PaletteCraftSU
    module EcosystemBridge
      module_function

      def register!(open_panel, on_model_changed: nil, on_reload: nil)
        spec = {
          id: ID,
          name: NAME,
          version: VERSION,
          description: DESCRIPTION,
          source_dir: File.expand_path('..', __dir__),
          open_panel: open_panel,
          on_model_changed: on_model_changed,
          on_reload: on_reload,
          tools: build_tools
        }

        ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= []) << spec
        if defined?(Luciansvon::SketchUpMcp::Registry) &&
           Luciansvon::SketchUpMcp::Registry.respond_to?(:flush_queue)
          Luciansvon::SketchUpMcp::Registry.flush_queue
        end
      end

      def build_tools
        [
          {
            name: 'get_selection',
            description: 'Baca status seleksi, hierarki target, dimensi, luas permukaan, dan pratinjau peran 60-30-10.',
            writes_model: false,
            allow_in_edit_mode: true,
            handler: lambda do |model, _args|
              SelectionContext.describe(model).merge('ok' => true)
            end
          },
          {
            name: 'list_presets',
            description: 'Daftar preset palet bawaan, palet kustom pengguna, dan katalog produksi workshop.',
            writes_model: false,
            allow_in_edit_mode: true,
            handler: lambda do |_model, _args|
              {
                'ok' => true,
                'presets' => PresetStore.load_presets,
                'custom_presets' => PresetStore.load_custom_presets,
                'production_catalog' => PresetStore.load_production_catalog
              }
            end
          },
          {
            name: 'apply_palette',
            description: 'Terapkan palet 4 slot (60-30-10 + 4) ke objek terpilih atau target_ids dalam satu Undo.',
            writes_model: true,
            auto_undo: true,
            parameters: {
              preset_name: 'Opsional: nama preset bawaan atau kustom.',
              colors: 'Opsional: array 4 kode HEX [primary, secondary, accent, detail].',
              slots: 'Opsional: objek slot per peran (primary/secondary/accent/detail/backing/edging).',
              locks: 'Opsional: peta peran yang dikunci.',
              render_finish: 'Opsional: Matte, Satin, atau Gloss.',
              interior_hex: 'Opsional: warna HEX interior/backing.',
              edging_hex: 'Opsional: warna HEX edging.',
              grain: 'Opsional: opsi auto_grain, uv_jitter, continuous_grain.',
              mapping_mode: 'Opsional: smart (nama + luas berimbang) atau area_only (murni luas berimbang).',
              detect_special: 'Opsional boolean: pisahkan backing & edging otomatis (bawaan true).',
              family_overrides: 'Opsional: peta family_id => peran slot.',
              target_ids: 'Opsional: daftar persistent_id target.'
            },
            handler: lambda do |model, args|
              targets = resolve_targets_for_tool(model, args)
              spec = resolve_palette_spec(args)
              MaterialEngine.apply_palette(model, targets, spec, manage_operation: false)
            end
          },
          {
            name: 'apply_solid',
            description: 'Terapkan 1 warna HEX solid ke target terpilih atau target_ids dalam satu Undo.',
            writes_model: true,
            auto_undo: true,
            parameters: {
              color: 'Kode HEX 6 digit, misalnya #77B09F.',
              render_finish: 'Opsional: Matte, Satin, atau Gloss.',
              role: 'Opsional: peran slot untuk metadata BOM.',
              target_ids: 'Opsional: daftar persistent_id target.'
            },
            handler: lambda do |model, args|
              targets = resolve_targets_for_tool(model, args)
              hex = args['color'] || args['hex']
              result = MaterialEngine.apply_solid(model, targets, hex, options: args, manage_operation: false)
              {
                'ok' => true,
                'status' => result.to_s,
                'hex' => hex.to_s.upcase,
                'applied_count' => targets.length
              }
            end
          },
          {
            name: 'flip_grain',
            description: 'Putar arah serat UV 90 derajat pada face bertekstur dari target terpilih.',
            writes_model: true,
            auto_undo: true,
            parameters: {
              target_ids: 'Opsional: daftar persistent_id target.'
            },
            handler: lambda do |model, args|
              targets = resolve_targets_for_tool(model, args)
              GrainEngine.flip_grain_90(model, targets, manage_operation: false)
            end
          },
          {
            name: 'save_snapshot',
            description: 'Simpan state material target saat ini ke slot snapshot 1-5 di model.',
            writes_model: true,
            auto_undo: true,
            parameters: {
              slot: 'Nomor slot 1 sampai 5.',
              name: 'Opsional: nama snapshot.',
              palette: 'Opsional: array 4 HEX palet aktif.'
            },
            handler: lambda do |model, args|
              targets = resolve_targets_for_tool(model, args, include_locked: true)
              SnapshotManager.save(
                model,
                args['slot'],
                targets,
                name: args['name'],
                palette: args['palette'],
                manage_operation: false
              )
            end
          },
          {
            name: 'restore_snapshot',
            description: 'Pulihkan material target dari slot snapshot 1-5 yang tersimpan di model.',
            writes_model: true,
            auto_undo: true,
            parameters: {
              slot: 'Nomor slot 1 sampai 5.'
            },
            handler: lambda do |model, args|
              SnapshotManager.restore(model, args['slot'], manage_operation: false)
            end
          },
          {
            name: 'purge_unused_materials',
            description: 'Hapus hanya material draft milik plugin yang tidak lagi dipakai di model.',
            writes_model: true,
            auto_undo: true,
            handler: lambda do |model, _args|
              MaterialEngine.purge_unused_drafts(model, manage_operation: false)
            end
          },
          {
            name: 'generate_texture',
            description: 'Buat file gambar tekstur PNG bawaan (wood_grain, hpl_fine, fabric_linen, terrazzo, duco_satin) dari HEX warna.',
            writes_model: false,
            allow_in_edit_mode: true,
            parameters: {
              pattern: 'Salah satu: wood_grain, hpl_fine, fabric_linen, terrazzo, duco_satin.',
              color: 'Kode HEX 6 digit warna dasar.'
            },
            handler: lambda do |_model, args|
              TextureGenerator.generate(args['pattern'] || 'wood_grain', args['color'] || args['hex'] || '#B67C51')
            end
          }
        ]
      end

      def resolve_targets_for_tool(model, args, include_locked: false)
        ids = Array(args['target_ids']).map(&:to_s).reject(&:empty?)
        if ids.empty?
          targets = include_locked ? SelectionContext.resolve_targets(model) : SelectionContext.paintable_targets(model)
          raise MaterialEngine::InputError, 'Pilih minimal satu grup atau komponen yang dapat diedit.' if targets.empty?

          return targets
        end

        index = SnapshotManager.index_containers_by_id(model)
        targets = ids.filter_map do |pid|
          entity = index[pid]
          next unless entity
          next if !include_locked && entity.respond_to?(:locked?) && entity.locked?

          SelectionContext.build_target(entity, SelectionContext.instance_transform(entity), entity.locked?)
        end
        raise MaterialEngine::InputError, 'Tidak ada target valid yang cocok dengan target_ids.' if targets.empty?

        RoleMapper.assign_roles(targets.map(&:to_h)).each_with_index do |row, idx|
          targets[idx].role = row.fetch('role')
        end
        targets
      end

      def resolve_palette_spec(args)
        if args['slots'] || args['colors']
          return args
        end

        preset_name = args['preset_name'].to_s.strip
        if !preset_name.empty?
          all = PresetStore.load_presets + PresetStore.load_custom_presets
          found = all.find { |item| item['name'].casecmp?(preset_name) }
          raise MaterialEngine::InputError, "Preset tidak ditemukan: #{preset_name}" unless found

          return args.merge('colors' => found['colors'], 'slots' => found['colors'])
        end

        args
      end
    end
  end
end
