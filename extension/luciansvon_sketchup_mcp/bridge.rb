# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'pathname'
require 'securerandom'
require 'socket'

module Luciansvon
  module SketchUpMcp
    class Bridge
      VERSION = 1
      HOST = '127.0.0.1'
      FRAME_LIMIT = 1_048_576
      CHUNK_SIZE = 16_384
      CONNECTION_LIMIT = 8
      IO_TIMEOUT = 5.0
      REQUEST_TTL_MS = 30_000
      CLOCK_SKEW_MS = 5_000

      Client = Struct.new(:socket, :request, :response, :deadline)

      class RequestError < StandardError
        attr_reader :code

        def initialize(code, message)
          super(message)
          @code = code
        end
      end

      def initialize(&handler)
        raise ArgumentError, 'A command handler is required.' unless handler

        @handler = handler
        @clients = []
      end

      def start
        return @server.addr[1] if running?

        @state_dir = self.class.state_directory
        @render_dir = File.join(@state_dir, 'renders')
        @session_file = File.join(@state_dir, 'bridge.json')
        begin
          FileUtils.mkdir_p(@state_dir, mode: 0o700)
          take_lock
          FileUtils.mkdir_p(@render_dir, mode: 0o700)
          @token = SecureRandom.hex(32)
          @server = TCPServer.new(HOST, 0)
          @server.listen(CONNECTION_LIMIT)
          port = @server.addr[1]
          write_session(port)
          port
        rescue StandardError
          stop
          raise
        end
      end

      def self.render_directory
        directory = File.join(state_directory, 'renders')
        FileUtils.mkdir_p(directory, mode: 0o700)
        directory
      end

      def self.state_directory
        path = ENV['BIMA_SKETCHUP_MCP_DIR']
        if path.nil? || path.empty?
          base = ENV['LOCALAPPDATA']
          raise 'Set BIMA_SKETCHUP_MCP_DIR to an absolute local folder.' if base.nil? || base.empty?

          path = File.join(base, 'BimaSketchUpMCP')
        end
        raise 'The SketchUp MCP state folder must be absolute.' unless Pathname.new(path).absolute?

        path
      end

      def running?
        !@server.nil?
      end

      def stop
        @clients.each { |client| close_socket(client.socket) }
        @clients.clear
        close_socket(@server)
        @server = nil
        @token = nil
        return unless @lock

        begin
          File.delete(@session_file)
        rescue Errno::ENOENT
          # A start failure may happen before the session file is written.
        rescue SystemCallError => error
          warn("SketchUp MCP could not remove its session file: #{error.class}")
        ensure
          @lock.close
          @lock = nil
        end
      end

      # Called by SketchUp's UI timer. Never wait for a peer on the UI thread.
      def poll
        return unless running? && !@polling

        @polling = true
        begin
          accept_client if @clients.length < CONNECTION_LIMIT
          dispatched = false
          @clients.delete_if do |client|
            started = now
            status = advance(client, dispatched)
            if status == :dispatched
              dispatched = true
              elapsed = now - started
              extend_queued_deadlines(client, elapsed) if elapsed.positive?
            end
            close_socket(client.socket) if status == :close
            status == :close
          end
        ensure
          @polling = false
        end
      end

      private

      def extend_queued_deadlines(active_client, elapsed)
        @clients.each do |other|
          next if other.equal?(active_client) || other.response

          other.deadline += elapsed
        end
      end

      def take_lock
        lock = File.open(File.join(@state_dir, 'bridge.lock'), File::RDWR | File::CREAT, 0o600)
        begin
          unless lock.flock(File::LOCK_EX | File::LOCK_NB)
            raise CommandError.new('bridge_already_active', 'Another SketchUp MCP bridge is active for this user.')
          end

          @lock = lock
        ensure
          lock.close unless @lock.equal?(lock)
        end
      end

      def write_session(port)
        pending = File.join(@state_dir, "bridge-#{SecureRandom.hex(8)}.tmp")
        File.open(pending, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
          file.write(JSON.generate(version: VERSION, port: port, token: @token))
        end
        File.rename(pending, @session_file)
      ensure
        File.delete(pending) if pending && File.exist?(pending)
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def accept_client
        socket = @server.accept_nonblock(exception: false)
        return if socket == :wait_readable

        socket.binmode
        @clients << Client.new(socket, ''.b, nil, now + IO_TIMEOUT)
      rescue SystemCallError, IOError
        close_socket(socket) if socket.is_a?(IO)
      end

      def advance(client, dispatched)
        return :close if now >= client.deadline
        return flush(client) if client.response
        return :pending if dispatched

        receive(client)
      rescue SystemCallError, IOError
        :close
      end

      def receive(client)
        chunk = client.socket.read_nonblock(CHUNK_SIZE, exception: false)
        return :close if chunk.nil?
        return :pending if chunk == :wait_readable

        client.request << chunk
        if client.request.bytesize > FRAME_LIMIT
          client.response = error_frame(nil, 'frame_too_large', 'Request exceeds 1048576 bytes.')
        elsif (newline = client.request.index("\n"))
          client.response = if newline == client.request.bytesize - 1
                              handle(client.request)
                            else
                              error_frame(nil, 'invalid_request', 'Send one JSON frame per connection.')
                            end
        else
          return :pending
        end
        client.request.clear
        client.deadline = now + IO_TIMEOUT
        :dispatched
      end

      def flush(client)
        written = client.socket.write_nonblock(client.response, exception: false)
        return :pending if written == :wait_writable
        return :close if written == client.response.bytesize

        client.response = client.response.byteslice(written..-1)
        :pending
      end

      def handle(frame)
        frame.force_encoding(Encoding::UTF_8)
        unless frame.valid_encoding?
          return error_frame(nil, 'invalid_request', 'Request must be a valid UTF-8 JSON object.')
        end

        data = JSON.parse(frame, max_nesting: 32)
        id = data['id'] if data.is_a?(Hash) && valid_id?(data['id'])
        validate_request!(data, id)
        result = @handler.call(data['command'], data['arguments'], @render_dir)
        raise TypeError, 'Expected an object response' unless result.is_a?(Hash)

        response = JSON.generate(version: VERSION, id: id, result: result) << "\n"
        return response if response.bytesize <= FRAME_LIMIT

        error_frame(id, 'result_too_large', 'Result exceeds 1048576 bytes. Use a smaller group list limit or summary mode.')
      rescue RequestError, CommandError => error
        error_frame(id, error.code, error.message)
      rescue JSON::ParserError, EncodingError
        error_frame(id, 'invalid_request', 'Request must be a valid UTF-8 JSON object.')
      rescue StandardError => error
        warn("SketchUp MCP command failed: #{error.class}")
        error_frame(id, 'internal_error', 'SketchUp could not complete the command. Check the Ruby Console.')
      end

      def valid_id?(id)
        id.is_a?(String) && /\A[0-9a-f]{32}\z/.match?(id)
      end

      def validate_request!(data, id)
        unless id && data.keys.sort == %w[arguments command expires_at_ms id token version]
          raise RequestError.new('invalid_request', 'Invalid request envelope.')
        end
        raise RequestError.new('unauthorized', 'Invalid bridge token.') unless valid_token?(data['token'])
        unless data['version'].eql?(VERSION)
          raise RequestError.new('version_mismatch', "Expected bridge version #{VERSION}.")
        end

        command = data['command']
        unless command.is_a?(String) && /\A[a-z][a-z0-9_]{0,63}\z/.match?(command) && data['arguments'].is_a?(Hash)
          raise RequestError.new('invalid_request', 'Expected a command name and an arguments object.')
        end
        expires_at = data['expires_at_ms']
        current_ms = (Time.now.to_r * 1000).to_i
        unless expires_at.is_a?(Integer) && expires_at <= current_ms + REQUEST_TTL_MS + CLOCK_SKEW_MS
          raise RequestError.new('invalid_request', 'Invalid request deadline.')
        end
        unless expires_at > current_ms
          raise RequestError.new('request_expired', 'SketchUp received the request after its deadline.')
        end
      end

      def valid_token?(provided)
        return false unless provided.is_a?(String) && provided.bytesize == @token.bytesize

        difference = 0
        @token.bytes.each_with_index { |byte, index| difference |= byte ^ provided.getbyte(index) }
        difference.zero?
      end

      def error_frame(id, code, message)
        JSON.generate(version: VERSION, id: id, error: { code: code, message: message }) << "\n"
      end

      def close_socket(socket)
        socket&.close
      rescue SystemCallError, IOError
        nil
      end
    end
  end
end
