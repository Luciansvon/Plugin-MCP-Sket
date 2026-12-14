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
      if data['model_key'] && data['model_key'] != model_key(model)
        raise ArgumentError, 'Model SketchUp berubah. Muat ulang panel sebelum melanjutkan.' unless %w[panel_ready cnc_job_cancel].include?(action)
      end
      revision = data['revision']
      if action != 'cnc_job_cancel' && revision.is_a?(Integer) && revision >= 0 && revision <= 2**53
        revisions = (@panel_revisions ||= {})
        key = model_key(model)
        previous = revisions[key]
        raise ArgumentError, 'Permintaan panel sudah usang. Muat ulang panel lalu coba lagi.' if action != 'panel_ready' && previous && revision < previous
        revisions[key] = action == 'panel_ready' ? [previous || 0, revision].max : revision
      end
      case action
      when 'panel_ready'
        lib = ToolLibrary.load(model)
        lib['catalog'] = optional_tool_catalog(lib['tools'])
        caps = Backend.capabilities
        {
          'model_title' => model ? ModelScanner.model_label(model) : nil,
          'model_key' => model_key(model),
          'panel_revision' => (@panel_revisions || {})[model_key(model)] || 0,
          'selection_count' => model&.selection ? model.selection.length : 0,
          'backend' => caps,
          'library' => lib
        }
      when 'scan_parts'
        result = ModelScanner.scan(model, scope: data.fetch('scope', 'auto'))
        invalidate_results!
        result
      when 'save_tools'
        result = ToolLibrary.save(
          model,
          tools: data.fetch('tools'),
          material: data.fetch('material', 'softwood'),
          manage_operation: true
        )
        invalidate_results!
        result
      when 'nest_and_dxf'
        cmd = {
          'operation' => 'nest_and_dxf',
          'parts' => data.fetch('parts', []),
          'sheet' => data.fetch('sheet', {}),
          'corner_relief' => data.fetch('corner_relief', {}),
          'revision' => data['revision'],
          'model_key' => model_key(model)
        }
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
          'project_name' => model ? ModelScanner.model_label(model) : 'sket_cnc',
          'revision' => data['revision'],
          'model_key' => model_key(model)
        }
        start_panel_job(model, cmd)
      when 'cnc_job_status'
        panel_job_status(model, data.fetch('job_id'))
      when 'cnc_job_cancel'
        job_id = data.fetch('job_id')
        raise ArgumentError, 'Job panel CNC tidak tersedia.' unless @panel_job && @panel_job[:id] == job_id

        cancel_panel_job(job_id)
        { 'state' => 'cancelled', 'job_id' => job_id }
      when 'cnc_job_chunk'
        panel_job_chunk(model, data.fetch('job_id'), data.fetch('index'))
      when 'toggle_preview'
        if data['visible'] == false
          ViewportPreview.clear(model, manage_operation: true)
        else
          ensure_result_eligible!(:cam, model: model, revision: data['revision'], model_key: data['model_key'],
                                  source_name: data['source'].to_s.empty? ? 'panel' : data['source'], job_id: data['job_id'])
          passes = @last_cam&.dig('toolpaths')
          raise ArgumentError, 'Jalur potong CAM tidak tersedia untuk pratinjau.' unless passes.is_a?(Array) && !passes.empty?

          ViewportPreview.show(model, passes, manage_operation: true)
        end
      when 'export_dxf'
        source = data['result_source'].to_s == 'cam' ? :cam : :nest
        ensure_result_eligible!(source, model: model, revision: data['revision'], model_key: data['model_key'],
                                source_name: data['source'].to_s.empty? ? 'panel' : data['source'], job_id: data['job_id'])
        reject_unsafe_cam!(@last_cam) if source == :cam
        result = source == :nest ? @last_nest : @last_cam
        dxf = result&.dig('dxf_content')
        raise ArgumentError, 'Tata papan terlebih dahulu sebelum menyimpan DXF.' if dxf.to_s.strip.empty?

        path = savepanel_path('Simpan Berkas DXF CNC', 'sket_cnc_lembaran.dxf')
        return { 'cancelled' => true } unless path

        Exporter.export_dxf(path: path, dxf_content: dxf)
      when 'export_gcode'
        ensure_result_eligible!(:cam, model: model, revision: data['revision'], model_key: data['model_key'],
                                source_name: data['source'].to_s.empty? ? 'panel' : data['source'], job_id: data['job_id'])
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

    def model_key(model)
      return 'model:none' unless model

      guid = model.respond_to?(:guid) ? model.guid.to_s : ''
      path = model.respond_to?(:path) ? model.path.to_s : ''
      "model:#{model.object_id}:#{guid}:#{path}"
    end

    def optional_tool_catalog(active_tools)
      path = File.join(__dir__, 'tool_catalog.json')
      return [] unless File.file?(path)

      active_ids = Array(active_tools).filter_map { |tool| tool['id'] if tool.is_a?(Hash) }
      JSON.parse(File.read(path)).filter_map do |tool|
        next unless tool.is_a?(Hash) && !active_ids.include?(tool['id'])

        tool.merge('catalog_only' => tool['cam_supported'] == false || %w[o_flute dovetail bowl_tray].include?(tool['tool_type']))
      end
    rescue JSON::ParserError, SystemCallError
      []
    end

    def start_panel_job(model, command)
      owner = panel_owner(model)
      cancel_panel_job
      # UI bookkeeping is not part of the strict worker command schema.
      status = Backend.start(owner, command.reject { |key, _| %w[revision model_key].include?(key) })
      remember_cam(nil)
      remember_nest(nil)
      epoch = (@job_epoch ||= 0)
      @panel_job = { id: status.fetch('job_id'), owner: owner, operation: command.fetch('operation'),
                     model_key: command['model_key'] || model_key(model), revision: command['revision'],
                     epoch: epoch }
      status
    end

    def find_panel_job(model, id)
      job = @panel_job
      raise ArgumentError, 'Job panel CNC tidak tersedia untuk model ini.' unless job && job[:id] == id && job[:owner] == panel_owner(model)

      job
    end

    def panel_job_status(model, id)
      job = find_panel_job(model, id)
      unless panel_job_current?(job, model)
        begin
          Backend.cancel(job[:owner], job[:id]) unless job[:preview]
        rescue Backend::Error
          nil
        end
        return { 'job_id' => id, 'state' => 'cancelled', 'error' => { 'message' => 'Model atau setelan berubah saat hitungan berjalan.' } }
      end

      unless job[:preview]
        status = Backend.status(job[:owner], id)
        return status unless status['state'] == 'succeeded'

        unless panel_job_current?(job, model)
          Backend.cancel(job[:owner], id)
          return { 'job_id' => id, 'state' => 'cancelled', 'error' => { 'message' => 'Model atau setelan berubah saat hitungan berjalan.' } }
        end

        result = status.fetch('result')
        if job[:operation] == 'generate_cam'
          current = panel_job_current?(job, model)
          remember_cam(result, model: model, revision: job[:revision], source: 'panel', job_id: id) if current
        else
          current = panel_job_current?(job, model)
          remember_nest(result, model: model, revision: job[:revision], source: 'panel', job_id: id) if current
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
      raise ArgumentError, 'Hasil hitungan sudah usang karena model atau setelan berubah.' unless panel_job_current?(job, model)
      unless job[:preview] && index.is_a?(Integer) && index >= 0
        raise ArgumentError, 'Bagian hasil CNC tidak tersedia.'
      end

      chunk = job[:preview].byteslice(index * PREVIEW_CHUNK_BYTES, PREVIEW_CHUNK_BYTES)
      raise ArgumentError, 'Bagian hasil CNC tidak tersedia.' if chunk.nil? || chunk.empty?

      { 'chunk' => chunk }
    end

    def panel_job_current?(job, model)
      return false unless job[:model_key] == model_key(model)
      return false if job.key?(:epoch) && job[:epoch] != @job_epoch
      return true if job[:revision].nil?

      @panel_revisions&.fetch(job[:model_key], job[:revision]) == job[:revision]
    end

    def cancel_panel_job(id = nil)
      job = @panel_job
      return if id && (!job || job[:id] != id)

      @panel_job = nil
      @job_epoch = (@job_epoch || 0) + 1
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

    # A new scan or tool list makes any cached nest/CAM result stale.
    def invalidate_results!
      cancel_panel_job
      @job_epoch = (@job_epoch || 0) + 1
      remember_cam(nil)
      remember_nest(nil)
    end

    def remember_nest(result, model: nil, revision: nil, source: 'mcp', job_id: nil)
      @last_nest = result
      @nest_record = result && result_record(result, model: model, revision: revision, source: source, job_id: job_id)
    end

    def remember_cam(result, model: nil, revision: nil, source: 'mcp', job_id: nil)
      @last_cam = result
      @cam_record = result && result_record(result, model: model, revision: revision, source: source, job_id: job_id)
    end

    def result_record(result, model:, revision:, source:, job_id:)
      { result: result, model_key: model_key(model), revision: revision, source: source.to_s,
        job_id: job_id&.to_s, result_id: result['result_id'] }
    end

    def result_eligible?(kind, model:, revision:, source: 'panel', job_id: nil, result_id: nil, model_key: nil)
      record = kind.to_sym == :nest ? @nest_record : @cam_record
      return false unless record && record[:model_key] == self.model_key(model)
      return false if model_key && model_key != record[:model_key]
      return false unless record[:source] == source.to_s
      return false unless record[:revision] == revision
      return false if job_id && record[:job_id] != job_id.to_s
      return false if record[:job_id] && record[:job_id] != job_id.to_s
      return false if record[:result_id] && record[:result_id] != result_id
      true
    end

    def ensure_result_eligible!(kind, model:, revision:, model_key:, source_name:, job_id:, result_id: nil)
      if model_key.to_s != self.model_key(model)
        raise ArgumentError, 'Model SketchUp berubah. Hitung ulang hasil sebelum ekspor.'
      end
      unless result_eligible?(kind, model: model, revision: revision, source: source_name, job_id: job_id,
                              result_id: result_id, model_key: model_key)
        raise ArgumentError, 'Hasil sudah berubah atau berasal dari hitungan lain. Hitung ulang sebelum ekspor.'
      end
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
