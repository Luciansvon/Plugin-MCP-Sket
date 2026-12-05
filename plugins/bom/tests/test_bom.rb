# frozen_string_literal: true

require 'minitest/autorun'
require 'json'

root = File.expand_path('../src/bima_furniture_bom', __dir__)
%w[calculator exports ecosystem_bridge].each do |name|
  path = File.join(root, "#{name}.rb")
  require path if File.file?(path)
end

class BomTest < Minitest::Test
  def panel(id = '1', **overrides)
    {
      'id' => id, 'name' => 'Samping', 'tag' => 'Panel', 'x' => 600.0, 'y' => 720.0,
      'thickness' => 18.0, 'material' => 'Multipleks', 'grain' => 'y',
      'edges' => [1, 1, 0, 0], 'faces' => ['', ''], 'door' => false, 'note' => ''
    }.merge(overrides.transform_keys(&:to_s))
  end

  def scan(parts = [panel], hardware = {})
    { 'model' => 'Kabinet', 'scope' => 'selection', 'parts' => parts, 'hardware' => hardware, 'warnings' => [] }
  end

  def report(parts = [panel], hardware: {}, settings: {}, overrides: {})
    assert defined?(BimaFurnitureBom::Calculator), 'Kalkulator BOM belum tersedia'
    BimaFurnitureBom::Calculator.calculate(scan(parts, hardware), settings, overrides)
  end

  def test_edging_and_identical_occurrences
    result = report([panel('10.1'), panel('20.1')])
    cut = result.fetch('parts').fetch(0)
    assert_equal [598.0, 720.0, 2], cut.values_at('cut_x', 'cut_y', 'qty')
    assert_equal %w[10.1 20.1], cut.fetch('ids')
    assert_equal 1, result.fetch('layouts').first.fetch('sheets').length
    assert_equal 4, result.fetch('shopping').find { |line| line['id'] == 'edge:1' }.fetch('buy')
  end

  def test_partial_override_keeps_other_edges_and_changes_group
    result = report([panel('10.1'), panel('20.1')], overrides: { '10.1' => { 'edges' => [2, 1, 0, 0] } })
    assert_equal [597.0, 598.0], result.fetch('parts').map { |cut| cut['cut_x'] }.sort
  end

  def test_grain_lock_and_kerf
    two = [panel('1', x: 610, edges: [0, 0, 0, 0]), panel('2', x: 610, edges: [0, 0, 0, 0])]
    sheet = report(two).fetch('layouts').first.fetch('sheets').first
    first, second = sheet.fetch('pieces')
    assert_equal [610, 720], first.values_at('w', 'h')
    assert_equal [0, 724], second.values_at('x', 'y')
  end

  def test_oversize_and_missing_tariffs_withhold_hpp
    result = report([panel('1', x: 1300, edges: [0, 0, 0, 0])])
    assert_nil result.fetch('costs').fetch('hpp')
    assert_equal 1, result.fetch('layouts').first.fetch('unplaced').length
    assert result.fetch('warnings').any? { |msg| msg.include?('lembar') }
  end

  def test_hpl_glue_and_hardware_recipe
    result = report(
      [panel('1', name: 'Pintu_01', y: 1300, faces: ['HPL Oak', 'HPL Putih'], door: true)],
      hardware: { 'hinge' => 1, 'handle' => 1 }
    )
    assert_equal %w[HPL\ Oak HPL\ Putih], result.fetch('finishes').map { |line| line['material'] }
    assert_in_delta 0.46644, result.fetch('shopping').find { |line| line['id'] == 'glue' }.fetch('need')
    assert_equal 3, result.fetch('shopping').find { |line| line['id'] == 'hinge' }.fetch('buy')
    assert_equal 1, result.fetch('shopping').find { |line| line['id'] == 'handle' }.fetch('buy')
  end

  def test_costs_use_purchase_quantities_and_configured_rates
    settings = {
      'prices' => { 'panel:Multipleks:18' => 285_000, 'edge:1' => 3500 },
      'rates' => { 'cut' => 6500 }
    }
    costs = report([panel('1'), panel('2')], settings: settings).fetch('costs')
    assert_equal [299_000, 13_000, 312_000], costs.values_at('materials', 'labor', 'hpp')
    assert_empty costs.fetch('missing')
  end

  def test_contract_shape_and_safe_csv
    result = report([panel('1', name: '=2+3')])
    contract = JSON.parse(File.read(File.expand_path('../docs/bom-contract.schema.json', __dir__)))
    assert_empty contract.fetch('required') - result.keys
    assert_equal contract.dig('properties', 'schema_version', 'const'), result.fetch('schema_version')
    csv = BimaFurnitureBom::Exports.csv('cutlist', result)
    assert_includes csv, "'=2+3"
    assert_includes csv, '598'
  end

  def test_invalid_edging_rejected
    assert defined?(BimaFurnitureBom::Calculator), 'Kalkulator BOM belum tersedia'
    assert_raises(ArgumentError) do
      BimaFurnitureBom::Calculator.calculate(scan, {}, { '1' => { 'edges' => [1000, 1, 0, 0] } })
    end
  end

  def test_part_with_outdated_edging_stays_editable
    result = report([panel('9', x: 16, edges: [10, 10, 0, 0])])
    cut = result.fetch('parts').first
    assert_equal ['9'], cut.fetch('ids')
    assert_nil cut.fetch('cut_x')
    assert_empty result.fetch('shopping')
    assert_nil result.dig('costs', 'hpp')
  end

  def test_sheet_efficiency_drawer_slides_and_quotation_csv
    settings = {
      'prices' => { 'panel:Multipleks:18' => 285_000, 'handle' => 15_000, 'drawer_slide' => 45_000 },
      'rates' => { 'cut' => 5000, 'install' => 25_000 },
      'margin_pct' => 25.0,
      'extra_cost' => 100_000
    }
    drawer_part = panel('1', name: 'Laci_01', x: 500, y: 400, edges: [0, 0, 0, 0], drawer: true)
    result = report([drawer_part], settings: settings)
    sheet = result.fetch('layouts').first.fetch('sheets').first
    assert sheet.fetch('efficiency_pct').positive?
    assert_in_delta 100.0, sheet.fetch('efficiency_pct') + sheet.fetch('waste_pct'), 0.2

    slide = result.fetch('shopping').find { |line| line['id'] == 'drawer_slide' }
    assert_equal [1, 'pasang', 45_000], slide.values_at('buy', 'unit', 'subtotal')

    costs = result.fetch('costs')
    assert_equal 375_000, costs.fetch('hpp')
    assert_equal 93_750, costs.fetch('margin_amount')
    assert_equal 568_750, costs.fetch('selling_price')

    quote_csv = BimaFurnitureBom::Exports.csv('quotation', result)
    assert_includes quote_csv, 'Total harga jual'
    assert_includes quote_csv, '568750'

    summary = BimaFurnitureBom::Calculator.summarize(result)
    assert_equal 1, summary.fetch('layout_summary').first.fetch('sheet_count')
  end

  def test_drawer_checkbox_overrides_work_when_scan_includes_drawers_key
    base_part = panel('1', name: 'Papan_01', x: 500, y: 400, edges: [0, 0, 0, 0], drawer: false)
    scan_no_drawer = scan([base_part]).merge('drawers' => 0)
    checked = BimaFurnitureBom::Calculator.calculate(
      scan_no_drawer,
      { 'rates' => { 'cut' => 0, 'install' => 25_000 } },
      { '1' => { 'drawer' => true } }
    )
    assert_equal 1, checked.fetch('shopping').find { |line| line['id'] == 'drawer_slide' }.fetch('buy')
    assert_equal 1, checked.fetch('shopping').find { |line| line['id'] == 'handle' }.fetch('buy')
    assert_equal 25_000, checked.dig('costs', 'labor')

    drawer_part = panel('2', name: 'Laci_01', x: 500, y: 400, edges: [0, 0, 0, 0], drawer: true)
    scan_with_drawer = scan([drawer_part]).merge('drawers' => 1)
    unchecked = BimaFurnitureBom::Calculator.calculate(
      scan_with_drawer,
      { 'rates' => { 'cut' => 0, 'install' => 25_000 } },
      { '2' => { 'drawer' => false } }
    )
    assert_nil unchecked.fetch('shopping').find { |line| line['id'] == 'drawer_slide' }
    assert_nil unchecked.fetch('shopping').find { |line| line['id'] == 'handle' }
    assert_equal 0, unchecked.dig('costs', 'labor')

    container_scan = scan([base_part]).merge('drawers' => 1)
    container_result = BimaFurnitureBom::Calculator.calculate(container_scan)
    assert_equal 1, container_result.fetch('shopping').find { |line| line['id'] == 'drawer_slide' }.fetch('buy')
  end

  def test_large_currency_export_avoids_scientific_notation
    settings = {
      'prices' => { 'panel:Multipleks:18' => 1_000_000_000 },
      'rates' => { 'cut' => 5_000 },
      'extra_cost' => 1_000_000_000
    }
    big_parts = Array.new(12) { |idx| panel((idx + 1).to_s, x: 1200, y: 2400, edges: [0, 0, 0, 0]) }
    result = report(big_parts, settings: settings)
    csv = BimaFurnitureBom::Exports.csv('quotation', result)
    assert_includes csv, '13000060000'
    refute_match(/e\+/i, csv)
    assert_equal '12345678901.5', BimaFurnitureBom::Exports.cell(12_345_678_901.5)
  end
end
