# frozen_string_literal: true

require 'digest/sha2'
require 'json'
require 'rbconfig'
require 'securerandom'
require 'tmpdir'

module Bima
  module CadOps
    module Core
      module BooleanKernel
        SCHEMA_VERSION = 1 unless const_defined?(:SCHEMA_VERSION, false)
        MESSAGE_LIMIT = 32 * 1024 * 1024 unless const_defined?(:MESSAGE_LIMIT, false)
        BINARY_LIMIT = 16 * 1024 * 1024 unless const_defined?(:BINARY_LIMIT, false)
        TIMEOUT_SECONDS = 10.0 unless const_defined?(:TIMEOUT_SECONDS, false)
        TARGET = 'x86_64-pc-windows-msvc' unless const_defined?(:TARGET, false)
        RUST_WORK_THRESHOLD = 20_000 unless const_defined?(:RUST_WORK_THRESHOLD, false)
        VALID_CLASSES = {
          'inside' => :inside,
          'outside' => :outside,
          'coplanar_same' => :coplanar_same,
          'coplanar_opp' => :coplanar_opp
        }.freeze unless const_defined?(:VALID_CLASSES, false)

        class Error < StandardError
          attr_reader :code

          def initialize(code, message)
            super(message)
            @code = code
          end
        end

        module_function

        def capabilities(worker_path: nil)
          _image, sha256 = resolve_worker!(worker_path: worker_path)
          {
            'available' => true,
            'schema_version' => SCHEMA_VERSION,
            'target' => TARGET,
            'sha256' => sha256
          }
        rescue Error => error
          {
            'available' => false,
            'schema_version' => SCHEMA_VERSION,
            'target' => TARGET,
            'reason' => error.code
          }
        end

        def available?(worker_path: nil)
          capabilities(worker_path: worker_path)['available'] == true
        end

        def resolve_worker!(worker_path: nil)
          cpu = RbConfig::CONFIG.fetch('host_cpu', '').downcase
          windows = RbConfig::CONFIG.fetch('host_os', '').match?(/mswin|mingw|windows/i)
          unless windows && %w[x64 amd64 x86_64].include?(cpu)
            raise Error.new('unsupported_platform', 'Kernel Rust CadOps memerlukan Windows x64.')
          end

          override = worker_path || ENV['BIMA_CADOPS_KERNEL_BIN']
          if override && !override.to_s.strip.empty?
            path = override.to_s.strip
            image = File.binread(path, BINARY_LIMIT + 1)
            validate_executable_bytes!(image)
            return [image, Digest::SHA256.hexdigest(image)]
          end

          folder = File.expand_path(File.join('..', 'bin', TARGET), __dir__)
          manifest_raw = File.binread(File.join(folder, 'manifest.json'), 4096)
          manifest = JSON.parse(manifest_raw)
          unless manifest.is_a?(Hash) && manifest['target'] == TARGET && manifest['schema_version'] == SCHEMA_VERSION &&
                 manifest['sha256'].is_a?(String)
            raise Error.new('backend_manifest_invalid', 'Manifest kernel Rust CadOps tidak cocok.')
          end

          image = File.binread(File.join(folder, 'cadops_studio-backend.exe'), BINARY_LIMIT + 1)
          validate_executable_bytes!(image)
          sha = Digest::SHA256.hexdigest(image)
          raise Error.new('backend_digest_mismatch', 'Isi kernel Rust berbeda dari manifest paket.') unless sha == manifest['sha256']

          [image, sha]
        rescue Errno::ENOENT
          raise Error.new('backend_missing', 'Executable kernel Rust belum tersedia dalam paket CadOps.')
        rescue JSON::ParserError, SystemCallError, IOError, TypeError
          raise Error.new('backend_manifest_invalid', 'Manifest atau executable kernel Rust gagal dibaca.')
        end

        def ensure_cached_executable!(image, sha256)
          target = File.join(Dir.tmpdir, "cadops_kernel_#{sha256[0, 16]}.exe")
          if File.file?(target)
            begin
              existing = File.binread(target, BINARY_LIMIT + 1)
              return target if existing.bytesize == image.bytesize && Digest::SHA256.hexdigest(existing) == sha256
            rescue SystemCallError, IOError
              # Fall through to rewrite a fresh staging binary.
            end
          end

          staging = File.join(Dir.tmpdir, "cadops_kernel_#{sha256[0, 16]}_#{Process.pid}_#{SecureRandom.hex(4)}.tmp")
          File.binwrite(staging, image)
          begin
            File.rename(staging, target)
          rescue Errno::EEXIST, Errno::EACCES
            File.unlink(staging) if File.exist?(staging)
            unless File.file?(target) && Digest::SHA256.hexdigest(File.binread(target, BINARY_LIMIT + 1)) == sha256
              raise
            end
          end
          target
        rescue SystemCallError, IOError => error
          File.unlink(staging) if defined?(staging) && staging && File.exist?(staging)
          raise Error.new('backend_cache_failed', "Gagal menyiapkan executable kernel Rust: #{error.message}")
        end

        def classify_boolean(a_tris:, a_bounds:, b_tris:, b_bounds:, a_queries:, b_queries:,
                             timeout_s: TIMEOUT_SECONDS, worker_path: nil)
          image, sha256 = resolve_worker!(worker_path: worker_path)
          exe_path = ensure_cached_executable!(image, sha256)
          job_id = SecureRandom.hex(16)

          payload = {
            'schema_version' => SCHEMA_VERSION,
            'job_id' => job_id,
            'command' => {
              'operation' => 'classify_boolean',
              'a_mesh' => {
                'triangles' => encode_triangles(a_tris),
                'bounds' => encode_bounds(a_bounds)
              },
              'b_mesh' => {
                'triangles' => encode_triangles(b_tris),
                'bounds' => encode_bounds(b_bounds)
              },
              'a_queries' => encode_queries(a_queries),
              'b_queries' => encode_queries(b_queries)
            }
          }

          request_bytes = JSON.generate(payload)
          if request_bytes.bytesize > MESSAGE_LIMIT
            raise Error.new('request_too_large', 'Ukuran data Boolean melebihi batas 32 MiB.')
          end

          job_dir = Dir.mktmpdir('cadops_bool_job-')
          input_path = File.join(job_dir, 'request.json')
          output_path = File.join(job_dir, 'response.json')
          File.binwrite(input_path, request_bytes)

          pid = Process.spawn([exe_path, exe_path], input_path, output_path,
                              chdir: job_dir, in: File::NULL, out: File::NULL, err: File::NULL, close_others: true)
          status = wait_for_process!(pid, Float(timeout_s))
          raise Error.new('backend_process_failed', 'Kernel Rust berhenti dengan status gagal.') unless status&.success?

          raw = File.binread(output_path, MESSAGE_LIMIT + 1)
          raise Error.new('invalid_response', 'Respons kernel Rust melebihi batas 32 MiB.') if raw.bytesize > MESSAGE_LIMIT

          response = JSON.parse(raw)
          parse_and_validate_response!(response, job_id, a_queries, b_queries)
        rescue JSON::GeneratorError
          raise Error.new('invalid_arguments', 'Data geometri berisi angka tidak valid (NaN/Infinity).')
        rescue JSON::ParserError, SystemCallError, IOError, TypeError => error
          raise Error.new('backend_io_failed', "Gagal menjalankan kernel Rust: #{error.message}")
        ensure
          cleanup_job_dir(job_dir) if defined?(job_dir) && job_dir
        end

        def capture_cli(exe_path:, args:, chdir:, timeout_s: TIMEOUT_SECONDS, worker_path: nil)
          image, sha256 = resolve_worker!(worker_path: worker_path)
          worker_exe = ensure_cached_executable!(image, sha256)
          job_id = SecureRandom.hex(16)
          timeout_val = Float(timeout_s)

          payload = {
            'schema_version' => SCHEMA_VERSION,
            'job_id' => job_id,
            'command' => {
              'operation' => 'capture_cli',
              'exe_path' => exe_path.to_s,
              'args' => Array(args).map(&:to_s),
              'working_dir' => chdir.to_s,
              'timeout_ms' => (timeout_val * 1000.0).round
            }
          }

          request_bytes = JSON.generate(payload)
          raise Error.new('request_too_large', 'Ukuran perintah CLI melebihi batas 32 MiB.') if request_bytes.bytesize > MESSAGE_LIMIT

          job_dir = Dir.mktmpdir('cadops_cli_job-')
          input_path = File.join(job_dir, 'request.json')
          output_path = File.join(job_dir, 'response.json')
          File.binwrite(input_path, request_bytes)

          pid = Process.spawn([worker_exe, worker_exe], input_path, output_path,
                              chdir: job_dir, in: File::NULL, out: File::NULL, err: File::NULL, close_others: true)
          status = wait_for_process!(pid, timeout_val + 2.0)
          raise Error.new('backend_process_failed', 'Kernel Rust berhenti dengan status gagal.') unless status&.success?

          raw = File.binread(output_path, MESSAGE_LIMIT + 1)
          raise Error.new('invalid_response', 'Respons kernel Rust melebihi batas 32 MiB.') if raw.bytesize > MESSAGE_LIMIT

          response = JSON.parse(raw)
          if response['schema_version'] != SCHEMA_VERSION || response['job_id'] != job_id
            raise Error.new('invalid_response', 'Envelope respons kernel Rust tidak valid.')
          end
          unless response['state'] == 'succeeded' && response['result'].is_a?(Hash)
            err = response['error'].is_a?(Hash) ? response['error'] : {}
            raise Error.new(err.fetch('code', 'cli_failed').to_s, err.fetch('message', 'Eksekusi CLI via kernel gagal.').to_s)
          end

          response['result']
        rescue JSON::ParserError, SystemCallError, IOError, TypeError => error
          raise Error.new('backend_io_failed', "Gagal menjalankan CLI via kernel Rust: #{error.message}")
        ensure
          cleanup_job_dir(job_dir) if defined?(job_dir) && job_dir
        end

        def validate_executable_bytes!(image)
          unless image.is_a?(String) && image.start_with?('MZ') && image.bytesize <= BINARY_LIMIT
            raise Error.new('backend_digest_mismatch', 'Executable kernel Rust tidak valid atau melebihi batas ukuran.')
          end
        end
        private_class_method :validate_executable_bytes!

        def wait_for_process!(pid, timeout_s)
          deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout_s
          loop do
            finished = Process.waitpid2(pid, Process::WNOHANG)
            return finished.last if finished

            if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
              begin
                Process.kill('KILL', pid)
              rescue SystemCallError
                # Process may have just exited concurrently before reap.
              end
              begin
                Process.waitpid2(pid)
              rescue SystemCallError
                # Already reaped.
              end
              raise Error.new('timed_out', 'Kernel Rust melewati batas waktu komputasi.')
            end
            sleep(0.002)
          end
        end
        private_class_method :wait_for_process!

        def encode_triangles(tris)
          Array(tris).map do |tri|
            p0 = point_coords(tri[0])
            p1 = point_coords(tri[1])
            p2 = point_coords(tri[2])
            tn = if tri[3]
                   point_coords(tri[3])
                 else
                   computed_normal(p0, p1, p2)
                 end
            [p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2], tn[0], tn[1], tn[2]]
          end
        end
        private_class_method :encode_triangles

        def encode_queries(queries)
          Array(queries).map do |q|
            {
              'face_id' => Integer(q.fetch(:face_id)),
              'point' => point_coords(q.fetch(:point)),
              'normal' => point_coords(q.fetch(:normal))
            }
          end
        end
        private_class_method :encode_queries

        def encode_bounds(bounds)
          return nil unless bounds
          if bounds.respond_to?(:valid?)
            return nil unless bounds.valid?

            return [point_coords(bounds.min), point_coords(bounds.max)]
          end
          if bounds.is_a?(Array) && bounds.length == 2
            return [point_coords(bounds[0]), point_coords(bounds[1])]
          end
          nil
        end
        private_class_method :encode_bounds

        def point_coords(pt)
          if pt.respond_to?(:x) && pt.respond_to?(:y) && pt.respond_to?(:z)
            [pt.x.to_f, pt.y.to_f, pt.z.to_f]
          elsif pt.is_a?(Array) && pt.length >= 3
            [pt[0].to_f, pt[1].to_f, pt[2].to_f]
          else
            raise TypeError, 'Expected 3D point or vector'
          end
        end
        private_class_method :point_coords

        def computed_normal(p0, p1, p2)
          ux = p1[0] - p0[0]; uy = p1[1] - p0[1]; uz = p1[2] - p0[2]
          vx = p2[0] - p0[0]; vy = p2[1] - p0[1]; vz = p2[2] - p0[2]
          nx = (uy * vz) - (uz * vy)
          ny = (uz * vx) - (ux * vz)
          nz = (ux * vy) - (uy * vx)
          len = Math.sqrt((nx * nx) + (ny * ny) + (nz * nz))
          len <= 1e-12 ? [0.0, 0.0, 1.0] : [nx / len, ny / len, nz / len]
        end
        private_class_method :computed_normal

        def parse_and_validate_response!(response, job_id, a_queries, b_queries)
          unless response.is_a?(Hash) && response['schema_version'] == SCHEMA_VERSION && response['job_id'] == job_id
            raise Error.new('invalid_response', 'Metadata respons kernel Rust tidak cocok.')
          end

          if response['state'] == 'failed'
            err = response['error'].is_a?(Hash) ? response['error'] : {}
            raise Error.new(err['code'].to_s.empty? ? 'kernel_failed' : err['code'].to_s,
                            err['message'].to_s.empty? ? 'Kernel Rust menolak input.' : err['message'].to_s)
          end

          result = response['result']
          unless response['state'] == 'succeeded' && result.is_a?(Hash)
            raise Error.new('invalid_response', 'Format hasil kernel Rust tidak valid.')
          end

          a_map = validate_class_list!(result['a_classes'], a_queries)
          b_map = validate_class_list!(result['b_classes'], b_queries)
          {
            'a_classes' => a_map,
            'b_classes' => b_map,
            'compute_ms' => result['compute_ms'].to_f
          }
        end
        private_class_method :parse_and_validate_response!

        def validate_class_list!(entries, queries)
          expected = Array(queries).map { |q| Integer(q.fetch(:face_id)) }
          unless entries.is_a?(Array) && entries.length == expected.length
            raise Error.new('invalid_response', 'Jumlah hasil klasifikasi tidak cocok dengan query.')
          end

          mapped = {}
          entries.each do |item|
            raise Error.new('invalid_response', 'Entri klasifikasi bukan Hash.') unless item.is_a?(Hash)

            fid = Integer(item['face_id'])
            cls = VALID_CLASSES[item['classification']]
            raise Error.new('invalid_response', "Label klasifikasi tidak dikenal: #{item['classification'].inspect}.") unless cls
            raise Error.new('invalid_response', "Duplikat face_id #{fid} pada respons.") if mapped.key?(fid)

            mapped[fid] = cls
          end

          unless expected.all? { |fid| mapped.key?(fid) }
            raise Error.new('invalid_response', 'ID bidang respons tidak lengkap.')
          end
          mapped
        end
        private_class_method :validate_class_list!

        def cleanup_job_dir(job_dir)
          %w[request.json response.json].each do |name|
            path = File.join(job_dir, name)
            File.unlink(path) if File.exist?(path)
          rescue SystemCallError
            next
          end
          Dir.rmdir(job_dir) if Dir.exist?(job_dir)
        rescue SystemCallError
          # Ignore temporary cleanup locks on Windows.
        end
        private_class_method :cleanup_job_dir
      end
    end
  end
end
