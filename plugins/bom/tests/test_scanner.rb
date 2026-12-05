# frozen_string_literal: true

require 'minitest/autorun'

module Sketchup
  Face = Struct.new(:bounds, :normal, :material, :back_material, :area)
  ComponentInstance = Struct.new(:persistent_id, :name, :definition, :transformation, :layer, :material, :metadata) do
    def valid?; true; end
    def hidden?; false; end

    def get_attribute(dict, key, fallback = nil)
      return fallback unless dict == 'bima_bom'

      (metadata || {}).fetch(key, fallback)
    end
  end
  Group = Class.new(ComponentInstance)
end

class ScannerTest < Minitest::Test
  Transform = Struct.new(:columns) do
    def *(other)
      Transform.new(other.columns.map do |vector|
        Array.new(3) { |row| vector.each_with_index.sum { |value, index| value * columns[index][row] } }
      end)
    end

    def to_a
      columns.flat_map { |vector| vector + [0] } + [0, 0, 0, 1]
    end
  end
  IDENTITY = Transform.new([[1, 0, 0], [0, 1, 0], [0, 0, 1]])
  Vector = Struct.new(:x, :y, :z) do
    def to_a; [x, y, z]; end
  end
  Box = Struct.new(:width, :height, :depth, :min, :max) do
    def valid?; true; end
  end
  Material = Struct.new(:display_name)
  Definition = Struct.new(:name, :entities, :bounds)
  Tag = Struct.new(:name, :visible) do
    def visible?; visible; end
  end
  Model = Struct.new(:title, :selection, :entities, :active_path, :edit_transform)

  def slab
    width, height, depth = [600, 720, 18].map { |mm| mm / 25.4 }
    box = Box.new(width, height, depth, Vector.new(0, 0, 0), Vector.new(width, height, depth))
    top = Box.new(width, height, 0, Vector.new(0, 0, depth), Vector.new(width, height, depth))
    bottom = Box.new(width, height, 0, Vector.new(0, 0, 0), Vector.new(width, height, 0))
    faces = [
      Sketchup::Face.new(top, Vector.new(0, 0, 1), Material.new('HPL Oak'), nil, 100),
      Sketchup::Face.new(bottom, Vector.new(0, 0, -1), Material.new('HPL Balancer'), nil, 100)
    ]
    Definition.new('Papan', faces, box)
  end

  def instance(id, name, definition, transform = IDENTITY, visible: true)
    Sketchup::Group.new(id, name, definition, transform, Tag.new('Kabinet', visible), nil, {})
  end

  def report(model, scope = 'selection')
    file = File.expand_path('../src/bima_furniture_bom/scanner.rb', __dir__)
    assert File.file?(file), 'Pemindai BOM belum tersedia'
    require file
    BimaFurnitureBom::Scanner.scan(model, scope: scope)
  end

  def test_nested_rotation_mirror_and_hpl
    panel = instance(5, 'Pintu_01', slab, Transform.new([[-1, 0, 0], [0, 1, 0], [0, 0, 1]]))
    assembly = instance(9, 'Kabinet', Definition.new('Kabinet', [panel], nil), Transform.new([[0, 2, 0], [-1, 0, 0], [0, 0, 1]]))
    model = Model.new('Uji kabinet', [assembly], [assembly], nil, IDENTITY)
    scanned = report(model).fetch('parts').fetch(0)
    assert_equal ['9.5', 'Pintu_01', 'Kabinet', 1200.0, 720.0, 18.0], scanned.values_at('id', 'name', 'tag', 'x', 'y', 'thickness')
    assert_equal ['HPL Oak', 'HPL Balancer'], scanned.fetch('faces')
    assert scanned.fetch('door')
  end

  def test_hidden_tags_and_shear_are_excluded
    hidden = instance(5, 'Panel hidden', slab, IDENTITY, visible: false)
    sheared = instance(6, 'Panel miring sumbu', slab, Transform.new([[1, 0, 0], [0.3, 1, 0], [0, 0, 1]]))
    model = Model.new('Uji kabinet', [], [hidden, sheared], nil, IDENTITY)
    result = report(model, 'model')
    assert_empty result.fetch('parts')
    assert_equal 1, result.fetch('warnings').length
  end

  def test_joinery_lengths_preserve_the_cut_dimensions_and_joinery_metadata
    bridge = File.expand_path('../../joinery/src/joinery_studio/exporters/cutlist_bridge.rb', __dir__)
    skip 'Joinery Studio tidak tersedia di folder saudara' unless File.file?(bridge)

    require bridge
    require_relative '../src/bima_furniture_bom/calculator'
    component = instance(5, 'Rel', slab)
    joinery = {
      'net_shoulder_length_mm' => 700.0, 'gross_length_mm' => 720.0,
      'joints_summary' => '{"joint-1":"mortise_tenon"}'
    }
    component.define_singleton_method(:get_attribute) do |dictionary, key, fallback = nil|
      dictionary == 'JoineryStudio_Meta' ? joinery.fetch(key, fallback) : super(dictionary, key, fallback)
    end
    model = Model.new('Kabinet', [component], [component], nil, IDENTITY)
    scan = report(model)
    assert_empty scan.fetch('hardware')
    result = BimaFurnitureBom::Calculator.calculate(scan)

    assert_equal [600.0, 720.0], result.fetch('parts').first.values_at('x', 'y')
    part = result.fetch('joinery_parts').first
    assert_equal ['5', 700.0, 720.0], part.values_at('id', 'net_shoulder_length_mm', 'gross_length_mm')
    assert_equal({ 'joint-1' => 'mortise_tenon' }, part.fetch('joints_summary'))
  end

  def test_active_edit_context_keeps_occurrence_path
    parent = instance(9, 'Kabinet', nil)
    world_transform = Transform.new([[1, 0, 0], [0, 2, 0], [0, 0, 1]])
    panel = instance(5, 'Samping', slab, world_transform)
    model = Model.new('Uji kabinet', [panel], [parent], [parent], world_transform)
    assert_equal ['9.5', 600.0, 1440.0], report(model).fetch('parts').first.values_at('id', 'x', 'y')
  end

  def test_whole_model_scan_requires_closed_edit_context
    parent = instance(9, 'Kabinet', Definition.new('Kabinet', [], nil))
    model = Model.new('Uji kabinet', [], [parent], [parent], IDENTITY)
    denied = assert_raises(ArgumentError) { report(model, 'model') }
    assert_includes denied.message, 'Tutup mode edit'
  end

  def test_broad_faces_inherit_instance_material_when_unpainted
    definition = slab
    definition.entities[0].material = nil
    definition.entities[1].material = Material.new('MDF')
    component = instance(5, 'Pintu', definition)
    component.material = Material.new('HPL Oak')
    model = Model.new('Kabinet', [component], [component], nil, IDENTITY)
    part = report(model).fetch('parts').first
    assert_equal ['HPL Oak', ''], part.fetch('faces')
    assert_equal 'MDF', part.fetch('material')
  end

  def test_namer_prefixes_without_separators
    namer = File.expand_path('../../namer/src/pulgin_namer/core/namer.rb', __dir__)
    skip 'Sket Namer tidak tersedia di folder saudara' unless File.file?(namer)

    require namer
    make_name = PulginNamer::Core::Namer.method(:format_sequence)
    doors = instance(6, make_name.call('Pintu', 1), slab)
    drawer = instance(10, make_name.call('Laci', 1), slab)
    hinge = instance(7, make_name.call('Engsel', 1), slab)
    handle = instance(8, make_name.call('Handle', 1), slab)
    unrelated = instance(9, make_name.call('Pintunya', 1), slab)
    group = [doors, drawer, hinge, handle, unrelated]
    output = report(Model.new('Kabinet', group, group, nil, IDENTITY))
    assert_equal [true, false, false], output.fetch('parts').map { |part| part['door'] }
    assert_equal 1, output.fetch('drawers')
    assert_equal({ 'hinge' => 1, 'handle' => 1 }, output.fetch('hardware'))
  end

  def test_structural_rails_hpl_only_material_and_fasteners_excluded
    rail_box = Box.new(30.0 / 25.4, 500.0 / 25.4, 40.0 / 25.4, Vector.new(0, 0, 0), Vector.new(30.0 / 25.4, 500.0 / 25.4, 40.0 / 25.4))
    rail_face = Sketchup::Face.new(
      Box.new(30.0 / 25.4, 500.0 / 25.4, 0, Vector.new(0, 0, 40.0 / 25.4), Vector.new(30.0 / 25.4, 500.0 / 25.4, 40.0 / 25.4)),
      Vector.new(0, 0, 1),
      nil,
      nil,
      20
    )
    rail_def = Definition.new('Tundan', [rail_face], rail_box)
    rail = instance(21, 'tundan depan', rail_def)
    rail.material = Material.new('plugin-palleteGen hpl_fine-4f6d63')

    board_def = slab
    board_def.entities[0].material = nil
    board_def.entities[1].material = nil
    board = instance(22, 'sandaran', board_def)
    board.material = Material.new('plugin-palleteGen hpl_fine-4f6d63')

    bolt = instance(23, 'BAUT JCBC M6x35mm - HARDWARE', slab)
    pin_box = Box.new(15.0 / 25.4, 8.0 / 25.4, 8.0 / 25.4, Vector.new(0, 0, 0), Vector.new(15.0 / 25.4, 8.0 / 25.4, 8.0 / 25.4))
    pin = instance(24, 'pin-1', Definition.new('Pin', [rail_face], pin_box))

    output = report(Model.new('Produk TA', [rail, board, bolt, pin], [rail, board, bolt, pin], nil, IDENTITY))
    parts = output.fetch('parts')
    assert_equal %w[21 22], parts.map { |p| p.fetch('id') }
    parts.each do |p|
      assert_equal 'plugin-palleteGen hpl_fine-4f6d63', p.fetch('material')
    end
  end
end
