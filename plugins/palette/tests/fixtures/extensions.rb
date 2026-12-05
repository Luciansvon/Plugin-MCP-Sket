# frozen_string_literal: true

class SketchupExtension
  attr_accessor :description, :version, :creator
  attr_reader :name, :path

  def initialize(name, path)
    @name = name
    @path = path
  end
end
