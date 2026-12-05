# frozen_string_literal: true

require 'fiddle'

# Native borderless Windows GDI ClearType popup for crisp hover callouts on SketchUp viewports.
module PulginNamer
  module Viewport
    module NativeCalloutWindow
      WS_EX_LAYERED = 0x00080000
      WS_EX_TRANSPARENT = 0x00000020
      WS_EX_NOACTIVATE = 0x08000000
      WS_EX_TOOLWINDOW = 0x00000080
      WS_POPUP = 0x80000000
      SS_BITMAP = 0x0000000E

      LWA_ALPHA = 2
      STM_SETIMAGE = 0x0172
      IMAGE_BITMAP = 0
      SW_HIDE = 0
      SWP_NOACTIVATE = 0x0010
      SWP_SHOWWINDOW = 0x0040

      CLEARTYPE_QUALITY = 5
      TRANSPARENT = 1
      PS_SOLID = 0
      DT_LEFT = 0x0000
      DT_TOP = 0x0000
      DT_SINGLELINE = 0x0020
      DT_CALCRECT = 0x0400
      DT_NOPREFIX = 0x0800
      DT_END_ELLIPSIS = 0x8000

      BG_RGB = [12, 28, 54].freeze
      BORDER_RGB = [78, 154, 255].freeze

      module_function

      def available?
        return false unless RUBY_PLATFORM =~ /mswin|mingw|cygwin/i

        !win32.nil?
      end

      def prepare_card(owner_hwnd:, lines:, max_phys_w:)
        return nil unless available? && owner_hwnd && !owner_hwnd.to_i.zero?
        return nil if lines.nil? || lines.empty? || max_phys_w.to_i < 80

        ensure_window(owner_hwnd)
        return nil unless valid_hwnd?(@hwnd)

        dpi = window_dpi(owner_hwnd)
        dpi_scale = (dpi / 96.0).clamp(1.0, 3.0)
        lines_sig = lines.map { |ln| [ln[:text].to_s, !!ln[:bold], ln[:size_px].to_i, ln[:rgb]] }
        cache_key = [dpi, max_phys_w.to_i, lines_sig]
        if @last_key == cache_key && @current_bitmap && !@current_bitmap.to_i.zero? && @bmp_w && @bmp_h
          return [@bmp_w, @bmp_h]
        end

        render_bitmap(lines, dpi_scale, max_phys_w.to_i, cache_key)
      rescue StandardError
        nil
      end

      def client_to_screen(viewport_hwnd, cx, cy)
        return nil unless available? && viewport_hwnd && !viewport_hwnd.to_i.zero?

        pt = [cx.round, cy.round].pack('l2')
        return nil if win32[:client_to_screen].call(viewport_hwnd, pt).zero?

        pt.unpack('l2')
      rescue StandardError
        nil
      end

      def show_at(sx, sy, w, h)
        return unless available? && valid_hwnd?(@hwnd)

        pos = [sx.round, sy.round, w.round, h.round]
        return if @visible && @last_pos == pos

        ok = win32[:set_window_pos].call(@hwnd, 0, pos[0], pos[1], pos[2], pos[3], SWP_NOACTIVATE | SWP_SHOWWINDOW)
        unless ok.zero?
          @visible = true
          @last_pos = pos
        end
        !ok.zero?
      rescue StandardError
        false
      end

      def hide
        return unless available? && @visible && valid_hwnd?(@hwnd)

        win32[:show_window].call(@hwnd, SW_HIDE)
        @visible = false
        @last_pos = nil
      rescue StandardError
        @visible = false
        @last_pos = nil
      end

      def destroy
        hide
        if available? && valid_hwnd?(@hwnd)
          win32[:destroy_window].call(@hwnd)
        end
        if available? && @current_bitmap && !@current_bitmap.to_i.zero?
          win32[:delete_object].call(@current_bitmap)
        end
        @hwnd = nil
        @owner_hwnd_int = nil
        @current_bitmap = nil
        @last_key = nil
        @bmp_w = nil
        @bmp_h = nil
        @visible = false
        @last_pos = nil
      rescue StandardError
        @hwnd = nil
        @owner_hwnd_int = nil
        @current_bitmap = nil
        @last_key = nil
        @visible = false
        @last_pos = nil
      end

      def render_bitmap(lines, dpi_scale, max_phys_w, cache_key)
        api = win32
        screen_dc = api[:get_dc].call(0)
        return nil if screen_dc.nil? || screen_dc.to_i.zero?

        mem_dc = api[:create_compatible_dc].call(screen_dc)
        return nil if mem_dc.nil? || mem_dc.to_i.zero?

        fonts = []
        measured = []
        max_text_w = 0

        lines.each do |line|
          text = line[:text].to_s.gsub(/[[:cntrl:]]/, ' ')
          px = -[(line[:size_px].to_f * dpi_scale).round, 11].max
          weight = line[:bold] ? 700 : 400
          font = api[:create_font_w].call(px, 0, 0, 0, weight, 0, 0, 0, 1, 0, 0, CLEARTYPE_QUALITY, 0, utf16('Segoe UI'))
          fonts << font
          old_f = api[:select_object].call(mem_dc, font)
          rc = [0, 0, 0, 0].pack('l4')
          w_str = utf16(text)
          api[:draw_text_w].call(mem_dc, w_str, -1, rc, DT_CALCRECT | DT_SINGLELINE | DT_NOPREFIX)
          api[:select_object].call(mem_dc, old_f)
          _l, _t, right, bottom = rc.unpack('l4')
          tw = [right, 1].max
          th = [bottom, (px.abs * 1.25).round].max
          max_text_w = tw if tw > max_text_w
          measured << { text: text, font: font, tw: tw, th: th, rgb: line[:rgb] || [255, 255, 255] }
        end

        pad_x = (14 * dpi_scale).round
        pad_y = (10 * dpi_scale).round
        row_gap = (4 * dpi_scale).round
        min_w = (220 * dpi_scale).round
        cap_w = (460 * dpi_scale).round
        bmp_w = [[max_text_w + (pad_x * 2), min_w].max, cap_w, max_phys_w].min
        return nil if bmp_w < 80

        text_sum_h = measured.inject(0) { |sum, item| sum + item[:th] }
        bmp_h = (pad_y * 2) + text_sum_h + (row_gap * [measured.length - 1, 0].max)
        return nil if bmp_h < 30

        new_bmp = api[:create_compatible_bitmap].call(screen_dc, bmp_w, bmp_h)
        return nil if new_bmp.nil? || new_bmp.to_i.zero?

        old_bmp = api[:select_object].call(mem_dc, new_bmp)
        corner = (10 * dpi_scale).round
        bg_brush = api[:create_solid_brush].call(colorref(*BG_RGB))
        border_pen = api[:create_pen].call(PS_SOLID, [dpi_scale.round, 1].max, colorref(*BORDER_RGB))

        bg_rect = [0, 0, bmp_w, bmp_h].pack('l4')
        api[:fill_rect].call(mem_dc, bg_rect, bg_brush)

        old_brush = api[:select_object].call(mem_dc, bg_brush)
        old_pen = api[:select_object].call(mem_dc, border_pen)
        api[:round_rect].call(mem_dc, 0, 0, bmp_w, bmp_h, corner, corner)
        api[:select_object].call(mem_dc, old_pen)
        api[:select_object].call(mem_dc, old_brush)

        api[:set_bk_mode].call(mem_dc, TRANSPARENT)
        cursor_y = pad_y
        text_right = bmp_w - pad_x

        measured.each do |item|
          old_f = api[:select_object].call(mem_dc, item[:font])
          api[:set_text_color].call(mem_dc, colorref(*item[:rgb]))
          rc = [pad_x, cursor_y, text_right, cursor_y + item[:th]].pack('l4')
          w_str = utf16(item[:text])
          api[:draw_text_w].call(mem_dc, w_str, -1, rc, DT_LEFT | DT_TOP | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX)
          api[:select_object].call(mem_dc, old_f)
          cursor_y += item[:th] + row_gap
        end

        api[:select_object].call(mem_dc, old_bmp)
        api[:send_message_w].call(@hwnd, STM_SETIMAGE, IMAGE_BITMAP, new_bmp.to_i)

        if @current_bitmap && !@current_bitmap.to_i.zero?
          api[:delete_object].call(@current_bitmap)
        end
        @current_bitmap = new_bmp

        rgn = api[:create_round_rect_rgn].call(0, 0, bmp_w + 1, bmp_h + 1, corner, corner)
        if rgn && !rgn.to_i.zero?
          applied = api[:set_window_rgn].call(@hwnd, rgn, 1)
          api[:delete_object].call(rgn) if applied.zero?
        end

        @bmp_w = bmp_w
        @bmp_h = bmp_h
        @last_key = cache_key
        [bmp_w, bmp_h]
      ensure
        api[:delete_object].call(border_pen) if defined?(border_pen) && border_pen && !border_pen.to_i.zero?
        api[:delete_object].call(bg_brush) if defined?(bg_brush) && bg_brush && !bg_brush.to_i.zero?
        if defined?(fonts) && fonts
          fonts.each { |f| api[:delete_object].call(f) if f && !f.to_i.zero? }
        end
        api[:delete_dc].call(mem_dc) if defined?(mem_dc) && mem_dc && !mem_dc.to_i.zero?
        api[:release_dc].call(0, screen_dc) if defined?(screen_dc) && screen_dc && !screen_dc.to_i.zero?
      end

      def ensure_window(owner_hwnd)
        owner_int = owner_hwnd.to_i
        if valid_hwnd?(@hwnd) && @owner_hwnd_int == owner_int
          return @hwnd
        end

        destroy if @hwnd
        ex_style = WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW
        style = WS_POPUP | SS_BITMAP
        hwnd = win32[:create_window_ex_w].call(
          ex_style,
          utf16('STATIC'),
          utf16(''),
          style,
          0, 0, 10, 10,
          owner_hwnd,
          0, 0, 0
        )
        return nil if hwnd.nil? || hwnd.to_i.zero?

        win32[:set_layered_window_attributes].call(hwnd, 0, 248, LWA_ALPHA)
        @hwnd = hwnd
        @owner_hwnd_int = owner_int
        @visible = false
        @last_pos = nil
        hwnd
      end

      def valid_hwnd?(hwnd)
        return false unless hwnd && !hwnd.to_i.zero?

        !win32[:is_window].call(hwnd).zero?
      end

      def window_dpi(hwnd)
        fn = win32[:get_dpi_for_window]
        return 96 unless fn

        dpi = fn.call(hwnd).to_i
        dpi.positive? ? dpi : 96
      rescue StandardError
        96
      end

      def colorref(r, g, b)
        (r.to_i & 0xFF) | ((g.to_i & 0xFF) << 8) | ((b.to_i & 0xFF) << 16)
      end

      def utf16(str)
        "#{str}\0".encode('UTF-16LE')
      end

      def win32
        return @win32 if defined?(@win32)

        user32 = Fiddle.dlopen('user32')
        gdi32 = Fiddle.dlopen('gdi32')
        x64 = Fiddle::SIZEOF_VOIDP == 8
        wparam_t = x64 ? Fiddle::TYPE_LONG_LONG : Fiddle::TYPE_LONG
        lparam_t = x64 ? Fiddle::TYPE_LONG_LONG : Fiddle::TYPE_LONG

        get_dpi_fn = begin
          Fiddle::Function.new(user32['GetDpiForWindow'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_UINT)
        rescue Fiddle::DLError
          nil
        end

        @win32 = {
          create_window_ex_w: Fiddle::Function.new(
            user32['CreateWindowExW'],
            [
              Fiddle::TYPE_ULONG, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_ULONG,
              Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT,
              Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP
            ],
            Fiddle::TYPE_VOIDP
          ),
          destroy_window: Fiddle::Function.new(user32['DestroyWindow'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          is_window: Fiddle::Function.new(user32['IsWindow'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          set_window_pos: Fiddle::Function.new(
            user32['SetWindowPos'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_UINT],
            Fiddle::TYPE_INT
          ),
          show_window: Fiddle::Function.new(user32['ShowWindow'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT),
          set_layered_window_attributes: Fiddle::Function.new(
            user32['SetLayeredWindowAttributes'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_ULONG, Fiddle::TYPE_CHAR, Fiddle::TYPE_ULONG],
            Fiddle::TYPE_INT
          ),
          send_message_w: Fiddle::Function.new(
            user32['SendMessageW'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_UINT, wparam_t, lparam_t],
            lparam_t
          ),
          set_window_rgn: Fiddle::Function.new(
            user32['SetWindowRgn'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT],
            Fiddle::TYPE_INT
          ),
          client_to_screen: Fiddle::Function.new(user32['ClientToScreen'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          get_dc: Fiddle::Function.new(user32['GetDC'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP),
          release_dc: Fiddle::Function.new(user32['ReleaseDC'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          fill_rect: Fiddle::Function.new(user32['FillRect'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          draw_text_w: Fiddle::Function.new(
            user32['DrawTextW'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_UINT],
            Fiddle::TYPE_INT
          ),
          get_dpi_for_window: get_dpi_fn,
          create_compatible_dc: Fiddle::Function.new(gdi32['CreateCompatibleDC'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP),
          delete_dc: Fiddle::Function.new(gdi32['DeleteDC'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          create_compatible_bitmap: Fiddle::Function.new(
            gdi32['CreateCompatibleBitmap'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_INT],
            Fiddle::TYPE_VOIDP
          ),
          select_object: Fiddle::Function.new(gdi32['SelectObject'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP),
          delete_object: Fiddle::Function.new(gdi32['DeleteObject'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_INT),
          create_solid_brush: Fiddle::Function.new(gdi32['CreateSolidBrush'], [Fiddle::TYPE_ULONG], Fiddle::TYPE_VOIDP),
          create_pen: Fiddle::Function.new(gdi32['CreatePen'], [Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_ULONG], Fiddle::TYPE_VOIDP),
          round_rect: Fiddle::Function.new(
            gdi32['RoundRect'],
            [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT],
            Fiddle::TYPE_INT
          ),
          create_round_rect_rgn: Fiddle::Function.new(
            gdi32['CreateRoundRectRgn'],
            [Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT],
            Fiddle::TYPE_VOIDP
          ),
          set_bk_mode: Fiddle::Function.new(gdi32['SetBkMode'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT),
          set_text_color: Fiddle::Function.new(gdi32['SetTextColor'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_ULONG], Fiddle::TYPE_ULONG),
          create_font_w: Fiddle::Function.new(
            gdi32['CreateFontW'],
            [
              Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT, Fiddle::TYPE_INT,
              Fiddle::TYPE_ULONG, Fiddle::TYPE_ULONG, Fiddle::TYPE_ULONG, Fiddle::TYPE_ULONG,
              Fiddle::TYPE_ULONG, Fiddle::TYPE_ULONG, Fiddle::TYPE_ULONG, Fiddle::TYPE_ULONG,
              Fiddle::TYPE_VOIDP
            ],
            Fiddle::TYPE_VOIDP
          )
        }
      rescue StandardError
        @win32 = nil
      end
    end
  end
end
