
# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'tempfile'

module BimaPlugin_ecodraft
  module Store
    LIMIT = 48 * 1024 * 1024
    FORMATS = %w[pdf dxf svg png].freeze

    module_function

    def validate!(document)
      sheets = document['sheets'] if document.is_a?(Hash)
      unless document.is_a?(Hash) && document['schema_version'] == 1 && document['options'].is_a?(Hash) &&
             sheets.is_a?(Array) && (1..12).cover?(sheets.length) &&
             sheets.all? { |sheet| valid_sheet?(sheet) }
        raise Backend::Error.new('invalid_document', 'Berkas .ecodraft rusak atau versinya belum didukung.')
      end

      document
    end

    def valid_sheet?(sheet)
      sheet.is_a?(Hash) && sheet['id'].is_a?(String) && sheet['title'].is_a?(String) &&
        %w[width height].all? { |key| sheet[key].is_a?(Numeric) && (80..2000).cover?(sheet[key]) } &&
        sheet['views'].is_a?(Array) && sheet['views'].length <= 24 && sheet['views'].all? do |view|
          view.is_a?(Hash) && view['view'].is_a?(Hash) && view['view']['marks'].is_a?(Array) &&
            view['scale'].is_a?(Numeric) && (0.00001..100).cover?(view['scale']) &&
            view['at'].is_a?(Array) && view['at'].length == 2 && view['at'].all? { |n| n.is_a?(Numeric) && n.finite? }
        end
    end

    def open_project(path)
      size = File.size(path)
      raise Backend::Error.new('document_too_large', 'Berkas proyek melebihi 48 MiB.') if size > LIMIT

      validate!(JSON.parse(File.binread(path, LIMIT + 1)))
    rescue JSON::ParserError, SystemCallError, TypeError
      raise Backend::Error.new('invalid_document', 'Berkas proyek tidak bisa dibaca.')
    end

    def save_project(path, document)
      data = JSON.generate(validate!(document))
      raise Backend::Error.new('document_too_large', 'Berkas proyek melebihi 48 MiB.') if data.bytesize > LIMIT

      atomic_write(path) { |file| file.write(data); file.write("\n") }
    rescue JSON::GeneratorError, SystemCallError
      raise Backend::Error.new('save_failed', 'Berkas proyek tidak bisa disimpan.')
    end

    def publish(artifact, destination)
      raise Backend::Error.new('artifact_too_large', 'Keluaran ekspor melebihi 48 MiB.') if File.size(artifact) > LIMIT

      atomic_write(destination) { |file| File.open(artifact, 'rb') { |source| IO.copy_stream(source, file) } }
    rescue SystemCallError
      raise Backend::Error.new('save_failed', 'Ekspor gagal ditulis ke folder tujuan.')
    end

    def atomic_write(destination)
      directory = File.dirname(File.expand_path(destination))
      Tempfile.create(['.ecodraft-', '.tmp'], directory, binmode: true) do |file|
        yield file
        file.flush
        file.fsync
        path = file.path
        file.close
        File.rename(path, destination)
      end
      destination
    end

    def destination(name, format)
      unless FORMATS.include?(format)
        raise Backend::Error.new('invalid_format', 'Pilih PDF, DXF, SVG, atau PNG.')
      end

      directory = File.expand_path(File.join(ENV['LOCALAPPDATA'] || Dir.home, 'EcoDraft', 'Exports'))
      FileUtils.mkdir_p(directory)
      slug = name.to_s.gsub(/[^\p{L}\p{N}_-]+/, '-').gsub(/\A-+|-+\z/, '')[0, 72]
      slug = 'gambar' if slug.empty?
      File.join(directory, "ecodraft-#{slug}.#{format}")
    end
  end
end
