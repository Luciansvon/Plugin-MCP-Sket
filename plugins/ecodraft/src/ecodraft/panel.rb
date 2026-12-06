
# frozen_string_literal: true

require_relative 'workspace'

module BimaPlugin_ecodraft
  class Panel
    def initialize
      @dialog = UI::HtmlDialog.new(
        dialog_title: "#{NAME} #{VERSION}", preferences_key: 'com.bima.ecodraft.board.v1', scrollable: true,
        resizable: true, width: 1220, height: 790, min_width: 670, min_height: 480,
        style: UI::HtmlDialog::STYLE_DIALOG
      )
      @dialog.set_file(File.join(__dir__, 'ui', 'index.html'))
      @dialog.add_action_callback('ecodraft_request') { |_context, json| receive(json) }
      @dialog.set_on_closed { close }
    end

    def show
      @dialog.show
      @dialog.bring_to_front
    end

    def visible?
      @dialog.visible?
    end

    def close
      retire
      stop_job_timer
      Backend.cancel(@job_model, @job) if @job
    rescue Backend::Error
      nil
    ensure
      @job = @job_model = nil
    end

    def retire
      @retired = true
      stop_legacy_timer
      UI.stop_timer(@context_timer) if @context_timer
      @context_timer = nil
      watch_job if @job
    end

    def send_event(event)
      @dialog.execute_script("window.EcoDraft && window.EcoDraft.receive(#{JSON.generate(event)});")
    end

    def receive(json)
      return unless json.is_a?(String) && json.bytesize <= Store::LIMIT

      input = JSON.parse(json)
      raise Backend::Error.new('bad_request', 'Perintah panel tidak valid.') unless input.is_a?(Hash)

      model = Sketchup.active_model
      action = input['action']
      case action
      when 'ready'
        send_event('type' => 'ready', 'backend' => Backend.capabilities, 'model_key' => Extractor.model_key(model),
                   'model_title' => model.title, 'scenes' => Extractor.scenes(model))
        document = Workspace.document(model)
        send_event('type' => 'document', 'document' => document) if document
        watch_context
      when 'sync'
        raise Backend::Error.new('backend_busy', 'Tunggu penghitungan yang sedang berjalan.') if @job

        start(model, Workspace.draft(model, input.fetch('scope', 'model'), input.fetch('options', {})),
              cache_document: input['preview'] != true)
      when 'cancel'
        if @job
          status = Backend.cancel(@job_model, @job)
          send_event('type' => 'job', 'state' => status['state'])
        end
      when 'select'
        Workspace.select_part(model, input['source'])
      when 'export'
        save_export(model, input)
      when 'save'
        path = UI.savepanel('Simpan proyek EcoDraft', nil, 'gambar.ecodraft')
        return unless path
        path += '.ecodraft' unless File.extname(path).casecmp?('.ecodraft')
        Store.save_project(path, input.fetch('document'))
        send_event('type' => 'saved', 'path' => path)
      when 'open'
        path = UI.openpanel('Buka proyek EcoDraft', nil, 'EcoDraft (*.ecodraft)|*.ecodraft||')
        return unless path
        doc = Store.open_project(path)
        Workspace.remember(model, doc)
        send_event('type' => 'document', 'document' => doc, 'path' => path)
      end
    rescue Backend::Error => error
      send_event('type' => 'error', 'request' => action, 'code' => error.code, 'message' => error.message)
    rescue JSON::ParserError, KeyError, TypeError, ArgumentError => error
      send_event('type' => 'error', 'request' => action, 'message' => "Perintah panel tidak valid. #{error.message}")
    end

    def start(model, state, cache_document: true)
      @job_model = model
      @job = state.fetch('job_id')
      @cache_document = cache_document
      watch_job
      send_event('type' => 'job', 'state' => state['state'])
    end

    def save_export(model, input)
      raise Backend::Error.new('backend_busy', 'Tunggu penghitungan yang sedang berjalan.') if @job

      options = input.fetch('options')
      format = options.fetch('format')
      unless Store::FORMATS.include?(format)
        raise Backend::Error.new('invalid_format', 'Format ekspor tidak dikenal.')
      end
      path = UI.savepanel("Ekspor #{format.upcase}", nil, "gambar.#{format}")
      return unless path

      path += ".#{format}" unless File.extname(path).casecmp?(".#{format}")
      start(model, Workspace.export(model, input.fetch('document'), options, path))
    end

    # Timers from a previous version still call this method after a live reload.
    def poll
      stop_legacy_timer
      watch_context
      watch_job if @job
    end

    def stop_legacy_timer
      UI.stop_timer(@timer) if @timer
      @timer = nil
    end

    def watch_context
      return if @retired || @context_timer

      @context_timer = UI.start_timer(0.45, true) { poll_context }
      poll_context
    end

    def poll_context
      model = Sketchup.active_model
      return unless model

      path = Array(model.active_path).map(&:persistent_id)
      selection = model.selection.to_a.filter_map do |entity|
        next unless entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)

        (path + [entity.persistent_id]).join('.')
      end
      scenes = Extractor.scenes(model)
      scene_keys = scenes.map { |scene| [scene['id'], scene['name']] }
      context = [Extractor.model_key(model), Workspace.revision(model).number, selection, scene_keys]
      if @last_context != context
        @last_context = context
        send_event('type' => 'context', 'model_key' => context[0], 'revision' => context[1], 'parts' => context[2],
                   'scenes' => scenes)
      end
    end

    def watch_job
      @job_timer ||= UI.start_timer(0.15, true) { poll_job }
    end

    def stop_job_timer
      UI.stop_timer(@job_timer) if @job_timer
      @job_timer = nil
    end

    def poll_job
      state = Workspace.status(@job_model, @job, full: true, cache_document: @cache_document != false)
      return if %w[running cancelling].include?(state['state'])

      @job = @job_model = nil
      stop_job_timer
      if state['state'] == 'succeeded'
        result = state.fetch('result')
        if result['document']
          send_event('type' => 'document', 'document' => result['document'])
        else
          send_event('type' => 'exported', 'path' => result['path'], 'format' => result['format'], 'bytes' => result['bytes'])
        end
      else
        message = state['state'] == 'cancelled' ? 'Pekerjaan dibatalkan.' : "Job #{state['state']}."
        send_event('type' => 'error', 'message' => state.dig('error', 'message') || message)
      end
    rescue Backend::Error => error
      @job = @job_model = nil
      stop_job_timer
      send_event('type' => 'error', 'message' => error.message)
    end
  end
end
