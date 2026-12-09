# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative 'support/sketchup_stub'
require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/engines/boolean_engine'

class CadOpsBooleanKernelTest < Minitest::Test
  CADOPS_ROOT = File.expand_path('..', __dir__)
  WORKER_BIN = File.join(
    CADOPS_ROOT, 'native', 'cadops_kernel', 'target',
    'x86_64-pc-windows-msvc', 'release', 'cadops_kernel.exe'
  )

  def setup
    unless File.file?(WORKER_BIN)
      manifest = File.join(CADOPS_ROOT, 'native', 'cadops_kernel', 'Cargo.toml')
      target_dir = File.join(CADOPS_ROOT, 'native', 'cadops_kernel', 'target')
      ok = system('cargo', 'build', '--locked', '--release', '--manifest-path', manifest,
                  '--target-dir', target_dir, '--target', 'x86_64-pc-windows-msvc',
                  out: File::NULL, err: File::NULL)
      raise "Failed to build cadops_kernel.exe for tests" unless ok && File.file?(WORKER_BIN)
    end
  end

  def unit_cube
    p = [
      Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(1, 0, 0),
      Geom::Point3d.new(1, 1, 0), Geom::Point3d.new(0, 1, 0),
      Geom::Point3d.new(0, 0, 1), Geom::Point3d.new(1, 0, 1),
      Geom::Point3d.new(1, 1, 1), Geom::Point3d.new(0, 1, 1)
    ]
    tris = [
      [p[0], p[2], p[1], Geom::Vector3d.new(0, 0, -1)],
      [p[0], p[3], p[2], Geom::Vector3d.new(0, 0, -1)],
      [p[4], p[5], p[6], Geom::Vector3d.new(0, 0, 1)],
      [p[4], p[6], p[7], Geom::Vector3d.new(0, 0, 1)],
      [p[0], p[1], p[5], Geom::Vector3d.new(0, -1, 0)],
      [p[0], p[5], p[4], Geom::Vector3d.new(0, -1, 0)],
      [p[2], p[3], p[7], Geom::Vector3d.new(0, 1, 0)],
      [p[2], p[7], p[6], Geom::Vector3d.new(0, 1, 0)],
      [p[0], p[4], p[7], Geom::Vector3d.new(-1, 0, 0)],
      [p[0], p[7], p[3], Geom::Vector3d.new(-1, 0, 0)],
      [p[1], p[2], p[6], Geom::Vector3d.new(1, 0, 0)],
      [p[1], p[6], p[5], Geom::Vector3d.new(1, 0, 0)]
    ]
    bb = Geom::BoundingBox.new.add([0, 0, 0], [1, 1, 1])
    [tris, bb]
  end

  def closed_cylinder(radial_segments:, height_rings:)
    radius = 10.0
    height = 20.0
    rings = (0..height_rings).map do |iz|
      z = height * iz.to_f / height_rings
      (0...radial_segments).map do |ia|
        ang = 2.0 * Math::PI * ia / radial_segments
        Geom::Point3d.new(radius * Math.cos(ang), radius * Math.sin(ang), z)
      end
    end

    tris = []
    add_tri = lambda do |a, b, c|
      n = ((b - a) * (c - a)).normalize
      tris << [a, b, c, n]
    end

    height_rings.times do |iz|
      radial_segments.times do |ia|
        nxt = (ia + 1) % radial_segments
        a = rings[iz][ia]
        b = rings[iz][nxt]
        c = rings[iz + 1][nxt]
        d = rings[iz + 1][ia]
        add_tri.call(a, b, c)
        add_tri.call(a, c, d)
      end
    end

    bot_c = Geom::Point3d.new(0, 0, 0)
    top_c = Geom::Point3d.new(0, 0, height)
    radial_segments.times do |ia|
      nxt = (ia + 1) % radial_segments
      add_tri.call(bot_c, rings[0][nxt], rings[0][ia])
      add_tri.call(top_c, rings[height_rings][ia], rings[height_rings][nxt])
    end

    bb = Geom::BoundingBox.new.add([-radius, -radius, 0.0], [radius, radius, height])
    [tris, bb]
  end

  def test_cube_parity_between_ruby_and_rust
    bool = Bima::CadOps::Engines::BooleanEngine
    cube_tris, cube_bb = unit_cube
    queries = [
      { face_id: 1, point: Geom::Point3d.new(0.5, 0.5, 0.5), normal: Geom::Vector3d.new(0, 0, 1) },
      { face_id: 2, point: Geom::Point3d.new(1.5, 0.5, 0.5), normal: Geom::Vector3d.new(0, 0, 1) },
      { face_id: 3, point: Geom::Point3d.new(0.5, 0.5, 1.0), normal: Geom::Vector3d.new(0, 0, 1) },
      { face_id: 4, point: Geom::Point3d.new(0.5, 0.5, 1.0), normal: Geom::Vector3d.new(0, 0, -1) }
    ]

    ruby_a, ruby_b, ruby_engine = bool.classify_pair(
      queries, cube_tris, cube_bb,
      queries, cube_tris, cube_bb,
      backend: :ruby
    )
    rust_a, rust_b, rust_engine = bool.classify_pair(
      queries, cube_tris, cube_bb,
      queries, cube_tris, cube_bb,
      backend: :rust,
      worker_path: WORKER_BIN
    )

    assert_equal 'ruby', ruby_engine
    assert_equal 'rust_kernel', rust_engine
    assert_equal({ 1 => :inside, 2 => :outside, 3 => :coplanar_same, 4 => :coplanar_opp }, ruby_a)
    assert_equal ruby_a, rust_a
    assert_equal ruby_b, rust_b
  end

  def test_thousand_triangle_cylinder_parity_between_ruby_and_rust
    bool = Bima::CadOps::Engines::BooleanEngine
    cyl_tris, cyl_bb = closed_cylinder(radial_segments: 125, height_rings: 3)
    assert_equal 1000, cyl_tris.length

    queries = []
    64.times do |idx|
      ang = idx * 0.29
      rad = idx.even? ? 4.25 : 14.25
      z = 1.5 + ((idx % 9) * 1.9)
      queries << {
        face_id: idx + 1,
        point: Geom::Point3d.new(rad * Math.cos(ang), rad * Math.sin(ang), z),
        normal: Geom::Vector3d.new(0, 0, 1)
      }
    end
    queries << { face_id: 200, point: Geom::Point3d.new(2.0, 1.0, 20.0), normal: Geom::Vector3d.new(0, 0, 1) }
    queries << { face_id: 201, point: Geom::Point3d.new(2.0, 1.0, 0.0), normal: Geom::Vector3d.new(0, 0, 1) }

    ruby_a, ruby_b, ruby_engine = bool.classify_pair(
      queries, cyl_tris, cyl_bb,
      queries, cyl_tris, cyl_bb,
      backend: :ruby
    )
    rust_a, rust_b, rust_engine = bool.classify_pair(
      queries, cyl_tris, cyl_bb,
      queries, cyl_tris, cyl_bb,
      backend: :auto,
      worker_path: WORKER_BIN
    )

    assert_equal 'ruby', ruby_engine
    assert_equal 'rust_kernel', rust_engine
    assert_equal ruby_a, rust_a
    assert_equal ruby_b, rust_b
  end

  def test_auto_fallback_and_strict_error_guards
    bool = Bima::CadOps::Engines::BooleanEngine
    kernel = Bima::CadOps::Core::BooleanKernel
    cyl_tris, cyl_bb = closed_cylinder(radial_segments: 125, height_rings: 3)
    queries = (1..21).map do |face_id|
      { face_id: face_id, point: Geom::Point3d.new(1.0, 1.0, 10.0), normal: Geom::Vector3d.new(0, 0, 1) }
    end

    Dir.mktmpdir('cadops-bad-bin-') do |tmp|
      corrupt = File.join(tmp, 'bad.exe')
      File.binwrite(corrupt, 'MZ_INVALID_BINARY')
      not_pe = File.join(tmp, 'not_pe.exe')
      File.binwrite(not_pe, 'NOT_AN_EXE')

      # Auto mode must safely fall back to Ruby when worker is corrupt or missing
      auto_a, _auto_b, engine = bool.classify_pair(
        queries, cyl_tris, cyl_bb,
        queries, cyl_tris, cyl_bb,
        backend: :auto,
        worker_path: corrupt
      )
      assert_equal 'ruby', engine
      assert_equal :inside, auto_a[1]
      assert_equal 21, auto_a.length

      # Explicit :rust mode must reject invalid worker cleanly
      err = assert_raises(kernel::Error) do
        bool.classify_pair(
          queries, cyl_tris, cyl_bb,
          queries, cyl_tris, cyl_bb,
          backend: :rust,
          worker_path: not_pe
        )
      end
      assert_equal 'backend_digest_mismatch', err.code
    end

    nan_queries = [
      { face_id: 1, point: Geom::Point3d.new(Float::NAN, 0.0, 0.0), normal: Geom::Vector3d.new(0, 0, 1) }
    ]
    nan_err = assert_raises(kernel::Error) do
      kernel.classify_boolean(
        a_tris: cyl_tris,
        a_bounds: cyl_bb,
        b_tris: cyl_tris,
        b_bounds: cyl_bb,
        a_queries: nan_queries,
        b_queries: [],
        worker_path: WORKER_BIN
      )
    end
    assert_equal 'invalid_arguments', nan_err.code
  end
end
