# frozen_string_literal: true

require_relative 'core/ecosystem_bridge'
require_relative 'ui/dialog_controller'

module Luciansvon
  module PaletteCraftSU
    def self.open_panel
      @panel ||= DialogController.new
      @panel.show
    end

    def self.handle_external_model_change(_model = nil, _command = nil)
      @panel&.refresh(reload_presets: false)
    end

    def self.handle_hot_reload
      @panel&.reload_ui!
    end

    def self.register_ecosystem
      EcosystemBridge.register!(
        method(:open_panel),
        on_model_changed: method(:handle_external_model_change),
        on_reload: method(:handle_hot_reload)
      )
    end

    unless file_loaded?(__FILE__)
      command = UI::Command.new(NAME) { open_panel }
      command.tooltip = "Buka #{NAME}"
      command.small_icon = File.join(__dir__, 'ui', 'icons', 'palette-16.png')
      command.large_icon = File.join(__dir__, 'ui', 'icons', 'palette-24.png')
      UI.menu('Extensions').add_item(command)

      @toolbar = UI::Toolbar.new(NAME)
      @toolbar.add_item(command)
      case @toolbar.get_last_state
      when TB_NEVER_SHOWN then @toolbar.show
      when TB_VISIBLE then @toolbar.restore
      end

      file_loaded(__FILE__)
    end

    register_ecosystem
  end
end
