# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'tmpdir'

module Luciansvon
  module StressTest
    module SolverInstaller
      GMSH_VERSION = '4.15.2' unless const_defined?(:GMSH_VERSION, false)
      CCX_VERSION = '2.24' unless const_defined?(:CCX_VERSION, false)
      GMSH_ZIP_SHA256 = 'a8208b56aedee3434907a893e303422acacd9003140766e09f2abbc664ba7157' unless const_defined?(:GMSH_ZIP_SHA256, false)
      CCX_ZIP_SHA256 = '8c22c627a2e134b988121a9028a4b0c20fa9aa834448c94040c5cefadee49905' unless const_defined?(:CCX_ZIP_SHA256, false)

      Job = Struct.new(:id, :pid, :log_path, :state, :detail, :started_at, keyword_init: true) unless const_defined?(:Job, false)

      module_function

      def solver_dir
        override = ENV['BIMA_STRESSTEST_SOLVER_DIR'].to_s.strip
        return File.expand_path(override) unless override.empty?

        local_app_data = ENV['LOCALAPPDATA'].to_s.strip
        local_app_data = File.join(Dir.home, 'AppData', 'Local') if local_app_data.empty?
        File.join(local_app_data, 'Luciansvon', 'StressTest', 'solver')
      end

      def install_script_path
        candidates = [
          File.expand_path('../../scripts/install_solver.py', __dir__),
          File.join(__dir__, 'install_solver.py')
        ]
        candidates.find { |path| File.file?(path) }
      end

      def status(force_refresh: false)
        dir = solver_dir
        gmsh_exe = File.join(dir, 'gmsh.exe')
        ccx_exe = File.join(dir, 'ccx.exe')
        manifest_path = File.join(dir, 'manifest.json')
        manifest = read_manifest(manifest_path)

        gmsh_ok = valid_pe_executable?(gmsh_exe, expected_sha256: manifest&.dig('gmsh', 'sha256'), force_refresh: force_refresh)
        ccx_ok = valid_pe_executable?(ccx_exe, expected_sha256: manifest&.dig('calculix', 'sha256'), force_refresh: force_refresh)

        missing = []
        missing << 'gmsh.exe' unless gmsh_ok
        missing << 'ccx.exe' unless ccx_ok

        gmsh_ver = gmsh_ok ? (manifest&.dig('gmsh', 'version') || GMSH_VERSION) : nil
        ccx_ver = ccx_ok ? (manifest&.dig('calculix', 'version') || CCX_VERSION) : nil
        available = gmsh_ok && ccx_ok

        {
          'available' => available,
          'solver_dir' => dir,
          'gmsh_path' => gmsh_ok ? gmsh_exe : nil,
          'gmsh_version' => gmsh_ver,
          'ccx_path' => ccx_ok ? ccx_exe : nil,
          'ccx_version' => ccx_ver,
          'missing' => missing,
          'script_path' => install_script_path,
          'installing' => active_install_running?,
          'install_state' => install_state_snapshot,
          'message' => available ? "Solver siap (Gmsh #{gmsh_ver} + CalculiX #{ccx_ver})." : "Mesin hitung belum lengkap (#{missing.join(', ')})."
        }
      end

      def start_install(from_dir: nil)
        poll_install
        if active_install_running?
          return install_state_snapshot.merge('ok' => true)
        end

        dir = solver_dir
        FileUtils.mkdir_p(dir)
        log_path = File.join(Dir.tmpdir, "luciansvon_stresstest_solver_#{Time.now.to_i}_#{$$}.log")
        pid = spawn_installer(dir, log_path, from_dir: from_dir)

        @current_job = Job.new(
          id: "solver-install-#{Time.now.to_i}",
          pid: pid,
          log_path: log_path,
          state: 'running',
          detail: 'Mengunduh dan memverifikasi paket portabel Gmsh + CalculiX...',
          started_at: Process.clock_gettime(Process::CLOCK_MONOTONIC)
        )

        install_state_snapshot.merge('ok' => true)
      rescue StandardError => e
        @current_job = Job.new(
          id: "solver-install-#{Time.now.to_i}",
          pid: nil,
          log_path: nil,
          state: 'failed',
          detail: "Gagal memulai pemasangan solver: #{e.message}",
          started_at: Process.clock_gettime(Process::CLOCK_MONOTONIC)
        )
        install_state_snapshot.merge('ok' => false, 'error' => e.message)
      end

      def poll_install
        job = @current_job
        return install_state_snapshot if job.nil? || job.state != 'running' || job.pid.nil?

        finished_pid, exit_status = Process.waitpid2(job.pid, Process::WNOHANG)
        return install_state_snapshot if finished_pid.nil?

        if exit_status&.success?
          clear_digest_cache!
          checked = status(force_refresh: true)
          if checked['available']
            job.state = 'succeeded'
            job.detail = checked['message']
          else
            job.state = 'failed'
            job.detail = 'Proses instalasi selesai, tetapi berkas solver belum lolos verifikasi SHA-256.'
          end
        else
          log_tail = File.file?(job.log_path.to_s) ? File.read(job.log_path, encoding: 'UTF-8', invalid: :replace).lines.last(6).join.strip : ''
          job.state = 'failed'
          job.detail = log_tail.empty? ? 'Pemasangan solver gagal.' : log_tail
        end
        install_state_snapshot
      rescue Errno::ECHILD
        checked = status(force_refresh: true)
        job.state = checked['available'] ? 'succeeded' : 'failed'
        job.detail = checked['message']
        install_state_snapshot
      end

      def active_install_running?
        @current_job&.state == 'running'
      end

      def install_state_snapshot
        job = @current_job
        return { 'state' => 'idle', 'detail' => '' } if job.nil?

        {
          'job_id' => job.id,
          'state' => job.state,
          'detail' => job.detail
        }
      end

      def clear_digest_cache!
        @digest_cache = {}
      end

      def read_manifest(path)
        return nil unless File.file?(path)

        JSON.parse(File.read(path, encoding: 'UTF-8'))
      rescue JSON::ParserError, Errno::ENOENT
        nil
      end

      def valid_pe_executable?(path, expected_sha256:, force_refresh:)
        return false unless File.file?(path) && File.size(path) > 1024

        header = File.binread(path, 2)
        return false unless header == 'MZ'

        return true if expected_sha256.to_s.strip.empty?

        stat = File.stat(path)
        cache_key = [path, stat.size, stat.mtime.to_i]
        @digest_cache ||= {}
        actual = force_refresh ? nil : @digest_cache[cache_key]
        if actual.nil?
          actual = Digest::SHA256.file(path).hexdigest
          @digest_cache[cache_key] = actual
        end
        actual.casecmp?(expected_sha256.to_s.strip)
      rescue StandardError
        false
      end

      def spawn_installer(dir, log_path, from_dir:)
        script = install_script_path
        python_cmd = find_python_executable
        if script && python_cmd
          args = [python_cmd, script, '--dir', dir, '--json']
          args += ['--from-dir', File.expand_path(from_dir)] if from_dir && !from_dir.to_s.strip.empty?
          return Process.spawn(*args, in: File::NULL, out: log_path, err: [:child, :out], close_others: true)
        end

        ps_command = build_powershell_installer_command(dir)
        Process.spawn(
          'powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', ps_command,
          in: File::NULL, out: log_path, err: [:child, :out], close_others: true
        )
      end

      def find_python_executable
        ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).each do |dir|
          next if dir.to_s.strip.empty?

          %w[python.exe python3.exe].each do |name|
            candidate = File.join(dir, name)
            return candidate if File.file?(candidate)
          end
        end
        nil
      end

      def build_powershell_installer_command(dir)
        escaped_dir = dir.gsub("'", "''")
        gmsh_url = "https://gmsh.info/bin/Windows/gmsh-#{GMSH_VERSION}-Windows64.zip"
        ccx_url = "https://www.dhondt.de/calculix_#{CCX_VERSION}_4win.zip"

        <<~PS
          $ErrorActionPreference = 'Stop'
          $ProgressPreference = 'SilentlyContinue'
          $target = '#{escaped_dir}'
          $dl = Join-Path $target '_downloads'
          $tmp = Join-Path $target '_extract'
          New-Item -ItemType Directory -Force -Path $dl | Out-Null
          if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
          New-Item -ItemType Directory -Force -Path $tmp | Out-Null
          $gmshZip = Join-Path $dl 'gmsh-#{GMSH_VERSION}-Windows64.zip'
          $ccxZip = Join-Path $dl 'calculix_#{CCX_VERSION}_4win.zip'
          if (-not (Test-Path $gmshZip) -or ((Get-FileHash -Algorithm SHA256 $gmshZip).Hash.ToLower() -ne '#{GMSH_ZIP_SHA256}')) {
            Invoke-WebRequest -Uri '#{gmsh_url}' -OutFile $gmshZip -UseBasicParsing
            if ((Get-FileHash -Algorithm SHA256 $gmshZip).Hash.ToLower() -ne '#{GMSH_ZIP_SHA256}') { throw 'SHA-256 Gmsh tidak cocok' }
          }
          if (-not (Test-Path $ccxZip) -or ((Get-FileHash -Algorithm SHA256 $ccxZip).Hash.ToLower() -ne '#{CCX_ZIP_SHA256}')) {
            Invoke-WebRequest -Uri '#{ccx_url}' -OutFile $ccxZip -UseBasicParsing
            if ((Get-FileHash -Algorithm SHA256 $ccxZip).Hash.ToLower() -ne '#{CCX_ZIP_SHA256}') { throw 'SHA-256 CalculiX tidak cocok' }
          }
          $gOut = Join-Path $tmp 'gmsh'
          $cOut = Join-Path $tmp 'ccx'
          Expand-Archive -Path $gmshZip -DestinationPath $gOut -Force
          Expand-Archive -Path $ccxZip -DestinationPath $cOut -Force
          Copy-Item (Get-ChildItem -Path $gOut -Recurse -Filter 'gmsh.exe' | Select-Object -First 1).FullName (Join-Path $target 'gmsh.exe') -Force
          $gLic = Get-ChildItem -Path $gOut -Recurse -Filter 'LICENSE.txt' | Select-Object -First 1
          if ($gLic) { Copy-Item $gLic.FullName (Join-Path $target 'GMSH-LICENSE.txt') -Force }
          $gCred = Get-ChildItem -Path $gOut -Recurse -Filter 'CREDITS.txt' | Select-Object -First 1
          if ($gCred) { Copy-Item $gCred.FullName (Join-Path $target 'GMSH-CREDITS.txt') -Force }
          Copy-Item (Get-ChildItem -Path $cOut -Recurse -Filter 'ccx_i4_static.exe' | Select-Object -First 1).FullName (Join-Path $target 'ccx.exe') -Force
          $cRead = Get-ChildItem -Path $cOut -Recurse -Filter 'README_Install*' | Select-Object -First 1
          if ($cRead) { Copy-Item $cRead.FullName (Join-Path $target 'CALCULIX-README_Install.txt') -Force }
          Remove-Item -Recurse -Force $tmp
          $manifest = @{
            schema_version = 1
            gmsh = @{
              version = '#{GMSH_VERSION}'
              exe = 'gmsh.exe'
              sha256 = (Get-FileHash -Algorithm SHA256 (Join-Path $target 'gmsh.exe')).Hash.ToLower()
              source_zip_sha256 = '#{GMSH_ZIP_SHA256}'
            }
            calculix = @{
              version = '#{CCX_VERSION}'
              exe = 'ccx.exe'
              original_name = 'ccx_i4_static.exe'
              sha256 = (Get-FileHash -Algorithm SHA256 (Join-Path $target 'ccx.exe')).Hash.ToLower()
              source_zip_sha256 = '#{CCX_ZIP_SHA256}'
            }
          }
          $manifestJson = ($manifest | ConvertTo-Json -Depth 4) + "`n"
          [System.IO.File]::WriteAllText((Join-Path $target 'manifest.json'), $manifestJson, [System.Text.UTF8Encoding]::new($false))
        PS
      end
    end
  end
end
