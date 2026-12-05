# frozen_string_literal: true

require_relative 'prism'
require_relative '../registry/storage_manager'

module Bima
  module JoineryStudio
    class StoredCutConflicts
      MESSAGE = 'Potongan bertabrakan dengan sambungan yang sudah ada. Kurangi kedalaman atau ubah posisi.'

      def initialize(model:, pair:, exclude: nil)
        @pair = pair
        @cuts = {}
        roles_by_path = pair.to_h { |role, occurrence| [occurrence.id, role] }
        StorageManager.list(model).each do |record|
          uuid = record.fetch('joint_uuid')
          next if uuid == exclude || record['status'] == 'unsupported'

          participants = record.fetch('participants')
          record.fetch('operations').each do |operation|
            next unless operation.fetch('action') == 'cut'

            saved_role = operation.fetch('target')
            role = roles_by_path[JointRecord.path_id(participants.fetch(saved_role))]
            next unless role

            (@cuts[role] ||= []) << [uuid, Prism.deserialize(operation)]
          end
        end
      end

      def joint_uuids(spec, target: nil)
        return [] if target ? !@cuts.key?(target) : @cuts.empty?

        spec.fetch(:operations).flat_map do |operation|
          role = operation.fetch(:target)
          next [] if operation.fetch(:action) != :cut || !@cuts.key?(role) || (target && role != target)

          candidate = Prism.transform(operation, @pair.fetch(role).transformation.inverse)
          @cuts.fetch(role).filter_map do |uuid, previous|
            uuid if Prism.overlap?(candidate, previous)
          end
        end.uniq.sort
      end
    end
  end
end
