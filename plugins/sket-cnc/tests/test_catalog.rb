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
    assert_equal 400.0, tools.find { |t| t['id'] == 'forstner_15' }['plunge_rate_mm_min']
    assert_equal 360.0, tools.find { |t| t['id'] == 'forstner_35' }['plunge_rate_mm_min']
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
end
