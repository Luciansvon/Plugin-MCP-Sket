# frozen_string_literal: true

require 'fileutils'
require 'tempfile'

module BimaPlugin_sket_cnc
  module Exporter
    module_function

    GCODE_EXTENSIONS = %w[.nc .tap .ngc .gcode].freeze
    DXF_EXTENSIONS = %w[.dxf].freeze
    WINDOWS_DEVICE_NAME = /\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\z/i.freeze
    GCODE_HINT_SUFFIX = /(_lembar\d+(?:_sisi_(?:atas|bawah))?|_sisi_(?:atas|bawah))\z/i.freeze

    # Satu titik validasi untuk semua penulisan berkas: tolak path relatif "..",
    # NUL byte, ekstensi di luar allowlist, target symlink, dan induk symlink.
    def validate_target!(path, allowed_extensions = nil)
      raw = path.to_s
      raise ArgumentError, 'Lokasi simpan berkas tidak boleh kosong.' if raw.strip.empty?
      raise ArgumentError, 'Nama berkas mengandung byte NUL.' if raw.include?("\0")
      raise ArgumentError, 'Path tidak boleh mengandung "..".' if raw.split(%r{[\\/]}).include?('..')
      validate_windows_path!(raw)

      if allowed_extensions
        ext = File.extname(raw)
        unless allowed_extensions.any? { |allowed| ext.casecmp(allowed).zero? }
          raise ArgumentError, "Ekstensi '#{ext}' tidak diizinkan untuk ekspor ini."
        end
      end

      full = File.expand_path(raw)
      dir = File.dirname(full)
      reject_symlink_ancestors!(dir)
      FileUtils.mkdir_p(dir)
      File.realpath(dir) # kanonik: gagal bila induk tidak dapat dipakai
      reject_symlink_ancestors!(dir)
      raise ArgumentError, 'Target adalah symlink.' if File.symlink?(full)
      raise ArgumentError, 'Target bukan berkas biasa.' if File.exist?(full) && !File.file?(full)

      full
    end

    def validate_windows_path!(raw)
      normalized = raw.tr('\\', '/')
      if normalized.match?(%r{\A//[?.]/}i)
        raise ArgumentError, 'Prefix path perangkat Windows tidak diizinkan.'
      end

      drive_absolute = raw.match?(/\A[A-Za-z]:[\\\/]/)
      path_without_drive = drive_absolute ? raw[2..] : raw
      raise ArgumentError, 'ADS NTFS tidak diizinkan pada nama berkas.' if path_without_drive.include?(':')

      normalized.split('/').each do |component|
        next if component.empty? || component.match?(/\A[A-Za-z]:\z/)

        clean = component.sub(/[ .]+\z/, '')
        base = clean.split('.', 2).first.to_s.rstrip
        if WINDOWS_DEVICE_NAME.match?(base)
          raise ArgumentError, "Nama perangkat Windows '#{base}' tidak diizinkan."
        end
      end
    end

    def reject_symlink_ancestors!(path)
      cursor = File.expand_path(path)
      loop do
        raise ArgumentError, 'Direktori induk adalah symlink.' if File.symlink?(cursor)

        parent = File.dirname(cursor)
        break if parent == cursor

        cursor = parent
      end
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

      base_target = validate_target!(base_path, GCODE_EXTENSIONS)
      dir = File.dirname(base_target)
      ext = File.extname(base_target)
      stem = File.basename(base_target, ext)
      contents = gcode_files.map do |file|
        content = file.is_a?(Hash) ? file['content'].to_s : ''
        raise ArgumentError, 'Isi kode mesin CNC kosong.' if content.strip.empty?

        content
      end

      target_paths = if gcode_files.length == 1
                       [base_target]
                     else
                       suffixes = gcode_files.map { |file| filename_suffix(file) }
                       if suffixes.uniq.length != suffixes.length
                         raise ArgumentError, 'filename_hint kode mesin harus unik untuk setiap lembar dan sisi.'
                       end

                       root = stem.end_with?(suffixes.first) ? stem[0...-suffixes.first.length] : stem
                       root = 'sket_cnc' if root.to_s.empty?
                       suffixes.map { |suffix| File.join(dir, "#{root}#{suffix}#{ext}") }
                     end
      if target_paths.uniq.length != target_paths.length
        raise ArgumentError, 'Nama keluaran kode mesin bertabrakan.'
      end
      target_paths.each { |target| validate_target!(target, GCODE_EXTENSIONS) }

      written = gcode_files.each_with_index.map do |file, index|
        target_path = target_paths[index]
        write_atomic(target_path, contents[index], GCODE_EXTENSIONS)
        {
          'side' => file['side'],
          'path' => target_path,
          'lines' => file['line_count'].to_i
        }
      end
      { 'files' => written }
    end

    def filename_suffix(file)
      raise ArgumentError, 'Format filename_hint keluaran CNC tidak valid.' unless file.is_a?(Hash)

      hint = file['filename_hint'].to_s.tr('\\', '/')
      basename = File.basename(hint)
      ext = File.extname(basename)
      hint_stem = ext.empty? ? basename : basename[0...-ext.length]
      suffix = hint_stem.match(GCODE_HINT_SUFFIX)&.captures&.first
      raise ArgumentError, 'filename_hint harus memuat nomor lembar atau sisi yang unik.' unless suffix

      side = file['side'].to_s
      suffix_side = suffix.match(/_sisi_(atas|bawah)\z/i)&.captures&.first
      expected_side = { 'top' => 'atas', 'bottom' => 'bawah' }[side]
      if expected_side && suffix_side && expected_side != suffix_side.downcase
        raise ArgumentError, 'Sisi filename_hint tidak cocok dengan keluaran CAM.'
      end
      if !%w[top bottom].include?(side)
        raise ArgumentError, 'Sisi keluaran CNC harus top atau bottom.'
      end

      suffix
    end
  end
end
