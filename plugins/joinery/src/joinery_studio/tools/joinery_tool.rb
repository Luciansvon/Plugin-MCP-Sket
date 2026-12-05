# frozen_string_literal: true

require_relative 'occurrence'
require_relative 'preview_renderer'
require_relative '../config/constants'
require_relative '../core/math/contact_analyzer'

module Bima
  module JoineryStudio
    module Tools
      class JoineryTool
        TAB_KEY = 9
        ESCAPE_KEY = 27
        PICK_PROMPTS = {
          'pick_host' => 'Klik grup atau komponen pertama (Host).',
          'pick_guest' => 'Klik grup atau komponen kedua (Guest).',
          'review' => 'Tab untuk menukar peran. Esc untuk memilih ulang.'
        }.freeze
        PICK_ERROR = 'Klik grup atau komponen kayu. Bungkus bidang lepas dengan Make Group terlebih dahulu.'
        DUPLICATE_ERROR = 'Objek ini sudah dipilih. Klik grup atau komponen lain.'
        STALE_ERROR = 'Konteks edit atau komponen berubah. Pilih ulang dari viewport.'

        def initialize(model:, on_state:, on_apply: nil, on_view: nil)
          @model = model
          @on_state = on_state
          @on_apply = on_apply
          @on_view = on_view
          @active = false
          @gap_tolerance_mm = DEFAULT_GAP_MM
        end

        def active?
          @active
        end

        def state
          gap = @result&.gap
          {
            phase: phase, status: @detail ? 'unsupported' : (@result&.status || :idle).to_s,
            host: state_label(host, guest), guest: state_label(guest, host),
            gap_mm: gap && gap * MM_PER_INCH, tolerance_mm: @gap_tolerance_mm,
            detail: @detail, active: active?, can_swap: !@second.nil?,
            can_reset: !@first.nil? || !@detail.nil?
          }
        end

        def activate
          @active = true
          reset
        end

        def deactivate(view)
          @active = false
          clear_selection
          Sketchup.set_status_text('')
          publish(view)
        end

        def suspend(view)
          clear_hover
          view.invalidate
        end

        def onMouseLeave(view)
          return unless active?

          clear_hover
          update_status_text
          view.invalidate
        end

        def resume(view)
          reset_if_stale(view)
          publish(view)
        end

        def reset
          clear_selection
          publish
        end

        def pair
          { host: host, guest: guest } if host && guest && !stale_selection?
        end

        def show_pair(occurrences)
          clear_selection
          finish_pair(occurrences.fetch(:host), occurrences.fetch(:guest))
          @reverse_roles = false
          publish
        end

        def preview_geometry(operations, xray:, exploded:)
          @operations = operations
          @xray = xray
          @exploded = exploded
          @model.active_view.invalidate
        end

        def swap_roles
          return if reset_if_stale || !@second

          @reverse_roles = !@reverse_roles
          publish
        end

        def gap_tolerance_mm=(value)
          @gap_tolerance_mm = JoineryStudio.gap_mm(value)
          return if reset_if_stale

          @result = analyze(@first, @second) if @second
          @hover_result = analyze(@first, @hover) if @first && @hover
          publish
        end

        def onMouseMove(_flags, x, y, view)
          return unless active?

          reset_if_stale(view)
          return if @second

          path = path_at_cursor(view, x, y)
          return if path == @hover_path

          update_hover(path)
          update_status_text
          view.invalidate
        end

        def onLButtonDown(_flags, x, y, view)
          return unless active?

          reset_if_stale(view)
          return if @second

          path = path_at_cursor(view, x, y)
          raise ArgumentError, PICK_ERROR if path.nil? || path.empty?

          candidate = Occurrence.from_path(path)
          raise ArgumentError, DUPLICATE_ERROR if @first && candidate.path == @first.path

          clear_hover
          @detail = nil
          if @first
            finish_pair(@first, candidate)
          else
            @first = candidate
          end
          publish(view)
        rescue ArgumentError => error
          clear_hover
          @detail = error.message
          publish(view)
        end

        def onKeyDown(key, repeat, _flags, _view)
          case key
          when TAB_KEY
            swap_roles if repeat <= 1
            true
          when ESCAPE_KEY
            reset
            true
          when 13
            @on_apply.call if @on_apply && repeat <= 1
            !@on_apply.nil?
          when 88, 69
            @on_view.call(key == 88 ? :xray : :exploded) if @on_view && repeat <= 1
            !@on_view.nil?
          else
            false
          end
        end

        def onCancel(_reason, view)
          clear_selection
          publish(view)
        end

        def draw(view)
          return unless active? && !stale_selection?

          PreviewRenderer.draw(
            view, host: host, guest: guest, hover: @hover&.valid? ? @hover : nil,
            result: @result, hover_result: @hover_result
          )
          if @operations && pair
            PreviewRenderer.draw_operations(view, pair, @operations, xray: @xray, exploded: @exploded)
          end
        end

        def getExtents
          bounds = Geom::BoundingBox.new
          return bounds if stale_selection?

          [@first, @second, @hover].compact.each do |occurrence|
            next unless occurrence.valid?

            bounds.add(PreviewRenderer.point_list(occurrence.box.corners))
          end
          bounds.add(PreviewRenderer.point_list(@result.polygon)) if @result && !@result.polygon.empty?
          bounds
        end

        private

        def phase
          return 'idle' unless active?
          return 'review' if @second

          @first ? 'pick_guest' : 'pick_host'
        end

        def host
          @reverse_roles ? @second : @first
        end

        def guest
          @reverse_roles ? @first : @second
        end

        def state_label(occurrence, other)
          return unless occurrence
          return occurrence.label unless other && occurrence.label == other.label

          "#{occurrence.label} · ##{occurrence.id}"
        end

        def path_at_cursor(view, x, y)
          helper = view.pick_helper
          helper.do_pick(x, y)
          best = helper.best_picked
          return nil unless best
          return [] unless Occurrence.instance?(best)

          # Pick records begin in active_entities. Prefer the frontmost route
          # inside the same object that the native Select tool would choose.
          path = nil
          depth = Float::INFINITY
          helper.count.times do |index|
            route = helper.path_at(index)
            next unless route && route.first == best

            route_depth = helper.depth_at(index)
            path ||= route
            next unless route_depth && route_depth < depth

            path = route
            depth = route_depth
          end
          @edit_path + (path || [best]).take_while { |entity| Occurrence.instance?(entity) }
        end

        def update_hover(path)
          clear_hover
          @hover_path = path
          return unless path
          raise ArgumentError, PICK_ERROR if path.empty?

          candidate = Occurrence.from_path(path)
          raise ArgumentError, DUPLICATE_ERROR if @first && candidate.path == @first.path

          @hover = candidate
          @hover_result = analyze(@first, @hover) if @first
        rescue ArgumentError => error
          @hover_detail = error.message
        end

        def analyze(first, second)
          Math3D::ContactAnalyzer.analyze(first.box, second.box, gap_tolerance: @gap_tolerance_mm / MM_PER_INCH)
        end

        def finish_pair(first, second)
          result = analyze(first, second)
          @first = first
          @second = second
          @result = result
          @reverse_roles = result.host == :second
          @detail = nil
          clear_hover
        end

        def stale_selection?
          @edit_path != Array(@model.active_path) || [@first, @second].compact.any? { |item| !item.valid? }
        end

        def reset_if_stale(view = @model.active_view)
          return false unless active? && stale_selection?

          clear_selection
          @detail = STALE_ERROR
          publish(view)
          true
        end

        def clear_selection
          @edit_path = Array(@model.active_path).dup
          @first = @second = @result = @detail = nil
          @operations = nil
          @reverse_roles = false
          clear_hover
        end

        def clear_hover
          @hover_path = @hover = @hover_result = @hover_detail = nil
        end

        def publish(view = @model.active_view)
          update_status_text if active?
          current = state
          if current != @published_state
            @published_state = current
            @on_state.call(current.dup)
          end
          view.invalidate
        end

        def update_status_text
          Sketchup.set_status_text(@hover_detail || @detail || PICK_PROMPTS.fetch(phase))
        end
      end
    end
  end
end
