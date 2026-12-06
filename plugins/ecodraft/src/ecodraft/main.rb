
# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'panel'
require_relative 'ecosystem_bridge'

module BimaPlugin_ecodraft
  def self.open_panel
    @previous_panels ||= []
    @previous_panels.select!(&:visible?)
    @previous_panels.each(&:retire)
    if !@panel&.visible? || @panel_version != VERSION
      if @panel&.visible?
        @panel.retire
        @previous_panels << @panel
      end
      @panel = Panel.new
      @panel_version = VERSION
    end
    @panel.show
  end

  def self.show_backend_status
    capability = Backend.capabilities
    text = capability['available'] ? 'Mesin gambar siap.' : "Mesin gambar belum siap (#{capability['reason']})."
    UI.messagebox("#{NAME}\n#{text}")
  end

  def self.build_panel_command
    cmd = UI::Command.new(NAME) { open_panel }
    cmd.tooltip = 'Buka papan gambar EcoDraft'
    cmd.status_bar_text = 'Buka papan gambar kerja 2D dan ekspor CAD EcoDraft.'
    cmd.menu_text = 'Buka papan gambar'
    assets_dir = File.join(__dir__, 'assets')
    svg_path = File.join(assets_dir, 'ecodraft.svg')
    if File.exist?(svg_path)
      cmd.small_icon = svg_path
      cmd.large_icon = svg_path
    else
      cmd.small_icon = File.join(assets_dir, 'ecodraft-16.png')
      cmd.large_icon = File.join(assets_dir, 'ecodraft-24.png')
    end
    cmd
  end

  unless file_loaded?(__FILE__)
    panel_cmd = build_panel_command
    menu = UI.menu('Extensions').add_submenu(NAME)
    menu.add_item(panel_cmd)
    menu.add_item('Status EcoDraft') { show_backend_status }
    if defined?(UI::Toolbar)
      @toolbar = UI::Toolbar.new(NAME)
      @toolbar.add_item(panel_cmd)
      case @toolbar.get_last_state
      when TB_NEVER_SHOWN
        @toolbar.show
      when TB_VISIBLE
        @toolbar.restore
      end
    end
    file_loaded(__FILE__)
  end

  EcosystemBridge.register!
end
