# frozen_string_literal: true

require 'json'
require_relative 'calculator'

module BimaFurnitureBom
  module Profile
    DICTIONARY = 'bima_bom'
    KEY = 'profile_v1'
    module_function

    def load(model)
      encoded = stored(model)
      data = encoded.nil? ? {} : JSON.parse(encoded)
      normalize(data)
    rescue JSON::ParserError, TypeError
      raise ArgumentError, 'Setelan BOM pada model tidak bisa dibaca.'
    end

    def stored(model)
      model.get_attribute(DICTIONARY, KEY)
    end

    def normalize(data)
      raise ArgumentError, 'Setelan model tidak valid.' unless data.is_a?(Hash)

      parts = data.fetch('overrides', {})
      raise ArgumentError, 'Setelan part tidak valid.' unless parts.is_a?(Hash)

      overrides = parts.each_with_object({}) do |(id, values), output|
        next unless id.match?(/\A\d+(?:\.\d+)*\z/)

        output[id] = Calculator.normalize_override(values)
      end
      { 'settings' => Calculator.normalize_settings(data.fetch('settings', {})), 'overrides' => overrides }
    end

    def save(model, data, manage_operation: true)
      encoded = JSON.generate(normalize(data))
      if manage_operation
        started = model.start_operation('BOM Workshop: Simpan Setelan', true)
        raise ArgumentError, 'SketchUp belum bisa menyimpan setelan model.' unless started
      end

      model.set_attribute(DICTIONARY, KEY, encoded)
      return true unless manage_operation

      committed = model.commit_operation
      raise ArgumentError, 'SketchUp gagal menyimpan setelan model.' unless committed
      true
    ensure
      model.abort_operation if manage_operation && started && !committed
    end
  end
end
