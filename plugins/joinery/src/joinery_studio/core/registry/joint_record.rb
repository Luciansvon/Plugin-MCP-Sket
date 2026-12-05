# frozen_string_literal: true

require 'securerandom'

module Bima
  module JoineryStudio
    module JointRecord
      VERSION = 2 unless const_defined?(:VERSION, false)

      module_function

      def build(pair:, spec:, stock:, operations:, uuid: SecureRandom.uuid)
        {
          'schema_version' => VERSION,
          'joint_uuid' => uuid,
          'joint_type' => spec.fetch(:kind),
          'subtype' => spec.fetch(:variant),
          'status' => 'synced',
          'participants' => pair.transform_keys(&:to_s).transform_values { |occurrence| participant(occurrence, stock) },
          'relative_transform_snapshot' => relative(pair).to_a.map(&:to_f),
          'params' => spec.fetch(:params),
          'operations' => operations
        }
      end

      def participant(occurrence, stock)
        {
          'instance_persistent_id' => occurrence.entity.persistent_id,
          'path_persistent_ids' => occurrence.id.split('.').map(&:to_i),
          'definition_guid' => occurrence.entity.definition.guid,
          'label' => occurrence.label,
          'stock_bounds_local' => stock.fetch(occurrence.id)
        }
      end

      def relative(pair)
        pair.fetch(:host).transformation.inverse * pair.fetch(:guest).transformation
      end

      def path_id(participant)
        participant.fetch('path_persistent_ids').join('.')
      end
    end
  end
end
