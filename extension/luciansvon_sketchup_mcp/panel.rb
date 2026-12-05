# frozen_string_literal: true

require 'base64'
require 'json'

module Luciansvon
  module SketchUpMcp
    class Panel
      PREVIEW_LIMIT = 12 * 1024 * 1024
      IMAGE_MIMES = {
        '.png' => 'image/png',
        '.jpg' => 'image/jpeg',
        '.jpeg' => 'image/jpeg'
      }.freeze

      def initialize(commands:, bridge_running:, start_bridge:, stop_bridge:)
        @commands = commands
        @bridge_running = bridge_running
        @start_bridge = start_bridge
        @stop_bridge = stop_bridge
      end

      def show
        if @dialog&.visible?
          @dialog.bring_to_front
          push_status
          return
        end

        dialog = UI::HtmlDialog.new(
          dialog_title: 'SketchUp MCP',
          preferences_key: 'Luciansvon.SketchUpMcp.Panel',
          style: UI::HtmlDialog::STYLE_DIALOG,
          width: 640, height: 700, min_width: 360, min_height: 470,
          resizable: true, scrollable: false
        )
        @dialog = dialog
        dialog.set_file(File.join(__dir__, 'panel', 'index.html'))
        dialog.add_action_callback('panel_request') do |_context, raw|
          request(dialog, raw)
        end
        dialog.set_on_closed { @dialog = nil if @dialog.equal?(dialog) }
        dialog.show
      end

      def push_status
        return unless @dialog&.visible?

        json = JSON.generate(status)
        @dialog.execute_script("window.BimaSketPanel && window.BimaSketPanel.syncStatus(#{json});")
      rescue StandardError
        nil
      end

      def push_activity(command, arguments, result: nil, error: nil)
        return unless @dialog&.visible?

        payload = {
          command: command,
          arguments: arguments.is_a?(Hash) ? arguments : {},
          result: result,
          error: error ? { code: error.code, message: error.message } : nil
        }
        json = JSON.generate(payload)
        @dialog.execute_script("window.BimaSketPanel.pushActivity(#{json});")
      rescue StandardError
        nil
      end

      def push_preview(payload, directory)
        return unless @dialog&.visible? && payload.is_a?(Hash)

        enriched = payload.dup
        raw_path = enriched['path']
        if raw_path.is_a?(String) && directory && Dir.exist?(directory)
          encoded = encode_preview_image(raw_path, directory)
          enriched.merge!(encoded) if encoded
        end
        json = JSON.generate(enriched)
        @dialog.execute_script("window.BimaSketPanel && window.BimaSketPanel.pushPreview(#{json});")
      rescue StandardError
        nil
      end

      private

      def request(dialog, raw)
        return unless raw.is_a?(String) && raw.bytesize <= 32_768

        data = JSON.parse(raw, max_nesting: 16)
        return unless data.is_a?(Hash) && data.keys.sort == %w[action arguments id]

        id = data['id']
        return unless id.is_a?(String) && /\A[0-9]{1,12}\z/.match?(id)
        return unless data['arguments'].is_a?(Hash)

        result = dispatch(data['action'], data['arguments'])
        respond(dialog, id: id, result: result)
      rescue JSON::ParserError
        nil
      rescue CommandError => error
        respond(dialog, id: id, error: { code: error.code, message: error.message })
      rescue StandardError => error
        warn("SketchUp MCP panel request failed: #{error.class}: #{error.message}")
        respond(dialog, id: id, error: { code: 'panel_error', message: 'Aksi gagal. Periksa Ruby Console.' })
      end

      def dispatch(action, arguments)
        case action
        when 'status'
          status
        when 'start_bridge'
          @start_bridge.call
          status
        when 'stop_bridge'
          @stop_bridge.call
          status
        when 'set_read_only'
          enabled = arguments['enabled']
          raise CommandError.new('invalid_arguments', 'enabled must be true or false.') unless [true, false].include?(enabled)

          @commands.read_only = enabled
          status
        when 'command'
          command = arguments['command']
          directory = Bridge.render_directory if command == 'render_view'
          result = @commands.call(command, arguments['arguments'], render_directory: directory)
          directory ? with_preview(result, directory) : result
        when 'open_plugin_panel'
          raise CommandError.new('plugin_not_installed', 'Registry ekosistem tidak tersedia.') unless defined?(Registry)

          Registry.open_plugin_panel(arguments['plugin_id'])
        else
          raise CommandError.new('unknown_command', 'Aksi panel tidak dikenal.')
        end
      end

      def status
        info = @commands.call('get_model_info', {}, render_directory: nil)
        {
          bridge_running: @bridge_running.call,
          read_only: @commands.read_only,
          model: info,
          ecosystem_plugins: defined?(Registry) ? Registry.summary : []
        }
      rescue CommandError => error
        raise unless error.code == 'no_active_model'

        {
          bridge_running: @bridge_running.call,
          read_only: @commands.read_only,
          model: nil,
          ecosystem_plugins: defined?(Registry) ? Registry.summary : []
        }
      end

      def with_preview(result, directory)
        encoded = encode_preview_image(result.fetch('path'), directory)
        return result unless encoded

        result.merge('png_base64' => encoded['image_base64'], **encoded)
      rescue SystemCallError
        result
      end

      def encode_preview_image(file_path, directory)
        render_dir = File.realpath(directory)
        path = File.realpath(file_path)
        ext = File.extname(path).downcase
        mime = IMAGE_MIMES[ext]
        return nil unless File.dirname(path) == render_dir && mime

        bytes = File.binread(path, PREVIEW_LIMIT + 1)
        return nil unless bytes.bytesize <= PREVIEW_LIMIT

        { 'image_base64' => Base64.strict_encode64(bytes), 'mime_type' => mime }
      rescue SystemCallError
        nil
      end

      def respond(dialog, response)
        return unless @dialog.equal?(dialog) && dialog.visible?

        json = JSON.generate(response)
        dialog.execute_script("window.BimaSketPanel.receive(#{json});")
      end
    end
  end
end
