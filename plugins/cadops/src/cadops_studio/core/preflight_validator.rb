# frozen_string_literal: true

require_relative '../config/constants'
require_relative 'metadata_manager'

module Bima
  module CadOps
    module PreflightValidator
      module_function

      def check(target_ctx, operation:, params: {}, component_mode: 'reject')
        raise ArgumentError, 'Konteks target tidak valid.' unless target_ctx

        op = operation.to_s.strip
        opts = normalize_hash(params)
        mode = component_mode.to_s.strip
        mode = 'reject' if mode.empty?
        unless VALID_COMPONENT_MODES.include?(mode)
          raise ArgumentError, "Kebijakan komponen tidak valid: #{mode.inspect}. Gunakan reject, unique, atau shared."
        end

        issues = []
        meta = MetadataManager.read_meta(target_ctx.entity)

        if target_ctx.locked
          issues << issue(
            level: 'critical',
            code: 'target_locked',
            message: "#{target_ctx.name} sedang terkunci.",
            suggestion: { 'action' => 'unlock_target', 'note' => 'Buka kunci objek di SketchUp sebelum mengubah geometri.' }
          )
        end

        if target_ctx.in_edit_mode && op != 'inspect'
          issues << issue(
            level: 'critical',
            code: 'editing_group',
            message: "#{target_ctx.name} sedang berada dalam mode edit aktif.",
            suggestion: { 'action' => 'exit_edit_mode', 'note' => 'Tutup mode edit grup/komponen terlebih dahulu.' }
          )
        end

        if target_ctx.non_uniform_scale
          issues << issue(
            level: 'warning',
            code: 'non_uniform_scale',
            message: 'Skala sumbu objek tidak seragam; ukuran pingul atau lengkungan bisa melenceng jika belum Reset Scale.',
            suggestion: { 'action' => 'reset_scale_recommended' }
          )
        end

        if target_ctx.shared_definition && mode == 'reject' && op != 'inspect'
          issues << issue(
            level: 'warning',
            code: 'shared_component_policy_required',
            message: "Komponen ini dipakai oleh #{target_ctx.instance_count} salinan kembar. Pilih apakah hanya mengubah salinan ini atau semua salinan.",
            suggestion: {
              'recommended_component_mode' => 'unique',
              'options' => %w[unique shared]
            }
          )
        end

        if meta['joinery_present'] && %w[bevel chamfer fillet taper bend twist ffd].include?(op)
          issues << issue(
            level: 'warning',
            code: 'joinery_metadata_present',
            message: 'Part ini memiliki catatan sambungan Joinery Studio. Pastikan pingul/tekukan tidak mengganggu bahu sambungan.',
            suggestion: { 'note' => 'Periksa ulang sambungan di Joinery Studio setelah modifikasi.' }
          )
        end

        max_safe_mm = compute_max_safe_bevel_mm(target_ctx)
        if %w[bevel chamfer fillet].include?(op)
          distance = Float(opts.fetch('distance_mm', 2.0), exception: false)
          if distance.nil? || !distance.finite? || distance <= 0.0
            issues << issue(
              level: 'critical',
              code: 'invalid_bevel_distance',
              message: 'Jarak atau radius pingul harus lebih besar dari 0 mm.',
              suggestion: { 'distance_mm' => [max_safe_mm, 2.0].min.round(2) }
            )
          elsif max_safe_mm > 0.0 && distance > max_safe_mm
            issues << issue(
              level: 'critical',
              code: 'bevel_exceeds_safe_limit',
              message: "Ukuran pingul #{distance.round(2)} mm melebihi batas aman lokal #{max_safe_mm} mm (45% dari ketebalan/rusuk terkecil).",
              suggestion: {
                'max_safe_mm' => max_safe_mm,
                'recommended_distance_mm' => max_safe_mm
              }
            )
          end
        elsif op == 'boolean' && !target_ctx.manifold
          issues << issue(
            level: 'warning',
            code: 'non_solid_target',
            message: 'Objek belum tertutup rapat (non-solid). Gunakan Pembersih Jaring 3D atau mode Pemotong Pintar Tahap 2.',
            suggestion: { 'recommended_action' => 'sanitize_mesh' }
          )
        end

        status = compute_overall_status(issues)
        {
          'ok' => true,
          'operation' => op,
          'status' => status,
          'can_proceed' => status != 'critical',
          'max_safe_bevel_mm' => max_safe_mm,
          'component_mode' => mode,
          'shared_definition' => target_ctx.shared_definition,
          'instance_count' => target_ctx.instance_count,
          'issues' => issues
        }
      end

      def compute_max_safe_bevel_mm(target_ctx)
        candidates = []
        candidates << (target_ctx.min_thickness_mm * 0.45) if target_ctx.min_thickness_mm.to_f > 0.0
        candidates << (target_ctx.min_edge_mm * 0.45) if target_ctx.min_edge_mm.to_f > 0.0
        return 0.0 if candidates.empty?

        candidates.min.round(2)
      end

      def compute_overall_status(issues)
        return 'critical' if issues.any? { |item| item['level'] == 'critical' }
        return 'warning' if issues.any? { |item| item['level'] == 'warning' }

        'ok'
      end

      def issue(level:, code:, message:, suggestion: nil)
        data = { 'level' => level, 'code' => code, 'message' => message }
        data['suggestion'] = suggestion if suggestion
        data
      end

      def normalize_hash(raw)
        return {} unless raw.is_a?(Hash)

        raw.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end
    end
  end
end
