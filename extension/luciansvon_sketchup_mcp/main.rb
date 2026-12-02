# frozen_string_literal: true

require_relative 'commands'
require_relative 'bridge'
require_relative 'panel'

module Luciansvon
  module SketchUpMcp
    class ModelObserver < Sketchup::AppObserver
      def initialize(commands, on_change = nil)
        @commands = commands
        @on_change = on_change
      end

      def onNewModel(_model)
        @commands.reset_model
        @on_change&.call
      end

      alias onOpenModel onNewModel
      alias onActivateModel onNewModel

      def onQuit
        SketchUpMcp.stop_bridge
      end
    end

    class << self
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
        if command == 'push_render_preview'
          @panel&.push_preview(result, renders_dir)
        elsif command == 'render_view'
          @panel&.push_preview(
            result.merge('stage' => 'done', 'progress' => 100, 'label' => 'Pratinjau SketchUp'),
            renders_dir
          )
        end
        notify_panel_activity(command, arguments, result: result)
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
          Sketchup.set_status_text('SketchUp MCP bridge stopped. See the Ruby Console.')
        ensure
          @polling = false
        end
      end
    end

    unless file_loaded?(__FILE__)
      menu = UI.menu('Extensions').add_submenu('SketchUp MCP')
      menu.add_item('Open Panel') do
        show_panel
      rescue StandardError => error
        UI.messagebox("Could not open the SketchUp MCP panel.\n#{error.message}")
      end
      menu.add_item('Start Bridge') do
        port = start_bridge
        Sketchup.set_status_text("SketchUp MCP bridge listening on 127.0.0.1:#{port}.")
      rescue StandardError => error
        UI.messagebox("Could not start the SketchUp MCP bridge.\n#{error.message}")
      end
      menu.add_item('Stop Bridge') do
        stop_bridge
        Sketchup.set_status_text('SketchUp MCP bridge stopped.')
      rescue StandardError => error
        UI.messagebox("Could not fully stop the SketchUp MCP bridge.\n#{error.message}")
      end
      file_loaded(__FILE__)
    end
  end
end
