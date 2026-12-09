# frozen_string_literal: true

require_relative 'api'

module Bima
  module CadOps
    module EcosystemBridge
      module_function

      def register!(open_panel:, on_reload:, on_model_changed: nil)
        specification = {
          id: 'cadops_studio',
          name: NAME,
          version: VERSION,
          description: 'Visual CAD studio: Bevel, Loft, Shell, Thicken, Deform, Boolean, Slice, Close Hole, Mirror, Clean, and Forma sidecar.',
          source_dir: __dir__,
          open_panel: open_panel,
          on_model_changed: on_model_changed,
          on_reload: on_reload,
          tools: [
            {
              name: 'get_capabilities',
              description: 'Check SketchUp version, Ruby version, and CadOps Studio feature availability.',
              writes_model: false,
              allow_in_edit_mode: true,
              handler: method(:handle_capabilities)
            },
            {
              name: 'inspect_target',
              description: 'Inspect dimensions (mm), solid status, shared components, mesh diagnostics, and EcoCAD/BOM/Joinery metadata.',
              writes_model: false,
              allow_in_edit_mode: true,
              parameters: {
                target_path: 'Optional dot-separated persistent_id path (e.g. 12.34). Uses active selection if omitted.',
                target_name: 'Optional semantic target name.'
              },
              handler: method(:handle_inspect_target)
            },
            {
              name: 'select_topology',
              description: 'Evaluate local topology predicate (top_perimeter, bottom_perimeter, vertical_outer, hard_edges, convex_edges, concave_edges, boundary_open_edges, largest_face, axis_aligned_face).',
              writes_model: false,
              allow_in_edit_mode: true,
              parameters: {
                predicate: 'Edge or face predicate name.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.',
                options: 'Optional object, e.g. min_angle_deg or axis (+Z/-Z/+X/-X/+Y/-Y).'
              },
              handler: method(:handle_select_topology)
            },
            {
              name: 'preflight_check',
              description: 'Validate bevel/deform/boolean safety limits and shared component policy before execution.',
              writes_model: false,
              allow_in_edit_mode: true,
              parameters: {
                operation: 'bevel, chamfer, fillet, taper, bend, twist, shear, stretch, boolean, or sanitize.',
                params: 'Parameter hash, e.g. distance_mm.',
                component_mode: 'Shared component policy: reject, unique, or shared.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_preflight_check)
            },
            {
              name: 'lock_raw_stock',
              description: 'Lock raw_stock_bounds_mm and dominant_material into EcoCAD_Meta for BOM accuracy.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.',
                force: 'Optional boolean: true to overwrite locked bounds.'
              },
              handler: method(:handle_lock_raw_stock)
            },
            {
              name: 'sanitize_mesh',
              description: 'Clean stray edges and coplanar redundant edges safely while preserving material boundaries.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                component_mode: 'Shared component policy: reject, unique, or shared.',
                remove_coplanar: 'Optional boolean (default true) to merge coplanar same-material faces.',
                lock_raw_stock: 'Optional boolean (default true) to lock BOM bounds first.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_sanitize_mesh)
            },
            {
              name: 'apply_bevel',
              description: 'Apply 3D profile bevel (fillet, chamfer, cove, ogee, step, double_step, bead) on semantic edges.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                profile_id: 'fillet, chamfer, cove, ogee, step, double_step, or bead.',
                width_mm: 'Bevel width in mm (default 2.0).',
                height_mm: 'Optional bevel height in mm (defaults to width_mm).',
                segments: 'Smoothness segments 1-24 (default 6).',
                predicate: 'Semantic edge predicate (default top_perimeter).',
                corner_mode: 'round or sharp (default round).',
                soften: 'Optional boolean (default true).',
                component_mode: 'reject, unique, or shared.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_apply_bevel)
            },
            {
              name: 'apply_deform',
              description: 'Apply precision 3D deformation (taper, bend, twist, shear, stretch) with BOM lock.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                mode: 'taper, bend, twist, shear, or stretch.',
                axis: 'X, Y, or Z (default Z).',
                amount: 'Angle in degrees for taper/bend/twist/shear (default 8.0).',
                stretch_mm: 'Delta length in mm for stretch mode.',
                segments: 'Subdivision slices for bend/twist (default 12).',
                component_mode: 'reject, unique, or shared.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_apply_deform)
            },
            {
              name: 'apply_boolean',
              description: 'Run Boolean operation (subtract, union, intersect, split) between Target and Cutter.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                operation: 'subtract, union, intersect, or split.',
                keep_cutter: 'Boolean (default true) to preserve cutter object.',
                component_mode: 'reject, unique, or shared.',
                target_path: 'Target persistent_id path.',
                target_name: 'Target name.',
                cutter_path: 'Cutter persistent_id path.',
                cutter_name: 'Cutter name.'
              },
              handler: method(:handle_apply_boolean)
            },
            {
              name: 'apply_mirror',
              description: 'Mirror target object across X, Y, or Z axis (copy or flip in place).',
              writes_model: true,
              auto_undo: true,
              parameters: {
                axis: 'X, Y, or Z (default X).',
                keep_original: 'Boolean (default true) to create a mirrored copy.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_apply_mirror)
            },
            {
              name: 'close_holes',
              description: 'Close planar and non-planar boundary holes on an object so it becomes manifold Solid OK.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                component_mode: 'reject, unique, or shared.',
                lock_raw_stock: 'Optional boolean (default true).',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_close_holes)
            },
            {
              name: 'apply_slice',
              description: 'Slice a 3D object cleanly along X, Y, or Z plane (keep both, negative, or positive half).',
              writes_model: true,
              auto_undo: true,
              parameters: {
                axis: 'X, Y, or Z (default X).',
                position_pct: 'Cut position along bounds 2-98% (default 50).',
                keep_mode: 'both, negative, or positive (default both).',
                component_mode: 'reject, unique, or shared.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_apply_slice)
            },
            {
              name: 'apply_shell',
              description: 'Hollow out a solid object with uniform wall thickness and optional open face.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                thickness_mm: 'Wall thickness in mm (default 5.0).',
                open_face: 'top, bottom, front, back, left, right, or none (default top).',
                component_mode: 'reject, unique, or shared.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_apply_shell)
            },
            {
              name: 'apply_thicken',
              description: 'Extrude/thicken a flat or curved surface (or shell group) into a solid.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                thickness_mm: 'Thickness in mm (default 18.0).',
                direction: 'out, center, or in (default out).',
                component_mode: 'reject, unique, or shared.',
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_apply_thicken)
            },
            {
              name: 'apply_loft',
              description: 'Connect 2 or more 2D profiles/groups into a smooth closed 3D solid.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                profile_paths: 'Optional array of persistent_id paths for 2+ profile groups (uses selection if omitted).',
                segments: 'Interpolation slices per span 1-24 (default 6).',
                closed_caps: 'Boolean (default true) to close start/end caps.',
                soften: 'Boolean (default true) to soften curved faces.',
              },
              handler: method(:handle_apply_loft)
            },
            {
              name: 'forma_status',
              description: 'Check availability, version, and SHA-256 status of out-of-process Forma CLI and MCP sidecar binaries.',
              writes_model: false,
              allow_in_edit_mode: true,
              handler: method(:handle_forma_status)
            },
            {
              name: 'forma_inspect_selection',
              description: 'Analyze selected SketchUp group/component triangles via out-of-process Forma inspect + lint (watertight, non-manifold, wall thickness).',
              writes_model: false,
              allow_in_edit_mode: true,
              parameters: {
                target_path: 'Optional target persistent_id path.',
                target_name: 'Optional target name.'
              },
              handler: method(:handle_forma_inspect_selection)
            },
            {
              name: 'forma_generate_group',
              description: 'Evaluate a Forma-Pipe script via out-of-process forma.exe and build a manifold Sketchup::Group with EcoCAD_Meta lock.',
              writes_model: true,
              auto_undo: true,
              parameters: {
                script: 'Forma-Pipe script source string.',
                group_name: 'Optional group name (default Forma_Part).',
                origin_mm: 'Optional [x, y, z] placement offset in mm (default [0, 0, 0]).',
                unit: 'Optional model unit m|cm|mm|um|in|ft (default mm).'
              },
              handler: method(:handle_forma_generate_group)
            }
          ]
        }

        queue = ($BIMA_SKETCHUP_MCP_REGISTRY_QUEUE ||= [])
        queue.reject! { |entry| entry.is_a?(Hash) && entry[:id] == specification[:id] }
        queue << specification
        if defined?(Luciansvon::SketchUpMcp::Registry) &&
           Luciansvon::SketchUpMcp::Registry.respond_to?(:flush_queue)
          Luciansvon::SketchUpMcp::Registry.flush_queue
        end
        true
      end

      def handle_capabilities(_model, _arguments)
        API.capabilities
      end

      def handle_inspect_target(model, arguments)
        API.inspect_target(
          model,
          target_path: arguments['target_path'],
          target_name: arguments['target_name']
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_select_topology(model, arguments)
        predicate = arguments['predicate']
        raise ArgumentError, 'Parameter predicate is required.' if predicate.to_s.strip.empty?

        API.select_topology(
          model,
          predicate: predicate,
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          options: arguments['options'] || {}
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_preflight_check(model, arguments)
        API.preflight_check(
          model,
          operation: arguments.fetch('operation', 'bevel'),
          params: arguments['params'] || {},
          component_mode: arguments.fetch('component_mode', 'reject'),
          target_path: arguments['target_path'],
          target_name: arguments['target_name']
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_lock_raw_stock(model, arguments)
        API.lock_raw_stock(
          model,
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          force: !!arguments['force'],
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_sanitize_mesh(model, arguments)
        API.sanitize_mesh(
          model,
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          remove_coplanar: arguments.fetch('remove_coplanar', true),
          lock_raw_stock: arguments.fetch('lock_raw_stock', true),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_bevel(model, arguments)
        API.apply_bevel(
          model,
          profile_id: arguments.fetch('profile_id', 'fillet'),
          width_mm: arguments.fetch('width_mm', 2.0),
          height_mm: arguments['height_mm'],
          segments: arguments.fetch('segments', 6),
          flip: !!arguments['flip'],
          invert: !!arguments['invert'],
          soften: arguments.fetch('soften', true),
          corner_mode: arguments.fetch('corner_mode', 'round'),
          predicate: arguments.fetch('predicate', 'top_perimeter'),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_deform(model, arguments)
        API.apply_deform(
          model,
          mode: arguments.fetch('mode', 'taper'),
          axis: arguments.fetch('axis', 'Z'),
          amount: arguments.fetch('amount', 8.0),
          stretch_mm: arguments.fetch('stretch_mm', 0.0),
          segments: arguments.fetch('segments', 12),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_boolean(model, arguments)
        API.apply_boolean(
          model,
          operation: arguments.fetch('operation', 'subtract'),
          keep_cutter: arguments.fetch('keep_cutter', true),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          cutter_path: arguments['cutter_path'],
          cutter_name: arguments['cutter_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_mirror(model, arguments)
        API.apply_mirror(
          model,
          axis: arguments.fetch('axis', 'X'),
          keep_original: arguments.fetch('keep_original', true),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_close_holes(model, arguments)
        API.close_holes(
          model,
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          lock_raw_stock: arguments.fetch('lock_raw_stock', true),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_slice(model, arguments)
        API.apply_slice(
          model,
          axis: arguments.fetch('axis', 'X'),
          position_pct: arguments.fetch('position_pct', 50.0),
          keep_mode: arguments.fetch('keep_mode', 'both'),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_shell(model, arguments)
        API.apply_shell(
          model,
          thickness_mm: arguments.fetch('thickness_mm', 5.0),
          open_face: arguments.fetch('open_face', 'top'),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_thicken(model, arguments)
        API.apply_thicken(
          model,
          thickness_mm: arguments.fetch('thickness_mm', 18.0),
          direction: arguments.fetch('direction', 'out'),
          target_path: arguments['target_path'],
          target_name: arguments['target_name'],
          component_mode: arguments.fetch('component_mode', 'reject'),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_apply_loft(model, arguments)
        API.apply_loft(
          model,
          profile_paths: arguments['profile_paths'],
          segments: arguments.fetch('segments', 6),
          closed_caps: arguments.fetch('closed_caps', true),
          soften: arguments.fetch('soften', true),
          manage_operation: false
        )
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_forma_status(_model, _arguments)
        API.forma_status
      rescue Core::FormaBridge::Error => error
        raise_command_error(error.code, error.message)
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_forma_inspect_selection(model, arguments)
        API.forma_inspect_selection(
          model,
          target_path: arguments['target_path'],
          target_name: arguments['target_name']
        )
      rescue Core::FormaBridge::Error => error
        raise_command_error(error.code, error.message)
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def handle_forma_generate_group(model, arguments)
        script = arguments['script']
        raise ArgumentError, 'Parameter script is required.' if script.to_s.strip.empty?

        API.forma_generate_group(
          model,
          script: script,
          group_name: arguments.fetch('group_name', 'Forma_Part'),
          origin_mm: arguments['origin_mm'],
          unit: arguments.fetch('unit', 'mm'),
          manage_operation: false
        )
      rescue Core::FormaBridge::Error => error
        raise_command_error(error.code, error.message)
      rescue ArgumentError => error
        raise_command_error('invalid_arguments', error.message)
      end

      def raise_command_error(code, message)
        if defined?(Luciansvon::SketchUpMcp::CommandError)
          raise Luciansvon::SketchUpMcp::CommandError.new(code, message)
        end

        raise ArgumentError, message
      end
    end
  end
end
