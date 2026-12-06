# frozen_string_literal: true

require 'base64'
require 'fileutils'
require 'securerandom'
require 'tempfile'

module Luciansvon
  module StressTest
    # Receives recorded WebGL2 simulation video chunks from the Studio HtmlDialog
    # and writes the final .mp4/.webm atomically (plus optional ffmpeg remux).
    class VideoStore
      DEFAULT_MAX_BYTES = 160 * 1024 * 1024 unless const_defined?(:DEFAULT_MAX_BYTES, false)
      MAX_CHUNK_BYTES = 1 * 1024 * 1024 unless const_defined?(:MAX_CHUNK_BYTES, false)
      MAX_FRAME_BYTES = 4 * 1024 * 1024 unless const_defined?(:MAX_FRAME_BYTES, false)

      def initialize(max_bytes: DEFAULT_MAX_BYTES)
        @max_bytes = max_bytes.to_i
        @sessions = {}
        @lock = Mutex.new
      end

      def ffmpeg_path
        @ffmpeg_path ||= detect_ffmpeg
      end

      def begin_export(meta: {}, path: nil)
        meta = {} unless meta.is_a?(Hash)
        preferred_ext = normalize_ext(meta['preferred_ext'] || meta[:preferred_ext], fallback: 'mp4')
        source_ext = normalize_ext(meta['source_ext'] || meta[:source_ext], fallback: preferred_ext)
        suggested_name = sanitize_filename(meta['suggested_name'] || meta[:suggested_name] || "simulasi-stresstest.#{preferred_ext}", preferred_ext)

        dest_path = path
        if dest_path.nil?
          return { ok: false, message: 'Dialog simpan SketchUp tidak tersedia.' } unless defined?(UI) && UI.respond_to?(:savepanel)

          filter = preferred_ext == 'mp4' ? 'Video MP4 (*.mp4)|*.mp4|Video WebM (*.webm)|*.webm||' : 'Video WebM (*.webm)|*.webm|Video MP4 (*.mp4)|*.mp4||'
          dest_path = UI.savepanel('Simpan Video Simulasi StressTest', default_export_dir, suggested_name, filter)
        end

        return { ok: true, cancelled: true } if dest_path.nil? || dest_path.to_s.strip.empty?

        target_ext = File.extname(dest_path).delete('.').downcase
        target_ext = preferred_ext unless %w[mp4 webm].include?(target_ext)
        dest_path = "#{dest_path}.#{target_ext}" if File.extname(dest_path).empty?

        requested_mode = (meta['mode'] || meta[:mode]).to_s.strip.downcase
        use_frames_mode = requested_mode == 'frames' && !ffmpeg_path.nil?
        session_id = SecureRandom.hex(10)

        if use_frames_mode
          frames_dir = Dir.mktmpdir("stresstest-frames-#{session_id}-")
          fps = [[(meta['fps'] || meta[:fps] || 30).to_i, 15].max, 60].min
          @lock.synchronize do
            @sessions[session_id] = {
              session_id: session_id,
              mode: 'frames',
              dest_path: dest_path,
              target_ext: target_ext,
              frames_dir: frames_dir,
              fps: fps,
              width: (meta['width'] || meta[:width]).to_i,
              height: (meta['height'] || meta[:height]).to_i,
              next_index: 0,
              bytes_written: 0
            }
          end

          return {
            ok: true,
            cancelled: false,
            session_id: session_id,
            path: dest_path,
            mode: 'frames',
            ffmpeg_available: true
          }
        end

        staging = Tempfile.new(["stresstest-video-#{session_id}-", ".#{source_ext}"])
        staging.binmode

        @lock.synchronize do
          @sessions[session_id] = {
            session_id: session_id,
            mode: 'blob',
            dest_path: dest_path,
            source_ext: source_ext,
            target_ext: target_ext,
            staging_file: staging,
            staging_path: staging.path,
            next_index: 0,
            bytes_written: 0
          }
        end

        {
          ok: true,
          cancelled: false,
          session_id: session_id,
          path: dest_path,
          mode: 'blob',
          ffmpeg_available: !ffmpeg_path.nil?
        }
      rescue StandardError => e
        staging&.close!
        FileUtils.rm_rf(frames_dir) if frames_dir && Dir.exist?(frames_dir)
        { ok: false, message: "Gagal membuka berkas video: #{e.message}" }
      end

      def append_frame(session_id:, index:, data_b64:)
        session = @lock.synchronize { @sessions[session_id.to_s] }
        return { ok: false, session_id: session_id, error: 'Sesi ekspor video tidak ditemukan.' } if session.nil?
        return { ok: false, session_id: session_id, error: 'Sesi video bukan mode frame.' } unless session[:mode] == 'frames'

        expected_idx = session[:next_index]
        if index.to_i != expected_idx
          return { ok: false, session_id: session_id, error: "Urutan frame tidak cocok (#{index} != #{expected_idx})." }
        end

        bytes = Base64.strict_decode64(data_b64.to_s)
        if bytes.bytesize > MAX_FRAME_BYTES
          return { ok: false, session_id: session_id, error: 'Ukuran frame melebihi batas 4 MiB.' }
        end

        new_total = session[:bytes_written] + bytes.bytesize
        if new_total > @max_bytes
          return { ok: false, session_id: session_id, error: 'Total frame video melampaui batas maksimal.' }
        end

        frame_path = File.join(session[:frames_dir], format('frame_%05d.jpg', index.to_i))
        File.binwrite(frame_path, bytes)
        session[:next_index] += 1
        session[:bytes_written] = new_total
        { ok: true, session_id: session_id, index: index.to_i, bytes_written: new_total }
      rescue ArgumentError
        { ok: false, session_id: session_id, error: 'Data gambar frame Base64 tidak valid.' }
      end

      def append_chunk(session_id:, index:, data_b64:)
        session = @lock.synchronize { @sessions[session_id.to_s] }
        return { ok: false, session_id: session_id, error: 'Sesi ekspor video tidak ditemukan.' } if session.nil?

        expected_idx = session[:next_index]
        if index.to_i != expected_idx
          return { ok: false, session_id: session_id, error: "Urutan potongan video tidak cocok (#{index} != #{expected_idx})." }
        end

        bytes = Base64.strict_decode64(data_b64.to_s)
        if bytes.bytesize > MAX_CHUNK_BYTES
          return { ok: false, session_id: session_id, error: 'Potongan video melebihi batas chunk 1 MiB.' }
        end

        new_total = session[:bytes_written] + bytes.bytesize
        if new_total > @max_bytes
          return { ok: false, session_id: session_id, error: 'Ukuran video melampaui batas maksimal.' }
        end

        session[:staging_file].write(bytes)
        session[:next_index] += 1
        session[:bytes_written] = new_total
        { ok: true, session_id: session_id, index: index.to_i, bytes_written: new_total }
      rescue ArgumentError
        { ok: false, session_id: session_id, error: 'Data video Base64 tidak valid.' }
      end

      def finish_export(session_id:)
        session = @lock.synchronize { @sessions.delete(session_id.to_s) }
        return { ok: false, message: 'Sesi ekspor video tidak ditemukan atau sudah berakhir.' } if session.nil?

        return finish_frames_export(session) if session[:mode] == 'frames'

        staging = session[:staging_file]
        staging_path = session[:staging_path]
        staging.flush
        staging.close

        if session[:bytes_written] <= 0
          cleanup_path(staging_path)
          return { ok: false, message: 'Rekaman video kosong (0 byte).' }
        end

        dest_path = session[:dest_path]
        final_ext = session[:target_ext]
        source_ext = session[:source_ext]
        note = nil
        source_to_commit = staging_path

        if source_ext != final_ext && final_ext == 'mp4'
          if ffmpeg_path
            remux_path = "#{staging_path}.converted.mp4"
            if transcode_with_ffmpeg(ffmpeg_path, staging_path, remux_path)
              source_to_commit = remux_path
              cleanup_path(staging_path)
            else
              cleanup_path(remux_path)
              dest_path = dest_path.sub(/\.mp4\z/i, '.webm')
              final_ext = 'webm'
              note = 'Konversi MP4 gagal; video disimpan sebagai .webm.'
            end
          else
            dest_path = dest_path.sub(/\.mp4\z/i, '.webm')
            final_ext = 'webm'
            note = 'FFmpeg belum terpasang untuk konversi; video disimpan sebagai .webm.'
          end
        end

        FileUtils.mkdir_p(File.dirname(dest_path))
        write_file_atomically(source_to_commit, dest_path)
        cleanup_path(source_to_commit)
        final_bytes = File.size(dest_path)

        {
          ok: true,
          path: dest_path,
          bytes: final_bytes,
          format: final_ext,
          mode: 'blob',
          message: note || "Video simulasi (#{final_ext.upcase}, #{format_size(final_bytes)}) berhasil disimpan."
        }
      rescue StandardError => e
        cleanup_path(staging_path)
        { ok: false, message: "Gagal menyimpan video: #{e.message}" }
      end

      def cancel_export(session_id:)
        session = @lock.synchronize { @sessions.delete(session_id.to_s) }
        return { ok: true } if session.nil?

        if session[:mode] == 'frames'
          FileUtils.rm_rf(session[:frames_dir]) if session[:frames_dir] && Dir.exist?(session[:frames_dir])
          return { ok: true }
        end

        begin
          session[:staging_file]&.close unless session[:staging_file]&.closed?
        rescue StandardError
          nil
        end
        cleanup_path(session[:staging_path])
        { ok: true }
      end

      private

      def finish_frames_export(session)
        frames_dir = session[:frames_dir]
        dest_path = session[:dest_path]
        final_ext = session[:target_ext]
        fps = (session[:fps] || 30).to_i

        if session[:next_index].to_i <= 0
          return { ok: false, message: 'Tidak ada frame video yang diterima.' }
        end
        unless ffmpeg_path
          return { ok: false, message: 'FFmpeg tidak ditemukan untuk merangkai video Full HD.' }
        end

        encoded_path = File.join(frames_dir, "encoded.#{final_ext}")
        unless encode_frames_with_ffmpeg(ffmpeg_path, frames_dir, fps, final_ext, encoded_path)
          return { ok: false, message: 'FFmpeg gagal merangkai urutan frame menjadi video.' }
        end

        FileUtils.mkdir_p(File.dirname(dest_path))
        write_file_atomically(encoded_path, dest_path)
        final_bytes = File.size(dest_path)
        {
          ok: true,
          path: dest_path,
          bytes: final_bytes,
          format: final_ext,
          mode: 'frames',
          message: "Video simulasi jernih (#{final_ext.upcase}, #{format_size(final_bytes)}) berhasil disimpan."
        }
      rescue StandardError => e
        { ok: false, message: "Gagal merangkai video frame: #{e.message}" }
      ensure
        FileUtils.rm_rf(frames_dir) if frames_dir && Dir.exist?(frames_dir)
      end

      def encode_frames_with_ffmpeg(bin, frames_dir, fps, final_ext, dst_path)
        input_pattern = File.join(frames_dir, 'frame_%05d.jpg')
        vf = 'scale=in_range=full:out_range=tv,format=yuv420p'
        args = if final_ext == 'webm'
                 [
                   bin, '-y', '-framerate', fps.to_s, '-i', input_pattern,
                   '-vf', vf, '-color_range', 'tv',
                   '-c:v', 'libvpx-vp9', '-crf', '22', '-b:v', '0', '-row-mt', '1', '-cpu-used', '2',
                   '-pix_fmt', 'yuv420p', dst_path
                 ]
               else
                 [
                   bin, '-y', '-framerate', fps.to_s, '-i', input_pattern,
                   '-vf', vf, '-color_range', 'tv',
                   '-c:v', 'libx264', '-preset', 'medium', '-crf', '17',
                   '-profile:v', 'high', '-level', '4.1',
                   '-pix_fmt', 'yuv420p', '-movflags', '+faststart', dst_path
                 ]
               end
        pid = Process.spawn(*args, [:out, :err] => File::NULL)
        _pid, status = Process.wait2(pid)
        status.success? && File.file?(dst_path) && File.size(dst_path).positive?
      rescue StandardError
        false
      end

      def write_file_atomically(source_path, dest_path)
        dest_dir = File.dirname(dest_path)
        Tempfile.create(['.stresstest-video-', File.extname(dest_path)], dest_dir, binmode: true) do |tmp|
          File.open(source_path, 'rb') do |src|
            IO.copy_stream(src, tmp)
          end
          tmp.flush
          tmp.fsync
          tmp.close
          File.rename(tmp.path, dest_path)
        end
      end

      def transcode_with_ffmpeg(bin, src_path, dst_path)
        args = [
          bin, '-y', '-i', src_path,
          '-c:v', 'libx264', '-preset', 'medium', '-crf', '17', '-profile:v', 'high',
          '-pix_fmt', 'yuv420p', '-movflags', '+faststart', dst_path
        ]
        pid = Process.spawn(*args, [:out, :err] => File::NULL)
        _pid, status = Process.wait2(pid)
        status.success? && File.file?(dst_path) && File.size(dst_path).positive?
      rescue StandardError
        false
      end

      def detect_ffmpeg
        env_dirs = ENV.fetch('PATH', '').split(File::PATH_SEPARATOR)
        extra_dirs = []
        if ENV['LOCALAPPDATA']
          extra_dirs.concat(Dir.glob(File.join(ENV['LOCALAPPDATA'], 'Microsoft', 'WinGet', 'Packages', '*FFmpeg*', '**', 'bin')))
        end
        (env_dirs + extra_dirs).each do |dir|
          candidate = File.join(dir, 'ffmpeg.exe')
          return candidate if File.file?(candidate)
        end
        nil
      rescue StandardError
        nil
      end

      def normalize_ext(raw, fallback:)
        ext = raw.to_s.strip.downcase.delete('.')
        %w[mp4 webm].include?(ext) ? ext : fallback
      end

      def sanitize_filename(name, ext)
        base = File.basename(name.to_s, '.*').gsub(/[^a-zA-Z0-9._-]+/, '_').gsub(/\A[_.-]+|[_.-]+\z/, '')
        base = 'simulasi_stresstest' if base.empty?
        "#{base}.#{ext}"
      end

      def default_export_dir
        model_path = Sketchup.active_model&.path.to_s if defined?(Sketchup) && Sketchup.respond_to?(:active_model)
        return File.dirname(model_path) unless model_path.empty?

        File.join(Dir.home, 'Videos')
      rescue StandardError
        Dir.tmpdir
      end

      def cleanup_path(path)
        File.delete(path) if path && File.file?(path)
      rescue StandardError
        nil
      end

      def format_size(bytes)
        mb = bytes.to_f / (1024.0 * 1024.0)
        return format('%.2f MB', mb) if mb >= 1.0

        format('%.1f KB', bytes.to_f / 1024.0)
      end
    end
  end
end
