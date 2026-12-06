# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'board_dimensions'
require_relative 'solid_exporter'
require_relative 'solver_installer'
require_relative 'stress_overlay'
require_relative 'panel_dialog'
require_relative 'ecosystem_bridge'

module Luciansvon
  module StressTest
    class << self
      attr_reader :toolbar, :cek_dimensi_command
    end

    def self.check_selected_board_dimensions(model = Sketchup.active_model)
      return nil if model.nil?

      PanelDialog.show_or_refresh
    end

    def self.build_command
      cmd = UI::Command.new('Buka Studio') { check_selected_board_dimensions }
      cmd.tooltip = 'Buka StressTest Studio'
      cmd.status_bar_text = 'Periksa ukuran dan jalankan simulasi beban.'
      cmd.menu_text = 'Buka Studio'

      icons_dir = File.join(__dir__, 'icons')
      if Sketchup.platform == :platform_win
        svg_path = File.join(icons_dir, 'cek_dimensi.svg')
        cmd.small_icon = svg_path
        cmd.large_icon = svg_path
      else
        cmd.small_icon = File.join(icons_dir, 'cek_dimensi_small.png')
        cmd.large_icon = File.join(icons_dir, 'cek_dimensi_large.png')
      end

      cmd
    end

    unless file_loaded?(__FILE__)
      cmd = build_command
      UI.menu('Extensions').add_submenu('StressTest').add_item(cmd)

      toolbar = UI::Toolbar.new('StressTest')
      toolbar.add_item(cmd)
      if toolbar.get_last_state == TB_NEVER_SHOWN
        toolbar.show
      else
        toolbar.restore
      end

      @cek_dimensi_command = cmd
      @toolbar = toolbar
      file_loaded(__FILE__)
    end

    EcosystemBridge.register!
  end
end
