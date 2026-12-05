# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module __RUBY_NAMESPACE__
  remove_const(:NAME) if const_defined?(:NAME, false)
  remove_const(:VERSION) if const_defined?(:VERSION, false)
  NAME = __DISPLAY_NAME_LITERAL__
  VERSION = '0.1.0'

  unless file_loaded?(__FILE__)
    extension = SketchupExtension.new(NAME, '__PLUGIN_ID__/main')
    extension.description = 'Pengaya SketchUp dengan backend Rust lokal.'
    extension.version = VERSION
    extension.creator = 'Bima'
    Sketchup.register_extension(extension, true)
    file_loaded(__FILE__)
  end
end
