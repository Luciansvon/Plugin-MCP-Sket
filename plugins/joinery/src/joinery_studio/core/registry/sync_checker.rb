# frozen_string_literal: true

require_relative 'joint_record'
require_relative '../../tools/occurrence'
require_relative '../math/vector3'
require_relative '../../config/constants'

module Bima
  module JoineryStudio
    module SyncChecker
      POSITION_MM = 0.05 unless const_defined?(:POSITION_MM, false)
      ANGLE_DEGREES = 0.1 unless const_defined?(:ANGLE_DEGREES, false)

      module_function

      def pair(model, record)
        record.fetch('participants').each_with_object({}) do |(role, participant), result|
          path = model.instance_path_from_pid_path(JointRecord.path_id(participant))
          raise ArgumentError, 'Part dari sambungan ini sudah hilang atau dipindahkan ke grup lain.' unless path

          result[role.to_sym] = Tools::Occurrence.from_path(path.to_a)
        end
      end

      def status(model:, record:)
        return 'unsupported' if record['status'] == 'unsupported'

        occurrences = pair(model, record)
        changed?(record.fetch('relative_transform_snapshot'), JointRecord.relative(occurrences).to_a) ? 'stale' : 'synced'
      rescue ArgumentError, TypeError
        'missing'
      end

      def changed?(previous, current)
        math = Math3D::Vector3
        translation = math.subtract(previous[12, 3], current[12, 3])
        return true if math.length(translation) * MM_PER_INCH > POSITION_MM

        3.times.any? do |index|
          old_axis = previous[index * 4, 3]
          new_axis = current[index * 4, 3]
          old_length = math.length(old_axis)
          new_length = math.length(new_axis)
          next true if old_length <= 1e-10 || new_length <= 1e-10 || (old_length - new_length).abs > 1e-4

          cosine = math.dot(old_axis, new_axis) / (old_length * new_length)
          Math.acos(cosine.clamp(-1.0, 1.0)) * 180.0 / Math::PI > ANGLE_DEGREES
        end
      end
    end
  end
end
