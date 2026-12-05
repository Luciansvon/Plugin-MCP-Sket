# frozen_string_literal: true

require 'json'
require_relative '../config/constants'

module Bima
  module CadOps
    module MetadataManager
      module_function

      def read_meta(entity)
        return {} unless entity && entity.valid?

        bounds = parse_json_array(read_attr(entity, META_DICT, 'raw_stock_bounds_mm'))
        history = parse_json_array(read_attr(entity, META_DICT, 'operations_history'))
        {
          'raw_stock_locked' => !!read_attr(entity, META_DICT, 'raw_stock_locked', false),
          'raw_stock_bounds_mm' => bounds,
          'dominant_material' => read_attr(entity, META_DICT, 'dominant_material'),
          'locked_at' => read_attr(entity, META_DICT, 'locked_at'),
          'operations_count' => history.length,
          'last_operation' => history.last,
          'bom_present' => dictionary_present?(entity, BOM_DICT),
          'joinery_present' => joinery_present?(entity),
          'namer_present' => dictionary_present?(entity, NAMER_DICT)
        }
      end

      def lock_raw_stock!(entity, bounds_mm:, dominant_material: nil, force: false)
        raise ArgumentError, 'Target tidak valid untuk dikunci.' unless entity && entity.valid?

        already_locked = !!read_attr(entity, META_DICT, 'raw_stock_locked', false)
        existing_bounds = parse_json_array(read_attr(entity, META_DICT, 'raw_stock_bounds_mm'))

        if already_locked && !existing_bounds.empty? && !force
          if dominant_material && read_attr(entity, META_DICT, 'dominant_material').to_s.empty?
            entity.set_attribute(META_DICT, 'dominant_material', dominant_material.to_s)
          end
          return read_meta(entity).merge('already_locked' => true)
        end

        normalized = Array(bounds_mm).first(3).map { |v| Float(v).round(3) }
        unless normalized.length == 3 && normalized.all? { |v| v.finite? && v >= 0.0 }
          raise ArgumentError, 'Dimensi bahan baku harus berupa 3 angka valid dalam mm.'
        end

        entity.set_attribute(META_DICT, 'raw_stock_bounds_mm', JSON.generate(normalized))
        entity.set_attribute(META_DICT, 'raw_stock_locked', true)
        entity.set_attribute(META_DICT, 'locked_at', Time.now.utc.strftime('%Y-%m-%dT%H:%M:%SZ'))
        if dominant_material && !dominant_material.to_s.strip.empty?
          entity.set_attribute(META_DICT, 'dominant_material', dominant_material.to_s.strip)
        end

        read_meta(entity).merge('already_locked' => false)
      end

      def record_operation!(entity, op_name, params = {})
        return unless entity && entity.valid?

        history = parse_json_array(read_attr(entity, META_DICT, 'operations_history'))
        entry = {
          'op' => op_name.to_s,
          'at' => Time.now.utc.strftime('%Y-%m-%dT%H:%M:%SZ'),
          'params' => sanitize_params(params)
        }
        history << entry
        history = history.last(MAX_HISTORY_ENTRIES)
        entity.set_attribute(META_DICT, 'operations_history', JSON.generate(history))
        entry
      end

      def dictionary_present?(entity, dict_name)
        return true if entity.respond_to?(:attribute_dictionary) && entity.attribute_dictionary(dict_name)

        defn = entity.respond_to?(:definition) ? entity.definition : nil
        !!(defn && defn.respond_to?(:attribute_dictionary) && defn.attribute_dictionary(dict_name))
      end

      def joinery_present?(entity)
        return true if dictionary_present?(entity, JOINERY_DICT)

        summary = read_attr(entity, JOINERY_DICT, 'joints_summary')
        !summary.to_s.strip.empty? && summary.to_s.strip != '{}'
      end

      def read_attr(entity, dict_name, key, default = nil)
        val = entity.get_attribute(dict_name, key)
        return val unless val.nil?

        defn = entity.respond_to?(:definition) ? entity.definition : nil
        if defn && defn.respond_to?(:get_attribute)
          def_val = defn.get_attribute(dict_name, key)
          return def_val unless def_val.nil?
        end

        default
      end

      def parse_json_array(raw)
        return [] if raw.nil? || raw.to_s.strip.empty?

        parsed = JSON.parse(raw.to_s)
        parsed.is_a?(Array) ? parsed : []
      rescue JSON::ParserError
        []
      end

      def sanitize_params(params)
        return {} unless params.is_a?(Hash)

        params.each_with_object({}) do |(k, v), acc|
          acc[k.to_s] = v.is_a?(Numeric) || v.is_a?(TrueClass) || v.is_a?(FalseClass) ? v : v.to_s
        end
      end
    end
  end
end
