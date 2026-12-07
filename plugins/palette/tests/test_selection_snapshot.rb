# frozen_string_literal: true

require 'json'
require 'minitest/autorun'
$LOAD_PATH.unshift(File.expand_path('fixtures', __dir__))
require 'sketchup.rb'

Sketchup.registered_extensions = []
require_relative '../src/palette_craft_su'
require_relative '../src/palette_craft_su/core/selection_context'
require_relative '../src/palette_craft_su/ui/dialog_controller'

class SelectionSnapshotTest < Minitest::Test
  Plugin = Luciansvon::PaletteCraftSU

  module ResolveCounter
    class << self
      attr_accessor :count
    end

    def resolve_targets(model, mapping_options = {}, skipped_counter: nil)
      ResolveCounter.count += 1
      super
    end
  end
  Plugin::SelectionContext.singleton_class.prepend(ResolveCounter)

  class Selection < Array
    def observers
      @observers ||= []
    end

    def add_observer(observer)
      observers << observer
    end

    def remove_observer(observer)
      observers.delete(observer)
    end
  end

  class Model
    attr_reader :selection
    attr_accessor :active_path

    def initialize
      @selection = Selection.new
    end
  end

  def setup
    ResolveCounter.count = 0
    Sketchup.observers.clear
    UI.dialogs.clear
    UI.timers.clear
    @model = Model.new
    Sketchup.active_model = @model
    @group = Sketchup::Group.new(551, 'Panel Utama', bounds: Geom::BoundingBox.new(40, 20, 1.8))
    @model.selection.replace([@group])
  end

  def payload(dialog, method)
    pattern = /\.#{method}\((.*)\);\z/
    script = dialog.scripts.reverse.find { |value| value.match?(pattern) }
    JSON.parse(script.match(pattern)[1])
  end

  def test_describe_uses_at_most_one_resolve
    result = Plugin::SelectionContext.describe(@model)

    assert_equal 'ready', result.fetch('status')
    assert_equal 1, result.fetch('target_count')
    assert_operator ResolveCounter.count, :<=, 1
  end

  def test_snapshot_is_the_single_source_for_status_and_targets
    ResolveCounter.count = 0
    snapshot = Plugin::SelectionContext.build_snapshot(@model)
    assert_equal 1, ResolveCounter.count
    assert_equal snapshot.fetch('status'), Plugin::SelectionContext.status(@model, snapshot: snapshot)
    assert_equal(snapshot['targets'].length, Plugin::SelectionContext.paintable_targets(@model, snapshot: snapshot).length)
    assert_equal(snapshot.reject { |key, _| key == :target_objects }, Plugin::SelectionContext.describe(@model, snapshot: snapshot))
    assert_equal 1, ResolveCounter.count
    assert_kind_of Array, snapshot.fetch(:target_objects)
  end

  def test_publish_selection_uses_at_most_two_resolves_when_signature_changes
    controller = Plugin::DialogController.new
    controller.show
    dialog = UI.dialogs.last
    dialog.callbacks.fetch('panel_ready').call(nil)

    ResolveCounter.count = 0
    dialog.callbacks.fetch('panel_ready').call(nil)
    assert_operator ResolveCounter.count, :<=, 2
    state = payload(dialog, 'receiveSelection')
    assert_equal 'ready', state.fetch('status')
    assert_equal ['551'], state.fetch('targets').map { |target| target.fetch('id') }

    @model.selection.replace([Sketchup::Group.new(552, 'Panel Baru', bounds: Geom::BoundingBox.new(40, 20, 1.8))])
    ResolveCounter.count = 0
    dialog.callbacks.fetch('panel_ready').call(nil)
    assert_operator ResolveCounter.count, :<=, 2
    assert_equal ['552'], payload(dialog, 'receiveSelection').fetch('targets').map { |target| target.fetch('id') }
  ensure
    dialog&.close
  end
end
