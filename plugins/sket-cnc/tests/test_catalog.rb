# frozen_string_literal: true

require 'minitest/autorun'
require 'json'

module BimaPlugin_sket_cnc
  module Backend
    class Error < StandardError; end

    def self.run_sync(_payload)
      { 'tools' => ToolLibrary.fallback_tools, 'materials' => ToolLibrary.fallback_materials }
    end
  end
end

require_relative '../src/sket_cnc/tool_library'

class ToolCatalogTest < Minitest::Test
  ToolLibrary = BimaPlugin_sket_cnc::ToolLibrary

  class Model
    attr_reader :attributes

    def initialize(values = {})
      @attributes = values
    end

    def get_attribute(dict, key)
      @attributes[[dict, key]]
    end

    def set_attribute(dict, key, value)
      @attributes[[dict, key]] = value
    end
  end

  class StrictOperationModel < Model
    attr_reader :operation_calls

    def initialize(values = {})
      super
      @operation_calls = []
      @started = false
    end

    def start_operation(name, _disable_ui = true)
      raise 'start duplikat' if @started

      @operation_calls << name
      @started = true
    end

    def commit_operation
      raise 'commit tanpa start' unless @started

      @operation_calls << :commit
      @started = false
    end

    def abort_operation
      raise 'abort tanpa start' unless @started

      @operation_calls << :abort
      @started = false
    end
  end

  def test_catalog_has_55_candidates_and_proposed_numbers_are_not_active_defaults
    catalog = ToolLibrary.catalog
    assert_equal 55, catalog.length
    assert_equal (1..55).to_a, catalog.map { |tool| tool.fetch('number') }
    assert catalog.all? { |tool| tool['number_is_proposal'] == true && tool['reference'].is_a?(Hash) && tool['reference']['verified'] == false && tool['settings_status'] == 'unverified_candidate' }

    result = ToolLibrary.load(nil)
    assert_equal 17, result.fetch('tools').length
    assert_equal 55, result.fetch('catalog').length
    assert_equal (1..17).to_a, result.fetch('tools').map { |tool| tool.fetch('number') }
  end

  def test_legacy_ids_and_slots_survive_and_ruby_defaults_match_current_rust_fornster_fields
    tools = ToolLibrary.fallback_tools
    assert_equal %w[endmill_3 endmill_6 endmill_8 comp_6 comp_8 downcut_6 drill_5 drill_8 forstner_15 forstner_35 ball_6 taper_ball_r1 vbit_90_12 vbit_60_12 surfacing_25 roundover_r3 keyhole_10], tools.map { |t| t['id'] }
    assert_equal (1..17).to_a, tools.map { |t| t['number'] }
    assert_equal 200.0, tools.find { |t| t['id'] == 'forstner_15' }['plunge_rate_mm_min']
    assert_equal 150.0, tools.find { |t| t['id'] == 'forstner_35' }['plunge_rate_mm_min']
    catalog_by_id = ToolLibrary.catalog.each_with_object({}) { |row, acc| acc[row['id']] = row }
    keys = %w[diameter_mm flutes v_angle_deg pass_depth_mm stepover_pct feed_rate_mm_min plunge_rate_mm_min spindle_rpm shank_diameter_mm flute_length_mm cut_direction upcut_length_mm tip_radius_mm]
    tools.each do |tool|
      ref = catalog_by_id.fetch(tool['id'])
      keys.each do |key|
        if ref[key].nil?
          assert_nil tool[key], "#{tool['id']}.#{key} must be nil"
        else
          assert_equal ref[key], tool[key], "#{tool['id']}.#{key} must match tool_catalog.json"
        end
      end
    end
  end

  def test_all_importable_candidates_pass_the_same_validator_as_saved_tools
    ToolLibrary.catalog.select { |row| row['cam_supported'] }.each do |tool|
      assert_equal tool['id'], ToolLibrary.validate_tools!([tool]).first['id']
    rescue ArgumentError => e
      flunk "#{tool['id']} - #{e.message}"
    end
  end

  def test_specialty_entries_are_catalog_only_and_marked_cam_unsupported
    rows = ToolLibrary.catalog.select { |tool| tool['cam_supported'] == false }
    assert_equal %w[oflute_2 oflute_3 oflute_4 oflute_6 dovetail_14_127 bowl_r6_19], rows.map { |tool| tool['id'] }
    assert rows.all? { |tool| tool['number_is_proposal'] }
  end

  def test_invalid_rows_and_duplicate_ids_are_reported_without_overwriting_saved_json
    saved = [ToolLibrary.fallback_tools.first, nil, ToolLibrary.fallback_tools.first].to_json
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => saved)

    result = ToolLibrary.load(model)

    assert_equal saved, model.get_attribute(ToolLibrary::DICT, 'tools_json')
    assert_equal 'endmill_3', result['tools'].first['id']
    assert result['tool_errors'].any? { |error| error['index'] == 1 }
    assert result['tool_errors'].any? { |error| error['message'].include?('ID pisau duplikat') }
  end

  def test_full_99_library_keeps_user_numbers_and_reports_capacity
    rows = 99.times.map do |index|
      ToolLibrary.fallback_tools.first.merge('id' => "custom_#{index}", 'number' => index + 1)
    end
    saved = rows.to_json
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => saved)

    result = ToolLibrary.load(model)

    assert_equal (1..99).to_a, result['tools'].map { |tool| tool['number'] }
    assert_equal saved, model.get_attribute(ToolLibrary::DICT, 'tools_json')
    assert result['tool_errors'].any? { |error| error['message'].include?('99 slot') }
  end

  def test_null_only_library_falls_back_and_reports_without_erasing_json
    saved = '[null]'
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => saved)

    result = ToolLibrary.load(model)

    assert_equal 17, result['tools'].length
    assert_equal saved, model.get_attribute(ToolLibrary::DICT, 'tools_json')
    assert result['tool_errors'].any? { |error| error['index'] == 0 }
  end

  def test_invalid_fields_and_duplicate_numbers_are_reported_per_row
    rows = [
      ToolLibrary.fallback_tools.first.merge('id' => 'first', 'number' => 42),
      ToolLibrary.fallback_tools.first.merge('id' => 'bad_type', 'number' => 43, 'tool_type' => 'laser'),
      ToolLibrary.fallback_tools.first.merge('id' => 'duplicate_slot', 'number' => 42)
    ]
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => rows.to_json)

    result = ToolLibrary.load(model)

    assert_equal 42, result['tools'].find { |tool| tool['id'] == 'first' }['number']
    assert result['tool_errors'].any? { |error| error['message'].include?("Jenis pisau 'laser' tidak dikenal") }
    assert result['tool_errors'].any? { |error| error['message'].include?('Nomor T duplikat') }
  end

  def test_json_parse_failure_is_reported_and_saved_value_is_left_untouched
    saved = '{broken'
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => saved)

    result = ToolLibrary.load(model)

    assert_equal 17, result['tools'].length
    assert_equal saved, model.get_attribute(ToolLibrary::DICT, 'tools_json')
    assert result['tool_errors'].first['message'].include?('JSON pustaka rusak')
  end

  def test_unknown_material_is_sanitized_with_diagnostic
    model = Model.new([ToolLibrary::DICT, 'material'] => 'oak_legacy_v1')
    result = ToolLibrary.load(model)

    assert_equal 'softwood', result['material']
    assert result['tool_errors'].any? { |error| error['message'].include?('oak_legacy_v1') }
  end

  def test_validate_tools_index_offset_numbers_defaults_per_row
    offset = ToolLibrary.validate_tools!([{}, {}], index_offset: 4)
    assert_equal [5, 6], offset.map { |tool| tool.fetch('number') }
    assert_equal %w[tool_5 tool_6], offset.map { |tool| tool.fetch('id') }
    assert_equal ['Pisau 5', 'Pisau 6'], offset.map { |tool| tool.fetch('name') }

    plain = ToolLibrary.validate_tools!([{}, {}])
    assert_equal [1, 2], plain.map { |tool| tool.fetch('number') }
    assert_equal %w[tool_1 tool_2], plain.map { |tool| tool.fetch('id') }
  end

  def test_validate_tools_treats_explicit_null_as_missing_field
    nulled = ToolLibrary.fallback_tools.first.merge(
      'diameter_mm' => nil, 'pass_depth_mm' => nil, 'feed_rate_mm_min' => nil,
      'plunge_rate_mm_min' => nil, 'shank_diameter_mm' => nil, 'flute_length_mm' => nil,
      'number' => nil, 'flutes' => nil, 'v_angle_deg' => nil, 'stepover_pct' => nil,
      'spindle_rpm' => nil, 'tip_radius_mm' => nil, 'cut_direction' => nil,
      'upcut_length_mm' => nil, 'name' => nil
    )

    tool = ToolLibrary.validate_tools!([nulled]).first
    assert_in_delta 6.0, tool.fetch('diameter_mm'), 1e-9
    assert_equal 1, tool.fetch('number')
    assert_equal 2, tool.fetch('flutes')
    assert_equal 'endmill_3', tool.fetch('id')
    assert_equal 'Pisau 1', tool.fetch('name')
    refute tool.key?('upcut_length_mm')

    assert_raises(ArgumentError) { ToolLibrary.validate_tools!([nil]) }
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => '[null]')
    assert ToolLibrary.load(model)['tool_errors'].any? { |error| error['index'] == 0 }
  end

  def test_save_aborts_operation_only_when_it_was_started
    tools = ToolLibrary.fallback_tools

    model = StrictOperationModel.new
    ToolLibrary.save(model, tools: tools, manage_operation: true)
    assert_equal ['Sket CNC: Simpan Pustaka Pisau', :commit], model.operation_calls

    invalid = StrictOperationModel.new
    assert_raises(ArgumentError) { ToolLibrary.save(invalid, tools: [nil], manage_operation: true) }
    assert_empty invalid.operation_calls

    failing = StrictOperationModel.new
    failing.define_singleton_method(:set_attribute) { |*| raise IOError, 'disk' }
    assert_raises(IOError) { ToolLibrary.save(failing, tools: tools, manage_operation: true) }
    assert_equal ['Sket CNC: Simpan Pustaka Pisau', :abort], failing.operation_calls

    unmanaged = StrictOperationModel.new
    unmanaged.define_singleton_method(:set_attribute) { |*| raise IOError, 'disk' }
    assert_raises(IOError) { ToolLibrary.save(unmanaged, tools: tools, manage_operation: false) }
    assert_empty unmanaged.operation_calls
  end

  def test_compression_upcut_length_survives_validate_save_and_load
    catalog_comps = ToolLibrary.catalog.select { |t| t['cut_direction'] == 'compression' }
    assert_equal 6, catalog_comps.length
    model = Model.new
    saved = ToolLibrary.save(model, tools: catalog_comps, material: 'plywood_hpl', manage_operation: false)
    reloaded = ToolLibrary.load(model)

    expected = {
      'comp_4' => 4.0,
      'comp_6' => 5.5,
      'comp_6_lr' => 5.5,
      'comp_8' => 7.0,
      'comp_10' => 8.0,
      'comp_12' => 9.0
    }
    expected.each do |id, upcut|
      found_saved = saved['tools'].find { |t| t['id'] == id }
      found_reloaded = reloaded['tools'].find { |t| t['id'] == id }
      assert_in_delta upcut, found_saved['upcut_length_mm'], 1e-6, "#{id} lost upcut_length_mm in save"
      assert_in_delta upcut, found_reloaded['upcut_length_mm'], 1e-6, "#{id} lost upcut_length_mm in load"
    end
  end

  def test_drill_and_forstner_rpm_limits_match_rust_s50k_50
    drill_5 = ToolLibrary.fallback_tools.find { |t| t['id'] == 'drill_5' }
    assert_raises(ArgumentError) { ToolLibrary.validate_tools!([drill_5.merge('spindle_rpm' => 15_000)]) }
    assert_equal 4500, ToolLibrary.max_drill_forstner_rpm('drill', 5.0)
    assert_equal 4500, ToolLibrary.validate_tools!([drill_5.merge('spindle_rpm' => 4500)]).first['spindle_rpm']
    assert_raises(ArgumentError) { ToolLibrary.validate_tools!([drill_5.merge('spindle_rpm' => 4501)]) }
    assert_equal 3208, ToolLibrary.max_drill_forstner_rpm('drill', 10.0)

    forstner_35 = ToolLibrary.fallback_tools.find { |t| t['id'] == 'forstner_35' }
    assert_equal 1200, ToolLibrary.max_drill_forstner_rpm('forstner', 35.0)
    assert_raises(ArgumentError) { ToolLibrary.validate_tools!([forstner_35.merge('spindle_rpm' => 15_000)]) }
    assert_equal 1200, ToolLibrary.validate_tools!([forstner_35.merge('spindle_rpm' => 1200)]).first['spindle_rpm']
  end

  def test_corrupt_tools_json_still_loads_saved_material_s100k_109
    model = Model.new([ToolLibrary::DICT, 'tools_json'] => '{broken', [ToolLibrary::DICT, 'material'] => 'hardwood')
    result = ToolLibrary.load(model)

    assert_equal 'hardwood', result['material']
    assert result['tool_errors'].any? { |error| error['message'].include?('JSON pustaka rusak') }
  end

  def test_forstner_50mm_ceiling_below_1000_is_rejected_r05
    forstner_50 = ToolLibrary.fallback_tools.find { |t| t['id'] == 'forstner_35' }.merge(
      'id' => 'forstner_50',
      'number' => 55,
      'diameter_mm' => 50.0,
      'spindle_rpm' => 1000
    )
    assert_equal 840, ToolLibrary.max_drill_forstner_rpm('forstner', 50.0)
    assert_raises(ArgumentError) { ToolLibrary.validate_tools!([forstner_50]) }
  end
end
