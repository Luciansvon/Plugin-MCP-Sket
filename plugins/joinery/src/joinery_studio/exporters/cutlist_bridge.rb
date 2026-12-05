# frozen_string_literal: true

require_relative '../core/registry/storage_manager'

module Bima
  module JoineryStudio
    module CutlistBridge
      module_function

      def describe(part:)
        dictionary = StorageManager::META
        net = part.get_attribute(dictionary, 'net_shoulder_length_mm')
        gross = part.get_attribute(dictionary, 'gross_length_mm')
        return unless [net, gross].all? { |value| value.is_a?(Numeric) && value.finite? && value.positive? }

        summary = JSON.parse(part.get_attribute(dictionary, 'joints_summary', '{}'))
        return unless summary.is_a?(Hash) && summary.all? { |id, type| id.is_a?(String) && type.is_a?(String) }

        { 'net_shoulder_length_mm' => net, 'gross_length_mm' => gross, 'joints_summary' => summary }
      rescue JSON::ParserError, TypeError
        nil
      end
    end
  end
end
