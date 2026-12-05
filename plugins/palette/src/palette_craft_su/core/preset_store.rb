# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'tempfile'
require_relative 'color_harmony'

module Luciansvon
  module PaletteCraftSU
    module PresetStore
      DATA_DIR = File.expand_path('../data', __dir__).freeze
      PRESETS_FILE = File.join(DATA_DIR, 'presets.json').freeze
      PRODUCTION_FILE = File.join(DATA_DIR, 'production_catalog.json').freeze
      PREFS_SECTION = 'palette_craft_su'
      CUSTOM_KEY = 'custom_presets'

      class << self
        attr_writer :custom_file_override
      end

      module_function

      def load_presets
        parse_json_file(PRESETS_FILE, [])
      end

      def load_production_catalog
        parse_json_file(PRODUCTION_FILE, { 'categories' => [], 'templates' => [] })
      end

      def load_custom_presets
        read_custom_presets(custom_storage_path)
      rescue IOError, SystemCallError => error
        warn "#{NAME}: gagal membaca katalog palet kustom: #{error.message}"
        []
      end

      def save_custom_preset(name, colors, style: 'kustom')
        clean_name = name.to_s.strip
        raise ArgumentError, 'Nama palet kustom tidak boleh kosong.' if clean_name.empty?

        hexes = Array(colors).take(4).map { |hex| ColorHarmony.normalize_hex(hex) }
        raise ArgumentError, 'Palet kustom harus berisi 4 warna HEX valid.' unless hexes.length == 4

        entry = { 'name' => clean_name, 'colors' => hexes, 'style' => style.to_s, 'custom' => true }
        update_custom_presets do |list|
          list.reject { |item| item['name'].casecmp?(clean_name) }.unshift(entry)
        end
      end

      def delete_custom_preset(name)
        clean_name = name.to_s.strip
        update_custom_presets do |list|
          list.reject { |item| item['name'].casecmp?(clean_name) }
        end
      end

      def valid_preset_entry?(item)
        item.is_a?(Hash) &&
          item['name'].is_a?(String) && !item['name'].strip.empty? &&
          item['colors'].is_a?(Array) && item['colors'].length == 4 &&
          item['colors'].all? { |hex| ColorHarmony.valid_hex?(hex) }
      end

      def parse_json_file(path, fallback)
        JSON.parse(File.read(path, encoding: 'UTF-8'))
      rescue SystemCallError, JSON::ParserError => error
        warn "#{NAME}: gagal membaca #{File.basename(path)}: #{error.message}"
        fallback
      end

      def read_custom_presets(path)
        if File.exist?(path)
          presets = parse_custom_presets(File.read(path, encoding: 'UTF-8'))
          return presets if presets

          raise IOError, 'Format katalog palet kustom tidak valid.'
        end
        return [] if @custom_file_override || !defined?(Sketchup)

        raw = Sketchup.read_default(PREFS_SECTION, CUSTOM_KEY, nil) if Sketchup.respond_to?(:read_default)
        parse_custom_presets(raw) || recover_windows_presets || []
      end

      def recover_windows_presets
        local = ENV['LOCALAPPDATA']
        return unless local && Sketchup.respond_to?(:version)

        major = Sketchup.version.to_s[/\A\d+/]
        return unless major

        year = 2000 + major.to_i
        path = File.join(local, 'SketchUp', "SketchUp #{year}", 'SketchUp', 'PrivatePreferences.json')
        prefs = JSON.parse(File.read(path, encoding: 'bom|utf-8'))
        return unless prefs.is_a?(Hash)

        parse_custom_presets(prefs.dig('This Computer Only', PREFS_SECTION, CUSTOM_KEY))
      rescue Errno::ENOENT, JSON::ParserError, TypeError
        nil
      end

      def parse_custom_presets(raw)
        return unless raw.is_a?(String)

        text = raw.strip
        # SketchUp's Windows preferences wrap old JSON strings in double quotes.
        text = text[1...-1] if text.start_with?('"[') && text.end_with?(']"')
        parsed = JSON.parse(text)
        parsed.select { |item| valid_preset_entry?(item) } if parsed.is_a?(Array)
      rescue JSON::ParserError
        nil
      end

      def update_custom_presets
        path = custom_storage_path
        dir = File.dirname(path)
        FileUtils.mkdir_p(dir)

        File.open("#{path}.lock", 'a') do |lock|
          raise IOError, 'Gagal mengunci katalog palet kustom.' unless lock.flock(File::LOCK_EX)

          presets = yield read_custom_presets(path)
          Tempfile.create(['custom_presets-', '.json'], dir, encoding: 'UTF-8') do |file|
            file.write(JSON.generate(presets))
            file.flush
            file.fsync
            file.close
            File.rename(file.path, path)
          end
          presets
        end
      end

      def custom_storage_path
        return @custom_file_override if @custom_file_override

        base = ENV['APPDATA'] || ENV['HOME'] || Dir.tmpdir
        File.join(base, 'plugin-palleteGen', 'custom_presets.json')
      end
    end
  end
end
