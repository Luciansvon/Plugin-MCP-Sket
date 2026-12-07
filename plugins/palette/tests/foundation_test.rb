# frozen_string_literal: true

require 'base64'
require 'minitest/autorun'
require 'json'
require 'tmpdir'
$LOAD_PATH.unshift(File.expand_path('fixtures', __dir__))
require 'sketchup.rb'

Sketchup.registered_extensions = []
require_relative '../src/palette_craft_su'
require_relative '../src/palette_craft_su/core/color_harmony'
require_relative '../src/palette_craft_su/core/ecosystem_bridge'
require_relative '../src/palette_craft_su/core/grain_engine'
require_relative '../src/palette_craft_su/core/material_engine'
require_relative '../src/palette_craft_su/core/preset_store'
require_relative '../src/palette_craft_su/core/role_mapper'
require_relative '../src/palette_craft_su/core/selection_context'
require_relative '../src/palette_craft_su/core/snapshot_manager'
require_relative '../src/palette_craft_su/core/spec_exporter'
require_relative '../src/palette_craft_su/ui/dialog_controller'

class FoundationTest < Minitest::Test
  Plugin = Luciansvon::PaletteCraftSU
  HubRegistry = File.expand_path('../../../extension/luciansvon_sketchup_mcp/registry.rb', __dir__)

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

  class Material
    attr_accessor :name, :color, :texture, :alpha

    def initialize(name)
      @name = name
      @alpha = 1.0
      @attributes = {}
    end

    def texture=(path_or_tex)
      @texture = if path_or_tex.is_a?(String)
                   Sketchup::Texture.new(path_or_tex)
                 else
                   path_or_tex
                 end
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end

    def get_attribute(dictionary, key)
      @attributes[[dictionary, key]]
    end
  end

  class Materials < Array
    def add(name)
      unique = name
      suffix = 1
      while any? { |material| material.name == unique }
        unique = "#{name}#{suffix}"
        suffix += 1
      end
      material = Material.new(unique)
      self << material
      material
    end

    def load(path)
      mat = add(File.basename(path, File.extname(path)))
      mat.texture = Sketchup::Texture.new(path)
      mat
    end

    def remove(material)
      delete(material)
    end
  end

  class Model
    attr_reader :selection, :materials, :operations, :entities, :definitions
    attr_accessor :active_path, :reject_start

    def initialize
      @selection = Selection.new
      @materials = Materials.new
      @operations = []
      @entities = []
      @definitions = []
      @attributes = {}
    end

    def set_attribute(dictionary, key, value)
      @attributes[[dictionary, key]] = value
    end

    def get_attribute(dictionary, key)
      @attributes[[dictionary, key]]
    end

    def start_operation(name, disable_ui)
      @operations << [:start, name, disable_ui]
      return false if reject_start

      @old_materials = materials.dup
      true
    end

    def commit_operation
      operations << :commit
      true
    end

    def abort_operation
      operations << :abort
      materials.replace(@old_materials)
      true
    end
  end

  def setup
    Sketchup.observers.clear
    Sketchup.defaults_store.clear
    UI.dialogs.clear
    UI.timers.clear
    UI.next_openpanel_path = nil
    UI.next_savepanel_path = nil
    $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE = []
    @model = Model.new
    Sketchup.active_model = @model
    @group = Sketchup::Group.new(4_294_967_298, 'Kabinet "Utama"')
    Plugin::PresetStore.custom_file_override = nil
  end

  def event(dialog, name)
    dialog.callbacks.fetch(name).call(nil)
  end

  def payload(dialog, method)
    pattern = /\.#{method}\((.*)\);\z/
    script = dialog.scripts.reverse.find { |value| value.match?(pattern) }
    JSON.parse(script.match(pattern)[1])
  end

  def open_dialog
    controller = Plugin::DialogController.new
    controller.show
    dialog = UI.dialogs.last
    event(dialog, 'panel_ready')
    [controller, dialog]
  end

  def apply_from_panel(dialog, color)
    revision = payload(dialog, 'receiveSelection').fetch('revision')
    dialog.callbacks.fetch('apply_solid').call(nil, revision, color)
  end

  def make_rect_face(w, h, z: 0.0, normal: Geom::Vector3d.new(0, 0, 1))
    pts = [
      Geom::Point3d.new(0, 0, z),
      Geom::Point3d.new(w, 0, z),
      Geom::Point3d.new(w, h, z),
      Geom::Point3d.new(0, h, z)
    ]
    Sketchup::Face.new(pts, normal, area_sq_in: w * h)
  end

  def test_panel_reports_when_locked_slots_prevent_palette_application
    @model.selection.replace([@group])
    _controller, dialog = open_dialog
    revision = payload(dialog, 'receiveSelection').fetch('revision')
    previous_material = @group.material
    slots = %w[primary secondary accent detail].to_h do |role|
      [role, { 'hex' => '#243D44', 'locked' => true }]
    end

    dialog.callbacks.fetch('apply_palette').call(nil, revision, JSON.generate('slots' => slots))

    result = payload(dialog, 'receiveResult')
    assert_equal false, result.fetch('ok')
    assert_equal 'Buka kunci slot palet, lalu terapkan lagi.', result.fetch('message')
    assert_same previous_material, @group.material
  ensure
    dialog&.close
  end

  def test_loader_registers_expected_entry_point_once_with_v1
    load File.expand_path('../src/palette_craft_su.rb', __dir__)
    assert_equal 1, Sketchup.registered_extensions.length
    extension, enabled = Sketchup.registered_extensions.first
    assert_equal ['plugin-palleteGen', 'palette_craft_su/main', '1.0.0', true],
                 [extension.name, extension.path, extension.version, enabled]
    assert_equal '1.0.0', Plugin::VERSION
  end

  def test_main_opens_panel_from_menu_and_populates_toolbar
    entry_point = File.expand_path('../src/palette_craft_su/main.rb', __dir__)
    2.times { load entry_point }
    menu = UI.menus.fetch('Extensions')
    assert_equal 1, menu.items.length
    command = menu.items.first
    assert_equal 'plugin-palleteGen', command.label
    assert File.file?(command.small_icon)
    assert File.file?(command.large_icon)
    assert_equal [command], UI.toolbars.first.items
    assert UI.toolbars.first.shown
    command.action.call
    assert_equal 1, UI.dialogs.length
    event(UI.dialogs.first, 'panel_ready')
    assert_equal 'selection_required', payload(UI.dialogs.first, 'receiveSelection').fetch('status')
    UI.dialogs.first.close
  end

  def test_selection_context_identifies_single_multi_and_recursive_hierarchy
    assert_equal 'no_model', Plugin::SelectionContext.describe(nil).fetch('status')
    assert_equal 'selection_required', Plugin::SelectionContext.describe(@model).fetch('status')

    @model.selection << @group
    desc = Plugin::SelectionContext.describe(@model)
    assert_equal({ 'id' => '4294967298', 'name' => 'Kabinet "Utama"', 'kind' => 'group' }, desc.fetch('target'))
    assert_equal 1, desc.fetch('paintable_count')

    # Nested hierarchy: 1 cabinet group containing 4 child panels
    body = Sketchup::Group.new(101, 'Body', bounds: Geom::BoundingBox.new(40, 20, 30))
    door = Sketchup::ComponentInstance.new(102, '', definition: Sketchup::Definition.new('Pintu', bounds: Geom::BoundingBox.new(20, 30, 0.7)))
    back = Sketchup::Group.new(103, 'Belakang', bounds: Geom::BoundingBox.new(38, 28, 0.12)) # ~3mm
    trim = Sketchup::Group.new(104, 'List Depan', bounds: Geom::BoundingBox.new(0.8, 0.8, 30))
    cabinet = Sketchup::Group.new(100, 'Kabinet Dapur', entities: [body, door, back, trim])

    @model.selection.replace([cabinet])
    nested = Plugin::SelectionContext.describe(@model)
    assert_equal 'ready', nested.fetch('status')
    assert_equal 1, nested.fetch('count')
    assert_equal 4, nested.fetch('paintable_count')
    roles = nested.fetch('targets').map { |t| [t['name'], t['role']] }.to_h
    assert_equal 'primary', roles['Body']
    assert_equal 'secondary', roles['Pintu']
    assert_equal 'backing', roles['Belakang']
    assert_equal 'edging', roles['List Depan']

    # Multi-selection of leaf panels scaled non-uniformly
    p1 = Sketchup::Group.new(201, 'Panel A', bounds: Geom::BoundingBox.new(10, 10, 1), transformation: Geom::Transformation.scaling(4, 2, 1))
    p2 = Sketchup::Group.new(202, 'Panel B', bounds: Geom::BoundingBox.new(10, 10, 1))
    @model.selection.replace([p1, p2])
    multi = Plugin::SelectionContext.describe(@model)
    assert_equal 2, multi.fetch('count')
    assert_equal 2, multi.fetch('paintable_count')
    t1 = multi.fetch('targets').first
    assert t1['area_sq_m'] > multi.fetch('targets').last['area_sq_m']
    assert_equal 'primary', t1['role']
    assert_equal 'secondary', multi.fetch('targets').last['role']
  end

  def test_role_mapper_keywords_thresholds_and_swap
    targets = [
      { 'name' => 'Kaki Besi', 'definition_name' => '', 'tag_name' => 'Aksen', 'area_sq_m' => 0.2, 'thickness_mm' => 25.0, 'dims_mm' => [25, 25, 400] },
      { 'name' => 'Triplek', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.5, 'thickness_mm' => 3.0, 'dims_mm' => [3, 600, 800] },
      { 'name' => 'Panel 1', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 3.2, 'thickness_mm' => 18.0, 'dims_mm' => [18, 600, 1200] },
      { 'name' => 'Panel 2', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.4, 'thickness_mm' => 18.0, 'dims_mm' => [18, 500, 700] },
      { 'name' => 'Panel 3', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.4, 'thickness_mm' => 18.0, 'dims_mm' => [18, 200, 400] },
      { 'name' => 'Strip', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.05, 'thickness_mm' => 2.0, 'dims_mm' => [2, 22, 800] }
    ]
    assigned = Plugin::RoleMapper.assign_roles(targets).map { |t| [t['name'], t['role']] }.to_h
    assert_equal 'accent', assigned['Kaki Besi']
    assert_equal 'backing', assigned['Triplek']
    assert_equal 'edging', assigned['Strip']
    assert_equal 'primary', assigned['Panel 1']
    assert_equal 'secondary', assigned['Panel 2']
    assert_equal 'detail', assigned['Panel 3']

    swapped = Plugin::RoleMapper.swap_slots(['#111111', '#222222', '#333333', '#444444'], 'primary', 'secondary')
    assert_equal ['#222222', '#111111', '#333333', '#444444'], swapped
  end

  def test_color_harmony_smart_random_and_nuance_respect_locks
    rgb = Plugin::ColorHarmony.hex_to_rgb('#B67C51')
    assert_equal [182, 124, 81], rgb
    hsl = Plugin::ColorHarmony.rgb_to_hsl(*rgb)
    roundtrip = Plugin::ColorHarmony.hsl_to_rgb(*hsl)
    assert_in_delta rgb[0], roundtrip[0], 1
    assert_in_delta rgb[1], roundtrip[1], 1
    assert_in_delta rgb[2], roundtrip[2], 1

    current = ['#112233', '#445566', '#778899', '#AABBCC']
    locks = { 'primary' => true, 'accent' => true }
    Plugin::ColorHarmony::HARMONY_SCHEMES.each do |scheme|
      res = Plugin::ColorHarmony.generate_harmony('#B67C51', scheme, current_slots: current, locks: locks)
      assert_equal 4, res.length
      assert_equal '#112233', res[0]
      assert_equal '#778899', res[2]
    end

    Plugin::ColorHarmony::FURNITURE_STYLES.each do |style|
      res = Plugin::ColorHarmony.smart_random(style, current_slots: current, locks: locks, rng: Random.new(42))
      assert_equal 4, res.length
      assert_equal '#112233', res[0]
      assert_equal '#778899', res[2]
    end

    adjusted = Plugin::ColorHarmony.adjust_nuance(current, warmth: 35, tone: 15, locks: { 'primary' => true })
    assert_equal '#112233', adjusted[0]
    refute_equal current[1], adjusted[1]
  end

  def test_grain_engine_auto_flip_jitter_and_continuous
    tex_mat = @model.materials.add('Oak Grain')
    tex_mat.texture = Sketchup::Texture.new('oak.png', 20.0, 10.0)

    f1 = make_rect_face(40.0, 20.0)
    f2 = make_rect_face(40.0, 20.0)
    f1.material = tex_mat
    f2.material = tex_mat

    mirrored_nonuniform = Sketchup::Group.new(
      301,
      'Pintu Kiri',
      entities: [f1],
      transformation: Geom::Transformation.scaling(-1.0, 2.0, 1.0)
    )
    adjacent = Sketchup::Group.new(
      302,
      'Pintu Kanan',
      entities: [f2],
      transformation: Geom::Transformation.translation(Geom::Vector3d.new(45.0, 0.0, 0.0))
    )

    @model.selection.replace([mirrored_nonuniform, adjacent])
    targets = Plugin::SelectionContext.paintable_targets(@model)

    auto_res = Plugin::GrainEngine.auto_grain(@model, targets)
    assert_equal 2, auto_res['faces_updated']
    assert_equal [[:start, 'plugin-palleteGen · Auto-Grain', true], :commit], @model.operations.last(2)

    uv_before_flip = f1.uv_mappings.map { |_, uv| [uv.x.round(3), uv.y.round(3)] }
    flip_res = Plugin::GrainEngine.flip_grain_90(@model, targets)
    assert_equal 2, flip_res['faces_updated']
    uv_after_flip = f1.uv_mappings.map { |_, uv| [uv.x.round(3), uv.y.round(3)] }
    refute_equal uv_before_flip, uv_after_flip

    jitter_res = Plugin::GrainEngine.uv_jitter(@model, targets, seed: 'abc')
    assert_equal 2, jitter_res['faces_updated']
    refute_equal f1.uv_mappings.first[1].to_a, f2.uv_mappings.first[1].to_a

    cont_res = Plugin::GrainEngine.continuous_grain(@model, targets)
    assert_equal 2, cont_res['faces_updated']
    assert_in_delta 2.25, f2.uv_mappings.first[1].x, 0.01
  end

  def test_dialog_reads_catalog_without_mutating_the_model
    @model.selection << @group
    _, dialog = open_dialog
    presets = payload(dialog, 'receivePresets')
    assert_equal 12, presets.length
    assert_equal ['#F8CFAF', '#77B09F', '#709078', '#58784F'], presets.first.fetch('colors')
    presets.each do |preset|
      refute_empty preset.fetch('name')
      assert_equal 4, preset.fetch('colors').length
      preset.fetch('colors').each { |color| assert_match(/\A#[0-9A-F]{6}\z/, color) }
    end
    prod = payload(dialog, 'receiveProductionCatalog')
    assert_includes prod.fetch('categories'), 'HPL'
    assert_includes prod.fetch('categories'), 'Logam'
    assert_equal 'plugin-palleteGen', dialog.properties.fetch(:dialog_title)
    assert_empty @model.operations
    assert_empty @model.materials
  end

  def test_selection_context_guards_mixed_locked_and_edit_states
    @model.selection.replace([@group, Object.new])
    assert_equal 'selection_required', Plugin::SelectionContext.describe(@model).fetch('status')
    @model.selection.replace([@group])
    @group.locked = true
    assert_equal 'locked', Plugin::SelectionContext.describe(@model).fetch('status')
    @group.locked = false
    @model.active_path = [@group]
    assert_equal 'edit_context', Plugin::SelectionContext.describe(@model).fetch('status')
  end

  def test_apply_palette_with_textures_metadata_locks_and_selective_purge
    Dir.mktmpdir do |dir|
      tex_file = File.join(dir, 'oak.png')
      File.binwrite(tex_file, "\x89PNG\r\n\x1A\nFAKE".b)

      body = Sketchup::Group.new(401, 'Body', bounds: Geom::BoundingBox.new(40, 20, 30), entities: [make_rect_face(40, 20)])
      door = Sketchup::Group.new(402, 'Pintu', bounds: Geom::BoundingBox.new(20, 30, 0.7))
      handle = Sketchup::Group.new(403, 'Handle', bounds: Geom::BoundingBox.new(4, 2, 1))
      back = Sketchup::Group.new(404, 'Belakang', bounds: Geom::BoundingBox.new(38, 28, 0.12))
      @model.entities.push(body, door, handle, back)
      @model.selection.replace([body, door, handle, back])

      # Pre-assign a non-plugin material to handle (which will be locked in slot)
      foreign = @model.materials.add('Cat Luar')
      foreign_unused = @model.materials.add('Cat Luar Tak Dipakai')
      handle.material = foreign

      # Also add an unused plugin-owned draft material
      draft_unused = @model.materials.add('Draft Lama')
      draft_unused.set_attribute(Plugin::MaterialEngine::DICTIONARY, Plugin::MaterialEngine::OWNED_KEY, 'palette_craft_su')
      draft_unused.set_attribute(Plugin::MaterialEngine::DICTIONARY, Plugin::MaterialEngine::SOLID_KEY, '#123456')

      spec = {
        'slots' => {
          'primary' => {
            'hex' => '#D7B996',
            'texture_path' => tex_file,
            'auto_tint' => true,
            'bom_code' => 'WS-HPL-01',
            'category' => 'HPL',
            'price_tier' => 'Ekonomis',
            'edging_code' => 'WS-EDG-PVC-01'
          },
          'secondary' => { 'hex' => '#77B09F', 'bom_code' => 'WS-DUC-02', 'category' => 'Duco', 'price_tier' => 'Premium' },
          'accent' => { 'hex' => '#2B2E33', 'locked' => true },
          'detail' => { 'hex' => '#58784F' }
        },
        'interior_hex' => '#EFECE6',
        'render_finish' => 'Satin',
        'grain' => { 'auto_grain' => true }
      }

      targets = Plugin::SelectionContext.paintable_targets(@model)
      res = Plugin::MaterialEngine.apply_palette(@model, targets, spec)
      assert_equal true, res['ok']
      assert_equal 3, res['applied_count']
      assert_equal 1, res['skipped_locked']
      assert_same foreign, handle.material
      assert_equal 'WS-HPL-01', body.material.get_attribute('palette_craft_meta', 'bom_code')
      assert_equal 'Satin', body.material.get_attribute('palette_craft_meta', 'render_finish')
      assert_equal [215, 185, 150], body.material.color.to_a
      refute_empty body.entities.first.positioned_calls
      assert_equal [119, 176, 159], door.material.color.to_a
      assert_equal [239, 236, 230], back.material.color.to_a

      purge = Plugin::MaterialEngine.purge_unused_drafts(@model)
      assert_equal 1, purge['removed_count']
      assert_equal ['Draft Lama'], purge['removed_names']
      assert_includes @model.materials, foreign_unused
      assert_includes @model.materials, body.material
    end
  end

  def test_snapshot_manager_save_restore_and_delete
    g1 = Sketchup::Group.new(501, 'Panel 1')
    g2 = Sketchup::Group.new(502, 'Panel 2')
    @model.entities.push(g1, g2)
    @model.selection.replace([g1, g2])

    Plugin::MaterialEngine.apply_solid(@model, [g1, g2], '#AA5500')
    saved = Plugin::SnapshotManager.save(@model, 1, Plugin::SelectionContext.resolve_targets(@model), name: 'Awal', palette: ['#AA5500', '#BB6611', '#CC7722', '#DD8833'])
    assert_equal true, saved['ok']
    assert_equal 2, saved['target_count']

    Plugin::MaterialEngine.apply_solid(@model, [g1, g2], '#112233')
    assert_equal [17, 34, 51], g1.material.color.to_a

    restored = Plugin::SnapshotManager.restore(@model, 1)
    assert_equal 2, restored['restored_count']
    assert_equal [170, 85, 0], g1.material.color.to_a

    deleted = Plugin::SnapshotManager.delete(@model, 1)
    refute deleted['snapshots'].first['occupied']
  end

  def test_spec_exporter_and_custom_preset_persistence
    Dir.mktmpdir do |dir|
      Plugin::PresetStore.custom_file_override = File.join(dir, 'custom.json')
      saved = Plugin::PresetStore.save_custom_preset('Dapur Favorit', ['#F8CFAF', '#77B09F', '#709078', '#58784F'])
      assert_equal 1, saved.length
      assert_equal 1, Plugin::PresetStore.load_custom_presets.length
      Plugin::PresetStore.delete_custom_preset('Dapur Favorit')
      assert_empty Plugin::PresetStore.load_custom_presets

      html = Plugin::SpecExporter.build_html(
        'title' => '<script>alert(1)</script>Kabinet',
        'render_finish' => 'Satin',
        'slots' => {
          'primary' => { 'hex' => '#F8CFAF', 'category' => 'HPL', 'price_tier' => 'Ekonomis', 'bom_code' => 'WS-HPL-01', 'edging_code' => 'WS-EDG-PVC-01' }
        },
        'targets' => [{ 'name' => 'Body', 'role' => 'primary', 'area_sq_m' => 2.1, 'thickness_mm' => 18.0 }]
      )
      refute_includes html, '<script>alert(1)</script>'
      assert_includes html, '&lt;script&gt;alert(1)&lt;/script&gt;Kabinet'

      html_out = File.join(dir, 'spec.html')
      res_html = Plugin::SpecExporter.export_html({ 'title' => 'Kabinet', 'slots' => ['#F8CFAF', '#77B09F', '#709078', '#58784F'] }, path: html_out)
      assert_equal true, res_html['ok']
      assert File.file?(html_out)

      png_bytes = "\x89PNG\r\n\x1A\nFAKE_PNG".b
      data_url = "data:image/png;base64,#{Base64.strict_encode64(png_bytes)}"
      png_out = File.join(dir, 'spec.png')
      res_png = Plugin::SpecExporter.export_png(data_url, path: png_out)
      assert_equal true, res_png['ok']
      assert_equal png_bytes, File.binread(png_out)
    end
  end

  def test_catalog_recovers_legacy_palettes_and_persists_panel_edits
    previous_env = ENV.to_h.slice('APPDATA', 'LOCALAPPDATA')
    Sketchup.version = '27.0.277'
    Dir.mktmpdir do |dir|
      ENV['APPDATA'] = File.join(dir, 'Roaming')
      ENV['LOCALAPPDATA'] = File.join(dir, 'Local')
      prefs_path = File.join(ENV.fetch('LOCALAPPDATA'), 'SketchUp', 'SketchUp 2027', 'SketchUp', 'PrivatePreferences.json')
      FileUtils.mkdir_p(File.dirname(prefs_path))
      colors = %w[#FD4FB1 #FEB0E8 #00EF9F #01FEE1]
      legacy = { 'name' => 'Splash Lama', 'colors' => colors, 'style' => 'kustom', 'custom' => true }
      settings = { 'custom_presets' => "\"#{JSON.generate([legacy])}\"" }
      prefs = { 'This Computer Only' => { 'palette_craft_su' => settings } }
      prefs_bytes = JSON.generate(prefs)
      File.write(prefs_path, prefs_bytes, encoding: 'UTF-8')
      Sketchup.write_default('palette_craft_su', 'custom_presets', '[')

      _, dialog = open_dialog
      assert_equal [legacy], payload(dialog, 'receiveCustomPresets')

      name = 'Senja "Édisi 2"'
      new_colors = %w[#F8CFAF #77B09F #709078 #58784F]
      dialog.callbacks.fetch('save_custom_preset').call(nil, name, new_colors)
      saved = payload(dialog, 'receiveCustomPresets')
      assert_equal [name, legacy['name']], saved.map { |entry| entry['name'] }
      assert_equal new_colors, saved.first['colors']
      assert_equal name, payload(dialog, 'receiveResult').fetch('saved_preset_name')
      stored_path = File.join(ENV.fetch('APPDATA'), 'plugin-palleteGen', 'custom_presets.json')
      assert_equal saved, JSON.parse(File.read(stored_path, encoding: 'UTF-8'))
      assert_equal prefs_bytes, File.read(prefs_path, encoding: 'UTF-8')

      dialog.close
      _, dialog = open_dialog
      assert_equal saved, payload(dialog, 'receiveCustomPresets')
      [name, legacy['name']].each do |entry_name|
        dialog.callbacks.fetch('delete_custom_preset').call(nil, entry_name)
        assert_equal true, payload(dialog, 'receiveResult').fetch('ok')
      end
      dialog.close
      _, reopened = open_dialog
      assert_empty payload(reopened, 'receiveCustomPresets')
      assert_equal [], JSON.parse(File.read(stored_path, encoding: 'UTF-8'))
      assert_empty @model.operations
    end
  ensure
    Sketchup.version = nil
    %w[APPDATA LOCALAPPDATA].each { |key| ENV[key] = previous_env[key] }
  end

  def test_color_reuses_owned_material_and_groups_undo
    @model.selection << @group
    assert_equal :applied, Plugin::MaterialEngine.apply_solid(@model, @group, '#aa5500')
    assert_equal [[:start, 'plugin-palleteGen · Terapkan warna', true], :commit], @model.operations
    assert_equal [170, 85, 0], @group.material.color.to_a
    assert_equal :unchanged, Plugin::MaterialEngine.apply_solid(@model, @group, '#AA5500')

    second = Sketchup::Group.new(2)
    @model.selection.replace([second])
    assert_equal :applied, Plugin::MaterialEngine.apply_solid(@model, second, '#AA5500')
    assert_same @group.material, second.material
    assert_equal 1, @model.materials.length
  end

  def test_color_preserves_existing_material_with_same_display_name
    @model.selection << @group
    existing = @model.materials.add('plugin-palleteGen #AA5500')
    existing.color = Sketchup::Color.new(1, 2, 3)
    result = Plugin::MaterialEngine.apply_solid(@model, @group, '#AA5500')
    assert_equal :applied, result
    refute_same existing, @group.material
    assert_equal [1, 2, 3], existing.color.to_a
  end

  def test_invalid_color_does_not_open_undo_operation
    @model.selection << @group
    assert_raises(Plugin::MaterialEngine::InputError) do
      Plugin::MaterialEngine.apply_solid(@model, @group, '#12broken')
    end
    assert_empty @model.operations
  end

  def test_failed_write_rolls_back_material_creation
    @model.selection << @group
    def @group.material=(_material)
      raise IOError, 'write failed'
    end
    assert_raises(IOError) { Plugin::MaterialEngine.apply_solid(@model, @group, '#AA5500') }
    assert_equal :abort, @model.operations.last
    assert_empty @model.materials
  end

  def test_refused_operation_does_not_abort_another_operation
    @model.selection << @group
    @model.reject_start = true
    assert_raises(RuntimeError) { Plugin::MaterialEngine.apply_solid(@model, @group, '#AA5500') }
    refute_includes @model.operations, :abort
    assert_empty @model.materials
  end

  def test_dialog_debounces_refresh_and_rebinds_after_reopen
    controller, dialog = open_dialog
    assert_equal 390, dialog.properties.fetch(:width)
    assert_equal 640, dialog.properties.fetch(:height)
    assert File.file?(dialog.file)
    assert_equal 'selection_required', payload(dialog, 'receiveSelection').fetch('status')
    observer = @model.selection.observers.fetch(0)
    @model.selection << @group
    observer.onSelectionAdded(@model.selection, @group)
    observer.onSelectionBulkChange(@model.selection)
    assert_equal [[0.15, false]], UI.timers.values.map { |delay, repeat, _| [delay, repeat] }
    UI.run_timers
    assert_equal 'ready', payload(dialog, 'receiveSelection').fetch('status')

    @model.selection.clear
    observer.onSelectionCleared(@model.selection)
    UI.run_timers
    assert_equal 'selection_required', payload(dialog, 'receiveSelection').fetch('status')
    observer.onSelectionBulkChange(@model.selection)
    dialog.close
    assert_empty UI.timers
    assert_empty @model.selection.observers
    assert_empty Sketchup.observers

    controller.show
    reopened = UI.dialogs.last
    refute_same dialog, reopened
    event(reopened, 'panel_ready')
    assert_equal 'selection_required', payload(reopened, 'receiveSelection').fetch('status')
    assert_equal 1, @model.selection.observers.length
  end

  def test_dialog_refuses_stale_model_even_when_entity_ids_match
    @model.selection << @group
    _, dialog = open_dialog
    new_model = Model.new
    group_with_same_id = Sketchup::Group.new(@group.persistent_id, 'Kabinet di model lain')
    new_model.selection << group_with_same_id
    Sketchup.active_model = new_model
    Sketchup.observers.first.onActivateModel(new_model)
    apply_from_panel(dialog, '#AA5500')
    assert_equal false, payload(dialog, 'receiveResult').fetch('ok')
    assert_nil new_model.selection.first.material
    assert_nil @group.material
    UI.run_timers
    assert_equal 'Kabinet di model lain', payload(dialog, 'receiveSelection').fetch('target').fetch('name')
    assert_empty @model.selection.observers
    assert_equal 1, new_model.selection.observers.length
  end

  def test_dialog_refuses_selection_changed_before_debounce
    @model.selection << @group
    _, dialog = open_dialog
    other = Sketchup::Group.new(2, 'Rak')
    @model.selection.replace([other])
    apply_from_panel(dialog, '#AA5500')
    assert_equal false, payload(dialog, 'receiveResult').fetch('ok')
    assert_nil other.material
    apply_from_panel(dialog, '#AA5500')
    assert_equal true, payload(dialog, 'receiveResult').fetch('ok')
    assert_equal [170, 85, 0], other.material.color.to_a
  end

  def test_ecosystem_spec_registers_all_8_tools_with_hub_contract
    skip 'Kontrak Hub tersedia di checkout ekosistem' unless File.file?(HubRegistry)

    already_loaded = defined?(Luciansvon::SketchUpMcp::Registry)
    opened = false
    Plugin::EcosystemBridge.register!(-> { opened = true })
    require HubRegistry
    registry = Luciansvon::SketchUpMcp::Registry
    assert_equal(already_loaded ? 0 : 1, registry.flush_queue)
    assert_equal 'palette_craft_su', registry.summary.first.fetch('id')
    assert_equal({ 'opened' => true, 'plugin_id' => 'palette_craft_su' },
                 registry.open_plugin_panel('palette_craft_su'))
    assert opened

    registry.reset!
    Plugin::EcosystemBridge.register!(
      -> {},
      on_model_changed: ->(_model, _command) {},
      on_reload: -> {}
    )
    assert_empty $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE

    expected_tools = %w[
      get_selection list_presets apply_palette apply_solid
      flip_grain save_snapshot restore_snapshot purge_unused_materials
    ]
    expected_tools.each do |tool_name|
      tool = registry.find_tool('palette_craft_su', tool_name)
      refute_nil tool, "Missing tool #{tool_name}"
    end

    %w[get_selection list_presets].each do |read_tool|
      refute registry.find_tool('palette_craft_su', read_tool).fetch(:writes_model)
    end
    %w[apply_palette apply_solid flip_grain save_snapshot restore_snapshot purge_unused_materials].each do |write_tool|
      tool = registry.find_tool('palette_craft_su', write_tool)
      assert tool.fetch(:writes_model), "#{write_tool} must set writes_model: true"
      assert tool.fetch(:auto_undo), "#{write_tool} must set auto_undo: true"
    end

    @model.entities << @group
    @model.selection << @group
    assert_equal true, registry.find_tool('palette_craft_su', 'get_selection').fetch(:handler).call(@model, {}).fetch('ok')
    assert_equal true, registry.find_tool('palette_craft_su', 'list_presets').fetch(:handler).call(@model, {}).fetch('ok')

    # Write tools must NOT call model.start_operation because Hub auto_undo wraps them
    apply_res = registry.find_tool('palette_craft_su', 'apply_solid').fetch(:handler).call(@model, { 'color' => '#AA5500' })
    assert_equal true, apply_res.fetch('ok')
    assert_empty @model.operations

    pal_res = registry.find_tool('palette_craft_su', 'apply_palette').fetch(:handler).call(@model, { 'preset_name' => 'Sage Oak' })
    assert_equal true, pal_res.fetch('ok')
    assert_empty @model.operations

    snap_res = registry.find_tool('palette_craft_su', 'save_snapshot').fetch(:handler).call(@model, { 'slot' => 1 })
    assert_equal true, snap_res.fetch('ok')
    rest_res = registry.find_tool('palette_craft_su', 'restore_snapshot').fetch(:handler).call(@model, { 'slot' => 1 })
    assert_equal true, rest_res.fetch('ok')
    purge_res = registry.find_tool('palette_craft_su', 'purge_unused_materials').fetch(:handler).call(@model, {})
    assert_equal true, purge_res.fetch('ok')
  end

  def test_external_model_change_and_hot_reload_reinitializes_panel_safely
    load File.expand_path('../src/palette_craft_su/main.rb', __dir__)
    Plugin.handle_external_model_change(@model, 'test')
    Plugin.handle_hot_reload

    Plugin.open_panel
    dialog = UI.dialogs.last
    event(dialog, 'panel_ready')
    initial_scripts = dialog.scripts.length

    @model.selection << @group
    Plugin.handle_external_model_change(@model, 'create_box')
    added_for_change = dialog.scripts[initial_scripts..]
    assert_equal 1, added_for_change.count { |s| s.include?('.receiveSelection(') }
    assert_equal 0, added_for_change.count { |s| s.include?('.receivePresets(') }
    assert_equal 'ready', payload(dialog, 'receiveSelection').fetch('status')

    before_reload = dialog.scripts.length
    before_set_file = dialog.set_file_count
    Plugin.handle_hot_reload
    assert_equal before_set_file + 1, dialog.set_file_count
    added_for_reload = dialog.scripts[before_reload..]
    assert_equal 1, added_for_reload.count { |s| s.include?('.receiveSelection(') }
    assert_equal 1, added_for_reload.count { |s| s.include?('.receivePresets(') }

    # Simulate webview firing panel_ready again after set_file during hot reload
    before_ready = dialog.scripts.length
    event(dialog, 'panel_ready')
    after_ready = dialog.scripts[before_ready..]
    assert_equal 1, after_ready.count { |s| s.include?('.receiveSelection(') }
    assert_equal 1, after_ready.count { |s| s.include?('.receivePresets(') }
    assert_equal 1, after_ready.count { |s| s.include?('.receiveProductionCatalog(') }
  ensure
    UI.dialogs.last&.close
  end

  def test_duplicate_table_legs_and_rails_share_family_role_and_material
    top = Sketchup::Group.new(801, 'Top Meja', bounds: Geom::BoundingBox.new(48, 24, 1.5))
    leg_l = Sketchup::Group.new(802, '', bounds: Geom::BoundingBox.new(2.0, 18.0, 28.0))
    leg_r = Sketchup::Group.new(803, '', bounds: Geom::BoundingBox.new(18.0, 2.0, 28.0), transformation: Geom::Transformation.scaling(-1, 1, 1))
    shelf = Sketchup::Group.new(804, 'rak/dudukan-2', bounds: Geom::BoundingBox.new(19.7, 18.1, 0.7))
    rail_f = Sketchup::Group.new(805, 'tundan depan', bounds: Geom::BoundingBox.new(1.18, 19.69, 1.57))
    rail_b = Sketchup::Group.new(806, 'tundan belakang-1', bounds: Geom::BoundingBox.new(1.18, 19.69, 1.57))

    @model.selection.replace([top, leg_l, leg_r, shelf, rail_f, rail_b])
    desc = Plugin::SelectionContext.describe(@model)
    by_id = desc.fetch('targets').each_with_object({}) { |t, acc| acc[t['id']] = t }

    assert_equal by_id['802'].fetch('family_id'), by_id['803'].fetch('family_id')
    assert_equal by_id['802'].fetch('role'), by_id['803'].fetch('role')

    assert_equal by_id['805'].fetch('family_id'), by_id['806'].fetch('family_id')
    assert_equal by_id['805'].fetch('role'), by_id['806'].fetch('role')
    refute_includes %w[backing edging], by_id['805'].fetch('role')
    refute_includes %w[backing edging], by_id['806'].fetch('role')

    res = Plugin::MaterialEngine.apply_palette(
      @model,
      Plugin::SelectionContext.paintable_targets(@model),
      {
        'slots' => {
          'primary' => '#61305D',
          'secondary' => '#B45C6C',
          'accent' => '#E67C7C',
          'detail' => '#F6B679'
        }
      }
    )
    assert_equal 'applied', res.fetch('status')
    assert_same leg_l.material, leg_r.material
    assert_same rail_f.material, rail_b.material
  end

  def test_four_identical_chair_legs_and_true_thin_backing_edging
    leg_def = Sketchup::Definition.new('Komponen Kaki', bounds: Geom::BoundingBox.new(1.8, 1.8, 18.0))
    legs = (1..4).map { |i| Sketchup::ComponentInstance.new(900 + i, '', definition: leg_def) }
    seat = Sketchup::Group.new(910, 'Dudukan', bounds: Geom::BoundingBox.new(18.0, 18.0, 1.2))
    @model.selection.replace([seat] + legs)

    targets = Plugin::SelectionContext.resolve_targets(@model)
    leg_targets = targets.select { |t| t.id.start_with?('90') }
    assert_equal 1, leg_targets.map(&:family_id).uniq.length
    assert_equal 1, leg_targets.map(&:role).uniq.length

    Plugin::MaterialEngine.apply_palette(
      @model,
      targets,
      ['#61305D', '#B45C6C', '#E67C7C', '#F6B679']
    )
    assert_equal 1, legs.map(&:material).uniq.length

    classified = Plugin::RoleMapper.assign_roles([
      { 'name' => 'Panel Belakang', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.96, 'thickness_mm' => 5.0, 'dims_mm' => [5.0, 600.0, 800.0] },
      { 'name' => 'Strip Tepi', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.04, 'thickness_mm' => 2.0, 'dims_mm' => [2.0, 22.0, 800.0] }
    ]).map { |t| [t['name'], t['role']] }.to_h
    assert_equal 'backing', classified['Panel Belakang']
    assert_equal 'edging', classified['Strip Tepi']
  end

  def test_balanced_duplicate_area_mapping_modes_and_family_overrides
    top_meja = { 'id' => '1', 'name' => 'Top Meja', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.0, 'thickness_mm' => 25.0, 'dims_mm' => [25.0, 600.0, 1200.0], 'face_count' => 6 }
    legs = (1..4).map do |idx|
      {
        'id' => (10 + idx).to_s,
        'name' => "Part #{idx}",
        'definition_name' => '',
        'tag_name' => '',
        'area_sq_m' => 0.30,
        'thickness_mm' => 40.0,
        'dims_mm' => [40.0, 40.0, 720.0],
        'face_count' => 6
      }
    end
    shelf = { 'id' => '20', 'name' => 'Ambalan Bawah', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.45, 'thickness_mm' => 18.0, 'dims_mm' => [18.0, 400.0, 900.0], 'face_count' => 6 }

    # area_only mode ignores keywords: 1 tabletop (1.0 m2) must beat 4 identical legs (0.30*sqrt(4)=0.60, even though 4*0.30=1.20!)
    area_only = Plugin::RoleMapper.assign_roles([top_meja] + legs + [shelf], mode: 'area_only')
    assert_equal 'primary', area_only.first.fetch('role')
    leg_roles = area_only[1..4].map { |row| row.fetch('role') }.uniq
    assert_equal ['secondary'], leg_roles
    assert_equal 'accent', area_only.last.fetch('role')

    # Smart mode maps Top Meja -> primary
    smart = Plugin::RoleMapper.assign_roles([top_meja] + legs + [shelf], mode: 'smart')
    assert_equal 'primary', smart.first.fetch('role')

    # detect_special: false disables backing/edging classification
    thin_back = { 'id' => '30', 'name' => 'Triplek Belakang', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.8, 'thickness_mm' => 4.0, 'dims_mm' => [4.0, 600.0, 800.0] }
    no_special = Plugin::RoleMapper.assign_roles([top_meja, thin_back], mode: 'smart', detect_special: false)
    refute_equal 'backing', no_special.last.fetch('role')

    # family_overrides via DialogController + apply_palette paints entire twin family with overridden role
    leg_groups = (1..4).map { |i| Sketchup::Group.new(950 + i, '', bounds: Geom::BoundingBox.new(1.57, 1.57, 28.35)) }
    tabletop_grp = Sketchup::Group.new(950, 'Top Meja', bounds: Geom::BoundingBox.new(47.24, 23.62, 1.0))
    @model.selection.replace([tabletop_grp] + leg_groups)

    controller, dialog = open_dialog
    desc = payload(dialog, 'receiveSelection')
    leg_fam = desc.fetch('families').find { |f| f.fetch('count') == 4 }
    refute_nil leg_fam

    dialog.callbacks.fetch('update_mapping_options').call(nil, JSON.generate({
      'mode' => 'area_only',
      'detect_special' => false,
      'family_overrides' => { leg_fam.fetch('family_id') => 'accent' }
    }))
    updated = payload(dialog, 'receiveSelection')
    assert_equal 'accent', updated.fetch('families').find { |f| f.fetch('family_id') == leg_fam.fetch('family_id') }.fetch('role')

    dialog.callbacks.fetch('apply_palette').call(nil, updated.fetch('revision'), JSON.generate({
      'slots' => {
        'primary' => '#111111',
        'secondary' => '#222222',
        'accent' => '#E67C7C',
        'detail' => '#444444'
      }
    }))
    assert_equal 1, leg_groups.map(&:material).uniq.length
    assert_equal [230, 124, 124], leg_groups.first.material.color.to_a
  ensure
    UI.dialogs.last&.close
  end

  def test_procedural_texture_generator_and_bridge_integration
    Dir.mktmpdir do |dir|
      Plugin::TextureGenerator::PATTERNS.each_key do |pattern_id|
        res = Plugin::TextureGenerator.generate(pattern_id, '#B67C51', output_dir: dir)
        assert_equal true, res.fetch('ok')
        assert File.file?(res.fetch('path'))
        bytes = File.binread(res.fetch('path'))
        assert_equal "\x89PNG\r\n\x1A\n".b, bytes.byteslice(0, 8)
        assert res.fetch('size_mm') > 0
      end
    end

    @model.selection << @group
    _, dialog = open_dialog
    dialog.callbacks.fetch('generate_slot_texture').call(nil, 'primary', 'wood_grain', '#B67C51')
    tex_payload = payload(dialog, 'receiveSlotTexture')
    assert_equal 'primary', tex_payload.fetch('role')
    assert File.file?(tex_payload.fetch('path'))
    assert_equal 600, tex_payload.fetch('size_mm')

    # Verify EcosystemBridge exposes generate_texture tool
    require HubRegistry if File.file?(HubRegistry)
    if defined?(Luciansvon::SketchUpMcp::Registry)
      registry = Luciansvon::SketchUpMcp::Registry
      registry.reset!
      Plugin::EcosystemBridge.register!(-> {})
      tool = registry.find_tool('palette_craft_su', 'generate_texture')
      refute_nil tool
      out = tool.fetch(:handler).call(@model, { 'pattern' => 'fabric_linen', 'color' => '#77B09F' })
      assert_equal true, out.fetch('ok')
      assert File.file?(out.fetch('path'))
    end
  ensure
    File.delete(tex_payload.fetch('path')) if tex_payload && tex_payload['path'] && File.file?(tex_payload['path'])
    UI.dialogs.last&.close
  end

  def test_hot_reload_nil_ivars_and_rebound_callbacks
    @model.selection << @group
    controller, dialog = open_dialog
    controller.instance_variable_set(:@mapping_options, nil)
    controller.instance_variable_set(:@target_ids, nil)
    controller.instance_variable_set(:@revision, nil)

    controller.reload_ui!
    dialog.callbacks.fetch('panel_ready').call(nil)
    desc = payload(dialog, 'receiveSelection')
    assert_equal 'smart', desc.fetch('mapping_options').fetch('mode')

    dialog.callbacks.fetch('update_mapping_options').call(nil, JSON.generate({ 'mode' => 'area_only', 'detect_special' => true }))
    updated = payload(dialog, 'receiveSelection')
    assert_equal 'area_only', updated.fetch('mapping_options').fetch('mode')

    dialog.callbacks.fetch('generate_slot_texture').call(nil, 'primary', 'wood_grain', '#B67C51')
    tex = payload(dialog, 'receiveSlotTexture')
    assert File.file?(tex.fetch('path'))

    dialog.callbacks.fetch('apply_palette').call(nil, updated.fetch('revision'), JSON.generate({
      'slots' => {
        'primary' => '#6F2E8F',
        'secondary' => '#925CCD',
        'accent' => '#EB7130',
        'detail' => '#F39F3D'
      }
    }))
    result = payload(dialog, 'receiveResult')
    assert_equal true, result.fetch('ok'), result.inspect
  ensure
    File.delete(tex.fetch('path')) if tex && tex['path'] && File.file?(tex['path'])
    UI.dialogs.last&.close
  end

  def test_ambang_depan_and_ambang_belakang_twin_structural_classification
    targets = [
      { 'id' => 't1', 'name' => 'Coffee Table 960 - Top meja', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.8, 'thickness_mm' => 24.0, 'dims_mm' => [24.0, 600.0, 960.0] },
      { 'id' => 'a1', 'name' => 'Coffee Table 960 - Ambang depan', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.14, 'thickness_mm' => 12.0, 'dims_mm' => [12.0, 60.0, 820.0] },
      { 'id' => 'a2', 'name' => 'Coffee Table 960 - Ambang belakang', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.14, 'thickness_mm' => 12.0, 'dims_mm' => [12.0, 60.0, 820.0] },
      { 'id' => 'b1', 'name' => 'Coffee Table 960 - Panel belakang', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.72, 'thickness_mm' => 4.0, 'dims_mm' => [4.0, 450.0, 800.0] }
    ]
    assigned = Plugin::RoleMapper.assign_roles(targets, mode: 'smart', detect_special: true)
    by_id = assigned.each_with_object({}) { |item, acc| acc[item.fetch('id')] = item }
    assert_equal by_id['a1'].fetch('family_id'), by_id['a2'].fetch('family_id')
    assert_equal by_id['a1'].fetch('role'), by_id['a2'].fetch('role')
    refute_equal 'backing', by_id['a2'].fetch('role')
    assert_equal 'backing', by_id['b1'].fetch('role')
  end

  def test_coffee_table_thin_top_layers_are_not_classified_as_backing
    targets = [
      { 'id' => '178474', 'name' => 'Coffee Table 960 - Top - dasar krem', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 1.09, 'thickness_mm' => 18.0, 'dims_mm' => [18.0, 540.0, 960.0] },
      { 'id' => '179298', 'name' => 'Coffee Table 960 - Top - bidang navy', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.95, 'thickness_mm' => 6.0, 'dims_mm' => [6.0, 506.0, 926.0] },
      { 'id' => '178730', 'name' => 'Coffee Table 960 - Top - tepian belakang', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.53, 'thickness_mm' => 6.0, 'dims_mm' => [6.0, 270.0, 960.0] },
      { 'id' => '179014', 'name' => 'Coffee Table 960 - Top - tepian depan', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.53, 'thickness_mm' => 6.0, 'dims_mm' => [6.0, 270.0, 960.0] },
      { 'id' => '179554', 'name' => 'Coffee Table 960 - Penopang lengkung kiri', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.40, 'thickness_mm' => 32.0, 'dims_mm' => [32.0, 396.0, 458.0] },
      { 'id' => '179943', 'name' => 'Coffee Table 960 - Penopang lengkung kanan', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.40, 'thickness_mm' => 32.0, 'dims_mm' => [32.0, 396.0, 458.0] },
      { 'id' => '180396', 'name' => 'Coffee Table 960 - Rak bawah navy', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.52, 'thickness_mm' => 18.0, 'dims_mm' => [18.0, 338.0, 720.0] },
      { 'id' => '180332', 'name' => 'Coffee Table 960 - Ambang depan', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.08, 'thickness_mm' => 26.0, 'dims_mm' => [26.0, 28.0, 712.0] },
      { 'id' => '180364', 'name' => 'Coffee Table 960 - Ambang belakang', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.08, 'thickness_mm' => 26.0, 'dims_mm' => [26.0, 28.0, 712.0] }
    ]

    %w[smart area_only].each do |mode|
      assigned = Plugin::RoleMapper.assign_roles(targets, mode: mode, detect_special: true)
      by_id = assigned.each_with_object({}) { |item, acc| acc[item.fetch('id')] = item }
      assigned.each do |item|
        refute_includes %w[backing edging], item.fetch('role'), "Mode #{mode} salah memasukkan #{item['name']} ke #{item['role']}"
      end
      assert_equal 'primary', by_id['178474'].fetch('role')
      assert_equal by_id['178730'].fetch('family_id'), by_id['179014'].fetch('family_id')
      assert_equal by_id['178730'].fetch('role'), by_id['179014'].fetch('role')
      assert_equal by_id['179554'].fetch('family_id'), by_id['179943'].fetch('family_id')
      assert_equal by_id['179554'].fetch('role'), by_id['179943'].fetch('role')
      assert_equal by_id['180332'].fetch('family_id'), by_id['180364'].fetch('family_id')
      assert_equal by_id['180332'].fetch('role'), by_id['180364'].fetch('role')
    end
  end

  def test_hardware_fasteners_skipped_in_multi_selection_and_wide_kaki_ranked_by_area
    mm = ->(w, d, h) { Geom::BoundingBox.new(w / 25.4, d / 25.4, h / 25.4) }
    top = Sketchup::Group.new(1001, 'top', bounds: mm.call(572.0, 550.0, 18.0))
    rack = Sketchup::Group.new(1002, 'rak/dudukan-2', bounds: mm.call(500.0, 460.0, 18.0))
    back = Sketchup::Group.new(1003, 'sandaran', bounds: mm.call(500.0, 442.0, 23.0))
    leg_l = Sketchup::Group.new(1004, 'kaki kiri-1', bounds: mm.call(36.0, 540.2, 640.1))
    leg_r = Sketchup::Group.new(1005, 'kaki kiri-1', bounds: mm.call(36.0, 540.2, 640.1))
    rail_1 = Sketchup::Group.new(1006, 'tundan depan', bounds: mm.call(30.0, 500.0, 40.0))
    rail_2 = Sketchup::Group.new(1007, 'tundan depan-1', bounds: mm.call(30.0, 500.0, 40.0))
    rail_3 = Sketchup::Group.new(1008, 'tundan belakang-1', bounds: mm.call(30.0, 500.0, 40.0))

    bolt_ring = Sketchup::Group.new(1021, '', bounds: mm.call(2.0, 13.0, 13.0))
    bolt_shaft = Sketchup::Group.new(1022, '', bounds: mm.call(45.0, 6.0, 6.0))
    bolt_def = Sketchup::Definition.new('BAUT JCBC M6x35mm - HARDWARE', entities: [bolt_ring, bolt_shaft], bounds: mm.call(47.0, 13.0, 13.0))
    bolt_comp = Sketchup::ComponentInstance.new(1020, '', definition: bolt_def)
    bolt_pack = Sketchup::Group.new(1019, '', entities: [bolt_comp], bounds: mm.call(47.0, 372.8, 13.0))
    pin_group = Sketchup::Group.new(1023, '', entities: [Sketchup::Group.new(1024, 'pin', bounds: mm.call(15.0, 7.9, 7.9))])
    ba_comp = Sketchup::ComponentInstance.new(1025, '', definition: Sketchup::Definition.new('BA142030UHDT', bounds: mm.call(17.0, 29.9, 17.0)))

    @model.selection.replace([top, rack, back, leg_l, leg_r, rail_1, rail_2, rail_3, bolt_pack, pin_group, ba_comp])
    desc = Plugin::SelectionContext.describe(@model)
    assert_equal 8, desc.fetch('target_count')
    assert_operator desc.fetch('skipped_hardware_count'), :>=, 3
    assert_equal 0, desc.dig('role_preview', 'edging')
    assert_equal 0, desc.dig('role_preview', 'backing')
    assert_includes desc.fetch('summary'), 'hardware dilewati'

    by_id = desc.fetch('targets').each_with_object({}) { |t, acc| acc[t.fetch('id')] = t }
    assert_equal 'primary', by_id['1004'].fetch('role')
    assert_equal 'primary', by_id['1005'].fetch('role')
    assert_equal 'secondary', by_id['1001'].fetch('role')
    refute_equal 'accent', by_id['1004'].fetch('role')

    # Selecting only a single hardware item still lets the user inspect/color it manually
    @model.selection.replace([bolt_comp])
    only_hw = Plugin::SelectionContext.describe(@model)
    assert_operator only_hw.fetch('target_count'), :>=, 1
    assert_equal 0, only_hw.fetch('skipped_hardware_count')

    # Slim legs remain accent
    slim_leg = { 'id' => 'sl1', 'name' => 'Kaki Meja', 'definition_name' => '', 'tag_name' => '', 'area_sq_m' => 0.12, 'thickness_mm' => 40.0, 'dims_mm' => [40.0, 40.0, 720.0] }
    assert_equal 'accent', Plugin::RoleMapper.detect_explicit_role(slim_leg)
  end
end
