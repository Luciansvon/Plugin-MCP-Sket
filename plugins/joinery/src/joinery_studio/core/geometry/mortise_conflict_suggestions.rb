# frozen_string_literal: true

module Bima
  module JoineryStudio
    module MortiseConflictSuggestions
      module_function

      def build(spec:, requested_params:, solve:, conflicts:)
        return [] unless spec.fetch(:kind) == 'mortise_tenon' && %w[blind offset].include?(spec.fetch(:variant))

        [mitred(spec, requested_params, solve, conflicts), shorten(spec, solve, conflicts)].compact
      end

      def mitred(spec, requested_params, solve, conflicts)
        params = spec.fetch(:params).dup
        # The mitred profile can keep an explicit zero but has no square-tip chamfer.
        params.delete('chamfer_mm') unless requested_params.keys.any? { |key| key.to_s == 'chamfer_mm' }
        candidates = %w[back front].filter_map do |side|
          candidate = validated(solve, 'mitred', params.merge('mitre_side' => side))
          candidate if candidate && conflicts.joint_uuids(candidate).empty?
        end
        suggestion('mitred', 'Pakai mitre 45°', candidates.first) unless candidates.empty?
      end

      def shorten(spec, solve, conflicts)
        params = spec.fetch(:params)
        minimum = params.fetch('chamfer_mm', 0.0).floor + 1
        maximum = params.fetch('depth_mm').ceil - 1
        return if maximum < minimum

        candidates = {}
        candidate_at = ->(depth) do
          candidates.fetch(depth) do
            candidates[depth] = validated(solve, spec.fetch(:variant), params.merge('depth_mm' => depth))
          end
        end
        # At a fixed profile, each deeper blind host cavity contains all shallower cuts.
        first_blocked = (minimum..maximum).bsearch do |depth|
          candidate = candidate_at.call(depth)
          candidate.nil? || !conflicts.joint_uuids(candidate, target: :host).empty?
        end
        depth = first_blocked ? first_blocked - 1 : maximum
        return if depth < minimum

        candidate = candidate_at.call(depth)
        return unless candidate && conflicts.joint_uuids(candidate).empty?

        suggestion('shorten', "Pendekkan kedalaman ke #{depth} mm", candidate)
      end

      def validated(solve, variant, params)
        candidate = solve.call(variant, params)
        return if candidate.fetch(:warnings).any? { |warning| warning.fetch(:severity) == 'critical' }

        candidate
      rescue ArgumentError
        nil
      end

      def suggestion(id, label, candidate)
        { id: id, label: label, kind: candidate.fetch(:kind), variant: candidate.fetch(:variant), params: candidate.fetch(:params) }
      end
    end
  end
end
