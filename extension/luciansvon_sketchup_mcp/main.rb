# frozen_string_literal: true

require_relative 'commands'
require_relative 'bridge'
require_relative 'panel'
require_relative 'registry'

module Luciansvon
  module SketchUpMcp
    PREF_SECTION = 'Luciansvon.SketchUpMcp'
    PREF_AUTO_START = 'auto_start'

    class ModelObserver < Sketchup::AppObserver
      def initialize(commands, on_change = nil)
        @commands = commands
        @on_change = on_change
      end

      def onNewModel(model)
        @commands.reset_model(model)
        @on_change&.call
      end

      alias onOpenModel onNewModel
      alias onActivateModel onNewModel

      def onQuit
        SketchUpMcp.stop_bridge
      end
    end

    class << self
      def bridge_running?
        !!@bridge&.running?
      end

      def auto_start_enabled?
        return true unless Sketchup.respond_to?(:read_default)

        raw = Sketchup.read_default(PREF_SECTION, PREF_AUTO_START, true)
        return true if raw.nil?
        return raw unless raw.is_a?(String)

        raw.strip.downcase != 'false'
      rescue StandardError
        true
      end

      def auto_start_enabled=(flag)
        enabled = !!flag
        if Sketchup.respond_to?(:write_default)
          Sketchup.write_default(PREF_SECTION, PREF_AUTO_START, enabled)
        end
        enabled
      end

      def schedule_auto_start
        return unless auto_start_enabled?

        UI.start_timer(0.5, false) { auto_start_bridge! }
      rescue StandardError => error
        warn "SketchUp MCP auto-start scheduling failed: #{error.class}: #{error.message}"
      end

      def auto_start_bridge!
        return false unless auto_start_enabled?
        return true if bridge_running?

        start_bridge
        if Sketchup.respond_to?(:set_status_text)
          Sketchup.set_status_text('MCP aktif.')
        end
        true
      rescue CommandError => error
        if error.code == 'bridge_already_active'
          warn 'SketchUp MCP auto-start dilewati: instance SketchUp lain sedang menjalankan bridge.'
        else
          warn "SketchUp MCP auto-start failed: #{error.code}: #{error.message}"
        end
        false
      rescue StandardError => error
        warn "SketchUp MCP auto-start failed: #{error.class}: #{error.message}"
        false
      end

      def start_bridge
        return @port if @bridge&.running?

        handler = commands
        @bridge = Bridge.new do |command, arguments, renders_dir|
          execute_bridge_command(handler, command, arguments, renders_dir)
        end
        @port = @bridge.start
        @timer = UI.start_timer(0.05, true) { poll_bridge }
        raise 'Could not start the bridge timer.' unless @timer.is_a?(Integer)

        @panel&.push_status
        @port
      rescue StandardError
        stop_bridge
        raise
      end

      def stop_bridge
        timer, bridge = @timer, @bridge
        @timer = @bridge = @port = nil

        begin
          UI.stop_timer(timer) if timer.is_a?(Integer)
        ensure
          bridge&.stop
          @panel&.push_status
        end
        true
      end

      def show_panel
        @panel ||= Panel.new(
          commands: commands,
          bridge_running: -> { !!@bridge&.running? },
          start_bridge: -> { start_bridge },
          stop_bridge: -> { stop_bridge }
        )
        @panel.show
      end

      private

      def execute_bridge_command(handler, command, arguments, renders_dir)
        result = handler.call(command, arguments, render_directory: renders_dir)
        activity_result = result
        if command == 'push_render_preview'
          @panel&.push_preview(result, renders_dir)
        elsif command == 'render_view'
          @panel&.push_preview(
            result.merge('stage' => 'done', 'progress' => 100, 'label' => 'Pratinjau SketchUp'),
            renders_dir
          )
          activity_result = result.merge('preview_pushed' => true) if result.is_a?(Hash)
        end
        notify_panel_activity(command, arguments, result: activity_result)
        result
      rescue CommandError => error
        notify_panel_activity(command, arguments, error: error)
        raise
      end

      def notify_panel_activity(command, arguments, result: nil, error: nil)
        return if command == 'get_model_info' || command == 'list_groups'
        return if command == 'push_render_preview' && error.nil? && result&.fetch('stage', nil) != 'done'

        @panel&.push_activity(command, arguments, result: result, error: error)
      rescue StandardError
        nil
      end

      def commands
        return @commands if @commands

        Registry.flush_queue
        Registry.on_registry_changed { @panel&.push_status }
        handler = Commands.new
        observer = ModelObserver.new(handler, -> { @panel&.push_status })
        raise 'Could not observe model switches.' unless Sketchup.add_observer(observer)

        @observer = observer
        @commands = handler
      end

      def poll_bridge
        return if @polling

        @polling = true
        begin
          @bridge&.poll
          stop_bridge unless @bridge&.running?
        rescue StandardError => error
          stop_bridge
          warn "SketchUp MCP bridge stopped: #{error.class}: #{error.message}"
          Sketchup.set_status_text('MCP berhenti. Aktifkan kembali dari menu SketchUp MCP.')
        ensure
          @polling = false
        end
      end

      def show_menu_error(message, error)
        warn "SketchUp MCP: #{error.class}: #{error.message}"
        UI.messagebox(message)
      end
    end

    unless file_loaded?(__FILE__)
      menu = UI.menu('Extensions').add_submenu('SketchUp MCP')
      menu.add_item('Buka panel') do
        show_panel
      rescue StandardError => error
        show_menu_error('Panel gagal dibuka. Coba buka lagi.', error)
      end
      menu.add_item('Aktifkan MCP') do
        start_bridge
        Sketchup.set_status_text('MCP aktif.')
      rescue StandardError => error
        message = if error.is_a?(CommandError) && error.code == 'bridge_already_active'
                    'MCP aktif di jendela SketchUp lain. Matikan MCP di jendela itu.'
                  else
                    'MCP gagal diaktifkan. Coba lagi dari menu SketchUp MCP.'
                  end
        show_menu_error(message, error)
      end
      menu.add_item('Matikan MCP') do
        stop_bridge
        Sketchup.set_status_text('MCP nonaktif.')
      rescue StandardError => error
        show_menu_error('MCP gagal dihentikan. Coba lagi dari menu SketchUp MCP.', error)
      end
      auto_item = menu.add_item('Mulai MCP otomatis') do
        enabled = !auto_start_enabled?
        self.auto_start_enabled = enabled
        if enabled && !bridge_running?
          auto_start_bridge!
        elsif Sketchup.respond_to?(:set_status_text)
          Sketchup.set_status_text(
            enabled ? 'Mulai MCP otomatis aktif.' : 'Mulai MCP otomatis nonaktif.'
          )
        end
      rescue StandardError => error
        show_menu_error('Setelan MCP gagal disimpan. Coba lagi.', error)
      end
      if menu.respond_to?(:set_validation_proc) && defined?(MF_CHECKED)
        menu.set_validation_proc(auto_item) { auto_start_enabled? ? MF_CHECKED : MF_UNCHECKED }
      end
      schedule_auto_start
      file_loaded(__FILE__)
    end
  end
end
