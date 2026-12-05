# frozen_string_literal: true

require 'json'
require_relative 'joint_record'

module Bima
  module JoineryStudio
    module StorageManager
      REGISTRY = 'JoineryStudio_Registry' unless const_defined?(:REGISTRY, false)
      META = 'JoineryStudio_Meta' unless const_defined?(:META, false)
      GEOMETRY = 'JoineryStudio_Ent' unless const_defined?(:GEOMETRY, false)
      UUID = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/.freeze unless const_defined?(:UUID, false)

      module_function

      def read(model, uuid)
        raise ArgumentError, 'ID sambungan tidak valid.' unless uuid.is_a?(String) && UUID.match?(uuid)

        raw = model.get_attribute(REGISTRY, uuid)
        raise ArgumentError, 'Sambungan tidak ditemukan di model ini.' unless raw

        decode(raw, uuid)
      end

      def list(model)
        dictionary = model.attribute_dictionary(REGISTRY)
        return [] unless dictionary

        rows = []
        dictionary.each_pair do |uuid, raw|
          next unless uuid.is_a?(String) && UUID.match?(uuid)

          begin
            rows << decode(raw, uuid)
          rescue ArgumentError
            rows << { 'joint_uuid' => uuid, 'status' => 'unsupported' }
          end
        end
        rows
      end

      def write(model, record)
        uuid = record.fetch('joint_uuid')
        data = JSON.generate(record)
        decode(data, uuid)
        model.set_attribute(REGISTRY, uuid, data)
      end

      def update_part(instance, uuid, type, net_mm, gross_mm)
        current = instance.get_attribute(META, 'joints_summary', '{}')
        summary = JSON.parse(current)
        raise ArgumentError, 'Ringkasan sambungan part tidak valid.' unless summary.is_a?(Hash)

        summary[uuid] = type
        net = instance.get_attribute(META, 'net_shoulder_length_mm', net_mm)
        instance.set_attribute(META, 'joints_summary', JSON.generate(summary))
        instance.set_attribute(META, 'net_shoulder_length_mm', net)
        instance.set_attribute(META, 'gross_length_mm', gross_mm)
        { 'net_shoulder_length_mm' => net, 'gross_length_mm' => gross_mm }
      rescue JSON::ParserError, TypeError
        raise ArgumentError, 'Ringkasan sambungan part tidak valid.'
      end

      def decode(raw, uuid)
        record = JSON.parse(raw)
        valid = record.is_a?(Hash) && record['schema_version'] == JointRecord::VERSION &&
                record['joint_uuid'] == uuid && record['participants'].is_a?(Hash) &&
                %w[host guest].all? { |role| valid_participant?(record['participants'][role]) } &&
                tuple?(record['relative_transform_snapshot'], 16) && record['params'].is_a?(Hash) &&
                record['operations'].is_a?(Array) && !record['operations'].empty? &&
                record['operations'].all? { |operation| valid_operation?(operation) }
        raise ArgumentError, 'Versi atau isi catatan sambungan tidak didukung.' unless valid

        record
      rescue JSON::ParserError, TypeError
        raise ArgumentError, 'Catatan sambungan tidak dapat dibaca.'
      end

      def valid_participant?(value)
        return false unless value.is_a?(Hash)

        path = value['path_persistent_ids']
        bounds = value['stock_bounds_local']
        path.is_a?(Array) && !path.empty? && path.all? { |id| id.is_a?(Integer) && id.positive? } &&
          bounds.is_a?(Array) && bounds.size == 2 && bounds.all? { |point| tuple?(point, 3) }
      end

      def valid_operation?(value)
        return false unless value.is_a?(Hash)

        profile = value['profile']
        %w[add cut].include?(value['action']) && %w[host guest].include?(value['target']) &&
          tuple?(value['extrusion'], 3) && profile.is_a?(Array) && profile.size >= 3 &&
          profile.all? { |point| tuple?(point, 3) }
      end

      def tuple?(value, size)
        value.is_a?(Array) && value.size == size && value.all? { |number| number.is_a?(Numeric) && number.finite? }
      end
    end
  end
end
