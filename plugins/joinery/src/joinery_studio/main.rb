# frozen_string_literal: true

require_relative 'ui/dialog_controller'
require_relative 'ecosystem_bridge'

module Bima
  module JoineryStudio
    def self.open_panel
      (@dialog_controller ||= DialogController.new).show
    end

    def self.reload_panel
      @dialog_controller&.reload
    end

    unless file_loaded?(__FILE__)
      command = UI::Command.new(NAME) { open_panel }
      command.tooltip = 'Pratinjau bidang kontak'
      command.status_bar_text = 'Pilih dua grup atau komponen untuk melihat bidang kontak.'
      command.small_icon = File.join(__dir__, 'assets', 'joinery-16.png')
      command.large_icon = File.join(__dir__, 'assets', 'joinery-24.png')

      UI.menu('Extensions').add_item(command)
      @toolbar = UI::Toolbar.new(NAME)
      @toolbar.add_item(command)
      case @toolbar.get_last_state
      when TB_NEVER_SHOWN then @toolbar.show
      when TB_VISIBLE then @toolbar.restore
      end
      file_loaded(__FILE__)
    end

    EcosystemBridge.register!(open_panel: method(:open_panel), on_reload: method(:reload_panel))
  end
end
