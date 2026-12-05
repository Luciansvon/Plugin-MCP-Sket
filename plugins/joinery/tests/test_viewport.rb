# frozen_string_literal: true

require 'json'
require 'minitest/autorun'

module JoineryViewportFixtures
  Transform = Struct.new(:to_a) do
    def *(other)
      columns = to_a.each_slice(4).to_a
      self.class.new(other.to_a.each_slice(4).flat_map do |column|
        4.times.map { |row| 4.times.sum { |index| columns[index][row] * column[index] } }
      end)
    end
  end

  Definition = Struct.new(:name, :bounds)
  Instance = Struct.new(:model, :parent, :name, :definition, :transformation, :persistent_id, :valid?)

  class PickHelper
    attr_accessor :best_picked, :routes

    def do_pick(_x, _y)
      count
    end

    def count
      Array(routes).length
    end

    def path_at(index)
      routes.fetch(index).first
    end

    def depth_at(index)
      routes.fetch(index).last
    end
  end

  class View
    attr_reader :pick_helper, :draws
    attr_accessor :line_width, :line_stipple, :drawing_color

    def initialize
      @pick_helper = PickHelper.new
      @draws = []
    end

    def invalidate; end

    def draw(mode, points)
      @draws << [:world, mode, points.map(&:to_a)]
    end

    def draw2d(mode, points)
      @draws << [:screen, mode, points.map(&:to_a)]
    end

    def camera
      Struct.new(:eye, :direction).new(Geom::Point3d.new(0, 0, 20), Geom::Point3d.new(0, 0, -1))
    end

    def screen_coords(point)
      point
    end
  end

  class Model
    attr_reader :active_view
    attr_accessor :selection, :active_path

    def initialize
      @active_view = View.new
      @selection = []
    end

    def select_tool(tool)
      @tool&.deactivate(active_view)
      @tool = tool
      @tool&.activate
    end
  end
end

module Sketchup
  Group = Class.new(JoineryViewportFixtures::Instance)
  ComponentInstance = Class.new(JoineryViewportFixtures::Instance)
  Color = Struct.new(:red, :green, :blue, :alpha)

  def self.set_status_text(text)
    @status_text = text
  end

  def self.status_text
    @status_text
  end

  class InstancePath
    def initialize(entities)
      @entities = entities.dup
    end

    def ==(other)
      to_a == other.to_a
    end

    def to_a
      @entities.dup
    end

    def transformation
      @entities.map(&:transformation).reduce(:*)
    end

    def persistent_id_path
      @entities.map(&:persistent_id).join('.')
    end
  end
end

module Geom
  Point3d = Struct.new(:x, :y, :z) do
    def vector_to(other)
      self.class.new(other.x - x, other.y - y, other.z - z)
    end

    def dot(other)
      (x * other.x) + (y * other.y) + (z * other.z)
    end
  end

  class BoundingBox
    attr_reader :min, :max, :points

    def initialize(min = nil, max = nil)
      @min = Point3d.new(*min) if min
      @max = Point3d.new(*max) if max
      @points = []
    end

    def add(points)
      @points.concat(points)
    end

    def valid?
      !min.nil? && !max.nil?
    end
  end
end

GL_LINES = 1
GL_LINE_LOOP = 2
GL_POLYGON = 9

require_relative '../src/joinery_studio/tools/joinery_tool'

class JoineryViewportTest < Minitest::Test
  Tools = Bima::JoineryStudio::Tools
  Fixtures = JoineryViewportFixtures

  def setup
    @model = Fixtures::Model.new
    @view = @model.active_view
    @states = []
    @tool = Tools::JoineryTool.new(model: @model, on_state: ->(state) { @states << state })
    @face = Object.new
    @next_id = 0
  end

  def test_hover_and_click_use_the_frontmost_route_under_the_native_pick
    frame = instance('Rangka', transformation: transform(origin: [10, 0, 0]))
    front = instance('Rel depan', parent: frame.definition)
    back = instance('Rel belakang', parent: frame.definition, transformation: transform(origin: [4, 0, 0]))
    other = instance('Komponen lain')
    set_pick(frame, [[other, @face], 0], [[frame, back, @face], 20], [[frame, front, @face], 5])
    @model.select_tool(@tool)

    4.times { @tool.onMouseMove(0, 0, 0, @view) }
    assert_equal 1, @states.length
    assert_equal 'pick_host', @states.last[:phase]
    @tool.draw(@view)
    assert_includes @view.draws.first.last, [10.0, 0.0, 0.0]

    @tool.onMouseLeave(@view)
    @view.draws.clear
    @tool.draw(@view)
    assert_empty @view.draws

    @tool.onLButtonDown(0, 0, 0, @view)
    assert_equal 'Rangka › Rel depan', @states.last[:host]
    assert_equal 'pick_guest', @states.last[:phase]
  end

  def test_repeated_definition_occurrences_are_distinct_and_tab_keeps_the_world_patch
    first = instance('Kabinet')
    second = instance('Kabinet', definition: first.definition, transformation: transform(origin: [2, 0, 0]))
    shared = instance('Rel', parent: first.definition)
    @model.select_tool(@tool)

    click(first, first, shared, @face)
    click(first, first, shared, @face)
    assert_equal 'unsupported', @states.last[:status]
    assert_match(/sudah dipilih/, @states.last[:detail])
    assert_equal 'pick_guest', @states.last[:phase]

    click(second, second, shared, @face)
    review = @states.last
    assert_equal 'review', review[:phase]
    assert_equal 'contact', review[:status]
    assert review[:can_swap]
    assert_equal "Kabinet › Rel · ##{first.persistent_id}.#{shared.persistent_id}", review[:host]
    assert_equal "Kabinet › Rel · ##{second.persistent_id}.#{shared.persistent_id}", review[:guest]
    assert_equal 'contact', JSON.parse(JSON.generate(review)).fetch('status')
    @tool.draw(@view)
    before = polygon
    refute_nil before
    assert before.all? { |point| (point.first - 2).abs < 1.0e-8 }

    assert @tool.onKeyDown(9, 1, 0, @view)
    assert_equal review[:host], @states.last[:guest]
    assert_equal review[:guest], @states.last[:host]
    @tool.onKeyDown(9, 2, 0, @view)
    assert_equal review[:guest], @states.last[:host]
    @view.draws.clear
    @tool.draw(@view)
    assert_equal before, polygon
    assert @view.draws.any? { |space, mode, _| space == :screen && mode == GL_LINE_LOOP }
    assert_equal '', @view.line_stipple

    assert @tool.onKeyDown(27, 1, 0, @view)
    assert_equal 'pick_host', @states.last[:phase]
    refute @states.last[:can_swap]
    assert_empty @model.selection
    @model.select_tool(nil)
    assert_equal 'idle', @states.last[:phase]
    refute @states.last[:active]
  end

  def test_preselection_and_nested_click_in_active_edit_do_not_double_transform
    root = instance('Kabinet', transformation: transform(origin: [10, 0, 0]))
    inner = instance('Isi', parent: root.definition, transformation: transform(origin: [5, 0, 0]))
    @model.active_path = [root, inner]
    mirrored = transform(origin: [15, 5, 0], x_axis: [0, -1, 0], y_axis: [-1, 0, 0])
    first = instance('Rangka', parent: inner.definition, transformation: mirrored)
    second = instance('Papan', parent: inner.definition, transformation: transform(origin: [13, 3, 0]))
    nested = instance('Rel', parent: first.definition, transformation: transform(origin: [1, 0, 0]))
    @model.selection = [first, second]

    selected = Tools::Occurrence.from_selection(@model)
    assert_equal [root, inner, first], selected.first.path.to_a
    assert_includes selected.first.box.corners, [15.0, 5.0, 0.0]
    assert_includes selected.first.box.corners, [14.0, 3.0, 1.0]
    assert_includes selected.last.box.corners, [13.0, 3.0, 0.0]

    @model.select_tool(@tool)
    click(first, first, nested, @face)
    assert_equal 'Kabinet › Isi › Rangka › Rel', @states.last[:host]
    extents = @tool.getExtents.points.map(&:to_a)
    assert_includes extents, [15.0, 4.0, 0.0]
    assert_includes extents, [14.0, 2.0, 1.0]
    assert_equal [first, second], @model.selection
  end

  def test_gap_tolerance_recalculates_actual_clipped_polygon
    first = instance('Rel')
    second = instance(
      'Papan', max: [2, 0.5, 1],
      transformation: transform(origin: [2 + (0.5 / 25.4), 0.25, 0])
    )
    @model.select_tool(@tool)
    click(first, first, @face)
    click(second, second, @face)

    assert_equal 'gap', @states.last[:status]
    assert_in_delta 0.5, @states.last[:gap_mm], 1.0e-8
    @tool.draw(@view)
    assert_equal 4, polygon.length
    assert_equal [0.25, 0.75], polygon.map { |point| point[1].round(8) }.minmax

    @tool.gap_tolerance_mm = 0.25
    assert_equal 'separated', @states.last[:status]
    assert_equal 0.25, @states.last[:tolerance_mm]
    @view.draws.clear
    @tool.draw(@view)
    assert_nil polygon
    assert_raises(ArgumentError) { @tool.gap_tolerance_mm = Float::NAN }
    assert_raises(ArgumentError) { @tool.gap_tolerance_mm = 1.1 }
    assert_equal 0.25, @tool.state[:tolerance_mm]
  end

  def test_overlap_draws_both_box_outlines_without_a_contact_polygon
    first = instance('Rel')
    second = instance('Papan', transformation: transform(origin: [1, 0, 0]))
    @model.select_tool(@tool)
    click(first, first, @face)
    click(second, second, @face)

    assert_equal 'overlap', @states.last[:status]
    @tool.draw(@view)
    assert_nil polygon
    lines = @view.draws.select { |space, mode, _| space == :world && mode == GL_LINES }
    assert_equal 2, lines.map(&:last).uniq.length
    assert lines.all? { |_, _, points| points.length == 24 }
  end

  def test_invalid_paths_and_loose_faces_return_actionable_messages
    container = instance('Rangka')
    nested = instance('Rel', parent: container.definition)
    sheared = instance('Miring', transformation: transform(y_axis: [0.5, 1, 0]))
    @model.selection = [container, @face]

    assert_match(/pilih tepat dua/i, assert_raises(ArgumentError) { Tools::Occurrence.from_selection(@model) }.message)
    assert_match(/jalur komponen/i, assert_raises(ArgumentError) { Tools::Occurrence.from_path([nested]) }.message)
    assert_match(/sumbu terdistorsi/i, assert_raises(ArgumentError) { Tools::Occurrence.from_path([sheared]) }.message)

    @model.select_tool(@tool)
    click(@face, @face)
    assert_equal 'pick_host', @states.last[:phase]
    assert_equal 'unsupported', @states.last[:status]
    assert_match(/Make Group/, @states.last[:detail])
  end

  def test_deleted_occurrence_clears_the_preview_on_next_interaction
    first = instance("  Rel\n<i>\u202e")
    @model.select_tool(@tool)
    click(first, first, @face)
    assert_equal 'Rel <i>', @states.last[:host]

    first.public_send(:'valid?=', false)
    @tool.draw(@view)
    assert_empty @view.draws
    assert_empty @tool.getExtents.points
    set_pick(nil)
    @tool.onMouseMove(0, 0, 0, @view)
    assert_equal 'pick_host', @states.last[:phase]
    assert_equal 'unsupported', @states.last[:status]
    assert_match(/pilih ulang/i, Sketchup.status_text)
  end

  private

  def instance(name, parent: @model, transformation: transform, definition: nil, max: [2, 1, 1])
    definition ||= Fixtures::Definition.new("Definisi #{name}", Geom::BoundingBox.new([0, 0, 0], max))
    @next_id += 1
    klass = parent == @model ? Sketchup::ComponentInstance : Sketchup::Group
    klass.new(@model, parent, name, definition, transformation, @next_id, true)
  end

  def transform(origin: [0, 0, 0], x_axis: [1, 0, 0], y_axis: [0, 1, 0])
    Fixtures::Transform.new([*x_axis, 0, *y_axis, 0, 0, 0, 1, 0, *origin, 1])
  end

  def click(best, *route)
    set_pick(best, [route, 0])
    @tool.onLButtonDown(0, 0, 0, @view)
  end

  def set_pick(best, *routes)
    @view.pick_helper.best_picked = best
    @view.pick_helper.routes = routes
  end

  def polygon
    @view.draws.find { |space, mode, _| space == :world && mode == GL_POLYGON }&.last
  end
end
