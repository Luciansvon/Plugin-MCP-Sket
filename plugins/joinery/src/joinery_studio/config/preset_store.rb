# frozen_string_literal: true

require 'json'
require 'securerandom'
require_relative '../joints/catalog'

module Bima
  module JoineryStudio
    module PresetStore
      KEY = 'Joinery Studio' unless const_defined?(:KEY, false)
      MAX_PRESETS = 50 unless const_defined?(:MAX_PRESETS, false)
      MAX_BYTES = 256_000 unless const_defined?(:MAX_BYTES, false)

      module_function

      def list
        parse(Sketchup.read_default(KEY, 'workshop_presets', '[]'))
      end

      def fetch(id)
        list.find { |preset| preset.fetch('id') == id } || raise(ArgumentError, 'Preset tidak ditemukan.')
      end

      def save(name, values)
        label = name.to_s.strip
        raise ArgumentError, 'Isi nama preset 1 sampai 60 karakter.' unless label.length.between?(1, 60)

        candidate = values.merge('id' => SecureRandom.uuid, 'label' => label)
        merged = merge(list, [candidate])
        persist(merged)
      end

      def import(path)
        raise ArgumentError, 'Berkas preset terlalu besar.' if File.size(path) > MAX_BYTES

        presets = merge(list, parse(File.read(path, encoding: 'UTF-8')))
        persist(presets)
      end

      def export(path)
        File.write(path, JSON.pretty_generate(list) + "\n", encoding: 'UTF-8')
      end

      def merge(existing, incoming)
        indexed = existing.to_h { |preset| [preset.fetch('label').downcase, preset] }
        incoming.each do |preset|
          key = preset.fetch('label').downcase
          normalized = preset.merge('id' => indexed[key]&.fetch('id') || SecureRandom.uuid)
          indexed[key] = normalized
        end
        indexed.values
      end

      def persist(presets)
        data = JSON.generate(presets)
        parse(data)
        unless Sketchup.write_default(KEY, 'workshop_presets', data)
          raise ArgumentError, 'SketchUp tidak dapat menyimpan preset.'
        end
      end

      def parse(data)
        raise ArgumentError, 'Berkas preset terlalu besar.' if data.bytesize > MAX_BYTES

        presets = JSON.parse(data)
        valid = presets.is_a?(Array) && presets.length <= MAX_PRESETS && presets.all? do |preset|
          next false unless preset.is_a?(Hash) && preset['id'].is_a?(String) &&
                            preset['label'].is_a?(String) && preset['label'].length.between?(1, 60) &&
                            Joints::Catalog.types.fetch(preset['kind'], []).include?(preset['variant'])

          params = preset['params']
          params.is_a?(Hash) && params.keys.size <= 30 && params.values.all? do |value|
            (value.is_a?(Numeric) && value.finite?) || (value.is_a?(String) && value.size <= 60)
          end
        end
        raise ArgumentError, 'Format atau jenis sambungan dalam preset tidak didukung.' unless valid

        presets
      rescue JSON::ParserError
        raise ArgumentError, 'Berkas preset bukan JSON yang valid.'
      end
    end
  end
end
