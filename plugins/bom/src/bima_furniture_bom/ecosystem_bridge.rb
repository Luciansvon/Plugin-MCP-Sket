# frozen_string_literal: true

require 'fileutils'
require 'pathname'
require 'securerandom'
require 'tempfile'
require 'tmpdir'
require_relative 'scanner'
require_relative 'profile'
require_relative 'exports'

module BimaFurnitureBom
  module EcosystemBridge
    PLUGIN_ID = 'bima_bom' unless const_defined?(:PLUGIN_ID, false)
    module_function

    def register!(on_model_changed: nil, open_panel: nil, on_reload: nil, force: false)
      return if @registered && !force

      @on_model_changed = on_model_changed unless on_model_changed.nil?
      @open_panel = open_panel unless open_panel.nil?
      @on_reload = on_reload unless on_reload.nil?

      spec = {
        id: PLUGIN_ID,
        name: BimaFurnitureBom::NAME,
        version: BimaFurnitureBom::VERSION,
        description: 'Daftar potong, finishing, belanja, efisiensi lembar, HPP, dan penawaran klien (RAB) dari model aktif.',
        source_dir: __dir__,
        on_model_changed: @on_model_changed,
        open_panel: @open_panel,
        on_reload: @on_reload,
        tools: [
          {
            name: 'scan_bom',
            description: 'Baca laporan BOM (scope selection atau model). Set summary_only true untuk laporan ringkas bebas risiko batas frame.',
            writes_model: false,
            parameters: {
              scope: 'selection (bawaan) atau model. Hanya grup dan komponen terlihat.',
              summary_only: 'Opsional boolean: true untuk ringkasan tanpa koordinat tiap potongan lembar.'
            },
            handler: method(:scan_bom)
          },
          {
            name: 'update_settings',
            description: 'Perbarui setelan BOM (ukuran lembar, kerf, harga bahan, tarif upah, margin keuntungan %, biaya tambahan) dan simpan ke model.',
            writes_model: true,
            auto_undo: true,
            parameters: {
              sheet_width: 'Lebar lembar (mm), opsional.',
              sheet_length: 'Panjang lembar (mm), opsional.',
              kerf: 'Tebal mata potong/kerf (mm), opsional.',
              edge_waste: 'Cadangan edging (%), opsional.',
              glue_rate: 'Pemakaian lem HPL (L/m²), opsional.',
              auto_hardware: 'Boolean aturan aksesori otomatis, opsional.',
              margin_pct: 'Persentase margin keuntungan (%), opsional.',
              extra_cost: 'Biaya tambahan/ongkir/pasang (Rp), opsional.',
              prices: 'Objek peta id_bahan => harga Rp, opsional.',
              rates: 'Objek peta cut/finish/install => tarif upah Rp, opsional.',
              save_to_model: 'Boolean (bawaan true) untuk menyimpan setelan ke atribut model.',
              scope: 'selection (bawaan) atau model untuk ringkasan laporan hasil.'
            },
            handler: method(:update_settings)
          },
          {
            name: 'export_csv',
            description: 'Ekspor laporan BOM ke berkas CSV (cutlist, finishes, shopping, costs, atau quotation).',
            writes_model: false,
            parameters: {
              view: 'Salah satu: cutlist (bawaan), finishes, shopping, costs, quotation.',
              scope: 'selection (bawaan) atau model.',
              output_path: 'Jalur absolut file .csv tujuan (opsional).'
            },
            handler: method(:export_csv)
          }
        ]
      }
      ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= []) << spec
      Luciansvon::SketchUpMcp::Registry.flush_queue if defined?(Luciansvon::SketchUpMcp::Registry)
      @registered = true
    end

    def scan_bom(model, args)
      scope = args.fetch('scope', 'selection')
      profile = Profile.load(model)
      scan = Scanner.scan(model, scope: scope)
      report = Calculator.calculate(scan, profile.fetch('settings'), profile.fetch('overrides'))
      payload = args['summary_only'] == true ? Calculator.summarize(report) : report
      payload.merge('ok' => true)
    rescue ArgumentError => error
      raise_mcp_error('invalid_arguments', error.message)
    end

    def update_settings(model, args)
      profile = Profile.load(model)
      merged = profile.fetch('settings').dup
      %w[sheet_width sheet_length kerf edge_waste glue_rate auto_hardware margin_pct extra_cost].each do |key|
        merged[key] = args[key] if args.key?(key) && !args[key].nil?
      end
      %w[prices rates].each do |map_key|
        next unless args.key?(map_key)
        raise ArgumentError, "Parameter #{map_key} harus berupa objek." unless args[map_key].is_a?(Hash)

        merged[map_key] = merged.fetch(map_key, {}).merge(args[map_key])
      end
      normalized = Calculator.normalize_settings(merged)
      new_profile = profile.merge('settings' => normalized)
      saved = args.fetch('save_to_model', true) != false
      Profile.save(model, new_profile, manage_operation: false) if saved

      scan = Scanner.scan(model, scope: args.fetch('scope', 'selection'))
      report = Calculator.calculate(scan, normalized, new_profile.fetch('overrides'))
      Calculator.summarize(report).merge('ok' => true, 'saved_to_model' => saved)
    rescue ArgumentError => error
      raise_mcp_error('invalid_arguments', error.message)
    end

    def export_csv(model, args)
      view = args.fetch('view', 'cutlist').to_s
      scope = args.fetch('scope', 'selection').to_s
      profile = Profile.load(model)
      scan = Scanner.scan(model, scope: scope)
      report = Calculator.calculate(scan, profile.fetch('settings'), profile.fetch('overrides'))
      content = Exports.csv(view, report)

      path = resolve_export_path(args['output_path'], view)
      FileUtils.mkdir_p(File.dirname(path))
      Tempfile.create(['bima-bom-', '.csv'], File.dirname(path)) do |file|
        file.binmode
        file.write("\uFEFF" + content)
        file.close
        FileUtils.mv(file.path, path, force: true)
      end
      { 'ok' => true, 'path' => path, 'view' => view, 'bytes' => File.size(path) }
    rescue ArgumentError => error
      raise_mcp_error('invalid_arguments', error.message)
    end

    def resolve_export_path(raw_path, view)
      if raw_path && !raw_path.to_s.strip.empty?
        path = raw_path.to_s.strip
        raise ArgumentError, 'output_path harus berupa jalur absolut.' unless Pathname.new(path).absolute?

        path += '.csv' unless File.extname(path).casecmp?('.csv')
        return path
      end

      base = ENV['BIMA_SKETCHUP_MCP_DIR']
      if base.nil? || base.empty?
        local = ENV['LOCALAPPDATA']
        base = local && !local.empty? ? File.join(local, 'BimaSketchUpMCP') : Dir.tmpdir
      end
      File.join(base, 'renders', "bom-#{view}-#{SecureRandom.hex(6)}.csv")
    end

    def raise_mcp_error(code, message)
      if defined?(Luciansvon::SketchUpMcp::CommandError)
        raise Luciansvon::SketchUpMcp::CommandError.new(code, message)
      end

      raise ArgumentError, message
    end
  end
end
