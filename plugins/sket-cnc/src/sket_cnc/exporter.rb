# frozen_string_literal: true

require 'fileutils'
require 'tempfile'

module BimaPlugin_sket_cnc
  module Exporter
    module_function

    GCODE_EXTENSIONS = %w[.nc .tap .ngc .gcode].freeze
    DXF_EXTENSIONS = %w[.dxf].freeze

    # Satu titik validasi untuk semua penulisan berkas: tolak path relatif "..",
    # NUL byte, ekstensi di luar allowlist, target symlink, dan induk symlink.
    def validate_target!(path, allowed_extensions = nil)
      raw = path.to_s
      raise ArgumentError, 'Lokasi simpan berkas tidak boleh kosong.' if raw.strip.empty?
      raise ArgumentError, 'Nama berkas mengandung byte NUL.' if raw.include?("\0")
      raise ArgumentError, 'Path tidak boleh mengandung "..".' if raw.split(%r{[\\/]}).include?('..')

      if allowed_extensions
        ext = File.extname(raw)
        unless allowed_extensions.any? { |allowed| ext.casecmp(allowed).zero? }
          raise ArgumentError, "Ekstensi '#{ext}' tidak diizinkan untuk ekspor ini."
        end
      end

      full = File.expand_path(raw)
      dir = File.dirname(full)
      FileUtils.mkdir_p(dir)
      File.realpath(dir) # kanonik: gagal bila induk tidak dapat dipakai

      cursor = dir
      loop do
        raise ArgumentError, 'Direktori induk adalah symlink.' if File.symlink?(cursor)

        parent = File.dirname(cursor)
        break if parent == cursor

        cursor = parent
      end
      raise ArgumentError, 'Target adalah symlink.' if File.symlink?(full)
      raise ArgumentError, 'Target bukan berkas biasa.' if File.exist?(full) && !File.file?(full)

      full
    end

    def write_atomic(path, content, allowed_extensions = nil)
      raise ArgumentError, 'Isi berkas kosong.' if content.to_s.empty?

      full = validate_target!(path, allowed_extensions)
      Tempfile.create(['sket-cnc-', File.extname(full)], File.dirname(full)) do |tmp|
        tmp.binmode
        tmp.write(content.to_s.encode('UTF-8'))
        tmp.flush
        tmp.close
        File.rename(tmp.path, full)
      end
      path
    end

    def export_dxf(path:, dxf_content:)
      raise ArgumentError, 'Data DXF kosong. Tata papan terlebih dahulu.' if dxf_content.to_s.strip.empty?

      write_atomic(path, dxf_content, DXF_EXTENSIONS)
      { 'path' => path, 'bytes' => dxf_content.bytesize }
    end

    def export_gcode(base_path:, gcode_files:)
      raise ArgumentError, 'Belum ada kode mesin CNC yang dihitung.' unless gcode_files.is_a?(Array) && !gcode_files.empty?

      validate_target!(base_path, GCODE_EXTENSIONS)
      dir = File.dirname(base_path.to_s)
      ext = File.extname(base_path)
      stem = File.basename(base_path, ext)
      written = []

      gcode_files.each do |file|
        content = file.is_a?(Hash) ? file['content'].to_s : ''
        raise ArgumentError, 'Isi kode mesin CNC kosong.' if content.strip.empty?

        target_ext = ext.empty? ? File.extname(file['filename_hint'].to_s) : ext
        target_ext = '.nc' if target_ext.empty?
        target_path = if gcode_files.length > 1
                        suffix = file['side'] == 'bottom' ? '_sisi_bawah' : '_sisi_atas'
                        File.join(dir, "#{stem}#{suffix}#{target_ext}")
                      else
                        File.join(dir, "#{stem}#{target_ext}")
                      end
        write_atomic(target_path, content, GCODE_EXTENSIONS)
        written << {
          'side' => file['side'],
          'path' => target_path,
          'lines' => file['line_count'].to_i
        }
      end
      { 'files' => written }
    end
  end
end
