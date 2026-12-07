# frozen_string_literal: true

require 'minitest/autorun'

require_relative '../src/palette_craft_su/core/role_mapper'

module RoleMapperComparisonCounter
  def same_family?(a, b)
    $ROLE_MAPPER_TEST_COMPARISONS += 1
    super
  end
end

Luciansvon::PaletteCraftSU::RoleMapper.singleton_class.prepend(RoleMapperComparisonCounter)

class RoleMapperPerfTest < Minitest::Test
  Mapper = Luciansvon::PaletteCraftSU::RoleMapper

  # Sama persis dengan enam target pada foundation_test#test_role_mapper_keywords_thresholds_and_swap.
  FIXTURE = [
    { 'name' => 'Kaki Besi', 'definition_name' => '', 'tag_name' => 'Aksen', 'area_sq_m' => 0.2, 'thickness_mm' => 25.0, 'dims_mm' => [25, 25, 400] },
    { 'name' => 'Triplek', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.5, 'thickness_mm' => 3.0, 'dims_mm' => [3, 600, 800] },
    { 'name' => 'Panel 1', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 3.2, 'thickness_mm' => 18.0, 'dims_mm' => [18, 600, 1200] },
    { 'name' => 'Panel 2', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.4, 'thickness_mm' => 18.0, 'dims_mm' => [18, 500, 700] },
    { 'name' => 'Panel 3', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.4, 'thickness_mm' => 18.0, 'dims_mm' => [18, 200, 400] },
    { 'name' => 'Strip', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.05, 'thickness_mm' => 2.0, 'dims_mm' => [2, 22, 800] }
  ].freeze

  def setup
    $ROLE_MAPPER_TEST_COMPARISONS = 0
  end

  def test_grouping_and_roles_match_legacy_for_six_target_fixture
    expected = legacy_group(FIXTURE)
    actual = Mapper.group_similar_targets(FIXTURE)

    assert_equal expected, actual
    assert_equal [[0], [1], [2], [3], [4], [5]], actual

    assigned = Mapper.assign_roles(FIXTURE).map { |item| [item['name'], item['role']] }.to_h
    assert_equal 'accent', assigned['Kaki Besi']
    assert_equal 'backing', assigned['Triplek']
    assert_equal 'edging', assigned['Strip']
    assert_equal 'primary', assigned['Panel 1']
    assert_equal 'secondary', assigned['Panel 2']
    assert_equal 'detail', assigned['Panel 3']
  end

  def test_grouping_compares_under_ten_percent_of_all_pairs
    items = synthetic_items(400)

    $ROLE_MAPPER_TEST_COMPARISONS = 0
    families = Mapper.group_similar_targets(items)
    comparisons = $ROLE_MAPPER_TEST_COMPARISONS

    assert_equal 100, families.length
    assert families.all? { |family| family.length == 4 }
    assert_equal families, legacy_group(items)
    assert_equal comparisons, $LAST_GROUPING_COMPARISONS
    assert_operator comparisons, :<, items.length * (items.length - 1) / 2 * 0.1,
                    "same_family? dipanggil #{comparisons} kali"
  end

  def test_family_overrides_follow_first_occurrence_order
    items = synthetic_items(12)
    first_family = Mapper.group_similar_targets(items).first
    assert_equal [0, 1, 2, 3], first_family

    assigned = Mapper.assign_roles(items, mode: 'area_only', family_overrides: { 'family_1' => 'accent' })
    assert_equal ['accent'] * 4, assigned.first(4).map { |item| item.fetch('role') }
    assert_equal ['family_1'] * 4, assigned.first(4).map { |item| item.fetch('family_id') }
  end

  def test_geometric_twins_within_three_percent_on_large_dims_stay_grouped
    items = [large_panel('Panel Utama', 1200.0), large_panel('Panel Samping', 1230.0)]

    assert_equal [[0, 1]], Mapper.group_similar_targets(items)
  end

  def test_geometric_twins_beyond_tolerance_stay_separate
    items = [large_panel('Panel Utama', 1200.0), large_panel('Panel Samping', 1300.0)]

    assert_equal [[0], [1]], Mapper.group_similar_targets(items)
  end

  private

  def large_panel(name, length)
    {
      'name' => name,
      'definition_name' => '',
      'tag_name' => '',
      'definition_id' => '',
      'dims_mm' => [18.0, 600.0, length],
      'thickness_mm' => 18.0,
      'area_sq_m' => 2.0,
      'face_count' => 6
    }
  end

  # Referensi O(n²) sebelum indeks bucket, dipakai hanya sebagai oracle uji.
  def legacy_group(items)
    n = items.length
    parent = Array.new(n) { |idx| idx }

    find_root = lambda do |idx|
      while parent[idx] != idx
        parent[idx] = parent[parent[idx]]
        idx = parent[idx]
      end
      idx
    end

    union = lambda do |a, b|
      root_a = find_root.call(a)
      root_b = find_root.call(b)
      return if root_a == root_b

      root_a < root_b ? parent[root_b] = root_a : parent[root_a] = root_b
    end

    0.upto(n - 2) do |i|
      (i + 1).upto(n - 1) do |j|
        next if find_root.call(i) == find_root.call(j)

        union.call(i, j) if Mapper.same_family?(items[i], items[j])
      end
    end

    grouped = {}
    0.upto(n - 1) do |idx|
      root = find_root.call(idx)
      (grouped[root] ||= []) << idx
    end
    grouped.values
  end

  def synthetic_items(count)
    alphabet = ('a'..'z').to_a

    (count / 4).times.flat_map do |group|
      word = alphabet[group / 26] + alphabet[group % 26]
      dims = [18.0, 400.0 + group * 10.0, 800.0 + group * 10.0]
      # Selisih 10% antargrup melewati toleransi luas 5% pada geometric_twins?.
      area = 1.1**group

      4.times.map do |slot|
        {
          'id' => (group * 4 + slot).to_s,
          'name' => "Panel #{word} #{slot}",
          'definition_name' => '',
          'tag_name' => '',
          'definition_id' => slot < 2 ? "def-#{group}" : '',
          'dims_mm' => dims.dup,
          'area_sq_m' => area,
          'thickness_mm' => 18.0,
          'face_count' => 6
        }
      end
    end
  end
end
