# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../core/metadata_manager'
require_relative '../core/transaction_guard'
require_relative 'boolean_engine'

module Bima
  module CadOps
    module Engines
      module SliceEngine
        AXES = %w[X Y Z].freeze unless const_defined?(:AXES, false)
        KEEP_MODES = %w[both negative positive].freeze unless const_defined?(:KEEP_MODES, false)

        module_function

        def compute_cut_coord(min_val, max_val, position_pct: 50.0)
          pct = [[Float(position_pct), 2.0].max, 98.0].min
          min_val.to_f + ((max_val.to_f - min_val.to_f) * (pct / 100.0))
        end

        def apply!(model, target_ctx, axis: 'X', position_pct: 50.0, keep_mode: 'both',
                   component_mode: 'reject', manage_operation: true)
          ax = axis.to_s.strip.upcase
          km = keep_mode.to_s.strip.downcase
          pct = Float(position_pct)
          raise ArgumentError, "Invalid slice axis: #{axis.inspect}." unless AXES.include?(ax)
          raise ArgumentError, "Invalid keep_mode: #{keep_mode.inspect}." unless KEEP_MODES.include?(km)
          raise ArgumentError, "#{target_ctx.name} is locked." if target_ctx.locked
          raise ArgumentError, "#{target_ctx.name} is currently open for editing." if target_ctx.in_edit_mode

          if target_ctx.shared_definition && component_mode.to_s == 'reject'
            raise ArgumentError, "Shared component (#{target_ctx.instance_count} copies): choose Unique or Shared."
          end

          target = target_ctx.entity
          made_unique = false
          created_ids = []
          created_names = []

          TransactionGuard.run(model, "#{NAME}: Slice (#{ax})", manage_operation: manage_operation) do
            MetadataManager.lock_raw_stock!(
              target,
              bounds_mm: target_ctx.world_bounds_mm,
              dominant_material: target_ctx.dominant_material
            )

            if (target_ctx.shared_definition && component_mode.to_s == 'unique') ||
               (target.is_a?(Sketchup::Group) && target_ctx.instance_count > 1)
              target.make_unique if target.respond_to?(:make_unique)
              made_unique = true
            end

            target_tr = target_ctx.world_transform
            dom_mat = BooleanEngine.find_material_by_name(model, target_ctx.dominant_material) || target.material
            parent_entities, parent_world_tr = BooleanEngine.resolve_parent_context(model, target, target_ctx)

            work_tr, work_inv = BooleanEngine.compute_sandbox_transforms(
              target, target_tr, target, target_tr, target_ctx, target_ctx
            )

            sandbox = model.entities.add_group
            sandbox.name = '__CadOps_Slice_Sandbox__' if sandbox.respond_to?(:name=)
            begin
              a_tr = work_tr * target_tr
              ref_grp = BooleanEngine.bake_into_group!(sandbox, target.definition, a_tr)
              BooleanEngine.heal_sandbox_solid!(ref_grp)
              bb = ref_grp.definition.bounds
              raise ArgumentError, 'Slice target has empty bounds.' if bb.respond_to?(:valid?) && !bb.valid?

              box_bounds = build_halfspace_bounds(bb, ax, pct)

              neg_grp = nil
              pos_grp = nil

              if km != 'positive'
                a1 = BooleanEngine.bake_into_group!(sandbox, target.definition, a_tr)
                BooleanEngine.heal_sandbox_solid!(a1)
                c1 = build_box_group!(sandbox, *box_bounds)
                if BooleanEngine.solid?(a1) && BooleanEngine.solid?(c1) && c1.respond_to?(:subtract)
                  neg_grp = c1.subtract(a1)
                else
                  neg_grp = BooleanEngine.mesh_boolean_in_sandbox(sandbox, 'subtract', a1, c1)
                end
              end

              if km != 'negative'
                a2 = BooleanEngine.bake_into_group!(sandbox, target.definition, a_tr)
                BooleanEngine.heal_sandbox_solid!(a2)
                c2 = build_box_group!(sandbox, *box_bounds)
                if BooleanEngine.solid?(a2) && BooleanEngine.solid?(c2) && a2.respond_to?(:intersect)
                  pos_grp = a2.intersect(c2)
                else
                  pos_grp = BooleanEngine.mesh_boolean_in_sandbox(sandbox, 'intersect', a2, c2)
                end
              end

              case km
              when 'both'
                raise ArgumentError, 'Slice produced an invalid piece.' unless BooleanEngine.has_faces?(neg_grp) && BooleanEngine.has_faces?(pos_grp)

                BooleanEngine.replace_target_geometry!(target, target_tr, work_inv, neg_grp, dom_mat)
                slice_name = "#{target_ctx.name}_Slice"
                new_grp = BooleanEngine.spawn_split_group!(
                  parent_entities, parent_world_tr, work_inv, pos_grp, slice_name, dom_mat, target_ctx
                )
                if new_grp&.valid?
                  created_ids << (new_grp.respond_to?(:persistent_id) ? new_grp.persistent_id.to_s : new_grp.entityID.to_s)
                  created_names << slice_name
                end
              when 'negative'
                raise ArgumentError, 'Negative slice half is empty.' unless BooleanEngine.has_faces?(neg_grp)

                BooleanEngine.replace_target_geometry!(target, target_tr, work_inv, neg_grp, dom_mat)
              when 'positive'
                raise ArgumentError, 'Positive slice half is empty.' unless BooleanEngine.has_faces?(pos_grp)

                BooleanEngine.replace_target_geometry!(target, target_tr, work_inv, pos_grp, dom_mat)
              end
            ensure
              sandbox.erase! if sandbox && sandbox.respond_to?(:valid?) && sandbox.valid?
            end

            MetadataManager.record_operation!(
              target,
              'slice',
              {
                'axis' => ax,
                'position_pct' => pct.round(1),
                'keep_mode' => km,
                'created_ids' => created_ids,
                'made_unique' => made_unique
              }
            )
          end

          {
            'ok' => true,
            'axis' => ax,
            'position_pct' => pct.round(1),
            'keep_mode' => km,
            'target_name' => target_ctx.name,
            'created_ids' => created_ids,
            'created_names' => created_names,
            'made_unique' => made_unique
          }
        end

        def build_halfspace_bounds(bb, axis, pct)
          span = [bb.width.to_f, bb.height.to_f, bb.depth.to_f].max
          margin = [span * 0.5, 2.0].max

          x0 = bb.min.x.to_f - margin
          x1 = bb.max.x.to_f + margin
          y0 = bb.min.y.to_f - margin
          y1 = bb.max.y.to_f + margin
          z0 = bb.min.z.to_f - margin
          z1 = bb.max.z.to_f + margin

          case axis
          when 'X'
            x0 = compute_cut_coord(bb.min.x.to_f, bb.max.x.to_f, position_pct: pct)
          when 'Y'
            y0 = compute_cut_coord(bb.min.y.to_f, bb.max.y.to_f, position_pct: pct)
          when 'Z'
            z0 = compute_cut_coord(bb.min.z.to_f, bb.max.z.to_f, position_pct: pct)
          end

          [x0, x1, y0, y1, z0, z1]
        end

        def build_box_group!(sandbox, x0, x1, y0, y1, z0, z1)
          grp = sandbox.entities.add_group
          ents = grp.definition.entities
          p0 = Geom::Point3d.new(x0, y0, z0)
          p1 = Geom::Point3d.new(x1, y0, z0)
          p2 = Geom::Point3d.new(x1, y1, z0)
          p3 = Geom::Point3d.new(x0, y1, z0)
          base = ents.add_face([p0, p1, p2, p3])
          if base
            base.reverse! if base.normal.z.positive?
            base.pushpull(-(z1 - z0))
          end
          grp
        end
      end
    end
  end
end
