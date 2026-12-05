# frozen_string_literal: true

# Interactive viewport tool rendering hover HUD cards, quick rename, drop-to-surface, context menu, and click-sequence naming.
module PulginNamer
  module Viewport
    class HudTool
      KEY_ENTER = 13
      KEY_ESC = 27
      KEY_D_UPPER = 68
      KEY_D_LOWER = 100
      KEY_R_UPPER = 82
      KEY_R_LOWER = 114
      KEY_F2 = 113

      def initialize(sequence_config: nil, on_sequence_changed: nil, on_model_edited: nil, on_active_changed: nil)
        @sequence_config = sequence_config
        @on_sequence_changed = on_sequence_changed
        @on_model_edited = on_model_edited
        @on_active_changed = on_active_changed
      end

      def update_sequence_mode(config)
        @sequence_config = config
        view = Sketchup.active_model&.active_view
        update_status_text
        view&.invalidate
      end

      def activate
        reset_hover
        @cursor_x = 24
        @cursor_y = 24
        @cache = {}
        @on_active_changed&.call(true)
        update_status_text
      end

      def deactivate(view)
        if @sequence_config
          @sequence_config = nil
          @on_sequence_changed&.call(nil)
        end
        @on_active_changed&.call(false)
        reset_hover
        Sketchup.set_status_text('')
        view&.invalidate
      end

      def suspend(view)
        view&.invalidate
      end

      def resume(view)
        @cache&.clear
        update_status_text
        view&.invalidate
      end

      def onCancel(_reason, view)
        if @sequence_config
          @sequence_config = nil
          @on_sequence_changed&.call(nil)
          update_status_text
          view&.invalidate
        else
          Sketchup.active_model&.select_tool(nil)
        end
      end

      def onMouseMove(_flags, x, y, view)
        @cursor_x = x
        @cursor_y = y
        ph = view.pick_helper
        ph.do_pick(x, y)
        picked_path = pick_container_path(ph)

        if picked_path
          leaf = picked_path.leaf
          path_str = Core::Inspector.instance_path_string(picked_path, leaf.persistent_id)
          if !@hovered.equal?(leaf) || @hovered_path != path_str
            @hovered = leaf
            @hovered_instance_path = picked_path
            @hovered_path = path_str
            @loose_hover = false
            @flash_message = nil
            @info = cached_inspect(picked_path, path_str, view.model)
          end
        else
          best = ph.best_picked
          loose = best && (best.is_a?(Sketchup::Edge) || best.is_a?(Sketchup::Face))
          if @hovered || @loose_hover != !!loose
            reset_hover
            @loose_hover = !!loose
          end
        end

        view.invalidate
      end

      def onLButtonDown(_flags, _x, _y, view)
        model = view.model
        return unless model && model.valid?

        if @sequence_config && @hovered && @hovered.valid?
          apply_sequential_name(model, view)
          return
        end

        unless @hovered && @hovered.valid?
          model.selection.clear
          view.invalidate
          return
        end

        active_set = model.respond_to?(:active_entities) ? model.active_entities : model.entities
        target = if active_set.include?(@hovered)
                   @hovered
                 elsif @hovered_instance_path
                   @hovered_instance_path.to_a.reverse.find { |ent| ent.valid? && active_set.include?(ent) }
                 end

        model.selection.clear
        if target && target.valid?
          model.selection.add(target)
          unless target.equal?(@hovered)
            @flash_message = "Dipilih induk: #{Core::Inspector.display_name(target)} (klik 2x untuk edit isi)"
          end
        end
        view.invalidate
      end

      def onKeyDown(key, _repeat, _flags, view)
        if [KEY_F2, KEY_ENTER, KEY_R_UPPER, KEY_R_LOWER].include?(key)
          trigger_quick_rename(view)
          return true
        end

        if [KEY_D_UPPER, KEY_D_LOWER].include?(key)
          trigger_drop_to_surface(view)
          return true
        end

        if key == KEY_ESC
          onCancel(0, view)
          return true
        end

        false
      end

      def getMenu(menu)
        view = Sketchup.active_model&.active_view
        model = Sketchup.active_model
        if @hovered && @hovered.valid? && model && model.valid?
          target = @hovered
          target_path = @hovered_instance_path
          target_path_str = @hovered_path

          menu.add_item('Ganti Nama Cepat (F2 / Enter)') { trigger_quick_rename(view) if view }
          menu.add_item('Jatuhkan ke Permukaan (D)') { trigger_drop_to_surface(view) if view }
          menu.add_separator

          vis_sub = menu.add_submenu('Ubah Tampilan')
          vis_sub.add_item('Tembus Pandang (Rangka Biru)') do
            apply_context_visibility(model, target, 'ghost', view)
          end
          vis_sub.add_item('Sembunyikan') do
            apply_context_visibility(model, target, 'hidden', view)
          end
          vis_sub.add_item('Utuh') do
            apply_context_visibility(model, target, 'solid', view)
          end

          menu.add_item('Isolasi Objek Ini') do
            res = Core::VisibilityManager.isolate_targets(model, [target_path || target_path_str || target])
            @flash_message = res[:ok] ? 'Objek diisolasi' : res[:message]
            PulginNamer.refresh_overlay_for(model)
            @on_model_edited&.call
            view&.invalidate
          end
        end

        if @sequence_config
          menu.add_separator if @hovered && @hovered.valid?
          menu.add_item('Hentikan Mode Klik Urut') do
            @sequence_config = nil
            @on_sequence_changed&.call(nil)
            update_status_text
            view&.invalidate
          end
        end
        true
      end

      def draw(view)
        draw_mode_banner(view) if @sequence_config

        if @loose_hover
          draw_card(
            view,
            'Geometri Lepas',
            'Belum dibungkus grup atau komponen',
            nil,
            nil,
            'Saran: pilih lalu Make Group agar rapi'
          )
          return
        end

        return unless @info && @hovered && @hovered.valid?

        dims = "#{@info[:width]} x #{@info[:depth]} x #{@info[:height]}"
        dims = "#{dims}  |  #{@info[:material]}" if @info[:material]
        title = @info[:locked] ? "#{@info[:name]} [Terkunci]" : @info[:name]
        context = @info[:context].empty? ? nil : "Jalur: #{@info[:context]}"

        drop_line = nil
        if (drop = @info[:drop_info])
          drop_line = case drop[:status]
                      when :grounded
                        'Posisi: Menempel rapi'
                      when :floating
                        "Posisi: Melayang #{drop[:gap_mm]} mm (tekan D)"
                      when :below_ground
                        "Posisi: Tembus #{drop[:gap_mm]} mm (tekan D)"
                      end
        end

        warnings = []
        warnings << 'Skala sumbu tidak seragam' if @info[:non_uniform_scale]
        warnings << 'Ukuran desimal janggal' if @info[:odd_dimension]
        if @flash_message
          hint = @flash_message
        elsif warnings.any?
          hint = warnings.join(' | ')
        elsif @sequence_config
          next_name = Core::Namer.format_sequence(@sequence_config[:prefix], @sequence_config[:index], @sequence_config[:digits])
          hint = "Klik untuk menamai: #{next_name}"
        else
          hint = 'F2/Klik kanan: ganti nama | D: jatuhkan'
        end

        draw_card(view, title, dims, context, drop_line, hint, warning: warnings.any?)
      end

      private

      def reset_hover
        @hovered = nil
        @hovered_instance_path = nil
        @hovered_path = nil
        @info = nil
        @loose_hover = false
        @flash_message = nil
      end

      def update_status_text
        if @sequence_config
          next_name = Core::Namer.format_sequence(@sequence_config[:prefix], @sequence_config[:index], @sequence_config[:digits])
          Sketchup.set_status_text("Sket Namer [Klik Urut]: klik objek untuk menamai #{next_name} (Esc keluar mode).")
        else
          Sketchup.set_status_text('Sket Namer [Sorot 3D]: arahkan kursor, F2/Enter ganti nama, D jatuhkan, klik kanan menu.')
        end
      end

      def pick_container_path(ph)
        best = ph.best_picked
        if best
          ph.count.times do |idx|
            path = ph.path_at(idx)
            next unless path

            arr = path.to_a
            next unless arr.any? { |ent| ent.equal?(best) }

            leaf = arr.reverse.find { |ent| Core::Inspector.container_entity?(ent) }
            return build_subpath(path, leaf) if leaf
          end
          return Sketchup::InstancePath.new([best]) if Core::Inspector.container_entity?(best)
        end

        ph.count.times do |idx|
          path = ph.path_at(idx)
          next unless path

          leaf = path.to_a.reverse.find { |ent| Core::Inspector.container_entity?(ent) }
          return build_subpath(path, leaf) if leaf
        end
        nil
      rescue StandardError
        best && Core::Inspector.container_entity?(best) ? Sketchup::InstancePath.new([best]) : nil
      end

      def build_subpath(path, leaf)
        arr = path.to_a
        cut_idx = arr.rindex(leaf)
        return Sketchup::InstancePath.new([leaf]) unless cut_idx

        Sketchup::InstancePath.new(arr[0..cut_idx])
      end

      def cached_inspect(instance_path, path_str, model)
        leaf = instance_path.leaf
        tr_key = instance_path.respond_to?(:transformation) ? instance_path.transformation.to_a : []
        key = [leaf.entityID, path_str, leaf.name, tr_key]
        return @cache[key] if @cache.key?(key)

        parents = instance_path.to_a[0...-1].map { |e| Core::Inspector.display_name(e) }
        info = Core::Inspector.inspect_entity(leaf, instance_path: instance_path, context_names: parents)
        if info
          info[:drop_info] = Core::Inspector.drop_distance_info(model, leaf, instance_path: instance_path)
        end
        @cache.clear if @cache.length > 250
        @cache[key] = info
        info
      end

      def refresh_hovered_info(model)
        return unless @hovered && @hovered.valid?

        parents = @hovered_instance_path ? @hovered_instance_path.to_a[0...-1].map { |e| Core::Inspector.display_name(e) } : []
        @info = Core::Inspector.inspect_entity(@hovered, instance_path: @hovered_instance_path, context_names: parents)
        if @info
          @info[:drop_info] = Core::Inspector.drop_distance_info(model, @hovered, instance_path: @hovered_instance_path)
        end
      end

      def apply_sequential_name(model, view)
        new_name = Core::Namer.format_sequence(
          @sequence_config[:prefix],
          @sequence_config[:index],
          @sequence_config[:digits]
        )
        res = Core::Namer.rename_entity(model, @hovered, new_name)
        if res[:ok]
          @sequence_config[:index] = @sequence_config[:index].to_i + 1
          @flash_message = "Tersimpan: #{new_name}"
          @cache.clear
          refresh_hovered_info(model)
          @on_sequence_changed&.call(@sequence_config)
          @on_model_edited&.call
        else
          @flash_message = res[:message]
        end
        update_status_text
        view.invalidate
      end

      def trigger_quick_rename(view)
        return unless @hovered && @hovered.valid?

        model = view.model
        return unless model && model.valid?

        current = @hovered.name.to_s.strip
        current = Core::Inspector.display_name(@hovered) if current.empty?
        answer = UI.inputbox(['Nama baru:'], [current], 'Sket Namer - Ganti Nama Cepat')
        return unless answer && answer[0]

        res = Core::Namer.rename_entity(model, @hovered, answer[0])
        if res[:ok]
          @flash_message = "Diubah: #{res[:name]}"
          @cache.clear
          refresh_hovered_info(model)
          @on_model_edited&.call
        else
          @flash_message = res[:message]
          Sketchup.set_status_text(res[:message])
        end
        view.invalidate
      end

      def trigger_drop_to_surface(view)
        return unless @hovered && @hovered.valid?

        model = view.model
        return unless model && model.valid?

        res = Core::Namer.drop_to_surface(model, @hovered, instance_path: @hovered_instance_path)
        @flash_message = res[:message]
        if res[:ok] && res[:moved]
          @cache.clear
          refresh_hovered_info(model)
          @on_model_edited&.call
        end
        view.invalidate
      end

      def apply_context_visibility(model, target, state, view)
        res = Core::VisibilityManager.apply_state(model, target, state)
        if res[:ok]
          PulginNamer.refresh_overlay_for(model)
          @cache.clear
          reset_hover if state != 'solid'
          @on_model_edited&.call
        else
          @flash_message = res[:message]
        end
        view&.invalidate
      end

      def draw_mode_banner(view)
        next_name = Core::Namer.format_sequence(@sequence_config[:prefix], @sequence_config[:index], @sequence_config[:digits])
        text = "Mode Klik Urut Aktif -> Berikutnya: #{next_name} (Esc keluar)"
        opts = ObjectFocus.text_options(bold: true, size_px: 14, color: 'white')
        tw, th = ObjectFocus.safe_text_bounds(view, text, opts)
        box_h = [th + 14, 32].max.round
        w = [tw + 28, view.vpwidth - 24, 520].min.round
        return if w < 120

        x = 12
        y = 12
        view.drawing_color = Sketchup::Color.new(15, 76, 156, 245)
        view.draw2d(GL_QUADS, [[x, y, 0], [x + w, y, 0], [x + w, y + box_h, 0], [x, y + box_h, 0]])
        view.draw_text(Geom::Point3d.new(x + 14, y + 7, 0), text, opts)
      end

      def draw_card(view, title, line2, line3, line4, line5, warning: false)
        lines = [
          { text: title, bold: true, size_px: 15, color: 'white' },
          { text: line2, bold: false, size_px: 13, color: Sketchup::Color.new(212, 228, 250) }
        ]
        lines << { text: line3, bold: false, size_px: 12, color: Sketchup::Color.new(172, 200, 234) } if line3 && !line3.empty?
        lines << { text: line4, bold: false, size_px: 12, color: Sketchup::Color.new(188, 236, 212) } if line4 && !line4.empty?
        if line5 && !line5.empty?
          lines << {
            text: line5,
            bold: false,
            size_px: 12,
            color: warning ? Sketchup::Color.new(255, 218, 112) : Sketchup::Color.new(150, 215, 255)
          }
        end

        max_text_w = 0
        line_steps = lines.map do |item|
          opts = ObjectFocus.text_options(bold: item[:bold], size_px: item[:size_px], color: item[:color])
          tw, th = ObjectFocus.safe_text_bounds(view, item[:text], opts)
          max_text_w = tw if tw > max_text_w
          [th + 5, item[:size_px] + 6, 19].max
        end

        pad_x = 14
        pad_y = 10
        card_w = [[max_text_w + (pad_x * 2), 260].max, 440, view.vpwidth - 24].min.round
        card_h = ((pad_y * 2) + line_steps.sum).round
        return if card_w < 100 || view.vpheight < card_h + 16

        x = (@cursor_x + 20).clamp(12, view.vpwidth - card_w - 12).round
        y = (@cursor_y + 20).clamp(12, view.vpheight - card_h - 12).round

        view.drawing_color = Sketchup::Color.new(12, 28, 54, 248)
        view.draw2d(GL_QUADS, [[x, y, 0], [x + card_w, y, 0], [x + card_w, y + card_h, 0], [x, y + card_h, 0]])
        view.line_width = 1
        view.drawing_color = Sketchup::Color.new(72, 148, 252, 235)
        view.draw2d(
          GL_LINE_LOOP,
          [[x, y, 0], [x + card_w, y, 0], [x + card_w, y + card_h, 0], [x, y + card_h, 0]]
        )

        text_w = card_w - (pad_x * 2)
        cursor_y = y + pad_y
        lines.each_with_index do |item, idx|
          opts = ObjectFocus.text_options(bold: item[:bold], size_px: item[:size_px], color: item[:color])
          ObjectFocus.draw_line(view, x + pad_x, cursor_y, item[:text], text_w, opts)
          cursor_y += line_steps[idx]
        end
      end
    end
  end
end
