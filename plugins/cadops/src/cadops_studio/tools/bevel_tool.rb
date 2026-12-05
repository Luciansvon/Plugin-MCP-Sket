# frozen_string_literal: true

require_relative '../engines/bevel_engine'
require_relative 'preview_renderer'

module Bima
  module CadOps
    module Tools
      class BevelTool
        attr_reader :selected_edges, :target_instance, :source_label, :plan

        def initialize(controller:)
          @controller = controller
          @active = false
          @selected_edges = []
          @target_instance = nil
          @target_entities = nil
          @target_transform = Geom::Transformation.new
          @preferred_face = nil
          @source_label = 'None'
          @hover_info = nil
          @plan = nil
        end

        def active?
          @active
        end

        def activate
          @active = true
          recompute_preview
          Sketchup.active_model&.active_view&.invalidate
        end

        def deactivate(view)
          @active = false
          @hover_info = nil
          view&.invalidate
        end

        def resume(view)
          recompute_preview
          view&.invalidate
        end

        def onMouseMove(flags, x, y, view)
          hover = pick_hover_target(flags, x, y, view)
          @hover_info = hover
          view.invalidate
        end

        def onLButtonDown(flags, x, y, view)
          hover = pick_hover_target(flags, x, y, view)
          return unless hover && !hover[:edges].empty?

          shift = (flags & CONSTRAIN_MODIFIER_MASK) != 0
          if shift && same_context?(hover[:instance])
            hover[:edges].each do |edge|
              if @selected_edges.include?(edge)
                @selected_edges.delete(edge)
              else
                @selected_edges << edge
              end
            end
          else
            @target_instance = hover[:instance]
            @target_entities = hover[:entities]
            @target_transform = hover[:transform]
            @preferred_face = hover[:face]
            @source_label = hover[:label]
            @selected_edges = hover[:edges].dup
          end

          recompute_preview
          view.invalidate
          @controller.on_viewport_selection_changed
        end

        def onLButtonDoubleClick(_flags, _x, _y, _view)
          apply!
        end

        def onReturn(_view)
          apply!
        end

        def onCancel(_reason, view)
          clear
          view&.invalidate
          @controller.on_viewport_selection_changed
        end

        def onUserText(text, view)
          raw = text.to_s.strip
          return if raw.empty?

          if raw.end_with?('s') && raw[0...-1].to_i.positive?
            @controller.update_bevel_params('segments' => raw[0...-1].to_i)
          else
            val_in = parse_length_to_inches(raw)
            if val_in && val_in > 0.0
              @controller.update_bevel_params('width_mm' => (val_in * MM_PER_INCH).round(3))
            end
          end
          recompute_preview
          view&.invalidate
        end

        def draw(view)
          PreviewRenderer.draw(view, @plan, @selected_edges, @hover_info, @target_transform)
        end

        def getExtents
          PreviewRenderer.bounds(@plan, @selected_edges, @target_transform)
        end

        def clear
          @selected_edges = []
          @target_instance = nil
          @target_entities = nil
          @target_transform = Geom::Transformation.new
          @preferred_face = nil
          @source_label = 'None'
          @plan = nil
        end

        def sync_from_model_selection(model)
          return unless model && model.valid?

          sel = model.selection
          edges = sel.grep(Sketchup::Edge).select { |e| Engines::BevelEngine.bevelable_edge?(e) }
          faces = sel.grep(Sketchup::Face)
          faces.each do |face|
            face.outer_loop.edges.each { |e| edges << e if Engines::BevelEngine.bevelable_edge?(e) }
          end
          edges.uniq!

          if !edges.empty?
            @selected_edges = edges
            @target_instance = nil
            @target_entities = model.active_entities
            @target_transform = model.respond_to?(:edit_transform) ? model.edit_transform : Geom::Transformation.new
            @preferred_face = faces.first
            @source_label = faces.empty? ? 'Edges' : 'Face'
          else
            inst = sel.find { |ent| ent.is_a?(Sketchup::Group) || ent.is_a?(Sketchup::ComponentInstance) }
            if inst && inst.valid?
              @selected_edges = Engines::BevelEngine.sharp_edges_in_entities(inst.definition.entities)
              @target_instance = inst
              @target_entities = inst.definition.entities
              base_tr = model.respond_to?(:edit_transform) ? model.edit_transform : Geom::Transformation.new
              @target_transform = base_tr * inst.transformation
              @preferred_face = nil
              @source_label = inst.is_a?(Sketchup::ComponentInstance) ? 'Component' : 'Group'
            elsif !@active
              clear
            end
          end

          recompute_preview
        end

        def recompute_preview
          @selected_edges.select!(&:valid?)
          if @selected_edges.empty?
            @plan = nil
            return
          end

          params = @controller.bevel_engine_params
          @plan = Engines::BevelEngine.compute_plan(@selected_edges, params, preferred_face: @preferred_face)
        end

        def apply!
          model = Sketchup.active_model
          return { 'ok' => false, 'message' => 'No active model.' } unless model && model.valid?

          sync_from_model_selection(model) if @selected_edges.empty?
          return { 'ok' => false, 'message' => 'Select edges or an object first.' } if @selected_edges.empty?

          params = @controller.bevel_engine_params
          bounds_mm = nil
          dom_mat = nil
          if @target_instance && @target_instance.valid?
            bb = @target_instance.definition.bounds
            bounds_mm = [
              (bb.width * MM_PER_INCH).round(3),
              (bb.height * MM_PER_INCH).round(3),
              (bb.depth * MM_PER_INCH).round(3)
            ]
          end

          res = Engines::BevelEngine.apply!(
            model,
            @target_entities || model.active_entities,
            @selected_edges,
            params,
            target_instance: @target_instance,
            preferred_face: @preferred_face,
            component_mode: @controller.component_mode,
            manage_operation: true,
            bounds_mm: bounds_mm,
            dominant_material: dom_mat
          )
          clear
          Sketchup.active_model&.active_view&.invalidate
          @controller.on_viewport_selection_changed
          res
        end

        private

        def pick_hover_target(_flags, x, y, view)
          ph = view.pick_helper
          ph.do_pick(x, y)
          mode = @controller.selection_mode

          best_path = nil
          best_idx = nil
          ph.count.times do |i|
            path = ph.path_at(i)
            next unless path && !path.empty?

            leaf = path.last
            if mode == 'object'
              container = path.reverse.find { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
              if container
                best_path = path[0..path.index(container)]
                best_idx = i
                break
              end
            elsif leaf.is_a?(Sketchup::Edge) || leaf.is_a?(Sketchup::Face)
              best_path = path
              best_idx = i
              break
            end
          end

          return nil unless best_path

          leaf = best_path.last
          container = best_path.reverse.find { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
          transform = if best_idx && ph.respond_to?(:transformation_at)
                        ph.transformation_at(best_idx)
                      else
                        container ? container.transformation : Geom::Transformation.new
                      end
          entities = container ? container.definition.entities : view.model.active_entities

          case mode
          when 'edge'
            edge = leaf.is_a?(Sketchup::Edge) ? leaf : ph.picked_edge
            return nil unless Engines::BevelEngine.bevelable_edge?(edge)

            { edges: [edge], instance: container, entities: entities, transform: transform, face: nil, label: 'Edge' }
          when 'loop'
            edge = leaf.is_a?(Sketchup::Edge) ? leaf : ph.picked_edge
            return nil unless Engines::BevelEngine.bevelable_edge?(edge)

            loop_edges = Engines::BevelEngine.trace_edge_loop(edge)
            { edges: loop_edges, instance: container, entities: entities, transform: transform, face: nil, label: 'Loop' }
          when 'face'
            face = leaf.is_a?(Sketchup::Face) ? leaf : ph.picked_face
            return nil unless face

            f_edges = Engines::BevelEngine.edges_for_face(face)
            return nil if f_edges.empty?

            { edges: f_edges, instance: container, entities: entities, transform: transform, face: face, label: 'Face' }
          when 'object'
            return nil unless container

            o_edges = Engines::BevelEngine.sharp_edges_in_entities(container.definition.entities)
            return nil if o_edges.empty?

            { edges: o_edges, instance: container, entities: container.definition.entities, transform: container.transformation, face: nil, label: 'Object' }
          end
        end

        def same_context?(inst)
          @target_instance == inst
        end

        def parse_length_to_inches(str)
          cleaned = str.strip.downcase
          if cleaned.end_with?('mm')
            val = Float(cleaned[0...-2], exception: false)
            return val ? (val / MM_PER_INCH) : nil
          elsif cleaned.end_with?('cm')
            val = Float(cleaned[0...-2], exception: false)
            return val ? (val * 10.0 / MM_PER_INCH) : nil
          elsif cleaned.end_with?('"')
            return Float(cleaned[0...-1], exception: false)
          end
          val = Float(cleaned, exception: false)
          val ? (val / MM_PER_INCH) : nil
        end
      end
    end
  end
end
