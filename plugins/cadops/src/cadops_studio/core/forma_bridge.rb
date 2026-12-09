# frozen_string_literal: true

require 'digest/sha2'
require 'json'
require 'rbconfig'
require 'tmpdir'

module Bima
  module CadOps
    module Core
      # Out-of-process sidecar bridge to wrong-nebula/forma (GPL-3.0-or-later).
      # Communicates strictly via isolated temporary files and subprocess CLI invocations.
      module FormaBridge
        TARGET = 'x86_64-pc-windows-msvc' unless const_defined?(:TARGET, false)
        LICENSE = 'GPL-3.0-or-later' unless const_defined?(:LICENSE, false)
        DEFAULT_TIMEOUT_S = 15.0 unless const_defined?(:DEFAULT_TIMEOUT_S, false)
        MAX_SCRIPT_BYTES = 256 * 1024 unless const_defined?(:MAX_SCRIPT_BYTES, false)
        MAX_STL_BYTES = 32 * 1024 * 1024 unless const_defined?(:MAX_STL_BYTES, false)
        MAX_PNG_BYTES = 16 * 1024 * 1024 unless const_defined?(:MAX_PNG_BYTES, false)
        MAX_TEXT_BYTES = 4 * 1024 * 1024 unless const_defined?(:MAX_TEXT_BYTES, false)
        MAX_BINARY_BYTES = 32 * 1024 * 1024 unless const_defined?(:MAX_BINARY_BYTES, false)
        KernelStatus = Struct.new(:exitstatus, :success?, :to_i) unless const_defined?(:KernelStatus, false)
        VALID_UNITS = %w[m cm mm um in ft].freeze unless const_defined?(:VALID_UNITS, false)
        VALID_VIEWS = %w[quad front back right left top iso].freeze unless const_defined?(:VALID_VIEWS, false)
        UNIT_TO_MM = {
          'um' => 0.001,
          'mm' => 1.0,
          'cm' => 10.0,
          'm' => 1000.0,
          'in' => 25.4,
          'ft' => 304.8
        }.freeze unless const_defined?(:UNIT_TO_MM, false)

        class Error < StandardError
          attr_reader :code

          def initialize(code, message)
            super(message)
            @code = code
          end
        end

        module_function

        def capabilities(forma_path: nil)
          info = resolve_binary!(forma_path: forma_path)
          {
            'available' => true,
            'license' => LICENSE,
            'out_of_process' => true,
            'target' => TARGET,
            'version' => info[:version],
            'forma_bin' => info[:path],
            'forma_sha256' => info[:sha256],
            'manifest_verified' => info[:manifest_verified],
            'forma_mcp_available' => !info[:mcp_path].nil?,
            'forma_mcp_bin' => info[:mcp_path],
            'forma_mcp_sha256' => info[:mcp_sha256]
          }
        rescue Error => error
          {
            'available' => false,
            'license' => LICENSE,
            'out_of_process' => true,
            'target' => TARGET,
            'reason' => error.code,
            'message' => error.message
          }
        end

        def available?(forma_path: nil)
          capabilities(forma_path: forma_path)['available'] == true
        end

        def default_install_bin_dir
          local_app_data = ENV['LOCALAPPDATA'].to_s.strip
          return nil if local_app_data.empty?

          File.join(local_app_data, 'Luciansvon', 'forma', 'bin')
        end

        def eval_pipe_to_mesh(script, unit: 'mm', timeout_s: DEFAULT_TIMEOUT_S, forma_path: nil)
          script_str = validate_script!(script)
          unit_str = validate_unit!(unit)
          timeout_val = validate_timeout!(timeout_s)
          info = resolve_binary!(forma_path: forma_path)

          Dir.mktmpdir('cadops_forma_eval-') do |job_dir|
            script_path = File.join(job_dir, 'model.forma')
            stl_path = File.join(job_dir, 'out.stl')
            File.binwrite(script_path, script_str.encode('UTF-8'))

            args = [
              'eval', '--strict', '--unit', unit_str, '--json',
              '--allow-import-dir', job_dir, '--out', stl_path, script_path
            ]
            run = run_forma!(info[:path], args, job_dir: job_dir, timeout_s: timeout_val)
            obs = parse_json_output(run[:stdout])

            unless run[:status]&.success? && obs.is_a?(Hash) && obs['ok'] == true
              code = run[:exit_code] == 3 ? 'invariant_violation' : 'eval_failed'
              diag = "Evaluasi Forma-Pipe gagal (exit=#{run[:exit_code].inspect}, status=#{run[:status]&.to_i}, out=#{run[:stdout].bytesize}B, err=#{run[:stderr].bytesize}B, stl=#{File.file?(stl_path)}, dir_entries=#{Dir.children(job_dir).inspect})."
              msg = extract_error_message(obs, run[:stderr], run[:stdout], diag)
              raise Error.new(code, msg)
            end

            raise Error.new('missing_output', 'forma.exe tidak menghasilkan file STL keluaran.') unless File.file?(stl_path)

            stl_bytes = File.binread(stl_path, MAX_STL_BYTES + 1) || ''.b
            raise Error.new('output_too_large', 'Keluaran STL Forma melebihi batas 32 MiB.') if stl_bytes.bytesize > MAX_STL_BYTES

            scale_to_mm = UNIT_TO_MM.fetch(unit_str)
            triangles = parse_stl_triangles(stl_bytes, scale: scale_to_mm)
            raise Error.new('empty_mesh', 'Mesh STL hasil evaluasi tidak berisi segitiga.') if triangles.empty?

            parts = obs['parts'].is_a?(Hash) ? obs['parts'] : {}
            part_name, invariants = parts.to_a.last || [nil, {}]

            {
              'ok' => true,
              'unit' => unit_str,
              'part_name' => part_name,
              'triangle_count' => triangles.length,
              'triangles' => triangles,
              'invariants' => invariants,
              'warnings' => Array(obs['warnings']),
              'diff' => obs['diff'].to_s,
              'runtime_ms' => obs['elapsed_ms'].to_f
            }
          end
        end

        def inspect_mesh_triangles(triangles_mm, timeout_s: DEFAULT_TIMEOUT_S, forma_path: nil)
          tri_list = Array(triangles_mm)
          raise Error.new('invalid_arguments', 'Daftar segitiga mesh kosong.') if tri_list.empty?

          timeout_val = validate_timeout!(timeout_s)
          info = resolve_binary!(forma_path: forma_path)
          stl_bytes = encode_binary_stl(tri_list)
          raise Error.new('request_too_large', 'Ukuran STL input melebihi batas 32 MiB.') if stl_bytes.bytesize > MAX_STL_BYTES

          Dir.mktmpdir('cadops_forma_inspect-') do |job_dir|
            stl_path = File.join(job_dir, 'target.stl')
            lint_script_path = File.join(job_dir, 'lint.forma')
            File.binwrite(stl_path, stl_bytes)
            stl_forward = stl_path.tr('\\', '/')
            File.binwrite(lint_script_path, "item = load(\"#{stl_forward}\")\n")

            inspect_run = run_forma!(
              info[:path],
              ['inspect', '--unit', 'mm', '--json', stl_path],
              job_dir: job_dir,
              timeout_s: timeout_val
            )
            inspect_json = parse_json_output(inspect_run[:stdout])
            unless inspect_run[:status]&.success? && inspect_json.is_a?(Hash) && inspect_json['ok'] == true
              diag = "Inspeksi STL Forma gagal (exit=#{inspect_run[:exit_code].inspect}, status=#{inspect_run[:status]&.to_i})."
              msg = extract_error_message(inspect_json, inspect_run[:stderr], inspect_run[:stdout], diag)
              raise Error.new('inspect_failed', msg)
            end

            lint_run = run_forma!(
              info[:path],
              ['lint', '--unit', 'mm', '--no-strict', '--json', '--allow-import-dir', job_dir, lint_script_path],
              job_dir: job_dir,
              timeout_s: timeout_val
            )
            lint_json = parse_json_output(lint_run[:stdout])
            unless lint_run[:status]&.success? && lint_json.is_a?(Hash)
              msg = extract_error_message(lint_json, lint_run[:stderr], lint_run[:stdout], 'Lint Forma gagal.')
              raise Error.new('lint_failed', msg)
            end

            inv = inspect_json['invariants'].is_a?(Hash) ? inspect_json['invariants'] : {}
            feats = inspect_json['features'].is_a?(Hash) ? inspect_json['features'] : {}

            {
              'ok' => true,
              'unit' => 'mm',
              'triangle_count' => tri_list.length,
              'watertight' => !!inv['watertight'],
              'non_manifold_edges' => inv['non_manifold_edges'].to_i,
              'boundary_edges' => inv['boundary_edges'].to_i,
              'consistent_winding' => !!inv['consistent_winding'],
              'degenerate_faces' => inv['degenerate_faces'].to_i,
              'components' => inv['components'].to_i,
              'volume' => inv['volume'].to_f,
              'surface_area' => inv['surface_area'].to_f,
              'bbox_min_mm' => inv['bbox_min'],
              'bbox_max_mm' => inv['bbox_max'],
              'size_mm' => inv['size'],
              'wall_thickness' => feats['wall_thickness'],
              'lint' => {
                'clean' => !!lint_json['clean'],
                'findings' => Array(lint_json['findings']),
                'contacts' => Array(lint_json['contacts'])
              },
              'invariants' => inv,
              'features' => feats,
              'runtime_ms' => inspect_json['elapsed_ms'].to_f
            }
          end
        end

        def render_preview_png(script, out_png_path, view: 'quad', unit: 'mm', size: 512,
                               timeout_s: DEFAULT_TIMEOUT_S, forma_path: nil)
          script_str = validate_script!(script)
          unit_str = validate_unit!(unit)
          timeout_val = validate_timeout!(timeout_s)
          view_str = view.to_s.strip.downcase
          raise Error.new('invalid_arguments', "View render tidak dikenal: #{view.inspect}.") unless VALID_VIEWS.include?(view_str)

          out_target = out_png_path.to_s.strip
          raise Error.new('invalid_arguments', 'Path output PNG wajib diisi.') if out_target.empty?

          begin
            px = Integer(size)
          rescue ArgumentError, TypeError
            raise Error.new('invalid_arguments', 'Ukuran render PNG harus antara 64 dan 2048 px.')
          end
          raise Error.new('invalid_arguments', 'Ukuran render PNG harus antara 64 dan 2048 px.') unless px.between?(64, 2048)

          info = resolve_binary!(forma_path: forma_path)

          Dir.mktmpdir('cadops_forma_render-') do |job_dir|
            script_path = File.join(job_dir, 'render.forma')
            tmp_png = File.join(job_dir, 'preview.png')
            File.binwrite(script_path, script_str.encode('UTF-8'))

            args = [
              'render', '--unit', unit_str, '--view', view_str, '--size', px.to_s,
              '--allow-import-dir', job_dir, '--out', tmp_png, script_path
            ]
            t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            run = run_forma!(info[:path], args, job_dir: job_dir, timeout_s: timeout_val)
            elapsed_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0

            unless run[:status]&.success? && File.file?(tmp_png)
              msg = extract_error_message(nil, run[:stderr], run[:stdout], 'Render PNG Forma gagal.')
              raise Error.new('render_failed', msg)
            end

            png_bytes = File.binread(tmp_png, MAX_PNG_BYTES + 1) || ''.b
            if png_bytes.bytesize > MAX_PNG_BYTES || !png_bytes.start_with?("\x89PNG\r\n\x1a\n".b)
              raise Error.new('invalid_output', 'Berkas PNG hasil render Forma tidak valid atau terlalu besar.')
            end

            dest = File.expand_path(out_target)
            ensure_parent_dir!(File.dirname(dest))
            File.binwrite(dest, png_bytes)

            {
              'ok' => true,
              'path' => dest,
              'bytes' => png_bytes.bytesize,
              'view' => view_str,
              'size' => px,
              'runtime_ms' => elapsed_ms.round(3)
            }
          end
        end

        def encode_binary_stl(triangles)
          tri_list = Array(triangles)
          raise Error.new('invalid_arguments', 'Daftar segitiga STL tidak boleh kosong.') if tri_list.empty?

          buf = +'CadOps-Forma binary STL'.ljust(80, "\0").b
          buf << [tri_list.length].pack('V')

          tri_list.each do |tri|
            p0, p1, p2, norm = extract_triangle_vectors(tri)
            norm ||= compute_unit_normal(p0, p1, p2)
            buf << [
              norm[0], norm[1], norm[2],
              p0[0], p0[1], p0[2],
              p1[0], p1[1], p1[2],
              p2[0], p2[1], p2[2]
            ].pack('e12')
            buf << "\x00\x00".b
          end
          buf
        end

        def parse_stl_triangles(raw_bytes, scale: 1.0)
          bytes = raw_bytes.to_s.b
          raise Error.new('invalid_stl', 'Data STL kosong atau terlalu pendek.') if bytes.empty?

          factor = Float(scale)
          if bytes.bytesize >= 84
            tri_count = bytes.byteslice(80, 4).unpack1('V')
            if tri_count.positive? && 84 + (tri_count * 50) == bytes.bytesize
              return parse_binary_stl(bytes, tri_count, factor)
            end
          end

          parse_ascii_stl(bytes, factor)
        end

        def resolve_binary!(forma_path: nil)
          explicit = forma_path.to_s.strip
          explicit = ENV['BIMA_FORMA_BIN'].to_s.strip if explicit.empty?

          candidate = if !explicit.empty?
                        explicit
                      else
                        default_dir = default_install_bin_dir
                        default_exe = default_dir ? File.join(default_dir, 'forma.exe') : nil
                        if default_exe && File.file?(default_exe)
                          default_exe
                        else
                          find_on_path('forma.exe') || find_on_path('forma') || default_exe
                        end
                      end

          raise Error.new('binary_missing', 'Executable forma.exe tidak ditemukan.') unless candidate && File.file?(candidate)

          exe_dir = File.dirname(candidate)
          manifest = load_manifest_if_present(exe_dir)
          sha256, bytes = validate_executable_file!(candidate, 'forma.exe', manifest)
          _ = bytes

          mcp_candidate = ENV['BIMA_FORMA_MCP_BIN'].to_s.strip
          mcp_candidate = File.join(exe_dir, 'forma-mcp.exe') if mcp_candidate.empty?
          mcp_sha = nil
          if File.file?(mcp_candidate)
            mcp_manifest = File.dirname(mcp_candidate) == exe_dir ? manifest : load_manifest_if_present(File.dirname(mcp_candidate))
            mcp_sha, = validate_executable_file!(mcp_candidate, 'forma-mcp.exe', mcp_manifest)
          else
            mcp_candidate = nil
          end

          version = manifest&.dig('version')
          if version.nil? || version.to_s.strip.empty?
            version = probe_cli_version(candidate)
          end

          {
            path: File.expand_path(candidate),
            sha256: sha256,
            version: version,
            manifest_verified: !manifest.nil?,
            mcp_path: mcp_candidate ? File.expand_path(mcp_candidate) : nil,
            mcp_sha256: mcp_sha
          }
        end

        def validate_script!(script)
          raise Error.new('invalid_arguments', 'Skrip Forma-Pipe harus berupa teks.') unless script.is_a?(String)

          trimmed = script.strip
          raise Error.new('invalid_arguments', 'Skrip Forma-Pipe tidak boleh kosong.') if trimmed.empty?
          raise Error.new('request_too_large', 'Skrip Forma-Pipe melebihi batas 256 KiB.') if script.bytesize > MAX_SCRIPT_BYTES

          script
        end
        private_class_method :validate_script!

        def validate_unit!(unit)
          u = unit.to_s.strip.downcase
          u = 'mm' if u.empty?
          raise Error.new('invalid_arguments', "Satuan Forma tidak dikenal: #{unit.inspect}.") unless VALID_UNITS.include?(u)

          u
        end
        private_class_method :validate_unit!

        def validate_timeout!(timeout_s)
          t = Float(timeout_s)
          raise Error.new('invalid_arguments', 'Timeout eksekusi harus lebih besar dari 0 detik.') unless t.finite? && t.positive?

          t
        rescue TypeError, ArgumentError
          raise Error.new('invalid_arguments', "Nilai timeout tidak valid: #{timeout_s.inspect}.")
        end
        private_class_method :validate_timeout!

        def windows_host?
          RbConfig::CONFIG.fetch('host_os', '').match?(/mswin|mingw|windows/i)
        end
        private_class_method :windows_host?

        def find_on_path(binary_name)
          ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).each do |dir|
            next if dir.to_s.strip.empty?

            full = File.join(dir, binary_name)
            return full if File.file?(full)
          end
          nil
        end
        private_class_method :find_on_path

        def load_manifest_if_present(dir)
          manifest_path = File.join(dir, 'manifest.json')
          return nil unless File.file?(manifest_path)

          raw = File.binread(manifest_path, 65_536) || ''
          parsed = JSON.parse(raw)
          raise Error.new('manifest_invalid', 'Format manifest.json Forma tidak valid.') unless parsed.is_a?(Hash)

          parsed
        rescue JSON::ParserError, SystemCallError, IOError => error
          raise Error.new('manifest_invalid', "Gagal membaca manifest.json Forma: #{error.message}")
        end
        private_class_method :load_manifest_if_present

        def validate_executable_file!(path, expected_name, manifest)
          image = File.binread(path, MAX_BINARY_BYTES + 1) || ''.b
          if image.empty? || image.bytesize > MAX_BINARY_BYTES
            raise Error.new('invalid_binary', "Ukuran executable #{expected_name} tidak valid.")
          end
          if windows_host? && !image.start_with?('MZ'.b)
            raise Error.new('invalid_binary', "Berkas #{expected_name} bukan executable Windows PE/MZ yang valid.")
          end

          sha = Digest::SHA256.hexdigest(image)
          binaries = manifest.is_a?(Hash) ? manifest['binaries'] : nil
          expected_sha = binaries.is_a?(Hash) ? binaries.dig(expected_name, 'sha256') : nil
          if expected_sha && sha.downcase != expected_sha.to_s.downcase
            raise Error.new('manifest_digest_mismatch', "SHA-256 #{expected_name} tidak cocok dengan manifest.json.")
          end

          [sha, image.bytesize]
        rescue Errno::ENOENT
          raise Error.new('binary_missing', "Executable #{expected_name} tidak ditemukan.")
        rescue SystemCallError, IOError => error
          raise Error.new('invalid_binary', "Gagal membaca executable #{expected_name}: #{error.message}")
        end
        private_class_method :validate_executable_file!

        def probe_cli_version(exe_path)
          Dir.mktmpdir('cadops_forma_ver-') do |job_dir|
            run = run_forma!(exe_path, ['--version'], job_dir: job_dir, timeout_s: 3.0)
            return nil unless run[:status]&.success?

            run[:stdout].strip.sub(/\Aforma\s+/i, '')
          end
        rescue Error
          nil
        end
        private_class_method :probe_cli_version

        def run_forma!(exe_path, args, job_dir:, timeout_s:)
          if defined?(Bima::CadOps::Core::BooleanKernel) && ENV['BIMA_CADOPS_DISABLE_KERNEL_CAPTURE'] != '1'
            begin
              cap = Bima::CadOps::Core::BooleanKernel.capture_cli(
                exe_path: exe_path,
                args: args,
                chdir: job_dir,
                timeout_s: timeout_s
              )
              if cap['timed_out']
                raise Error.new('timed_out', "Eksekusi forma.exe melewati batas waktu #{timeout_s} detik.")
              end

              exit_code = cap['exit_code']
              return {
                status: KernelStatus.new(exit_code, exit_code == 0, exit_code.to_i),
                exit_code: exit_code,
                stdout: cap['stdout'].to_s,
                stderr: cap['stderr'].to_s
              }
            rescue Bima::CadOps::Core::BooleanKernel::Error => kerr
              raise Error.new(kerr.code, kerr.message) unless %w[backend_missing unsupported_platform].include?(kerr.code)
            end
          end

          stdout_path = File.join(job_dir, 'stdout.json')
          stderr_path = File.join(job_dir, 'stderr.log')
          out_io = File.open(stdout_path, 'wb')
          err_io = File.open(stderr_path, 'wb')

          pid = Process.spawn(
            [exe_path, exe_path],
            *args,
            chdir: job_dir,
            0 => File::NULL,
            1 => out_io,
            2 => err_io
          )
          out_io.close
          err_io.close

          status = wait_for_process!(pid, timeout_s)
          stdout_data = File.file?(stdout_path) ? (File.binread(stdout_path, MAX_TEXT_BYTES + 1) || ''.b) : ''.b
          stderr_data = File.file?(stderr_path) ? (File.binread(stderr_path, MAX_TEXT_BYTES + 1) || ''.b) : ''.b
          raise Error.new('output_too_large', 'Keluaran teks Forma melebihi batas ukuran aman.') if stdout_data.bytesize > MAX_TEXT_BYTES

          {
            status: status,
            exit_code: status&.exitstatus,
            stdout: stdout_data.force_encoding('UTF-8').scrub('?'),
            stderr: stderr_data.force_encoding('UTF-8').scrub('?')
          }
        rescue SystemCallError, IOError => error
          raise Error.new('process_io_failed', "Gagal menjalankan forma.exe: #{error.message}")
        ensure
          out_io.close if defined?(out_io) && out_io && !out_io.closed?
          err_io.close if defined?(err_io) && err_io && !err_io.closed?
        end
        private_class_method :run_forma!

        def wait_for_process!(pid, timeout_s)
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout_s
          loop do
            finished = Process.waitpid2(pid, Process::WNOHANG)
            return finished.last if finished

            if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
              begin
                Process.kill('KILL', pid)
              rescue SystemCallError
                nil
              end
              begin
                Process.waitpid2(pid)
              rescue SystemCallError
                nil
              end
              raise Error.new('timed_out', "Eksekusi forma.exe melewati batas waktu #{timeout_s} detik.")
            end
            sleep(0.002)
          end
        end
        private_class_method :wait_for_process!

        def parse_json_output(raw)
          text = raw.to_s.strip
          return nil if text.empty?

          JSON.parse(text)
        rescue JSON::ParserError
          nil
        end
        private_class_method :parse_json_output

        def extract_error_message(json_obj, stderr, stdout, fallback)
          return json_obj['error'].to_s if json_obj.is_a?(Hash) && !json_obj['error'].to_s.strip.empty?
          return stderr.strip unless stderr.to_s.strip.empty?
          return stdout.strip unless stdout.to_s.strip.empty?

          fallback
        end
        private_class_method :extract_error_message

        def parse_binary_stl(bytes, tri_count, scale)
          tris = Array.new(tri_count)
          tri_count.times do |i|
            offset = 84 + (i * 50)
            vals = bytes.byteslice(offset, 48).unpack('e12')
            raise Error.new('invalid_stl', 'Koordinat STL biner mengandung nilai non-finite.') if vals.any? { |v| !v.finite? }

            n = [vals[0], vals[1], vals[2]]
            p0 = [vals[3] * scale, vals[4] * scale, vals[5] * scale]
            p1 = [vals[6] * scale, vals[7] * scale, vals[8] * scale]
            p2 = [vals[9] * scale, vals[10] * scale, vals[11] * scale]
            tris[i] = [p0, p1, p2, n]
          end
          tris
        end
        private_class_method :parse_binary_stl

        def parse_ascii_stl(bytes, scale)
          text = bytes.dup.force_encoding('UTF-8')
          raise Error.new('invalid_stl', 'Berkas STL ASCII bukan UTF-8 yang valid.') unless text.valid_encoding?

          tris = []
          current_normal = nil
          current_verts = []

          text.each_line do |line|
            stripped = line.strip
            next if stripped.empty?

            if stripped.start_with?('facet normal')
              nums = stripped.split.drop(2).first(3).map { |tok| Float(tok) }
              current_normal = nums.length == 3 ? nums : [0.0, 0.0, 1.0]
              current_verts = []
            elsif stripped.start_with?('vertex')
              nums = stripped.split.drop(1).first(3).map { |tok| Float(tok) * scale }
              raise Error.new('invalid_stl', 'Koordinat vertex STL ASCII tidak valid.') unless nums.length == 3 && nums.all?(&:finite?)

              current_verts << nums
            elsif stripped.start_with?('endfacet')
              if current_verts.length >= 3
                p0, p1, p2 = current_verts[0], current_verts[1], current_verts[2]
                norm = current_normal || compute_unit_normal(p0, p1, p2)
                tris << [p0, p1, p2, norm]
              end
              current_normal = nil
              current_verts = []
            end
          end

          raise Error.new('invalid_stl', 'STL tidak mengandung segitiga yang valid.') if tris.empty?

          tris
        rescue ArgumentError, TypeError
          raise Error.new('invalid_stl', 'Format angka pada berkas STL ASCII tidak valid.')
        end
        private_class_method :parse_ascii_stl

        def extract_triangle_vectors(tri)
          if tri.is_a?(Hash)
            verts = tri[:vertices] || tri['vertices']
            norm = tri[:normal] || tri['normal']
            raise Error.new('invalid_arguments', 'Entri segitiga harus memiliki 3 vertex.') unless verts.is_a?(Array) && verts.length >= 3

            return [
              coords_array(verts[0]),
              coords_array(verts[1]),
              coords_array(verts[2]),
              norm ? coords_array(norm) : nil
            ]
          end

          unless tri.is_a?(Array) && tri.length >= 3
            raise Error.new('invalid_arguments', 'Entri segitiga harus berupa array 3 titik.')
          end

          [
            coords_array(tri[0]),
            coords_array(tri[1]),
            coords_array(tri[2]),
            tri[3] ? coords_array(tri[3]) : nil
          ]
        end
        private_class_method :extract_triangle_vectors

        def coords_array(pt)
          arr = if pt.respond_to?(:x) && pt.respond_to?(:y) && pt.respond_to?(:z)
                  [Float(pt.x), Float(pt.y), Float(pt.z)]
                elsif pt.is_a?(Array) && pt.length >= 3
                  [Float(pt[0]), Float(pt[1]), Float(pt[2])]
                else
                  raise Error.new('invalid_arguments', 'Koordinat titik 3D tidak valid.')
                end
          raise Error.new('invalid_arguments', 'Koordinat mengandung nilai NaN atau Infinity.') unless arr.all?(&:finite?)

          arr
        rescue TypeError, ArgumentError
          raise Error.new('invalid_arguments', 'Koordinat titik 3D harus berupa angka finite.')
        end
        private_class_method :coords_array

        def compute_unit_normal(p0, p1, p2)
          ux = p1[0] - p0[0]; uy = p1[1] - p0[1]; uz = p1[2] - p0[2]
          vx = p2[0] - p0[0]; vy = p2[1] - p0[1]; vz = p2[2] - p0[2]
          nx = (uy * vz) - (uz * vy)
          ny = (uz * vx) - (ux * vz)
          nz = (ux * vy) - (uy * vx)
          len = Math.sqrt((nx * nx) + (ny * ny) + (nz * nz))
          len <= 1e-12 ? [0.0, 0.0, 1.0] : [nx / len, ny / len, nz / len]
        end
        private_class_method :compute_unit_normal

        def ensure_parent_dir!(dir)
          return if dir.nil? || dir.empty? || Dir.exist?(dir)

          ensure_parent_dir!(File.dirname(dir))
          Dir.mkdir(dir)
        end
        private_class_method :ensure_parent_dir!
      end
    end
  end
end
