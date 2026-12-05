# frozen_string_literal: true

require_relative '../core/instance_resolver'

module Bima
  module CadOps
    module Tools
      class BooleanPickTool
        attr_reader :target, :cutter

        def initialize(controller:)
          @controller = controller
          @active = false
          @target = nil
          @cutter = nil
          @hover = nil
        end

        def active?
          @active
        end

        def activate
          @active = true
          sync_from_controller
          Sketchup.active_model&.active_view&.invalidate
        end

        def deactivate(view)
          @active = false
          @hover = nil
          view&.invalidate
        end

        def resume(view)
          sync_from_controller
          view&.invalidate
        end

        def clear
          @target = nil
          @cutter = nil
          @hover = nil
        end

        def set_pair(target, cutter)
          @target = target&.valid? ? target : nil
          @cutter = cutter&.valid? ? cutter : nil
        end

        def onMouseMove(_flags, x, y, view)
          @hover = pick_container(x, y, view)
          view.invalidate
        end

        def onLButtonDown(_flags, x, y, view)
          picked = pick_container(x, y, view)
          return unless picked

          @target = nil unless @target&.valid?
          @cutter = nil unless @cutter&.valid?

          if @target.nil? || (@target && @cutter)
            @target = picked[:entity]
            @cutter = nil
          elsif picked[:entity] != @target
            @cutter = picked[:entity]
          else
            return
          end

          update_model_selection(view.model)
          @controller.set_boolean_pair(@target, @cutter)
          view.invalidate
        end

        def onLButtonDoubleClick(_flags, _x, _y, _view)
          @controller.apply_boolean_from_tool! if @target&.valid? && @cutter&.valid?
        end

        def onReturn(_view)
          @controller.apply_boolean_from_tool! if @target&.valid? && @cutter&.valid?
        end

        def onCancel(_reason, view)
          clear
          @controller.set_boolean_pair(nil, nil)
          view&.invalidate
        end

        def draw(view)
          draw_hover(view) if @hover && @hover[:entity]&.valid?
          draw_box(view, @target, Sketchup::Color.new(56, 189, 248, 235), 3.0) if @target&.valid?
          draw_box(view, @cutter, Sketchup::Color.new(245, 158, 11, 235), 3.0) if @cutter&.valid?
        end

        def getExtents
          bb = Geom::BoundingBox.new
          [@target, @cutter, @hover&.dig(:entity)].each do |ent|
            next unless ent&.valid?

            add_entity_bounds(bb, ent)
          end
          bb
        end

        private

        def sync_from_controller
          @target = @controller.boolean_target if @controller.respond_to?(:boolean_target)
          @cutter = @controller.boolean_cutter if @controller.respond_to?(:boolean_cutter)
        end

        def pick_container(x, y, view)
          ph = view.pick_helper
          ph.do_pick(x, y)
          ph.count.times do |i|
            path = ph.path_at(i)
            next unless path && !path.empty?

            container = path.reverse.find { |e| InstanceResolver.container?(e) }
            next unless container&.valid?

            return { entity: container }
          end
          nil
        end

        def update_model_selection(model)
          return unless model&.valid? && model.selection.respond_to?(:clear)

          model.selection.clear
          model.selection.add(@target) if @target&.valid?
          model.selection.add(@cutter) if @cutter&.valid? && @cutter != @target
        rescue StandardError
          nil
        end

        def draw_hover(view)
          ent = @hover[:entity]
          return if ent == @target || ent == @cutter

          picking_cutter = @target&.valid? && !@cutter&.valid?
          color = picking_cutter ? Sketchup::Color.new(245, 158, 11, 210) : Sketchup::Color.new(56, 189, 248, 210)
          draw_box(view, ent, color, 2.0)
        end

        def draw_box(view, ent, color, width)
          bb = ent.definition.bounds
          return if bb.respond_to?(:valid?) && !bb.valid?

          tr = entity_world_transform(ent)
          mn = bb.min
          mx = bb.max
          corners = [
            Geom::Point3d.new(mn.x, mn.y, mn.z),
            Geom::Point3d.new(mx.x, mn.y, mn.z),
            Geom::Point3d.new(mx.x, mx.y, mn.z),
            Geom::Point3d.new(mn.x, mx.y, mn.z),
            Geom::Point3d.new(mn.x, mn.y, mx.z),
            Geom::Point3d.new(mx.x, mn.y, mx.z),
            Geom::Point3d.new(mx.x, mx.y, mx.z),
            Geom::Point3d.new(mn.x, mx.y, mx.z)
          ].map { |p| p.transform(tr) }

          idx = [0, 1, 1, 2, 2, 3, 3, 0, 4, 5, 5, 6, 6, 7, 7, 4, 0, 4, 1, 5, 2, 6, 3, 7]
          pts = idx.map { |k| corners[k] }
          view.line_stipple = ''
          view.line_width = width
          view.drawing_color = color
          view.draw(GL_LINES, pts)
        end

        def add_entity_bounds(bb, ent)
          b = ent.definition.bounds
          return if b.respond_to?(:valid?) && !b.valid?

          tr = entity_world_transform(ent)
          bb.add(b.min.transform(tr), b.max.transform(tr))
        end

        def entity_world_transform(ent)
          model = Sketchup.active_model
          base = model && model.respond_to?(:edit_transform) ? model.edit_transform : Geom::Transformation.new
          base * ent.transformation
        end
      end
    end
  end
end
