# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'

module Bima
  module CadOps
    module Engines
      module MirrorEngine
        AXES = %w[X Y Z].freeze unless const_defined?(:AXES, false)

        module_function

        def reflection_transform(center, axis)
          ax = axis.to_s.strip.upcase
          raise ArgumentError, "Invalid mirror axis: #{axis.inspect}. Use X, Y, or Z." unless AXES.include?(ax)

          sx = ax == 'X' ? -1.0 : 1.0
          sy = ax == 'Y' ? -1.0 : 1.0
          sz = ax == 'Z' ? -1.0 : 1.0

          if Geom::Transformation.respond_to?(:scaling)
            begin
              return Geom::Transformation.scaling(center, sx, sy, sz)
            rescue ArgumentError
              # Fallback for stub scaling(origin, factor)
            end
          end

          cx, cy, cz = center.to_a
          Geom::Transformation.new([
            sx, 0.0, 0.0, 0.0,
            0.0, sy, 0.0, 0.0,
            0.0, 0.0, sz, 0.0,
            cx * (1.0 - sx), cy * (1.0 - sy), cz * (1.0 - sz), 1.0
          ])
        end

        def apply!(model, target_ctx, axis: 'X', keep_original: true, manage_operation: true)
          ax = axis.to_s.strip.upcase
          raise ArgumentError, "Invalid mirror axis: #{axis.inspect}. Use X, Y, or Z." unless AXES.include?(ax)
          raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
          raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

          entity = target_ctx.entity
          parent_entities = entity.respond_to?(:parent) && entity.parent.respond_to?(:entities) ? entity.parent.entities : model.entities
          bounds = entity.respond_to?(:bounds) ? entity.bounds : entity.definition.bounds
          center = bounds.respond_to?(:center) ? bounds.center : Geom::Point3d.new(0, 0, 0)
          pivot = if keep_original && bounds.respond_to?(:max)
                    cx, cy, cz = center.to_a
                    mx, my, mz = bounds.max.to_a
                    case ax
                    when 'X' then Geom::Point3d.new(mx, cy, cz)
                    when 'Y' then Geom::Point3d.new(cx, my, cz)
                    else Geom::Point3d.new(cx, cy, mz)
                    end
                  else
                    center
                  end
          mirror_tr = reflection_transform(pivot, ax)
          created = nil

          TransactionGuard.run(model, "#{NAME}: Mirror #{ax}", manage_operation: manage_operation) do
            if keep_original
              new_tr = mirror_tr * entity.transformation
              if entity.is_a?(Sketchup::Group) && entity.respond_to?(:copy)
                created = entity.copy
                created.transformation = new_tr if created
              else
                created = parent_entities.add_instance(entity.definition, new_tr)
              end
              if created && created.respond_to?(:name=) && !target_ctx.name.empty?
                created.name = "#{target_ctx.name}_Mirror_#{ax}"
              end
              MetadataManager.record_operation!(created, 'mirror', { 'axis' => ax, 'copy' => true }) if created
            else
              entity.transformation = mirror_tr * entity.transformation
              MetadataManager.record_operation!(entity, 'mirror', { 'axis' => ax, 'copy' => false })
            end
          end

          created_id = if created && created.respond_to?(:persistent_id) && created.persistent_id
                         created.persistent_id.to_s
                       elsif created
                         created.entityID.to_s
                       end

          {
            'ok' => true,
            'axis' => ax,
            'keep_original' => !!keep_original,
            'target_name' => target_ctx.name,
            'created_name' => created&.respond_to?(:name) ? created.name : nil,
            'created_id' => created_id
          }
        end
      end
    end
  end
end
