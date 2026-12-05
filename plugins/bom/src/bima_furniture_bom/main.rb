# frozen_string_literal: true

require 'sketchup.rb'
require 'fileutils'
require 'json'
require 'tempfile'
require_relative 'ecosystem_bridge'
require_relative 'exports'

module BimaFurnitureBom
  class ModelChanges < Sketchup::ModelObserver
    def initialize(panel)
      @panel = panel
    end

    def onTransactionCommit(model)
      @panel.invalidate(model, 'transaction')
    end

    alias onTransactionUndo onTransactionCommit
    alias onTransactionRedo onTransactionCommit
    alias onActivePathChanged onTransactionCommit
  end

  class SelectionChanges < Sketchup::SelectionObserver
    def initialize(panel)
      @panel = panel
    end

    def onSelectionBulkChange(selection)
      @panel.selection_changed(selection)
    end

    def onSelectionCleared(selection)
      @panel.selection_changed(selection)
    end

    def onSelectionAdded(selection, _element)
      @panel.selection_changed(selection)
    end

    def onSelectionRemoved(selection, _element)
      @panel.selection_changed(selection)
    end
  end

  class AppChanges < Sketchup::AppObserver
    def initialize(panel)
      @panel = panel
    end

    def onNewModel(model)
      @panel.model_activated(model)
    end

    alias onOpenModel onNewModel
    alias onActivateModel onNewModel

    def onQuit
      @panel.shutdown
    end
  end

  class Panel
    MAX_REQUEST_BYTES = 1_048_576 unless const_defined?(:MAX_REQUEST_BYTES, false)
    SELECTION_DEBOUNCE_SECONDS = 0.08 unless const_defined?(:SELECTION_DEBOUNCE_SECONDS, false)

    def show
      if @dialog&.visible?
        @dialog.bring_to_front
        return
      end

      ensure_app_observer
      @dialog = UI::HtmlDialog.new(
        dialog_title: NAME, preferences_key: 'bima.bom.workshop',
        style: UI::HtmlDialog::STYLE_DIALOG, resizable: true,
        width: 1040, height: 720, min_width: 390, min_height: 480
      )
      @dialog.set_file(File.join(__dir__, 'panel', 'index.html'))
      @dialog.add_action_callback('bom_command') { |_, payload| dispatch(payload) }
      @dialog.set_on_closed { clear }
      @dialog.show
    end

    def reload!
      stop_selection_timer
      detach_model_observers
      detach_app_observer
      @model_observer = @selection_observer = @app_observer = nil

      return unless @dialog&.visible?

      ensure_app_observer
      active = defined?(Sketchup) ? Sketchup.active_model : nil
      watch(active) if model_valid?(active)
      @dialog.set_file(File.join(__dir__, 'panel', 'index.html'))
    end

    def invalidate(model, _command)
      return unless @dialog&.visible? && @model.equal?(model) && !@saving && !@stale

      @stale = true
      @dialog.execute_script('window.bomHost.stale()')
    end

    def selection_changed(selection)
      return if @focusing || !@dialog&.visible?

      stop_selection_timer
      if defined?(UI) && UI.respond_to?(:start_timer)
        @selection_timer = UI.start_timer(SELECTION_DEBOUNCE_SECONDS, false) do
          @selection_timer = nil
          process_selection_change
        end
      else
        process_selection_change(selection)
      end
    end

    def model_activated(model)
      stop_selection_timer
      return unless @dialog&.visible?
      return if @model.equal?(model)

      detach_model_observers
      return unless @report

      @stale = true
      @dialog.execute_script('window.bomHost.stale()')
    end

    def shutdown
      stop_selection_timer
      detach_model_observers
      detach_app_observer
    end

    private

    def clear
      shutdown
      @dialog = @model = @scan = @profile = @report = nil
      @profile_source = nil
      @focused_selection_ids = nil
      @stale = false
      @dirty = false
    end

    def dispatch(payload)
      id = nil
      raise ArgumentError, 'Permintaan BOM terlalu besar.' unless payload.is_a?(String) && payload.bytesize <= MAX_REQUEST_BYTES

      request = JSON.parse(payload)
      id = request.fetch('id')
      data = request.fetch('data', {})
      result = case request.fetch('action')
               when 'scan' then scan(data.fetch('scope', 'selection'))
               when 'part' then edit_part(data)
               when 'settings' then edit_settings(data)
               when 'save' then save
               when 'export' then export(data.fetch('view'))
               when 'focus' then focus_part(data)
               else raise ArgumentError, 'Aksi BOM tidak dikenal.'
               end
      reply(id, result)
    rescue ArgumentError, JSON::ParserError, KeyError, TypeError => error
      reply(id, nil, error.message)
    rescue StandardError => error
      warn "BOM Workshop: #{error.class}: #{error.message}"
      reply(id, nil, 'Aksi BOM gagal. Lihat Ruby Console untuk detail.')
    end

    def scan(scope)
      model = Sketchup.active_model
      raise ArgumentError, 'Buka model SketchUp terlebih dahulu.' unless model

      same_model = @model.equal?(model)
      source = Profile.stored(model)
      keep_edits = same_model && @dirty && source == @profile_source
      profile = keep_edits ? @profile : Profile.load(model)
      scanned = Scanner.scan(model, scope: scope)
      report = Calculator.calculate(scanned, profile.fetch('settings'), profile.fetch('overrides'))
      watch(model) unless @watched_model.equal?(model)
      message = 'Setelan model berubah. Pindai ulang memakai setelan tersimpan.' if same_model && @dirty && !keep_edits
      @model, @scan, @profile, @report = model, scanned, profile, report
      @profile_source = source
      @dirty = keep_edits
      @stale = false
      { 'report' => @report, 'dirty' => @dirty, 'message' => message }
    end

    def watch(model)
      detach_model_observers
      @model_observer ||= ModelChanges.new(self)
      @selection_observer ||= SelectionChanges.new(self)
      @watched_model = model
      model.add_observer(@model_observer)
      return unless model.respond_to?(:selection) && model.selection.respond_to?(:add_observer)

      model.selection.add_observer(@selection_observer)
    end

    def ensure_app_observer
      return unless defined?(Sketchup) && Sketchup.respond_to?(:add_observer)

      @app_observer ||= AppChanges.new(self)
      Sketchup.remove_observer(@app_observer) if Sketchup.respond_to?(:remove_observer)
      Sketchup.add_observer(@app_observer)
    end

    def detach_model_observers
      target = @watched_model || @model
      if model_valid?(target)
        target.remove_observer(@model_observer) if @model_observer
        selection = target.respond_to?(:selection) ? target.selection : nil
        if selection && (!selection.respond_to?(:valid?) || selection.valid?) && selection.respond_to?(:remove_observer)
          selection.remove_observer(@selection_observer) if @selection_observer
        end
      end
      @watched_model = nil
    end

    def detach_app_observer
      return unless @app_observer && defined?(Sketchup) && Sketchup.respond_to?(:remove_observer)

      Sketchup.remove_observer(@app_observer)
    end

    def model_valid?(model)
      model && (!model.respond_to?(:valid?) || model.valid?)
    end

    def stop_selection_timer
      return unless @selection_timer

      timer = @selection_timer
      @selection_timer = nil
      UI.stop_timer(timer) if defined?(UI) && UI.respond_to?(:stop_timer)
    end

    def process_selection_change(selection = nil)
      return unless @dialog&.visible? && model_valid?(@model) && @model.equal?(Sketchup.active_model)

      selection ||= @model.selection
      current_pids = selection_pids(selection)
      if @focused_selection_ids && @focused_selection_ids == current_pids
        @focused_selection_ids = nil
        return
      end
      @focused_selection_ids = nil

      matched_ids = find_matching_part_ids(@model, selection)
      if matched_ids.any?
        payload = JSON.generate({ 'ids' => matched_ids }, ascii_only: true)
        @dialog.execute_script("window.bomHost.setSelection(#{payload})")
      end

      invalidate(@model, 'selection') if @report && @report['scope'] == 'selection'
    end

    def selection_pids(selection)
      return [] unless selection

      selection.filter_map do |entity|
        next unless (!entity.respond_to?(:valid?) || entity.valid?) && entity.respond_to?(:persistent_id)

        entity.persistent_id.to_s
      end.sort
    end

    def find_matching_part_ids(model, selection)
      return [] unless @report && selection

      prefix = model.respond_to?(:active_path) ? Array(model.active_path) : []
      prefix_ids = prefix.filter_map do |ent|
        ent.persistent_id.to_s if (!ent.respond_to?(:valid?) || ent.valid?) && ent.respond_to?(:persistent_id)
      end
      selected_paths = selection.filter_map do |ent|
        next unless (!ent.respond_to?(:valid?) || ent.valid?) && ent.respond_to?(:persistent_id)

        (prefix_ids + [ent.persistent_id.to_s]).join('.')
      end
      return [] if selected_paths.empty?

      part_ids = @report.fetch('parts', []).flat_map { |part| part.fetch('ids', []) }
      exact = part_ids.select { |id| selected_paths.include?(id) }
      return exact unless exact.empty?

      part_ids.select do |id|
        selected_paths.any? { |path| id == path || id.start_with?("#{path}.") }
      end
    end

    def edit_part(data)
      current!
      row = @report.fetch('parts').find { |part| part.fetch('code') == data['code'] }
      raise ArgumentError, 'Part berubah. Pindai ulang sebelum mengedit.' unless row

      changes = Calculator.normalize_override(data.fetch('values'))
      if changes['edges']
        left, right, top, bottom = changes['edges']
        if left + right >= row['x'] || top + bottom >= row['y']
          raise ArgumentError, 'Edging harus menyisakan ukuran potong yang positif.'
        end
      end
      overrides = @profile.fetch('overrides').dup
      row.fetch('ids').each { |id| overrides[id] = overrides.fetch(id, {}).merge(changes) }
      calculate(@profile.merge('overrides' => overrides))
    end

    def edit_settings(data)
      current!
      calculate(@profile.merge('settings' => Calculator.normalize_settings(data)))
    end

    def calculate(profile)
      report = Calculator.calculate(@scan, profile.fetch('settings'), profile.fetch('overrides'))
      @profile, @report, @dirty = profile, report, true
      { 'report' => @report, 'dirty' => @dirty }
    end

    def save
      current!
      @saving = true
      Profile.save(@model, @profile)
      @profile_source = Profile.stored(@model)
      @dirty = false
      { 'dirty' => false, 'message' => 'Setelan tersimpan di model. Simpan file SketchUp untuk menyimpannya ke disk.' }
    ensure
      @saving = false
    end

    def export(view)
      current!
      content = Exports.csv(view, @report)
      path = UI.savepanel('Simpan CSV BOM', '', "bom-#{view}.csv")
      return { 'message' => 'Ekspor dibatalkan.' } if path.to_s.strip.empty?

      path = path.to_s.strip
      path += '.csv' unless File.extname(path).casecmp?('.csv')
      Tempfile.create(['bima-bom-', '.csv'], File.dirname(path)) do |file|
        file.binmode
        file.write("\uFEFF" + content)
        file.close
        FileUtils.mv(file.path, path, force: true)
      end
      { 'message' => "CSV tersimpan sebagai #{File.basename(path)}." }
    end

    def focus_part(data)
      current!
      ids = Array(data['ids']).map(&:to_s).reject(&:empty?)
      raise ArgumentError, 'Part tidak memiliki ID untuk disorot.' if ids.empty?

      paths = ids.filter_map { |pid_path| resolve_instance_path(@model, pid_path) }
      raise ArgumentError, 'Part sudah berubah atau dihapus. Pindai ulang model.' if paths.empty?

      active_set = @model.respond_to?(:active_entities) ? @model.active_entities : @model.entities
      targets = paths.filter_map do |inst_path|
        leaf = inst_path.respond_to?(:to_a) ? inst_path.to_a.last : inst_path.last
        if leaf && leaf.valid? && active_set.include?(leaf)
          leaf
        else
          inst_path.to_a.reverse.find { |ent| ent.valid? && active_set.include?(ent) }
        end
      end.uniq

      if targets.empty?
        raise ArgumentError, 'Part tidak dapat disorot pada konteks edit aktif saat ini. Tutup mode edit grup atau pindai ulang model.'
      end

      @focusing = true
      stop_selection_timer
      begin
        @model.selection.clear
        @model.selection.add(targets)
        @focused_selection_ids = selection_pids(@model.selection)
      ensure
        @focusing = false
      end

      focused_via_namer = false
      namer_error = nil
      if defined?(PulginNamer) && PulginNamer.respond_to?(:focus_model_path) && paths.first
        namer_result = PulginNamer.focus_model_path(@model, paths.first)
        if namer_result.is_a?(Hash) && namer_result[:ok] == false
          raise ArgumentError, namer_result[:message].to_s if namer_result[:error].to_s == 'object_hidden'

          namer_error = namer_result[:message].to_s
        else
          focused_via_namer = true
        end
      end

      unless focused_via_namer
        view = @model.respond_to?(:active_view) ? @model.active_view : nil
        if view && view.respond_to?(:zoom)
          view.zoom(targets)
          view.invalidate if view.respond_to?(:invalidate)
        elsif namer_error && !namer_error.empty?
          raise ArgumentError, namer_error
        end
      end

      { 'message' => 'Panel disorot di layar SketchUp.' }
    end

    def resolve_instance_path(model, path_str)
      return nil unless path_str.match?(/\A\d+(?:\.\d+)*\z/)

      entities = model.entities
      chain = []
      parts = path_str.split('.')
      parts.each_with_index do |pid_str, idx|
        pid = pid_str.to_i
        found = entities.find { |ent| ent.valid? && ent.respond_to?(:persistent_id) && ent.persistent_id == pid }
        return nil unless found

        chain << found
        break if idx == parts.length - 1
        return nil unless found.respond_to?(:definition) && found.definition

        entities = found.definition.entities
      end
      return chain unless defined?(Sketchup::InstancePath)

      begin
        Sketchup::InstancePath.new(chain)
      rescue StandardError
        chain
      end
    end

    def current!
      unless @report && !@stale && @model.equal?(Sketchup.active_model)
        raise ArgumentError, 'Pindai ulang model yang aktif sebelum melanjutkan.'
      end
    end

    def reply(id, result, error = nil)
      json = JSON.generate({ 'id' => id, 'result' => result, 'error' => error }, ascii_only: true)
      @dialog&.execute_script("window.bomHost.reply(#{json})")
    end
  end

  @panel ||= Panel.new
  unless file_loaded?(__FILE__)
    if defined?(UI::Command)
      cmd = UI::Command.new(NAME) { @panel.show }
      cmd.tooltip = 'Buka panel daftar potong, HPL, belanja, dan RAB BOM Workshop'
      cmd.small_icon = File.join(__dir__, 'panel', 'icons', 'bom-16.png')
      cmd.large_icon = File.join(__dir__, 'panel', 'icons', 'bom-24.png')
      UI.menu('Extensions').add_item(cmd)
      if defined?(UI::Toolbar)
        toolbar = UI::Toolbar.new(NAME)
        toolbar.add_item(cmd)
        case toolbar.get_last_state
        when TB_NEVER_SHOWN then toolbar.show
        when TB_VISIBLE then toolbar.restore
        end
      end
    else
      UI.menu('Extensions').add_item(NAME) { @panel.show }
    end
    file_loaded(__FILE__)
  end
  EcosystemBridge.register!(
    on_model_changed: @panel.method(:invalidate),
    open_panel: @panel.method(:show),
    on_reload: @panel.method(:reload!),
    force: true
  )
end
