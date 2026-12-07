# frozen_string_literal: true

require 'json'
require 'minitest/autorun'
require 'tmpdir'
require_relative 'support/sketchup_stub'

unless defined?(Luciansvon::SketchUpMcp::Registry)
  module Luciansvon
    module SketchUpMcp
      class CommandError < StandardError
        attr_reader :code

        def initialize(code, message)
          super(message)
          @code = code
        end
      end

      module Registry
        @registered = {}
        @flushed = 0

        module_function

        def flush_queue
          queue = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE
          return 0 unless queue.is_a?(Array)

          while (spec = queue.shift)
            @registered[spec[:id]] = spec
            @flushed += 1
          end
          @flushed
        end

        def registered
          @registered
        end
      end
    end
  end
end

require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/core/forma_bridge'
require_relative '../src/cadops_studio/main'

class CadOpsFormaBridgeTest < Minitest::Test
  DEFAULT_FORMA_BIN = File.join(
    ENV.fetch('LOCALAPPDATA', ''),
    'Luciansvon',
    'forma',
    'bin',
    'forma.exe'
  ).freeze

  def setup
    @model = Sketchup::Model.new
    Sketchup.active_model = @model
    @bridge = Bima::CadOps::Core::FormaBridge
    @saved_env_forma = ENV['BIMA_FORMA_BIN']
    @saved_env_mcp = ENV['BIMA_FORMA_MCP_BIN']
  end

  def teardown
    ENV['BIMA_FORMA_BIN'] = @saved_env_forma
    ENV['BIMA_FORMA_MCP_BIN'] = @saved_env_mcp
  end

  def ensure_real_forma!
    skip 'forma.exe belum terpasang di LOCALAPPDATA' unless File.file?(DEFAULT_FORMA_BIN)
  end

  def build_box_group(name: 'Box_100x50x20', w_mm: 100.0, d_mm: 50.0, h_mm: 20.0)
    w = w_mm / Bima::CadOps::MM_PER_INCH
    d = d_mm / Bima::CadOps::MM_PER_INCH
    h = h_mm / Bima::CadOps::MM_PER_INCH
    defn = Sketchup::ComponentDefinition.new(name)

    p000 = Sketchup::Vertex.new(Geom::Point3d.new(0, 0, 0))
    p100 = Sketchup::Vertex.new(Geom::Point3d.new(w, 0, 0))
    p110 = Sketchup::Vertex.new(Geom::Point3d.new(w, d, 0))
    p010 = Sketchup::Vertex.new(Geom::Point3d.new(0, d, 0))
    p001 = Sketchup::Vertex.new(Geom::Point3d.new(0, 0, h))
    p101 = Sketchup::Vertex.new(Geom::Point3d.new(w, 0, h))
    p111 = Sketchup::Vertex.new(Geom::Point3d.new(w, d, h))
    p011 = Sketchup::Vertex.new(Geom::Point3d.new(0, d, h))

    faces = [
      [[p000, p010, p110, p100], Geom::Vector3d.new(0, 0, -1)],
      [[p001, p101, p111, p011], Geom::Vector3d.new(0, 0, 1)],
      [[p000, p100, p101, p001], Geom::Vector3d.new(0, -1, 0)],
      [[p100, p110, p111, p101], Geom::Vector3d.new(1, 0, 0)],
      [[p110, p010, p011, p111], Geom::Vector3d.new(0, 1, 0)],
      [[p010, p000, p001, p011], Geom::Vector3d.new(-1, 0, 0)]
    ]

    faces.each do |verts, normal|
      edges = verts.each_with_index.map { |v, i| Sketchup::Edge.new(v, verts[(i + 1) % verts.length]) }
      face = Sketchup::Face.new(vertices: verts, edges: edges, normal: normal, area: 10.0)
      edges.each do |edge|
        edge.faces << face
        defn.entities.add_raw(edge)
      end
      defn.entities.add_raw(face)
    end

    grp = Sketchup::Group.new(defn, Geom::Transformation.new, name)
    @model.entities.add_raw(grp)
    grp
  end

  def test_capabilities_resolves_env_override_and_rejects_corrupt_or_missing
    Dir.mktmpdir('cadops-forma-caps-') do |tmp|
      missing = File.join(tmp, 'missing_forma.exe')
      ENV['BIMA_FORMA_BIN'] = missing
      caps_missing = @bridge.capabilities
      assert_equal false, caps_missing['available']
      assert_equal 'binary_missing', caps_missing['reason']
      assert_equal 'GPL-3.0-or-later', caps_missing['license']
      assert_equal true, caps_missing['out_of_process']

      corrupt = File.join(tmp, 'corrupt_forma.exe')
      File.binwrite(corrupt, 'NOT_AN_EXECUTABLE')
      ENV['BIMA_FORMA_BIN'] = corrupt
      caps_corrupt = @bridge.capabilities
      assert_equal false, caps_corrupt['available']
      assert_equal 'invalid_binary', caps_corrupt['reason']

      ensure_real_forma!
      # Simulasikan manifest digest mismatch
      copied_exe = File.join(tmp, 'forma.exe')
      File.binwrite(copied_exe, File.binread(DEFAULT_FORMA_BIN))
      File.write(File.join(tmp, 'manifest.json'), JSON.generate({
        'schema_version' => 1,
        'version' => '0.4.5',
        'binaries' => {
          'forma.exe' => { 'sha256' => '0' * 64 }
        }
      }))
      ENV['BIMA_FORMA_BIN'] = copied_exe
      caps_mismatch = @bridge.capabilities
      assert_equal false, caps_mismatch['available']
      assert_equal 'manifest_digest_mismatch', caps_mismatch['reason']

      # Override menunjuk ke binary asli di bin/ beserta manifest valid
      ENV['BIMA_FORMA_BIN'] = DEFAULT_FORMA_BIN
      caps_ok = @bridge.capabilities
      assert_equal true, caps_ok['available']
      assert_equal true, caps_ok['manifest_verified']
      assert_equal true, caps_ok['forma_mcp_available']
      assert_match(/\A[0-9a-f]{64}\z/, caps_ok['forma_sha256'])
      assert_match(/\A[0-9a-f]{64}\z/, caps_ok['forma_mcp_sha256'])
      assert_equal '0.4.5', caps_ok['version']
    end
  end

  def test_eval_pipe_to_mesh_rejects_invalid_script_unit_and_timeout
    err_empty = assert_raises(@bridge::Error) do
      @bridge.eval_pipe_to_mesh("   \n\t ")
    end
    assert_equal 'invalid_arguments', err_empty.code

    err_unit = assert_raises(@bridge::Error) do
      @bridge.eval_pipe_to_mesh('p = box(10, 10, 10)', unit: 'km')
    end
    assert_equal 'invalid_arguments', err_unit.code

    err_big = assert_raises(@bridge::Error) do
      @bridge.eval_pipe_to_mesh('a' * (@bridge::MAX_SCRIPT_BYTES + 10))
    end
    assert_equal 'request_too_large', err_big.code

    ensure_real_forma!
    # Uji mekanisme timeout menggunakan helper wait_for_process! yang disuntikkan sleep melebihi timeout
    ENV['BIMA_FORMA_BIN'] = DEFAULT_FORMA_BIN
    pid = Process.spawn(RbConfig.ruby, '-e', 'sleep 2', in: File::NULL, out: File::NULL, err: File::NULL)
    err_timeout = assert_raises(@bridge::Error) do
      @bridge.send(:wait_for_process!, pid, 0.05)
    end
    assert_equal 'timed_out', err_timeout.code
  end

  def test_stl_binary_and_ascii_parsing_roundtrip
    tri_a = [[0.0, 0.0, 0.0], [10.0, 0.0, 0.0], [0.0, 10.0, 0.0], [0.0, 0.0, 1.0]]
    tri_b = [[0.0, 0.0, 0.0], [0.0, 0.0, 10.0], [10.0, 0.0, 0.0], [0.0, -1.0, 0.0]]

    bin_stl = @bridge.encode_binary_stl([tri_a, tri_b])
    parsed_bin = @bridge.parse_stl_triangles(bin_stl)
    assert_equal 2, parsed_bin.length
    assert_in_delta 10.0, parsed_bin[0][1][0], 1e-4
    assert_in_delta 10.0, parsed_bin[1][1][2], 1e-4

    ascii_stl = <<~STL
      solid test_part
        facet normal 0 0 1
          outer loop
            vertex 0.0 0.0 0.0
            vertex 25.0 0.0 0.0
            vertex 0.0 15.0 0.0
          endloop
        endfacet
      endsolid test_part
    STL
    parsed_ascii = @bridge.parse_stl_triangles(ascii_stl)
    assert_equal 1, parsed_ascii.length
    assert_in_delta 25.0, parsed_ascii[0][1][0], 1e-6
    assert_in_delta 15.0, parsed_ascii[0][2][1], 1e-6
  end

  def test_integration_real_forma_eval_inspect_and_render
    ensure_real_forma!
    ENV['BIMA_FORMA_BIN'] = DEFAULT_FORMA_BIN

    script = 'plate = box(100, 50, 20) | cut(cyl(10, 30))'
    res = @bridge.eval_pipe_to_mesh(script, unit: 'mm', timeout_s: 15.0)
    assert_equal true, res['ok']
    assert_equal 'mm', res['unit']
    assert_operator res['triangle_count'], :>, 12
    assert_equal true, res.dig('invariants', 'watertight')
    assert_equal 0, res.dig('invariants', 'non_manifold_edges')
    assert_in_delta 100.0, res.dig('invariants', 'size', 0), 0.1
    assert_in_delta 50.0, res.dig('invariants', 'size', 1), 0.1
    assert_in_delta 20.0, res.dig('invariants', 'size', 2), 0.1
    assert_operator res['runtime_ms'], :>=, 0.0

    insp = @bridge.inspect_mesh_triangles(res['triangles'], timeout_s: 15.0)
    assert_equal true, insp['ok']
    assert_equal true, insp['watertight']
    assert_equal 0, insp['non_manifold_edges']
    assert_operator insp['volume'], :>, 90_000.0
    assert_operator insp['surface_area'], :>, 0.0
    refute_nil insp['wall_thickness']
    assert_operator insp.dig('wall_thickness', 'min'), :>, 0.0
    assert_equal true, insp.dig('lint', 'clean')

    # Buang 1 segitiga untuk memverifikasi deteksi mesh terbuka (non-watertight)
    open_tris = res['triangles'][0...-1]
    insp_open = @bridge.inspect_mesh_triangles(open_tris, timeout_s: 15.0)
    assert_equal true, insp_open['ok']
    assert_equal false, insp_open['watertight']
    assert_operator insp_open['boundary_edges'], :>, 0
    assert_equal false, insp_open.dig('lint', 'clean')
    codes = insp_open.dig('lint', 'findings').map { |f| f['code'] }
    assert_includes codes, 'INVALID_SOLID'

    Dir.mktmpdir('cadops-forma-render-') do |tmp|
      png_path = File.join(tmp, 'preview.png')
      ren = @bridge.render_preview_png(script, png_path, view: 'quad', unit: 'mm', size: 256)
      assert_equal true, ren['ok']
      assert File.file?(png_path)
      raw = File.binread(png_path)
      assert raw.start_with?("\x89PNG\r\n\x1a\n".b)
      assert_operator raw.bytesize, :>, 1000
    end
  end

  def test_api_and_ecosystem_bridge_forma_tools_with_sketchup_doubles
    ensure_real_forma!
    ENV['BIMA_FORMA_BIN'] = DEFAULT_FORMA_BIN

    caps = Bima::CadOps::API.capabilities
    assert_equal true, caps['ok']
    assert_equal true, caps.dig('forma', 'available')

    spec = Luciansvon::SketchUpMcp::Registry.registered['cadops_studio']
    refute_nil spec

    status_tool = spec[:tools].find { |t| t[:name] == 'forma_status' }
    inspect_tool = spec[:tools].find { |t| t[:name] == 'forma_inspect_selection' }
    generate_tool = spec[:tools].find { |t| t[:name] == 'forma_generate_group' }
    refute_nil status_tool
    refute_nil inspect_tool
    refute_nil generate_tool

    assert_equal false, status_tool[:writes_model]
    assert_equal false, inspect_tool[:writes_model]
    assert_equal true, generate_tool[:writes_model]
    assert_equal true, generate_tool[:auto_undo]

    st = status_tool[:handler].call(@model, {})
    assert_equal true, st['ok']
    assert_equal true, st['available']

    # Panggil lewat EcosystemBridge -> manage_operation: false (Hub pemilik transaksi Undo)
    gen = generate_tool[:handler].call(@model, {
      'script' => 'part = box(100, 50, 20) | cut(cyl(10, 30))',
      'group_name' => 'Pelat_Flange',
      'origin_mm' => [10.0, 20.0, 0.0],
      'unit' => 'mm'
    })
    assert_equal true, gen['ok']
    assert_equal 'Pelat_Flange', gen['created_name']
    assert_operator gen['face_count'], :>, 12
    assert_operator gen['triangle_count'], :>, 12
    assert_in_delta 100.0, gen.dig('bounds_mm', 0), 0.2
    assert_in_delta 50.0, gen.dig('bounds_mm', 1), 0.2
    assert_in_delta 20.0, gen.dig('bounds_mm', 2), 0.2
    assert_equal true, gen.dig('metadata', 'raw_stock_locked')
    assert_equal 'forma_generate', gen.dig('metadata', 'last_operation', 'op')
    assert_empty @model.operations, 'MCP Hub call must not open nested start_operation'

    created_grp = @model.entities.grep(Sketchup::Group).find { |g| g.name == 'Pelat_Flange' }
    refute_nil created_grp
    tr_arr = created_grp.transformation.to_a
    assert_in_delta 10.0 / Bima::CadOps::MM_PER_INCH, tr_arr[12], 1e-6
    assert_in_delta 20.0 / Bima::CadOps::MM_PER_INCH, tr_arr[13], 1e-6

    # Panggil API langsung dengan manage_operation: true -> wajib membungkus start/commit
    direct = Bima::CadOps::API.forma_generate_group(
      @model,
      script: 'part = box(40, 40, 10)',
      group_name: 'Kubus_Langsung',
      manage_operation: true
    )
    assert_equal true, direct['ok']
    assert_equal [[:start, 'CadOps Studio: Forma Generate'], [:commit]], @model.operations

    # Uji forma_inspect_selection pada grup kotak 100x50x20 mm
    box_grp = build_box_group(name: 'Kotak_Uji', w_mm: 100.0, d_mm: 50.0, h_mm: 20.0)
    @model.selection.set([box_grp])
    insp_res = inspect_tool[:handler].call(@model, {})
    assert_equal true, insp_res['ok']
    assert_equal 'Kotak_Uji', insp_res['target_name']
    assert_equal true, insp_res['watertight']
    assert_equal 0, insp_res['non_manifold_edges']
    assert_in_delta 100_000.0, insp_res['volume'], 50.0
    refute_nil insp_res['wall_thickness']
  end
end
