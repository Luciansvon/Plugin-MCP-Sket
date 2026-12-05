# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module Bima
  module CadOps
    NAME = 'CadOps Studio' unless const_defined?(:NAME, false)
    remove_const(:VERSION) if const_defined?(:VERSION, false)
    VERSION = '0.3.0'

    unless file_loaded?(__FILE__)
      extension = SketchupExtension.new(NAME, 'cadops_studio/main')
      extension.creator = 'B.I.M.A'
      extension.description = 'Visual CAD modeling studio: Bevel, Loft, Shell, Thicken, Deform, Boolean, Slice, Close Hole, Mirror, and Clean.'
      extension.version = VERSION
      Sketchup.register_extension(extension, true)
      file_loaded(__FILE__)
    end
  end
end
