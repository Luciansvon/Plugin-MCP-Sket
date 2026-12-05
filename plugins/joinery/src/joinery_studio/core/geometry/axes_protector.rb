# frozen_string_literal: true

require_relative '../math/matrix_decomposer'
require_relative '../registry/storage_manager'
require_relative '../validation/instancing_guard'

module Bima
  module JoineryStudio
    module Geometry
      module AxesProtector
        POSITION_TOLERANCE = 1e-6 unless const_defined?(:POSITION_TOLERANCE, false)
        Matrix = Math3D::MatrixDecomposer unless const_defined?(:Matrix, false)

        module_function

        def preflight(model:, pair:)
          scaled = analyze(pair)
          { scaled: !scaled.empty?, can_normalize: !scaled.empty? && eligible?(model, pair, scaled) }
        end

        def normalize(model:, pair:)
          unless model&.valid? && Sketchup.active_model == model && pair && pair.values.all?(&:valid?)
            raise ArgumentError, 'Pilih ulang dua part di model aktif.'
          end
          pair = pair.transform_values { |part| Tools::Occurrence.from_path(part.path.to_a) }
          scaled = analyze(pair)
          unless !scaled.empty? && eligible?(model, pair, scaled)
            raise ArgumentError, 'Normalisasi memerlukan part unik dan belum terikat sambungan tersimpan.'
          end

          raise ArgumentError, 'SketchUp tidak bisa membuka operasi normalisasi.' unless model.start_operation('Normalkan skala part', true)

          committed = false
          begin
            result = pair.to_h do |role, part|
              [role, scaled.key?(role) ? bake(part, scaled.fetch(role)) : part]
            end
            committed = model.commit_operation
            raise ArgumentError, 'SketchUp tidak bisa menyimpan normalisasi.' unless committed

            result
          ensure
            model.abort_operation unless committed
          end
        end

        def analyze(pair)
          return {} unless pair && pair.values.all?(&:valid?)

          pair.transform_values { |part| Matrix.analyze(part.transformation.to_a) }.select do |_, axes|
            axes.scale.any? { |factor| (factor - 1.0).abs > Matrix::SCALE_EPSILON }
          end
        end
        private_class_method :analyze

        def eligible?(model, pair, scaled)
          return false unless model&.valid? && Sketchup.active_model == model

          active = Array(model.active_path)
          targets = pair.values_at(*scaled.keys)
          return false unless targets.all? do |part|
            part.entity.model == model && !active.include?(part.entity) &&
              part.path.to_a.none?(&:locked?) && part.path.to_a.all? { |instance| InstancingGuard.count(instance.definition) <= 1 } &&
              part.entity.definition.entities.all? { |entity| entity.is_a?(Sketchup::Edge) || entity.is_a?(Sketchup::Face) }
          end

          saved_paths = StorageManager.list(model).flat_map do |record|
            record.fetch('participants', {}).values.filter_map { |participant| JointRecord.path_id(participant) }
          end
          targets.none? { |part| saved_paths.any? { |path| path == part.id || path.start_with?(part.id + '.') } }
        end
        private_class_method :eligible?

        def bake(part, analysis)
          instance = part.entity
          definition = instance.definition
          entities = definition.entities
          vertices = entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq
          before = vertices.map { |vertex| vertex.position.transform(part.transformation) }
          scale = Geom::Transformation.scaling(*analysis.scale)
          placement = instance.transformation * scale.inverse
          entities.transform_entities(scale, entities.to_a)
          instance.transformation = placement
          definition.invalidate_bounds
          normalized = Tools::Occurrence.from_path(part.path.to_a)
          axes = Matrix.analyze(normalized.transformation.to_a)
          unchanged = normalized.id == part.id && normalized.entity.definition == definition &&
                      axes.origin.zip(analysis.origin).all? { |after, original| (after - original).abs <= POSITION_TOLERANCE } &&
                      axes.scale.all? { |factor| (factor - 1.0).abs <= Matrix::SCALE_EPSILON } &&
                      vertices.zip(before).all? do |vertex, position|
                        vertex.valid? && vertex.position.transform(normalized.transformation).distance(position).to_f <= POSITION_TOLERANCE
                      end
          raise ArgumentError, 'Normalisasi dibatalkan karena posisi geometri berubah.' unless unchanged

          normalized
        end
        private_class_method :bake
      end
    end
  end
end
