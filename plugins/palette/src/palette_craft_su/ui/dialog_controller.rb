# frozen_string_literal: true

require 'json'
require_relative '../core/color_harmony'
require_relative '../core/grain_engine'
require_relative '../core/material_engine'
require_relative '../core/preset_store'
require_relative '../core/selection_context'
require_relative '../core/snapshot_manager'
require_relative '../core/spec_exporter'
require_relative '../core/texture_generator'
require_relative 'selection_watcher'

module Luciansvon
  module PaletteCraftSU
    class DialogController
      WEB_ENTRY = File.join(__dir__, 'web', 'index.html').freeze

      def initialize
        @revision = 0
        @target_ids = []
        @selection_signature = nil
        @mapping_options = default_mapping_options
      end

      def show
        if @dialog
          @dialog.bring_to_front
          return
        end

        dialog = UI::HtmlDialog.new(
          dialog_title: NAME,
          preferences_key: 'com.luciansvon.palettecraft.su',
          resizable: true,
          width: 390,
          height: 640,
          min_width: 340,
          min_height: 460,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dialog = dialog
        dialog.set_file(WEB_ENTRY)
        connect(dialog)
        dialog.show
      end

      def refresh(reload_presets: false)
        return unless @dialog && @watcher

        publish_selection
        if reload_presets
          publish_presets
          publish_custom_presets
          publish_production_catalog
          publish_snapshots
        end
      end

      def reload_ui!
        return unless @dialog

        connect(@dialog)
        @dialog.set_file(WEB_ENTRY)
        refresh(reload_presets: true)
      end

      private

      def connect(dialog)
        dialog.add_action_callback('panel_ready') do |_context|
          next if @dialog != dialog

          unless @watcher
            @watcher = SelectionWatcher.new { publish_selection }
            @watcher.start
          end
          publish_all
        end

        dialog.add_action_callback('apply_solid') do |_context, revision, color, options = nil|
          apply_solid(revision, color, options) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('apply_palette') do |_context, revision, spec|
          apply_palette(revision, spec) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('pick_texture') do |_context, role|
          pick_texture(role) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('generate_slot_texture') do |_context, role, pattern_id, hex|
          generate_slot_texture(role, pattern_id, hex) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('update_mapping_options') do |_context, options_payload|
          update_mapping_options(options_payload) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('save_custom_preset') do |_context, name, colors|
          save_custom_preset(name, colors) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('delete_custom_preset') do |_context, name|
          delete_custom_preset(name) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('generate_harmony') do |_context, base_hex, scheme, current_slots, locks|
          generate_harmony(base_hex, scheme, current_slots, locks) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('smart_random') do |_context, style, current_slots, locks|
          smart_random(style, current_slots, locks) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('adjust_nuance') do |_context, colors, warmth, tone, locks|
          adjust_nuance(colors, warmth, tone, locks) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('grain_action') do |_context, revision, action_name|
          run_grain_action(revision, action_name) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('purge_unused_materials') do |_context|
          purge_unused_materials if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('snapshot_action') do |_context, action_name, slot, payload = nil|
          run_snapshot_action(action_name, slot, payload) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('export_spec_html') do |_context, spec|
          export_spec_html(spec) if @dialog == dialog && @watcher
        end

        dialog.add_action_callback('export_spec_png') do |_context, data_url|
          export_spec_png(data_url) if @dialog == dialog && @watcher
        end

        dialog.set_on_closed do
          @watcher&.stop
          @watcher = @dialog = @model = nil
          @target_ids = []
        end
      end

      def publish_all
        publish_selection
        publish_presets
        publish_custom_presets
        publish_production_catalog
        publish_snapshots
      end

      def publish_selection
        @model = Sketchup.active_model
        opts = mapping_options
        snapshot = SelectionContext.build_snapshot(@model, opts)
        raw_ids = snapshot.fetch('targets').map { |target| target.fetch('id') }
        sig = [@model&.object_id, raw_ids]
        if sig != @selection_signature
          @selection_signature = sig
          opts['family_overrides'] = {}
          snapshot = SelectionContext.build_snapshot(@model, opts)
        end
        state = SelectionContext.describe(@model, mapping_options: opts, snapshot: snapshot)
        @target_ids = Array(state['targets']).map { |target| target.fetch('id') }
        @revision = @revision.to_i + 1
        send_to_panel('receiveSelection', state.merge('revision' => @revision, 'mapping_options' => opts))
      end

      def publish_presets
        send_to_panel('receivePresets', PresetStore.load_presets)
      end

      def publish_custom_presets
        send_to_panel('receiveCustomPresets', PresetStore.load_custom_presets)
      end

      def publish_production_catalog
        send_to_panel('receiveProductionCatalog', PresetStore.load_production_catalog)
      end

      def publish_snapshots
        model = Sketchup.active_model
        snapshots = model ? SnapshotManager.list(model) : []
        send_to_panel('receiveSnapshots', snapshots)
      end

      def stale_selection?(revision)
        model = Sketchup.active_model
        current_ids = SelectionContext.resolve_targets(model).map(&:id)
        revision.to_i != @revision.to_i || model != @model || current_ids != target_ids
      end

      def apply_solid(revision, color, options = nil)
        model = Sketchup.active_model
        if stale_selection?(revision)
          publish_selection
          report(false, 'Seleksi berubah. Periksa pilihan, lalu terapkan lagi.')
          return
        end

        opts = parse_payload(options)
        targets = SelectionContext.paintable_targets(model)
        result = MaterialEngine.apply_solid(model, targets, color, options: opts)
        message = if result == :applied
                    "Warna diterapkan ke #{targets.length} target. Gunakan Undo untuk membatalkan."
                  else
                    'Warna ini sudah terpasang pada seluruh target.'
                  end
        report(true, message)
      rescue MaterialEngine::InputError => error
        publish_selection
        report(false, error.message)
      rescue StandardError => error
        warn "#{NAME}: #{error.class}: #{error.message}"
        report(false, 'Warna gagal diterapkan. Periksa Ruby Console untuk detail.')
      end

      def apply_palette(revision, spec_payload)
        model = Sketchup.active_model
        if stale_selection?(revision)
          publish_selection
          report(false, 'Seleksi berubah. Periksa pilihan, lalu terapkan lagi.')
          return
        end

        opts = mapping_options
        spec = parse_payload(spec_payload)
        spec['mapping_mode'] ||= opts['mode']
        spec['detect_special'] = opts['detect_special'] unless spec.key?('detect_special')
        if (!spec['family_overrides'].is_a?(Hash) || spec['family_overrides'].empty?) &&
           opts['family_overrides'].is_a?(Hash) && !opts['family_overrides'].empty?
          spec['family_overrides'] = opts['family_overrides']
        end
        effective_mapping = {
          'mode' => spec['mapping_mode'],
          'detect_special' => spec['detect_special'],
          'family_overrides' => spec['family_overrides'] || {}
        }
        targets = SelectionContext.paintable_targets(model, effective_mapping)
        outcome = MaterialEngine.apply_palette(model, targets, spec)
        applied = outcome.fetch('applied_count', 0)
        skipped = outcome.fetch('skipped_locked', 0)
        if applied.zero? && skipped.positive?
          report(false, 'Buka kunci slot palet, lalu terapkan lagi.')
          return
        end

        scope = skipped.positive? ? "#{applied} target. #{skipped} target dengan slot terkunci dilewati." : "#{applied} target."
        message = if outcome['status'] == 'unchanged'
                    "Palet sudah terpasang pada #{scope}"
                  else
                    "Palet diterapkan ke #{scope}"
                  end
        report(true, message)
      rescue MaterialEngine::InputError => error
        publish_selection
        report(false, error.message)
      rescue StandardError => error
        trace = error.backtrace&.first(3)&.join(' | ')
        warn "#{NAME}: #{error.class}: #{error.message}#{trace ? " (#{trace})" : ''}"
        report(false, 'Palet gagal diterapkan. Periksa Ruby Console untuk detail.')
      end

      def pick_texture(role)
        return unless defined?(UI) && UI.respond_to?(:openpanel)

        chosen = UI.openpanel('Pilih Tekstur Material', '', 'Gambar & SKM|*.jpg;*.jpeg;*.png;*.skm||')
        return if chosen.nil? || chosen.to_s.strip.empty?

        send_to_panel('receiveSlotTexture', {
          'role' => role.to_s,
          'path' => chosen,
          'filename' => File.basename(chosen)
        })
      rescue StandardError => error
        report(false, "Gagal memilih tekstur: #{error.message}")
      end

      def generate_slot_texture(role, pattern_id, hex)
        generated = TextureGenerator.generate(pattern_id, hex)
        send_to_panel('receiveSlotTexture', {
          'role' => role.to_s,
          'path' => generated.fetch('path'),
          'filename' => generated.fetch('filename'),
          'size_mm' => generated.fetch('size_mm'),
          'pattern' => generated.fetch('pattern')
        })
        report(true, "Tekstur #{generated.fetch('label')} siap di slot #{role}.")
      rescue ArgumentError, StandardError => error
        report(false, "Gagal membuat tekstur: #{error.message}")
      end

      def update_mapping_options(options_payload)
        opts = parse_payload(options_payload)
        mode = opts['mode'].to_s == 'area_only' ? 'area_only' : 'smart'
        detect_special = opts.key?('detect_special') ? !!opts['detect_special'] : true
        overrides = opts['family_overrides'].is_a?(Hash) ? opts['family_overrides'] : {}
        @mapping_options = {
          'mode' => mode,
          'detect_special' => detect_special,
          'family_overrides' => overrides.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v.to_s unless v.to_s.empty? }
        }
        publish_selection
      end

      def save_custom_preset(name, colors)
        clean_name = name.to_s.strip
        updated = PresetStore.save_custom_preset(clean_name, parse_array(colors))
        send_to_panel('receiveCustomPresets', updated)
        report(true, "Palet kustom \"#{clean_name}\" tersimpan.", saved_preset_name: clean_name)
      rescue ArgumentError, IOError, SystemCallError => error
        report(false, "Gagal menyimpan palet: #{error.message}")
      end

      def delete_custom_preset(name)
        updated = PresetStore.delete_custom_preset(name)
        send_to_panel('receiveCustomPresets', updated)
        report(true, "Palet kustom \"#{name.to_s.strip}\" dihapus.")
      rescue IOError, SystemCallError => error
        report(false, "Gagal menghapus palet: #{error.message}")
      end

      def generate_harmony(base_hex, scheme, current_slots, locks)
        colors = ColorHarmony.generate_harmony(
          base_hex,
          scheme,
          current_slots: parse_array(current_slots),
          locks: parse_payload(locks)
        )
        send_to_panel('receiveGeneratedPalette', { 'colors' => colors, 'source' => "Harmoni #{scheme}" })
      rescue ArgumentError => error
        report(false, error.message)
      end

      def smart_random(style, current_slots, locks)
        colors = ColorHarmony.smart_random(
          style,
          current_slots: parse_array(current_slots),
          locks: parse_payload(locks)
        )
        send_to_panel('receiveGeneratedPalette', { 'colors' => colors, 'source' => "Acak Pintar #{style}" })
      rescue ArgumentError => error
        report(false, error.message)
      end

      def adjust_nuance(colors, warmth, tone, locks)
        adjusted = ColorHarmony.adjust_nuance(
          parse_array(colors),
          warmth: warmth.to_f,
          tone: tone.to_f,
          locks: parse_payload(locks)
        )
        send_to_panel('receiveGeneratedPalette', { 'colors' => adjusted, 'source' => 'Nuansa' })
      rescue ArgumentError => error
        report(false, error.message)
      end

      def run_grain_action(revision, action_name)
        model = Sketchup.active_model
        if stale_selection?(revision)
          publish_selection
          report(false, 'Seleksi berubah. Periksa pilihan, lalu ulangi.')
          return
        end

        targets = SelectionContext.paintable_targets(model)
        raise MaterialEngine::InputError, 'Pilih target bertekstur terlebih dahulu.' if targets.empty?

        res = case action_name.to_s
              when 'auto_grain'
                GrainEngine.auto_grain(model, targets)
              when 'flip_grain_90'
                GrainEngine.flip_grain_90(model, targets)
              when 'uv_jitter'
                GrainEngine.uv_jitter(model, targets)
              when 'continuous_grain'
                GrainEngine.continuous_grain(model, targets)
              else
                raise MaterialEngine::InputError, "Aksi serat tidak dikenal: #{action_name}"
              end

        faces = res.fetch('faces_updated', 0)
        if faces.zero?
          report(true, 'Tidak ada bidang bertekstur pada target terpilih.')
        else
          report(true, "Serat diperbarui pada #{faces} bidang. Gunakan Undo untuk membatalkan.")
        end
      rescue MaterialEngine::InputError => error
        report(false, error.message)
      rescue StandardError => error
        warn "#{NAME}: #{error.class}: #{error.message}"
        report(false, 'Operasi serat gagal. Periksa Ruby Console.')
      end

      def purge_unused_materials
        model = Sketchup.active_model
        res = MaterialEngine.purge_unused_drafts(model)
        removed = res.fetch('removed_count', 0)
        message = removed.positive? ? "#{removed} material draft tak terpakai dihapus." : 'Tidak ada material draft tak terpakai.'
        report(true, message)
      rescue MaterialEngine::InputError => error
        report(false, error.message)
      rescue StandardError => error
        report(false, "Gagal membersihkan material: #{error.message}")
      end

      def run_snapshot_action(action_name, slot, payload)
        model = Sketchup.active_model
        data = parse_payload(payload)
        case action_name.to_s
        when 'save'
          targets = SelectionContext.resolve_targets(model)
          res = SnapshotManager.save(model, slot, targets, name: data['name'], palette: data['palette'])
          send_to_panel('receiveSnapshots', res.fetch('snapshots'))
          report(true, "Snapshot slot #{slot} disimpan (#{res.fetch('target_count')} target).")
        when 'restore'
          res = SnapshotManager.restore(model, slot)
          send_to_panel('receiveSnapshots', res.fetch('snapshots'))
          if res['palette'].is_a?(Array) && res['palette'].length == 4
            send_to_panel('receiveGeneratedPalette', { 'colors' => res['palette'], 'source' => "Snapshot #{slot}" })
          end
          report(true, "Snapshot slot #{slot} dipulihkan (#{res.fetch('restored_count')} target).")
        when 'delete'
          res = SnapshotManager.delete(model, slot)
          send_to_panel('receiveSnapshots', res.fetch('snapshots'))
          report(true, "Snapshot slot #{slot} dihapus.")
        else
          report(false, "Aksi snapshot tidak dikenal: #{action_name}")
        end
      rescue MaterialEngine::InputError => error
        report(false, error.message)
      rescue StandardError => error
        report(false, "Gagal memproses snapshot: #{error.message}")
      end

      def export_spec_html(spec_payload)
        spec = parse_payload(spec_payload)
        res = SpecExporter.export_html(spec)
        if res['ok']
          report(true, "Kartu spesifikasi HTML disimpan ke #{File.basename(res['path'])}.")
        else
          report(true, 'Ekspor HTML dibatalkan.')
        end
      rescue StandardError => error
        report(false, "Gagal ekspor HTML: #{error.message}")
      end

      def export_spec_png(data_url)
        res = SpecExporter.export_png(data_url.to_s)
        if res['ok']
          report(true, "Kartu spesifikasi PNG disimpan ke #{File.basename(res['path'])}.")
        else
          report(true, 'Ekspor PNG dibatalkan.')
        end
      rescue StandardError => error
        report(false, "Gagal ekspor PNG: #{error.message}")
      end

      def parse_payload(value)
        return {} if value.nil?
        return value if value.is_a?(Hash)

        parsed = JSON.parse(value.to_s)
        parsed.is_a?(Hash) ? parsed : {}
      rescue JSON::ParserError
        {}
      end

      def parse_array(value)
        return [] if value.nil?
        return value if value.is_a?(Array)

        parsed = JSON.parse(value.to_s)
        parsed.is_a?(Array) ? parsed : []
      rescue JSON::ParserError
        []
      end

      def report(ok, message, **details)
        send_to_panel('receiveResult', { 'ok' => ok, 'message' => message }.merge(details))
      end

      def mapping_options
        @mapping_options = default_mapping_options unless @mapping_options.is_a?(Hash)
        @mapping_options['mode'] = 'smart' if @mapping_options['mode'].to_s.empty?
        @mapping_options['detect_special'] = true unless @mapping_options.key?('detect_special')
        @mapping_options['family_overrides'] = {} unless @mapping_options['family_overrides'].is_a?(Hash)
        @mapping_options
      end

      def default_mapping_options
        { 'mode' => 'smart', 'detect_special' => true, 'family_overrides' => {} }
      end

      def target_ids
        @target_ids = [] unless @target_ids.is_a?(Array)
        @target_ids
      end

      def send_to_panel(event, payload)
        json = JSON.generate(payload)
        @dialog.execute_script("window.PaletteCraft && window.PaletteCraft.#{event}(#{json});")
      end
    end
  end
end
