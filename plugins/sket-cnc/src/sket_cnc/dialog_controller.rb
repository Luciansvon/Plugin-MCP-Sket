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
      @dialog.set_on_closed { detach_observer }
      @dialog.set_file(HTML_PATH)
      @dialog.show
      attach_observer
      @dialog
    end

    def on_reload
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
        @last_nest = Backend.run_sync(cmd)
        @last_nest
      when 'generate_cam'
        cmd = {
          'operation' => 'generate_cam',
          'parts' => data.fetch('parts', []),
          'sheet' => data.fetch('sheet', {}),
          'corner_relief' => data.fetch('corner_relief', {}),
          'tools' => data.fetch('tools', []),
          'material' => data.fetch('material', 'softwood'),
          'ops_25d' => data.fetch('ops_25d', {}),
          'v_carve' => data['v_carve'],
          'chamfer' => data['chamfer'],
          'double_sided' => data['double_sided'],
          'surface_3d' => data['surface_3d'],
          'machine' => data.fetch('machine', 'grbl'),
          'project_name' => model ? ModelScanner.model_label(model) : 'sket_cnc'
        }
        @last_cam = Backend.run_sync(cmd)
        @last_cam
      when 'toggle_preview'
        if data['visible'] == false
          ViewportPreview.clear(model, manage_operation: true)
        else
          passes = data['toolpaths'] || @last_cam&.dig('toolpaths')
          ViewportPreview.show(model, passes, manage_operation: true)
        end
      when 'export_dxf'
        dxf = data['dxf_content'] || @last_nest&.dig('dxf_content') || @last_cam&.dig('dxf_content')
        path = data['path']
        if path.to_s.strip.empty? && defined?(UI) && UI.respond_to?(:savepanel)
          path = UI.savepanel('Simpan Berkas DXF CNC', '', 'sket_cnc_lembaran.dxf')
        end
        return { 'cancelled' => true } if path.to_s.strip.empty?

        Exporter.export_dxf(path: path, dxf_content: dxf)
      when 'export_gcode'
        files = data['gcode_files'] || @last_cam&.dig('gcode_files')
        first_hint = files.is_a?(Array) && files[0] ? files[0]['filename_hint'].to_s : 'sket_cnc.nc'
        path = data['path']
        if path.to_s.strip.empty? && defined?(UI) && UI.respond_to?(:savepanel)
          path = UI.savepanel('Simpan Kode Mesin CNC', '', first_hint)
        end
        return { 'cancelled' => true } if path.to_s.strip.empty?

        Exporter.export_gcode(base_path: path, gcode_files: files)
      else
        raise ArgumentError, "Aksi tidak dikenal: #{action}"
      end
    end

    def reply(payload)
      return unless @dialog

      @dialog.execute_script("window.sketCncHost.reply(#{JSON.generate(payload)})")
    end
  end
end
