# frozen_string_literal: true

require 'digest/sha2'
require 'json'
require 'rbconfig'
require 'securerandom'
require 'tmpdir'

module Luciansvon::StressTest
  module Backend
    SCHEMA_VERSION = 1 unless const_defined?(:SCHEMA_VERSION, false)
    MESSAGE_LIMIT = 32 * 1024 * 1024 unless const_defined?(:MESSAGE_LIMIT, false)
    BINARY_LIMIT = 16 * 1024 * 1024 unless const_defined?(:BINARY_LIMIT, false)
    TIMEOUT_SECONDS = 120.0 unless const_defined?(:TIMEOUT_SECONDS, false)
    TARGET = 'x86_64-pc-windows-msvc' unless const_defined?(:TARGET, false)
    JOB_FILES = %w[worker.exe request.json response.json].freeze unless const_defined?(:JOB_FILES, false)

    class Error < StandardError
      attr_reader :code

      def initialize(code, message)
        super(message)
        @code = code
      end
    end

    unless const_defined?(:Job, false)
      Job = Struct.new(:id, :owner, :directory, :pid, :deadline, :state, :stop_reason, :detail,
                       keyword_init: true)
    end

    module_function

    def capabilities
      worker_image!
      { 'available' => true, 'schema_version' => SCHEMA_VERSION, 'target' => TARGET }
    rescue Error => error
      { 'available' => false, 'schema_version' => SCHEMA_VERSION, 'reason' => error.code }
    end

    def start(owner, command = nil, timeout_s: TIMEOUT_SECONDS, **extra_command)
      tick
      raise Error.new('backend_busy', 'Tunggu penghitungan yang sedang berjalan.') if @job&.pid

      payload = command.is_a?(Hash) ? command : extra_command
      image = worker_image!
      job_id = SecureRandom.hex(16)
      request = JSON.generate('schema_version' => SCHEMA_VERSION, 'job_id' => job_id, 'command' => payload)
      if request.bytesize > MESSAGE_LIMIT
        raise Error.new('request_too_large', 'Data penghitungan melebihi batas backend.')
      end

      timeout = [[timeout_s.to_f, 1.0].max, 600.0].min
      directory = Dir.mktmpdir("#{File.basename(__dir__)}-")
      program = ensure_cached_executable!(image)
      input = File.join(directory, 'request.json')
      output = File.join(directory, 'response.json')
      File.binwrite(input, request)
      pid = Process.spawn([program, program], input, output, chdir: directory,
                          in: File::NULL, out: File::NULL, err: File::NULL, close_others: true)
      @job = Job.new(id: job_id, owner: owner, directory: directory, pid: pid,
                     deadline: now + timeout, state: 'running')
      ensure_timer
      status_of(@job)
    rescue JSON::GeneratorError
      raise Error.new('invalid_arguments', 'Data penghitungan harus berisi angka finite.')
    rescue SystemCallError, IOError
      cleanup(directory) if directory && !pid
      raise Error.new('backend_launch_failed', 'Proses Rust gagal dimulai.')
    end

    def status(owner, id)
      current = find_job(owner, id)
      tick
      status_of(current)
    end

    def cancel(owner, id)
      current = find_job(owner, id)
      tick
      request_stop('cancelled') if current.pid
      status_of(current)
    end

    def cancel_current
      tick
      request_stop('cancelled') if @job&.pid
    end

    def run_sync(command, timeout_s: 5.0)
      image = worker_image!
      job_id = SecureRandom.hex(16)
      request = JSON.generate('schema_version' => SCHEMA_VERSION, 'job_id' => job_id, 'command' => command)
      if request.bytesize > MESSAGE_LIMIT
        raise Error.new('request_too_large', 'Data penghitungan melebihi batas backend.')
      end

      directory = Dir.mktmpdir("#{File.basename(__dir__)}-sync-")
      program = ensure_cached_executable!(image)
      input = File.join(directory, 'request.json')
      output = File.join(directory, 'response.json')
      File.binwrite(input, request)
      pid = Process.spawn([program, program], input, output, chdir: directory,
                          in: File::NULL, out: File::NULL, err: File::NULL, close_others: true)
      deadline = now + [[timeout_s.to_f, 0.5].max, 60.0].min
      loop do
        done = Process.waitpid2(pid, Process::WNOHANG)
        break if done
        if now >= deadline
          begin
            Process.kill('KILL', pid)
          rescue StandardError
            nil
          end
          raise Error.new('timed_out', 'Perhitungan cepat backend kehabisan waktu.')
        end
        sleep 0.01
      end

      raw = File.binread(output, MESSAGE_LIMIT + 1)
      response = JSON.parse(raw) if raw && raw.bytesize <= MESSAGE_LIMIT
      if response.is_a?(Hash) && response['schema_version'] == SCHEMA_VERSION && response['job_id'] == job_id
        return response['result'] if response['state'] == 'succeeded' && response['result'].is_a?(Hash)

        err = response['error']
        if response['state'] == 'failed' && err.is_a?(Hash)
          raise Error.new(err['code'].to_s, err['message'].to_s)
        end
      end
      raise Error.new('invalid_response', 'Respons sinkron backend tidak valid.')
    rescue JSON::ParserError, SystemCallError, IOError, TypeError => e
      raise Error.new('backend_launch_failed', "Gagal menjalankan perhitungan cepat backend: #{e.message}")
    ensure
      cleanup(directory) if directory
    end

    def tick
      return unless @job&.pid

      finished = Process.waitpid2(@job.pid, Process::WNOHANG)
      if finished
        finish(finished.last.success?)
      elsif now >= @job.deadline && @job.stop_reason.nil?
        request_stop('timed_out')
      end
    rescue Errno::ECHILD
      finish(false)
    end

    def worker_image!
      cpu = RbConfig::CONFIG['host_cpu'].downcase
      windows = RbConfig::CONFIG.fetch('host_os', '').match?(/mswin|mingw|windows/i)
      unless windows && %w[x64 amd64 x86_64].include?(cpu)
        raise Error.new('unsupported_platform', 'Backend paket ini memerlukan Windows x64.')
      end

      override = ENV['BIMA_STRESSTEST_BACKEND_BIN'].to_s.strip
      if !override.empty? && File.file?(override)
        image = File.binread(override, BINARY_LIMIT + 1)
        unless image.is_a?(String) && image.start_with?('MZ') && image.bytesize <= BINARY_LIMIT
          raise Error.new('backend_manifest_invalid', 'Binary override BIMA_STRESSTEST_BACKEND_BIN tidak valid.')
        end
        return image
      end

      folder = File.join(__dir__, 'bin', TARGET)
      manifest = JSON.parse(File.binread(File.join(folder, 'manifest.json'), 4096))
      unless manifest.is_a?(Hash) && manifest['target'] == TARGET && manifest['schema_version'] == SCHEMA_VERSION
        raise Error.new('backend_manifest_invalid', 'Manifest backend tidak cocok.')
      end

      image = File.binread(File.join(folder, "#{File.basename(__dir__)}-backend.exe"), BINARY_LIMIT + 1)
      unless image.is_a?(String) && image.start_with?('MZ') && image.bytesize <= BINARY_LIMIT &&
             Digest::SHA256.hexdigest(image) == manifest['sha256']
        raise Error.new('backend_digest_mismatch', 'Isi backend berbeda dari manifest paket.')
      end
      image
    rescue Errno::ENOENT
      raise Error.new('backend_missing', 'Executable Rust belum tersedia dalam paket plugin.')
    rescue JSON::ParserError, SystemCallError, IOError, TypeError
      raise Error.new('backend_manifest_invalid', 'Manifest atau executable backend gagal dibaca.')
    end

    def ensure_cached_executable!(image)
      sha = Digest::SHA256.hexdigest(image)
      cached_path = File.join(Dir.tmpdir, "#{File.basename(__dir__)}-worker-#{sha[0, 12]}.exe")
      if File.file?(cached_path) && File.size(cached_path) == image.bytesize
        existing_sha = Digest::SHA256.file(cached_path).hexdigest
        return cached_path if existing_sha == sha
      end
      File.binwrite(cached_path, image)
      cached_path
    end

    def find_job(owner, id)
      return @job if @job && @job.id == id && @job.owner.equal?(owner)

      raise Error.new('unknown_job', 'Job tidak ditemukan untuk model ini.')
    end

    def status_of(job)
      payload = { 'job_id' => job.id, 'state' => job.state }
      field = job.state == 'succeeded' ? 'result' : 'error'
      payload[field] = job.detail if job.detail
      payload
    end

    def request_stop(reason)
      return if @job.stop_reason

      @job.stop_reason = reason
      @job.state = 'cancelling'
      if reason == 'timed_out'
        @job.detail = {
          'code' => 'timed_out',
          'message' => 'Perhitungan melebihi batas waktu. Model sangat kompleks; coba sederhanakan bagian kecil atau jalankan ulang.'
        }
      end
      kill_process_tree(@job.pid)
    end

    def kill_process_tree(pid)
      return unless pid

      if RbConfig::CONFIG.fetch('host_os', '').match?(/mswin|mingw|windows/i)
        system('taskkill', '/PID', pid.to_s, '/T', '/F', in: File::NULL, out: File::NULL, err: File::NULL)
      end
      Process.kill('KILL', pid)
    rescue Errno::ESRCH
      # The next poll still reaps a process that exited concurrently.
    rescue SystemCallError
      # The deadline remains in effect and the timer keeps reaping this child.
    end

    def finish(success)
      @job.pid = nil
      if @job.stop_reason
        @job.state = @job.stop_reason
        if @job.stop_reason == 'timed_out' && @job.detail.nil?
          @job.detail = {
            'code' => 'timed_out',
            'message' => 'Perhitungan melebihi batas waktu. Model sangat kompleks; coba sederhanakan bagian kecil atau jalankan ulang.'
          }
        end
      elsif success
        apply_response!
      else
        failed!('backend_process_failed', 'Proses Rust berhenti sebelum mengembalikan hasil.')
      end
    rescue JSON::ParserError, SystemCallError, IOError, TypeError
      failed!('invalid_response', 'Respons dari proses Rust gagal dibaca.')
    ensure
      cleanup(@job.directory)
      stop_timer
    end

    def apply_response!
      raw = File.binread(File.join(@job.directory, 'response.json'), MESSAGE_LIMIT + 1)
      response = JSON.parse(raw) if raw && raw.bytesize <= MESSAGE_LIMIT
      if response.is_a?(Hash) && response['schema_version'] == SCHEMA_VERSION && response['job_id'] == @job.id
        if response['state'] == 'succeeded' && response['result'].is_a?(Hash)
          @job.state = 'succeeded'
          @job.detail = response['result']
          return
        end
        error = response['error']
        if response['state'] == 'failed' && error.is_a?(Hash) &&
           error['code'].is_a?(String) && error['message'].is_a?(String)
          failed!(error['code'], error['message'])
          return
        end
      end
      failed!('invalid_response', 'Isi respons dari proses Rust tidak cocok dengan job.')
    end

    def failed!(code, message)
      @job.state = 'failed'
      @job.detail = { 'code' => code, 'message' => message }
    end

    def ensure_timer
      @timer ||= UI.start_timer(0.1, true) { tick } if defined?(UI) && UI.respond_to?(:start_timer)
    end

    def stop_timer
      return unless @timer

      UI.stop_timer(@timer)
      @timer = nil
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def cleanup(directory)
      JOB_FILES.each do |name|
        File.unlink(File.join(directory, name))
      rescue Errno::ENOENT
        next
      end
      Dir.rmdir(directory)
    rescue SystemCallError
      # An OS file lock may keep the isolated temp directory until system cleanup.
    end
  end
end
