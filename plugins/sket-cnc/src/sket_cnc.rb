# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module BimaPlugin_sket_cnc
  remove_const(:NAME) if const_defined?(:NAME, false)
  remove_const(:VERSION) if const_defined?(:VERSION, false)
  NAME = 'Sket CNC'
  VERSION = '0.1.0'

  unless file_loaded?(__FILE__)
    extension = SketchupExtension.new(NAME, 'sket_cnc/main')
    extension.description = 'Pengaya CNC lengkap untuk SketchUp: penataan papan, mata pisau, jalur potong 2.5D, ukir V, potong dua sisi, dan ukir 3D.'
    extension.version = VERSION
    extension.creator = 'Bima'
    Sketchup.register_extension(extension, true)
    file_loaded(__FILE__)
  end
end
