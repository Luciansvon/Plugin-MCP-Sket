# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative '../src/joinery_studio/exporters/dxf_25d_exporter'
require_relative '../src/joinery_studio/exporters/cutlist_bridge'

class ProductionExportsTest < Minitest::Test
  Exporter = Bima::JoineryStudio::Dxf25dExporter
  Union = Bima::JoineryStudio::OutlineUnion

  def test_stock_outline_includes_tenon_shoulders
    body = [[20, 0], [320, 0], [320, 55], [20, 55]]
    tenon = [[0, 15], [20, 15], [20, 40], [0, 40]]
    loops = Union.loops([body, tenon])

    assert_equal 1, loops.size
    assert_in_delta 17_000, Union.area(loops.first), 1e-6
    assert_equal [0, 320], loops.first.map(&:first).minmax
    assert_includes loops.first, [20, 15]
    assert_includes loops.first, [20, 40]
  end

  def test_dxf_bytes_keep_one_group_code_or_value_per_line
    parts = [{ label: 'Tiang', entities: [
      { layer: 'CUT_OUTSIDE_Z45', points: [[0, 0], [45, 0], [45, 280], [0, 280]] },
      { layer: 'POCKET_MORTISE_Z18', points: [[17.5, 195], [27.5, 195], [27.5, 220], [17.5, 220]] }
    ] }]
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'kontak.dxf')
      Exporter.export(parts: parts, path: path)
      data = File.binread(path)
      refute_includes data, "\r\r\n"
      tags = data.split("\r\n").each_slice(2).to_a
      assert_equal ['0', 'SECTION'], tags.first
      assert_includes tags, ['9', '$INSUNITS']
      assert_includes tags, ['70', '4']
      assert_includes tags, ['8', 'POCKET_MORTISE_Z18']
      assert_equal ['0', 'EOF'], tags.last
    end
  end

  def test_drill_circle_preserves_diameter_and_depth
    circle = (0...24).map { |index| [4 * Math.cos(index * Math::PI / 12), 4 * Math.sin(index * Math::PI / 12)] }
    drill = Exporter.cut_entity('dowel_domino', circle, 14.0)

    assert_equal 'DRILL_D8_Z14', drill.fetch(:layer)
    assert_in_delta 4.0, drill.fetch(:radius), 1e-6
  end

  def test_cutlist_reads_both_lengths_without_renaming_existing_dimensions
    attributes = { 'net_shoulder_length_mm' => 300.0, 'gross_length_mm' => 318.0,
                   'joints_summary' => '{"id":"mortise_tenon"}' }
    part = Object.new
    part.define_singleton_method(:get_attribute) { |_, key, default = nil| attributes.fetch(key, default) }

    result = Bima::JoineryStudio::CutlistBridge.describe(part: part)
    assert_equal 300.0, result.fetch('net_shoulder_length_mm')
    assert_equal 318.0, result.fetch('gross_length_mm')
    assert_equal({ 'id' => 'mortise_tenon' }, result.fetch('joints_summary'))
  end
end
