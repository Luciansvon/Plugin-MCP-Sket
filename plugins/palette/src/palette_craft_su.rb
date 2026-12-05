# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module Luciansvon
  module PaletteCraftSU
    %i[ID NAME VERSION DESCRIPTION].each do |const_name|
      remove_const(const_name) if const_defined?(const_name, false)
    end

    ID = 'palette_craft_su'
    NAME = 'plugin-palleteGen'
    VERSION = '1.0.0'
    DESCRIPTION = 'Eksplorasi warna, serat UV, katalog produksi, dan kartu spesifikasi furnitur di SketchUp.'

    unless file_loaded?(__FILE__)
      extension = SketchupExtension.new(NAME, 'palette_craft_su/main')
      extension.version = VERSION
      extension.creator = 'Luciansvon'
      extension.description = DESCRIPTION
      Sketchup.register_extension(extension, true)
      file_loaded(__FILE__)
    end
  end
end
