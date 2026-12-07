# frozen_string_literal: true

require_relative '../config/constants'
require_relative '../engines/bevel_profiles'
require_relative 'tool_preview_content'

module Bima
  module CadOps
    if defined?(Sketchup::Overlay)
      class ProfilePreviewOverlay < Sketchup::Overlay
        ID = 'bima.cadops_studio.profile_preview'.freeze unless const_defined?(:ID, false)
        WIDTH = 216 unless const_defined?(:WIDTH, false)
        HEIGHT = 154 unless const_defined?(:HEIGHT, false)
        MARGIN = 16 unless const_defined?(:MARGIN, false)
        PALETTES = {
          'light' => { background: [249, 250, 253], header: [233, 237, 244], border: [151, 161, 177],
                       grid: [222, 228, 239], dimension: [79, 91, 109], text: [24, 33, 47], curve: [20, 82, 222] },
          'dark' => { background: [24, 31, 43], header: [32, 41, 56], border: [76, 89, 112],
                      grid: [45, 57, 74], dimension: [151, 167, 191], text: [234, 239, 248], curve: [88, 157, 255] }
        }.freeze unless const_defined?(:PALETTES, false)

        def initialize
          super(ID, 'CadOps Tool Preview', description: 'Shows the current tool in Ribbon mode.')
        end

        def update(state, bevel_params)
          theme = state.fetch('theme')
          content = ToolPreviewContent.build(state)
          key = [theme, content || bevel_params]
          return false if key == @state_key

          @content = content
          @title = content ? content.fetch(:title) : 'Profile Preview'
          update_profile(bevel_params) unless content
          @colors = PALETTES.fetch(theme, PALETTES['light']).transform_values { |rgb| Sketchup::Color.new(*rgb) }
          @viewport = nil
          @state_key = key
          true
        end

        def draw(view)
          return unless @title

          width = view.vpwidth
          height = view.vpheight
          return if width < WIDTH + 2 * MARGIN || height < HEIGHT + 2 * MARGIN

          layout(view, width, height) if @viewport != [width, height]

          view.line_width = 1
          view.line_stipple = ''
          view.drawing_color = @colors[:background]
          view.draw2d(GL_QUADS, @card)
          view.drawing_color = @colors[:header]
          view.draw2d(GL_QUADS, @header)
          view.drawing_color = @colors[:border]
          view.draw2d(GL_LINE_LOOP, @card)
          view.draw_text(@title_position, @title, @title_options)

          if @content
            draw_operation(view)
          else
            draw_profile(view)
          end
        end

        private

        def update_profile(params)
          @width_mm = params[:offset_w] * MM_PER_INCH
          @height_mm = params[:offset_h] * MM_PER_INCH
          @profile_points = Engines::BevelProfiles.points_for(
            params[:profile_id], segments: params[:segments], flip: params[:flip], invert: params[:invert]
          )
          @width_label = format('W: %.4g mm', @width_mm)
          @height_label = format('H: %.4g mm', @height_mm)
        end

        def draw_profile(view)
          view.drawing_color = @colors[:grid]
          view.draw2d(GL_LINES, @grid)
          view.drawing_color = @colors[:dimension]
          view.line_stipple = '-'
          view.draw2d(GL_LINES, @guides)
          view.line_stipple = ''
          view.line_width = 2
          view.drawing_color = @colors[:curve]
          view.draw2d(GL_LINE_STRIP, @curve)
          view.line_width = 1

          view.draw_text(@width_position, @width_label, @width_options)
          view.draw_text(@height_position, @height_label, @height_options)
        end

        def draw_operation(view)
          @operation_paths.each do |role, points|
            view.drawing_color = @colors.fetch(role == :result ? :curve : :dimension)
            view.line_width = role == :result ? 2 : 1
            view.line_stipple = role == :axis ? '-' : ''
            view.draw2d(GL_LINE_STRIP, points)
          end
          view.line_width = 1
          view.line_stipple = ''
          @operation_labels.each do |label, position|
            view.draw_text(position, label, @operation_label_options)
          end
          view.draw_text(@detail_position, @content.fetch(:detail), @detail_options)
        end

        def layout(view, width, height)
          @viewport = [width, height]
          left = width - WIDTH - MARGIN
          top = height - HEIGHT - MARGIN
          right = left + WIDTH
          bottom = top + HEIGHT
          @card = rectangle(left, top, right, bottom)
          @header = rectangle(left, top, right, top + 26)
          @title_position = Geom::Point3d.new(left + 10, top + 6, 0)
          @title_options = text_options(view, 13, bold: true, color: @colors[:text])

          if @content
            layout_operation(view, left, top, bottom)
          else
            layout_profile(view, left, top, right, bottom)
          end
        end

        def layout_operation(view, left, top, bottom)
          origin_x = left + 21
          origin_y = top + 32
          chart_width = WIDTH - 42
          chart_height = HEIGHT - 65
          @operation_paths = @content.fetch(:paths).map do |role, points|
            [role, points.map { |x, y| [origin_x + x * chart_width, origin_y + y * chart_height, 0] }]
          end
          @operation_labels = @content.fetch(:labels, []).map do |label, x, y|
            [label, Geom::Point3d.new(origin_x + x * chart_width, origin_y + y * chart_height, 0)]
          end
          @detail_position = Geom::Point3d.new(left + 10, bottom - 21, 0)
          @detail_options = text_options(view, 11, color: @colors[:text])
          @operation_label_options = text_options(view, 10, bold: true, color: @colors[:dimension])
        end

        def layout_profile(view, left, top, right, bottom)
          grid_left = left + 68
          grid_right = right - 12
          grid_top = top + 46
          grid_bottom = bottom - 12
          @grid = []
          9.times do |index|
            x = grid_left + (grid_right - grid_left) * index / 8.0
            @grid.concat([[x, grid_top, 0], [x, grid_bottom, 0]])
          end
          7.times do |index|
            y = grid_top + (grid_bottom - grid_top) * index / 6.0
            @grid.concat([[grid_left, y, 0], [grid_right, y, 0]])
          end

          scale = [(grid_right - grid_left - 8) / @width_mm, (grid_bottom - grid_top - 8) / @height_mm].min
          plot_width = [@width_mm * scale, 1.0].max
          plot_height = [@height_mm * scale, 1.0].max
          plot_left = grid_left + (grid_right - grid_left - plot_width) / 2.0
          plot_bottom = grid_bottom - 2
          plot_top = plot_bottom - plot_height
          plot_right = plot_left + plot_width
          @guides = [[plot_left, plot_top - 3, 0], [plot_right, plot_top - 3, 0],
                     [plot_left - 3, plot_top, 0], [plot_left - 3, plot_bottom, 0]]
          @curve = @profile_points.map { |u, v| [plot_left + u * plot_width, plot_top + v * plot_height, 0] }

          @width_position = Geom::Point3d.new((grid_left + grid_right) / 2.0, top + 30, 0)
          @height_position = Geom::Point3d.new(grid_left - 6, (grid_top + grid_bottom) / 2.0 - 6, 0)
          @width_options = text_options(view, 11, color: @colors[:dimension]).merge(align: TextAlignCenter)
          @height_options = @width_options.merge(align: TextAlignRight)
        end

        def rectangle(left, top, right, bottom)
          [[left, top, 0], [right, top, 0], [right, bottom, 0], [left, bottom, 0]]
        end

        def text_options(view, pixels, bold: false, color:)
          options = { font: 'Segoe UI', bold: bold, color: color, vertical_align: TextVerticalAlignBoundsTop }
          if Sketchup.version.to_i >= 25
            options[:pixel_size] = (pixels * UI.scale_factor(view)).round
          else
            options[:size] = Sketchup.platform == :platform_win ? (pixels * 0.75).round : pixels
          end
          options
        end
      end
    end
  end
end
