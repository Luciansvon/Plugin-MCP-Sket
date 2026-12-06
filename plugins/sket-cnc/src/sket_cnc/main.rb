# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'dialog_controller'
require_relative 'ecosystem_bridge'

module BimaPlugin_sket_cnc
  ICON_16 = File.join(__dir__, 'ui', 'icons', 'sket-cnc-16.png') unless const_defined?(:ICON_16, false)
  ICON_24 = File.join(__dir__, 'ui', 'icons', 'sket-cnc-24.png') unless const_defined?(:ICON_24, false)

  unless file_loaded?(__FILE__)
    cmd = UI::Command.new(NAME) { DialogController.open_panel }
    cmd.tooltip = 'Buka panel Sket CNC'
    cmd.status_bar_text = 'Siapkan papan, atur pisau, buat jalur potong dan kode mesin CNC.'
    cmd.small_icon = ICON_16 if File.file?(ICON_16)
    cmd.large_icon = ICON_24 if File.file?(ICON_24)

    toolbar = UI::Toolbar.new(NAME)
    toolbar.add_item(cmd)
    toolbar.restore

    UI.menu('Extensions').add_item(cmd)
    file_loaded(__FILE__)
  end

  EcosystemBridge.register!
end
