# frozen_string_literal: true

# SketchUp Extension Entry Point
require 'sketchup.rb'
require 'extensions.rb'

# Namespace module for the SketchUp Group Namer, Hover HUD, and Eye Visibility extension.
module PulginNamer
  remove_const(:PLUGIN_ID) if const_defined?(:PLUGIN_ID, false)
  PLUGIN_ID = 'pulgin_namer'.freeze
  remove_const(:PLUGIN_NAME) if const_defined?(:PLUGIN_NAME, false)
  PLUGIN_NAME = 'Sket Namer'.freeze
  remove_const(:PLUGIN_VERSION) if const_defined?(:PLUGIN_VERSION, false)
  PLUGIN_VERSION = '0.6.0'.freeze

  unless file_loaded?(__FILE__)
    loader_path = File.join(File.dirname(__FILE__), 'pulgin_namer', 'main.rb')
    extension = SketchupExtension.new(PLUGIN_NAME, loader_path)
    extension.description = 'Penamaan grup cepat, meteran sorot kursor 3D, kendali tampilan 3 tahap (Utuh/Tembus/Sembunyi), pemindai kerapian, dan integrasi ekosistem MCP.'
    extension.version = PLUGIN_VERSION
    extension.creator = 'shint'
    Sketchup.register_extension(extension, true)
    file_loaded(__FILE__)
  end
end
