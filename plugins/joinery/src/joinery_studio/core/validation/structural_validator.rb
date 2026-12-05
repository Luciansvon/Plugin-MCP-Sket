# frozen_string_literal: true

require_relative '../../config/constants'
require_relative '../geometry/prism'

module Bima
  module JoineryStudio
    module StructuralValidator
      module_function

      def check(spec:, existing: [], profile: 'solid_wood')
        findings = []
        structure = spec.fetch(:structure, {})
        ratio = structure[:tenon_ratio]
        if ratio && !ratio.between?(0.25, 0.50)
          findings << finding('warning', 'tenon_ratio', 'Tebal lidah di luar 25–50% tebal rel.', ratio: ratio)
        end

        cheek_minimum = %w[hardwood plywood].include?(profile.to_s) ? 5.0 : 8.0
        cheek = structure[:cheek_mm]
        if cheek && cheek < cheek_minimum - 1e-7
          findings << finding('critical', 'mortise_cheek', "Sisa pipi mortise kurang dari #{cheek_minimum.to_i} mm.", value_mm: cheek)
        end

        end_margin = structure[:grain_end_mm]
        if end_margin && end_margin < 15.0 - 1e-7 && spec[:variant] != 'haunched'
          findings << finding('warning', 'grain_end', 'Jarak lubang ke ujung serat kurang dari 15 mm.', value_mm: end_margin)
        end

        back = structure[:blind_back_mm]
        if back && back < 6.0 - 1e-7
          findings << finding('critical', 'blind_back', 'Sisa punggung mortise kurang dari 6 mm.', value_mm: back)
        end

        if structure[:rail_span_mm].to_f > 120.0 && !%w[twin haunched].include?(spec[:variant])
          findings << finding('warning', 'wide_rail', 'Pertimbangkan Twin atau Haunched untuk rel di atas 120 mm.')
        end

        current = host_cuts(spec)
        existing.each do |record|
          previous = host_cuts(record)
          next unless current.any? { |cut| previous.any? { |earlier| intersects?(cut, earlier) } }

          findings << finding('critical', 'mortise_collision', 'Potongan host bertabrakan dengan sambungan tersimpan.',
                              joint_uuid: record[:uuid] || record['uuid'])
        end

        findings
      end

      def host_cuts(spec)
        (spec[:operations] || spec['operations'] || []).filter_map do |operation|
          entry = operation.key?(:target) ? operation : Prism.deserialize(operation)
          entry if entry[:target] == :host && entry[:action] == :cut
        end
      end

      def intersects?(first, second)
        Prism.overlap?(first, second)
      end

      def finding(severity, code, text, **measurements)
        { severity: severity, code: code, text: text }.merge(measurements)
      end
    end
  end
end
