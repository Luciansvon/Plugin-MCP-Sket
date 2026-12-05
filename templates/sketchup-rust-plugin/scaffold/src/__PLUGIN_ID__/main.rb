# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'ecosystem_bridge'

module __RUBY_NAMESPACE__
  def self.show_backend_status
    capability = Backend.capabilities
    text = capability['available'] ? 'Backend Rust siap.' : "Status backend Rust: #{capability['reason']}"
    UI.messagebox("#{NAME}\n#{text}")
  end

  unless file_loaded?(__FILE__)
    UI.menu('Extensions').add_item(NAME) { show_backend_status }
    file_loaded(__FILE__)
  end

  EcosystemBridge.register!
end
