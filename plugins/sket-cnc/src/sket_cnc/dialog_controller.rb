# frozen_string_literal: true

require 'json'
require_relative 'backend'
require_relative 'exporter'
require_relative 'model_scanner'
require_relative 'tool_library'
require_relative 'viewport_preview'

module BimaPlugin_sket_cnc
  module DialogController
    HTML_PATH = File.join(__dir__, 'ui', 'index.html') unless const_defined?(:HTML_PATH, false)
    PREF_KEY = 'Bima_SketCNC_Panel' unless const_defined?(:PREF_KEY, false)
    PREVIEW_CHUNK_BYTES = 128 * 1024 unless const_defined?(:PREVIEW_CHUNK_BYTES, false)

    unless const_defined?(:ModelSelectionWatcher, false)
      class ModelSelectionWatcher < Sketchup::SelectionObserver
        def initialize(controller)
          @controller = controller
        end

        def onSelectionBulkChange(_selection)
          @controller.notify_selection_changed
        end

        def onSelectionCleared(_selection)
          @controller.notify_selection_changed
        end
      end
    end

    module_function

    def open_panel
      if @dialog&.visible?
        @dialog.bring_to_front
        attach_observer
        return @dialog
      end

      @dialog = UI::HtmlDialog.new(
        dialog_title: NAME,
        preferences_key: PREF_KEY,
        scrollable: true,
        resizable: true,
        width: 1040,
        height: 720,
        min_width: 420,
        min_height: 520,
        style: UI::HtmlDialog::STYLE_DIALOG
      )
      @dialog.add_action_callback('cnc_command') do |_ctx, raw_json|
        handle_command(raw_json)
      end
      @dialog.set_on_closed do
        cancel_panel_job
        detach_observer
      end
      @dialog.set_file(HTML_PATH)
      @dialog.show
      attach_observer
      @dialog
    end

    def on_reload
      cancel_panel_job
      detach_observer
      return unless @dialog&.visible?

      attach_observer
      @dialog.set_file(HTML_PATH)
    end

    def notify_selection_changed
      return unless @dialog&.visible?

      model = Sketchup.active_model
      count = model&.selection ? model.selection.length : 0
      @dialog.execute_script("window.sketCncHost && window.sketCncHost.onSelectionChange(#{count})")
    end

    def attach_observer
      model = Sketchup.active_model
      return unless model&.respond_to?(:selection)

      detach_observer
      @watched_model = model
      @observer = ModelSelectionWatcher.new(self)
      model.selection.add_observer(@observer)
    rescue StandardError
      nil
    end

    def detach_observer
      return unless @watched_model && @observer

      @watched_model.selection.remove_observer(@observer) if @watched_model.valid?
    rescue StandardError
      nil
    ensure
      @watched_model = nil
      @observer = nil
    end

    def handle_command(raw_json)
      req = JSON.parse(raw_json.to_s)
      id = req['id']
      action = req['action'].to_s
      data = req['data'].is_a?(Hash) ? req['data'] : {}
      model = Sketchup.active_model

      result = dispatch(model, action, data)
      reply(id: id, result: result)
    rescue StandardError => error
      reply(id: id, error: error.message)
    end

    def dispatch(model, action, data)
      case action
      when 'panel_ready'
        lib = ToolLibrary.load(model)
        caps = Backend.capabilities
        {
          'model_title' => model ? ModelScanner.model_label(model) : nil,
          'selection_count' => model&.selection ? model.selection.length : 0,
          'backend' => caps,
          'library' => lib
        }
      when 'scan_parts'
        ModelScanner.scan(model, scope: data.fetch('scope', 'auto'))
      when 'save_tools'
        ToolLibrary.save(
          model,
          tools: data.fetch('tools'),
          material: data.fetch('material', 'softwood'),
          manage_operation: true
        )
      when 'nest_and_dxf'
        cmd = {
          'operation' => 'nest_and_dxf',
          'parts' => data.fetch('parts', []),
          'sheet' => data.fetch('sheet', {}),
          'corner_relief' => data.fetch('corner_relief', {})
        }
        @last_nest = nil
        start_panel_job(model, cmd)
      when 'generate_cam'
        cmd = {
          'operation' => 'generate_cam',
          'parts' => data.fetch('parts', []),
          'sheet' => data.fetch('sheet', {}),
          'corner_relief' => data.fetch('corner_relief', {}),
          'tools' => validated_tools(data['tools']),
          'material' => data.fetch('material', 'softwood'),
          'ops_25d' => data.fetch('ops_25d', {}),
          'v_carve' => data['v_carve'],
          'chamfer' => data['chamfer'],
          'double_sided' => data['double_sided'],
          'surface_3d' => data['surface_3d'],
          'machine' => data.fetch('machine', 'grbl'),
          'project_name' => model ? ModelScanner.model_label(model) : 'sket_cnc'
        }
        @last_cam = nil
        start_panel_job(model, cmd)
      when 'cnc_job_status'
        panel_job_status(model, data.fetch('job_id'))
      when 'cnc_job_chunk'
        panel_job_chunk(model, data.fetch('job_id'), data.fetch('index'))
      when 'toggle_preview'
        if data['visible'] == false
          ViewportPreview.clear(model, manage_operation: true)
        else
          passes = @last_cam&.dig('toolpaths')
          ViewportPreview.show(model, passes, manage_operation: true)
        end
      when 'export_dxf'
        # Path dan konten dari HtmlDialog tidak dipercaya: pakai hasil hitungan.
        dxf = @last_nest&.dig('dxf_content') || @last_cam&.dig('dxf_content')
        raise ArgumentError, 'Tata papan terlebih dahulu sebelum menyimpan DXF.' if dxf.to_s.strip.empty?

        path = savepanel_path('Simpan Berkas DXF CNC', 'sket_cnc_lembaran.dxf')
        return { 'cancelled' => true } unless path

        Exporter.export_dxf(path: path, dxf_content: dxf)
      when 'export_gcode'
        reject_unsafe_cam!(@last_cam)
        files = @last_cam&.dig('gcode_files')
        raise ArgumentError, 'Belum ada kode mesin CNC yang dihitung.' unless files.is_a?(Array) && !files.empty?

        first_hint = files[0].is_a?(Hash) ? files[0]['filename_hint'].to_s : ''
        first_hint = 'sket_cnc.nc' if first_hint.strip.empty? || File.extname(first_hint).empty?
        path = savepanel_path('Simpan Kode Mesin CNC', first_hint)
        return { 'cancelled' => true } unless path

        Exporter.export_gcode(base_path: path, gcode_files: files)
      else
        raise ArgumentError, "Aksi tidak dikenal: #{action}"
      end
    end

    def panel_owner(model)
      "sket_cnc_panel:#{model.object_id}"
    end

    def start_panel_job(model, command)
      owner = panel_owner(model)
      status = Backend.start(owner, command)
      @panel_job = { id: status.fetch('job_id'), owner: owner, operation: command.fetch('operation') }
      status
    end

    def find_panel_job(model, id)
      job = @panel_job
      raise ArgumentError, 'Job panel CNC tidak tersedia untuk model ini.' unless job && job[:id] == id && job[:owner] == panel_owner(model)

      job
    end

    def panel_job_status(model, id)
      job = find_panel_job(model, id)
      unless job[:preview]
        status = Backend.status(job[:owner], id)
        return status unless status['state'] == 'succeeded'

        result = status.fetch('result')
        if job[:operation] == 'generate_cam'
          remember_cam(result)
        else
          remember_nest(result)
        end
        preview = result.reject { |key| %w[dxf_content gcode_files sim_reports].include?(key) }
        preview['has_dxf'] = !result['dxf_content'].to_s.empty?
        if job[:operation] == 'generate_cam'
          files = result['gcode_files'] || []
          preview['gcode_files'] = files.map { |file| file.slice('side', 'filename_hint', 'machine', 'line_count') }
          preview['gcode_sample'] = files.first&.fetch('content', '').to_s.each_line.take(45).join
          preview['sim_reports'] = (result['sim_reports'] || []).map { |report| report.slice('sheet_index', 'side', 'collisions') }
        end
        job[:preview] = JSON.generate(preview, ascii_only: true)
      end
      count = (job[:preview].bytesize + PREVIEW_CHUNK_BYTES - 1) / PREVIEW_CHUNK_BYTES
      { 'job_id' => id, 'state' => 'succeeded', 'chunk_count' => count }
    end

    def panel_job_chunk(model, id, index)
      job = find_panel_job(model, id)
      unless job[:preview] && index.is_a?(Integer) && index >= 0
        raise ArgumentError, 'Bagian hasil CNC tidak tersedia.'
      end

      chunk = job[:preview].byteslice(index * PREVIEW_CHUNK_BYTES, PREVIEW_CHUNK_BYTES)
      raise ArgumentError, 'Bagian hasil CNC tidak tersedia.' if chunk.nil? || chunk.empty?

      { 'chunk' => chunk }
    end

    def cancel_panel_job
      job = @panel_job
      @panel_job = nil
      Backend.cancel(job[:owner], job[:id]) if job && !job[:preview]
    rescue Backend::Error
      nil
    end

    def last_nest
      @last_nest
    end

    def last_cam
      @last_cam
    end

    def remember_nest(result)
      @last_nest = result
    end

    def remember_cam(result)
      @last_cam = result
    end

    def validated_tools(value)
      return [] unless value.is_a?(Array) && !value.empty?

      ToolLibrary.validate_tools!(value)
    end

    def safety_errors(cam)
      checks = cam.is_a?(Hash) ? cam['safety_checks'] : nil
      return [] unless checks.is_a?(Array)

      checks.select { |item| item.is_a?(Hash) && item['level'].to_s == 'error' }
    end

    def reject_unsafe_cam!(cam)
      blockers = safety_errors(cam)
      return if blockers.empty?

      detail = blockers.filter_map { |item| item['message'].to_s }.reject(&:empty?).uniq.first(3).join('; ')
      suffix = detail.empty? ? '' : " (#{detail})"
      raise ArgumentError, "Ekspor kode mesin ditolak: pemeriksaan keamanan CAM berlevel error#{suffix}. Perbaiki model/setelan lalu hitung ulang CAM."
    end

    def savepanel_path(title, default_name)
      return nil unless defined?(UI) && UI.respond_to?(:savepanel)

      chosen = UI.savepanel(title, '', default_name)
      chosen.is_a?(String) && !chosen.strip.empty? ? chosen : nil
    end

    def reply(payload)
      return unless @dialog

      @dialog.execute_script("window.sketCncHost.reply(#{JSON.generate(payload)})")
    end
  end
end
