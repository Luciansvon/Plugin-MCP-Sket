# frozen_string_literal: true

require 'fileutils'
require 'tempfile'

module BimaPlugin_sket_cnc
  module Exporter
    module_function

    def write_atomic(path, content)
      raise ArgumentError, 'Lokasi simpan berkas tidak boleh kosong.' if path.to_s.strip.empty?

      dir = File.dirname(path)
      FileUtils.mkdir_p(dir) unless Dir.exist?(dir)
      Tempfile.create(['sket-cnc-', File.extname(path)], dir) do |tmp|
        tmp.binmode
        tmp.write(content.to_s.encode('UTF-8'))
        tmp.flush
        tmp.close
        File.rename(tmp.path, path)
      end
      path
    end

    def export_dxf(path:, dxf_content:)
      raise ArgumentError, 'Nama berkas DXF harus berakhiran .dxf.' unless File.extname(path.to_s).casecmp('.dxf').zero?
      raise ArgumentError, 'Data DXF kosong. Tata papan terlebih dahulu.' if dxf_content.to_s.strip.empty?

      write_atomic(path, dxf_content)
      { 'path' => path, 'bytes' => dxf_content.bytesize }
    end

    def export_gcode(base_path:, gcode_files:)
      raise ArgumentError, 'Belum ada kode mesin CNC yang dihitung.' unless gcode_files.is_a?(Array) && !gcode_files.empty?
      raise ArgumentError, 'Pilih lokasi simpan kode mesin CNC.' if base_path.to_s.strip.empty?

      dir = File.dirname(base_path)
      ext = File.extname(base_path)
      stem = File.basename(base_path, ext)
      written = []

      gcode_files.each do |file|
        content = file['content'].to_s
        next if content.empty?

        target_ext = ext.empty? ? File.extname(file['filename_hint'].to_s) : ext
        target_ext = '.nc' if target_ext.empty?
        target_path = if gcode_files.length > 1
                        suffix = file['side'] == 'bottom' ? '_sisi_bawah' : '_sisi_atas'
                        File.join(dir, "#{stem}#{suffix}#{target_ext}")
                      else
                        File.join(dir, "#{stem}#{target_ext}")
                      end
        write_atomic(target_path, content)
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
