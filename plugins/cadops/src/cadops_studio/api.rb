# frozen_string_literal: true

require_relative 'config/constants'
require_relative 'core/instance_resolver'
require_relative 'core/metadata_manager'
require_relative 'core/transaction_guard'
require_relative 'core/geometry_writer'
require_relative 'core/semantic_selector'
require_relative 'core/preflight_validator'
require_relative 'core/mesh_sanitizer'
require_relative 'core/boolean_kernel'
require_relative 'engines/bevel_profiles'
require_relative 'engines/bevel_engine'
require_relative 'engines/deform_engine'
require_relative 'engines/boolean_engine'
require_relative 'engines/mirror_engine'
require_relative 'engines/slice_engine'
require_relative 'engines/shell_engine'
require_relative 'engines/thicken_engine'
require_relative 'engines/loft_engine'

module Bima
  module CadOps
    module API
      module_function

      def capabilities
        CadOps.capabilities.merge(
          'ok' => true,
          'rust_kernel' => Core::BooleanKernel.capabilities
        )
      end

      def inspect_target(model, target_path: nil, target_name: nil)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        mesh = MeshSanitizer.public_report(MeshSanitizer.inspect_mesh(ctx.entity.definition))
        meta = MetadataManager.read_meta(ctx.entity)
        max_safe = PreflightValidator.compute_max_safe_bevel_mm(ctx)

        {
          'ok' => true,
          'target' => {
            'name' => ctx.name,
            'definition_name' => ctx.definition_name,
            'kind' => ctx.kind,
            'persistent_id_path' => ctx.persistent_id_path,
            'local_bounds_mm' => ctx.local_bounds_mm,
            'world_bounds_mm' => ctx.world_bounds_mm,
            'min_thickness_mm' => ctx.min_thickness_mm,
            'min_edge_mm' => ctx.min_edge_mm,
            'max_safe_bevel_mm' => max_safe,
            'locked' => ctx.locked,
            'in_edit_mode' => ctx.in_edit_mode,
            'shared_definition' => ctx.shared_definition,
            'instance_count' => ctx.instance_count,
            'manifold' => ctx.manifold,
            'non_uniform_scale' => ctx.non_uniform_scale,
            'dominant_material' => ctx.dominant_material
          },
          'mesh' => mesh,
          'metadata' => meta
        }
      end

      def select_topology(model, predicate:, target_path: nil, target_name: nil, options: {})
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        result = SemanticSelector.query(ctx.entity.definition, predicate: predicate, options: options)

        {
          'ok' => true,
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path,
          'kind' => result['kind'],
          'predicate' => result['predicate'],
          'count' => result['count'],
          'summary' => result['summary']
        }
      end

      def preflight_check(model, operation:, params: {}, component_mode: 'reject', target_path: nil, target_name: nil)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        result = PreflightValidator.check(
          ctx,
          operation: operation,
          params: params,
          component_mode: component_mode
        )
        result.merge(
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path
        )
      end

      def lock_raw_stock(model, target_path: nil, target_name: nil, force: false, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        raise ArgumentError, "#{ctx.name} is locked." if ctx.locked

        meta = nil
        TransactionGuard.run(model, "#{NAME}: Lock BOM", manage_operation: manage_operation) do
          meta = MetadataManager.lock_raw_stock!(
            ctx.entity,
            bounds_mm: ctx.world_bounds_mm,
            dominant_material: ctx.dominant_material,
            force: !!force
          )
        end

        {
          'ok' => true,
          'target_name' => ctx.name,
          'persistent_id_path' => ctx.persistent_id_path,
          'metadata' => meta
        }
      end

      def sanitize_mesh(model, target_path: nil, target_name: nil, component_mode: 'reject',
                        remove_coplanar: true, lock_raw_stock: true, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        MeshSanitizer.sanitize!(
          model,
          ctx,
          'component_mode' => component_mode,
          'remove_coplanar' => remove_coplanar,
          'lock_raw_stock' => lock_raw_stock,
          'manage_operation' => manage_operation
        )
      end

      def apply_bevel(model, profile_id: 'fillet', width_mm: 2.0, height_mm: nil, segments: 6,
                      flip: false, invert: false, soften: true, corner_mode: 'round',
                      predicate: 'top_perimeter', target_path: nil, target_name: nil,
                      component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        pred = predicate.to_s.strip
        pred = 'top_perimeter' if pred.empty?
        edges = SemanticSelector.select_edges(ctx.entity.definition, pred)
        edges = Engines::BevelEngine.sharp_edges_in_entities(ctx.entity.definition.entities) if edges.empty? && pred == 'hard_edges'

        w_mm = Float(width_mm)
        h_mm = height_mm.nil? ? w_mm : Float(height_mm)
        raise ArgumentError, 'Width and Height must be greater than 0 mm.' unless w_mm.positive? && h_mm.positive?

        params = {
          profile_id: profile_id.to_s,
          offset_w: w_mm / MM_PER_INCH,
          offset_h: h_mm / MM_PER_INCH,
          link_offsets: height_mm.nil? || (w_mm - h_mm).abs < 1e-6,
          segments: segments.to_i,
          flip: !!flip,
          invert: !!invert,
          soften: !!soften,
          corner_mode: corner_mode.to_s
        }

        res = Engines::BevelEngine.apply!(
          model,
          ctx.entity.definition.entities,
          edges,
          params,
          target_instance: ctx.entity,
          component_mode: component_mode,
          manage_operation: manage_operation,
          bounds_mm: ctx.world_bounds_mm,
          dominant_material: ctx.dominant_material
        )
        res.merge('target_name' => ctx.name, 'persistent_id_path' => ctx.persistent_id_path)
      end

      def apply_deform(model, mode: 'taper', axis: 'Z', amount: 8.0, stretch_mm: 0.0, segments: 12,
                       target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::DeformEngine.apply!(
          model,
          ctx,
          mode: mode,
          axis: axis,
          amount: amount,
          stretch_mm: stretch_mm,
          segments: segments,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_boolean(model, operation: 'subtract', keep_cutter: true,
                        target_path: nil, target_name: nil,
                        cutter_path: nil, cutter_name: nil,
                        component_mode: 'reject', manage_operation: true)
        if target_path.nil? && target_name.nil? && cutter_path.nil? && cutter_name.nil?
          containers = Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
          raise ArgumentError, 'Select 2 objects (Target then Cutter) to run Boolean.' unless containers.length >= 2

          active = model.respond_to?(:active_path) ? Array(model.active_path).select(&:valid?) : []
          target_ctx = InstanceResolver.build_context(model, active + [containers[0]])
          cutter_ctx = InstanceResolver.build_context(model, active + [containers[1]])
        else
          target_ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
          cutter_ctx = InstanceResolver.resolve(model, target_path: cutter_path, target_name: cutter_name)
        end

        Engines::BooleanEngine.apply!(
          model,
          target_ctx,
          cutter_ctx,
          operation: operation,
          keep_cutter: keep_cutter,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_mirror(model, axis: 'X', keep_original: true, target_path: nil, target_name: nil, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::MirrorEngine.apply!(
          model,
          ctx,
          axis: axis,
          keep_original: keep_original,
          manage_operation: manage_operation
        )
      end

      def close_holes(model, target_path: nil, target_name: nil, component_mode: 'reject',
                      lock_raw_stock: true, manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        MeshSanitizer.close_holes!(
          model,
          ctx,
          'component_mode' => component_mode,
          'lock_raw_stock' => lock_raw_stock,
          'manage_operation' => manage_operation
        )
      end

      def apply_slice(model, axis: 'X', position_pct: 50.0, keep_mode: 'both',
                      target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::SliceEngine.apply!(
          model,
          ctx,
          axis: axis,
          position_pct: position_pct,
          keep_mode: keep_mode,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_shell(model, thickness_mm: 5.0, open_face: 'top',
                      target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::ShellEngine.apply!(
          model,
          ctx,
          thickness_mm: thickness_mm,
          open_face: open_face,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_thicken(model, thickness_mm: 18.0, direction: 'out',
                        target_path: nil, target_name: nil, component_mode: 'reject', manage_operation: true)
        if target_path.nil? && target_name.nil?
          containers = Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
          faces = Array(model.selection).select { |e| e.is_a?(Sketchup::Face) && e.valid? }
          if containers.empty? && !faces.empty?
            return Engines::ThickenEngine.apply_to_faces!(
              model,
              faces,
              thickness_mm: thickness_mm,
              direction: direction,
              manage_operation: manage_operation
            )
          end
        end

        ctx = InstanceResolver.resolve(model, target_path: target_path, target_name: target_name)
        Engines::ThickenEngine.apply!(
          model,
          ctx,
          thickness_mm: thickness_mm,
          direction: direction,
          component_mode: component_mode,
          manage_operation: manage_operation
        )
      end

      def apply_loft(model, profile_paths: nil, segments: 6, closed_caps: true, soften: true, manage_operation: true)
        sources = if profile_paths && !Array(profile_paths).empty?
                    Array(profile_paths).map do |p|
                      InstanceResolver.resolve(model, target_path: p.to_s).entity
                    end
                  else
                    faces = Array(model.selection).select { |e| e.is_a?(Sketchup::Face) && e.valid? }
                    faces.length >= 2 ? faces : Array(model.selection).select { |e| e.valid? && InstanceResolver.container?(e) }
                  end

        Engines::LoftEngine.apply!(
          model,
          sources,
          segments: segments,
          closed_caps: closed_caps,
          soften: soften,
          manage_operation: manage_operation
        )
      end
    end
  end
end
