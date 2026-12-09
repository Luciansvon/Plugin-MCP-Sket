# frozen_string_literal: true

require 'minitest/autorun'
require_relative 'support/sketchup_stub'
require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/ui/dialog_controller'

# The shared SketchUp stub runs timer blocks immediately; this override keeps
# them pending so debounce behaviour can be observed.
module CadopsTimerStub
  class << self
    attr_reader :pending, :seconds, :stops

    def reset!
      @pending = {}
      @seconds = []
      @stops = []
      @next_id = 0
    end

    def start_timer(seconds, _repeat, &block)
      @seconds << seconds
      @next_id += 1
      @pending[@next_id] = block
      @next_id
    end

    def stop_timer(handle)
      @stops << handle
      @pending.delete(handle)
    end

    def run_pending
      handle, block = @pending.first
      @pending.delete(handle)
      block.call
    end
  end
end

class CadopsRefreshDebounceTest < Minitest::Test
  def setup
    @original_start_timer = UI.method(:start_timer)
    @original_stop_timer = UI.respond_to?(:stop_timer) ? UI.method(:stop_timer) : nil
    UI.define_singleton_method(:start_timer) do |seconds, repeat, &block|
      CadopsTimerStub.start_timer(seconds, repeat, &block)
    end
    UI.define_singleton_method(:stop_timer) do |handle|
      CadopsTimerStub.stop_timer(handle)
    end
    CadopsTimerStub.reset!
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
    @controller = Bima::CadOps::DialogController.new
    @push_count = { value: 0 }
    push_count = @push_count
    @controller.define_singleton_method(:visible?) { true }
    @controller.define_singleton_method(:observe_active_model) { nil }
    @controller.define_singleton_method(:sync_bevel_tool_selection) { nil }
    @controller.define_singleton_method(:push_state) { push_count[:value] += 1 }
  end

  def teardown
    UI.define_singleton_method(:start_timer, @original_start_timer)
    if @original_stop_timer
      UI.define_singleton_method(:stop_timer, @original_stop_timer)
    elsif UI.singleton_class.instance_methods(false).include?(:stop_timer)
      UI.singleton_class.send(:remove_method, :stop_timer)
    end
    CadopsTimerStub.reset!
  end

  def test_twenty_selection_events_leave_one_timer_and_one_push
    observer = Bima::CadOps::DialogController::SelectionObserver.new do
      @controller.send(:schedule_refresh)
    end
    20.times { observer.onSelectionBulkChange(@model.selection) }

    assert_operator CadopsTimerStub.pending.length, :<=, 1
    assert_equal 1, CadopsTimerStub.pending.length
    assert_equal [0.05] * 20, CadopsTimerStub.seconds
    assert_equal 19, CadopsTimerStub.stops.length
    assert_equal 0, @push_count[:value]

    CadopsTimerStub.run_pending
    assert_equal 1, @push_count[:value]
    assert_empty CadopsTimerStub.pending
  end

  def test_close_stops_timer_and_drops_handle
    @controller.show
    dialog = @controller.instance_variable_get(:@dialog)
    @controller.send(:schedule_refresh)
    assert_equal 1, CadopsTimerStub.pending.length

    dialog.simulate_close

    assert_empty CadopsTimerStub.pending
    assert_equal 1, CadopsTimerStub.stops.length
    assert_nil @controller.instance_variable_get(:@refresh_timer)
  end
end
