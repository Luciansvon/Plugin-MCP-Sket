# frozen_string_literal: true

require 'sketchup.rb'
require 'extensions.rb'

module Luciansvon
  module SketchUpMcp
    VERSION = '0.7.0'
    NAME = 'SketchUp MCP'

    unless file_loaded?(__FILE__)
      extension = SketchupExtension.new(NAME, File.join(__dir__, 'luciansvon_sketchup_mcp', 'main'))
      extension.description = 'Connect a local MCP client to the active SketchUp model.'
      extension.version = VERSION
      extension.creator = 'Luciansvon'
      Sketchup.register_extension(extension, true)
      file_loaded(__FILE__)
    end
  end
end
