# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module Bima
  module JoineryStudio
    NAME = 'Joinery Studio' unless const_defined?(:NAME, false)
    remove_const(:VERSION) if const_defined?(:VERSION, false)
    VERSION = '0.2.1'

    unless file_loaded?(__FILE__)
      extension = SketchupExtension.new(NAME, 'joinery_studio/main')
      extension.creator = 'B.I.M.A'
      extension.description = 'Pratinjau, buat, dan edit sambungan furnitur parametrik.'
      extension.version = VERSION
      Sketchup.register_extension(extension, true)
      file_loaded(__FILE__)
    end
  end
end
