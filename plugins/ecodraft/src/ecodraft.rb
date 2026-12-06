# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module BimaPlugin_ecodraft
  remove_const(:NAME) if const_defined?(:NAME, false)
  remove_const(:VERSION) if const_defined?(:VERSION, false)
  NAME = "EcoDraft"
  VERSION = '0.3.1'

  unless file_loaded?(__FILE__)
    extension = SketchupExtension.new(NAME, 'ecodraft/main')
    extension.description = 'Papan gambar kerja furnitur dan ekspor CAD dari model SketchUp.'
    extension.version = VERSION
    extension.creator = 'Bima'
    Sketchup.register_extension(extension, true)
    file_loaded(__FILE__)
  end
end
