# frozen_string_literal: true

require 'fiddle'

# Passive cursor-hover tracker using SketchUp active_view.pick_helper without stealing the active tool.
module PulginNamer
  module Viewport
    class AutoHoverTracker
      POLL_INTERVAL = 0.07
      GA_ROOT = 2

      attr_reader :enabled, :viewport_hwnd, :root_hwnd, :dpi_div

      def initialize(on_hover_changed:, paused_check: nil)
        @on_hover_changed = on_hover_changed
        @paused_check = paused_check
        @enabled = true
        @timer = nil
        @last_sx = nil
        @last_sy = nil
        @last_path_str = nil
        @last_anchor_sx = nil
        @last_anchor_sy = nil
        @viewport_hwnd = nil
        @root_hwnd = nil
        @dpi_div = nil
        @win32 = load_win32_api
      end

      def viewport_context
        return nil unless @viewport_hwnd && @root_hwnd && @dpi_div

        { viewport_hwnd: @viewport_hwnd, root_hwnd: @root_hwnd, dpi_div: @dpi_div }
      end

      def enabled=(flag)
        @enabled = !!flag
        if @enabled
          start
        else
          stop
        end
      end

      def running?
        !@timer.nil?
      end

      def start
        return true if @timer || !@enabled || !@win32

        @timer = UI.start_timer(POLL_INTERVAL, true) { poll }
        true
      rescue StandardError
        @timer = nil
        false
      end

      def stop
        if @timer.is_a?(Integer)
          UI.stop_timer(@timer)
        end
        @timer = nil
        @last_sx = nil
        @last_sy = nil
        @last_path_str = nil
        @last_anchor_sx = nil
        @last_anchor_sy = nil
        NativeCalloutWindow.hide if defined?(NativeCalloutWindow)
      rescue StandardError
        @timer = nil
      end

      def poll
        return unless @enabled && @win32
        if @paused_check&.call
          @last_sx = nil
          @last_sy = nil
          return
        end

        model = Sketchup.active_model
        view = model&.active_view
        return unless model && model.valid? && view

        fg = @win32[:get_fg].call
        if fg.nil? || fg.to_i.zero? || window_pid(fg) != Process.pid
          @last_sx = nil
          @last_sy = nil
          clear_hover(model, view)
          return
        end

        sx, sy = cursor_pos
        return unless sx && sy
        return if sx == @last_sx && sy == @last_sy

        @last_sx = sx
        @last_sy = sy

        hwnd = window_from_point(sx, sy)
        if hwnd.nil? || hwnd.to_i.zero? || window_pid(hwnd) != Process.pid
          clear_hover(model, view)
          return
        end

        root_hwnd = @win32[:get_ancestor].call(hwnd, GA_ROOT)
        if root_hwnd.to_i != fg.to_i && hwnd.to_i != fg.to_i
          clear_hover(model, view)
          return
        end

        div = viewport_dpi_divisor(hwnd, view)
        unless div
          clear_hover(model, view)
          return
        end

        @viewport_hwnd = hwnd
        @root_hwnd = root_hwnd.to_i.zero? ? fg : root_hwnd
        @dpi_div = div

        cx, cy = screen_to_client(hwnd, sx, sy)
        unless cx && cy
          clear_hover(model, view)
          return
        end

        lx = (cx / div).round
        ly = (cy / div).round
        if lx < 0 || ly < 0 || lx > view.vpwidth || ly > view.vpheight
          clear_hover(model, view)
          return
        end

        ph = view.pick_helper
        ph.do_pick(lx, ly)
        chain = extract_container_chain(ph)

        unless chain && !chain.empty?
          clear_hover(model, view)
          return
        end

        path_str = chain.map(&:persistent_id).join('.')
        anchor_pt = pick_anchor_point(view, lx, ly)
        anchor_sx, anchor_sy = anchor_screen_xy(view, anchor_pt, lx, ly)

        moved_far = @last_anchor_sx.nil? ||
                    ((anchor_sx - @last_anchor_sx).abs > 18) ||
                    ((anchor_sy - @last_anchor_sy).abs > 18)

        if path_str != @last_path_str || moved_far
          @last_path_str = path_str
          @last_anchor_sx = anchor_sx
          @last_anchor_sy = anchor_sy
          @on_hover_changed.call(model, chain, anchor_pt)
        end
      rescue StandardError
        nil
      end

      private

      def clear_hover(model, view)
        return if @last_path_str.nil?

        @last_sx = nil
        @last_sy = nil
        @last_path_str = nil
        @last_anchor_sx = nil
        @last_anchor_sy = nil
        @on_hover_changed.call(model, nil, nil)
        view&.invalidate
      end

      def extract_container_chain(ph)
        if ph.respond_to?(:path_at) && ph.count.positive?
          raw = ph.path_at(0)
          if raw && !raw.empty?
            last_idx = raw.rindex { |ent| ent && ent.valid? && Core::Inspector.container_entity?(ent) }
            return raw[0..last_idx] if last_idx
          end
        end

        best = ph.respond_to?(:best_picked) ? ph.best_picked : nil
        return [best] if best && best.valid? && Core::Inspector.container_entity?(best)

        nil
      end

      def pick_anchor_point(view, lx, ly)
        if view.respond_to?(:inputpoint)
          ip = view.inputpoint(lx, ly)
          return ip.position if ip && ip.valid?
        end
        nil
      rescue StandardError
        nil
      end

      def anchor_screen_xy(view, anchor_pt, fallback_x, fallback_y)
        return [fallback_x, fallback_y] unless anchor_pt

        sc = view.screen_coords(anchor_pt)
        [sc.x.to_f, sc.y.to_f]
      rescue StandardError
        [fallback_x, fallback_y]
      end

      def viewport_dpi_divisor(hwnd, view)
        rect = +"\0" * 16
        return nil if @win32[:get_client_rect].call(hwnd, rect).zero?

        _left, _top, right, bottom = rect.unpack('l4')
        rw = right.to_f
        rh = bottom.to_f
        vw = view.vpwidth.to_f
        vh = view.vpheight.to_f
        return nil if rw <= 0 || rh <= 0 || vw <= 0 || vh <= 0

        scale = UI.respond_to?(:scale_factor) ? UI.scale_factor(view).to_f : 1.0
        scale = 1.0 if scale <= 0.0

        return 1.0 if (rw - vw).abs <= 8 && (rh - vh).abs <= 8
        return scale if (rw - (vw * scale)).abs <= 16 && (rh - (vh * scale)).abs <= 16

        nil
      end

      def cursor_pos
        buf = +"\0" * 8
        return nil if @win32[:get_cursor_pos].call(buf).zero?

        buf.unpack('l2')
      end

      def screen_to_client(hwnd, sx, sy)
        buf = [sx, sy].pack('l2')
        return nil if @win32[:screen_to_client].call(hwnd, buf).zero?

        buf.unpack('l2')
      end

      def window_from_point(sx, sy)
        if @win32[:x64]
          packed = ((sy & 0xFFFFFFFF) << 32) | (sx & 0xFFFFFFFF)
          @win32[:win_from_point].call(packed)
        else
          @win32[:win_from_point].call(sx, sy)
        end
      end

      def window_pid(hwnd)
        pid_buf = +"\0" * 4
        @win32[:get_window_pid].call(hwnd, pid_buf)
        pid_buf.unpack1('L')
      end

      def load_win32_api
        return nil unless RUBY_PLATFORM =~ /mswin|mingw|cygwin/i

        user32 = Fiddle.dlopen('user32')
        x64 = Fiddle::SIZEOF_VOIDP == 8
        win_from_point_args = x64 ? [Fiddle::TYPE_LONG_LONG] : [Fiddle::TYPE_LONG, Fiddle::TYPE_LONG]
        {
          x64: x64,
          get_cursor_pos: Fiddle::Function.new(user32['GetCursorPos'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          screen_to_client: Fiddle::Function.new(user32['ScreenToClient'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          get_client_rect: Fiddle::Function.new(user32['GetClientRect'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          get_fg: Fiddle::Function.new(user32['GetForegroundWindow'], [], Fiddle::TYPE_VOIDP),
          get_ancestor: Fiddle::Function.new(user32['GetAncestor'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_VOIDP),
          get_window_pid: Fiddle::Function.new(user32['GetWindowThreadProcessId'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_ULONG),
          win_from_point: Fiddle::Function.new(user32['WindowFromPoint'], win_from_point_args, Fiddle::TYPE_VOIDP)
        }
      rescue StandardError
        nil
      end
    end
  end
end
