# frozen_string_literal: true

require_relative '../config/constants'

module Bima
  module CadOps
    module TransactionGuard
      module_function

      # Wraps model mutations in a single Undo transaction when manage_operation is true.
      # When called from Plugin-MCP-Sket Hub (auto_undo: true), pass manage_operation: false.
      def run(model, label, manage_operation: true)
        raise ArgumentError, 'Model SketchUp tidak tersedia.' unless model && model.valid?

        unless manage_operation
          return yield
        end

        unless model.start_operation(label.to_s, true)
          raise 'SketchUp gagal memulai transaksi Undo.'
        end

        committed = false
        begin
          result = yield
          committed = model.commit_operation
          raise 'SketchUp gagal menyimpan transaksi Undo.' unless committed

          result
        ensure
          if !committed && model.valid?
            begin
              model.abort_operation
            rescue StandardError
              nil
            end
          end
        end
      end

      # Executes micro-scale geometry operations inside an isolated scaled temporary group.
      # Guarantees cleanup via ensure so original geometry and sibling component instances are never damaged.
      def with_scaled_sandbox(model, definition, scale: AUTO_SCALE_FACTOR)
        raise ArgumentError, 'Model tidak valid untuk sandbox.' unless model && model.valid?
        raise ArgumentError, 'Definisi tidak valid untuk sandbox.' unless definition && definition.respond_to?(:entities)

        factor = Float(scale)
        raise ArgumentError, 'Faktor skala harus lebih dari nol.' unless factor.finite? && factor > 0.0

        sandbox = model.entities.add_group
        sandbox.name = '__CadOps_Sandbox__' if sandbox.respond_to?(:name=)
        instance = sandbox.entities.add_instance(definition, Geom::Transformation.new)
        instance.explode if instance.respond_to?(:explode)

        if (factor - 1.0).abs > LINEAR_EPSILON
          up_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), factor)
          sandbox.entities.transform_entities(up_tr, sandbox.entities.to_a)
        end

        result = yield(sandbox.entities, factor)

        if (factor - 1.0).abs > LINEAR_EPSILON && sandbox.valid?
          down_tr = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), 1.0 / factor)
          sandbox.entities.transform_entities(down_tr, sandbox.entities.to_a)
        end

        result
      ensure
        if sandbox && sandbox.respond_to?(:valid?) && sandbox.valid?
          sandbox.erase! if sandbox.respond_to?(:erase!)
        end
      end
    end
  end
end
