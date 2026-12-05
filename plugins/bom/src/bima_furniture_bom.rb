# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module BimaFurnitureBom
  remove_const(:VERSION) if const_defined?(:VERSION, false)
  VERSION = '0.2.1'
  NAME = 'BOM Workshop' unless const_defined?(:NAME, false)

  unless file_loaded?(__FILE__)
    extension = SketchupExtension.new(NAME, 'bima_furniture_bom/main')
    extension.version = VERSION
    extension.creator = 'Luciansvon'
    extension.description = 'Daftar potong, belanja, finishing, dan estimasi HPP dari model SketchUp.'
    Sketchup.register_extension(extension, true)
    file_loaded(__FILE__)
  end
end
