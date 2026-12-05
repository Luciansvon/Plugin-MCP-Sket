# frozen_string_literal: true

require 'fileutils'
require 'json'
require_relative 'support/sketchup_stub'
require_relative '../src/cadops_studio'
require_relative '../src/cadops_studio/engines/boolean_engine'

CADOPS_ROOT = File.expand_path('..', __dir__)
REPO_ROOT = File.expand_path('../..', CADOPS_ROOT)
WORKER_BIN = File.join(
  CADOPS_ROOT, 'native', 'cadops_kernel', 'target',
  'x86_64-pc-windows-msvc', 'release', 'cadops_kernel.exe'
)
OUTPUT_JSON = File.join(REPO_ROOT, '.artifacts', 'benchmarks', 'cadops-rust-boolean-2026-12-05.json')

unless File.file?(WORKER_BIN)
  raise "Missing compiled release worker: #{WORKER_BIN}"
end

def build_closed_cylinder(target_tris)
  height_rings = 8
  radial_segments = [(target_tris / (2.0 * (height_rings + 1))).round, 12].max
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

def make_queries(count_per_mesh)
  (0...count_per_mesh).map do |idx|
    ang = idx * 0.37
    rad = idx.even? ? 4.5 : 14.5
    z = 1.5 + ((idx % 9) * 1.9)
    {
      face_id: idx + 1,
      point: Geom::Point3d.new(rad * Math.cos(ang), rad * Math.sin(ang), z),
      normal: Geom::Vector3d.new(0, 0, 1)
    }
  end
end

def median(samples)
  sorted = samples.sort
  mid = sorted.length / 2
  sorted.length.odd? ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
end

bool = Bima::CadOps::Engines::BooleanEngine
kernel = Bima::CadOps::Core::BooleanKernel
queries_a = make_queries(32)
queries_b = make_queries(32).each_with_index.map { |q, i| q.merge(face_id: 100 + i) }

results = []
[1_000, 10_000, 40_000].each do |approx_tris|
  tris, bb = build_closed_cylinder(approx_tris)

  # Warm-up + parity verification
  ruby_a, ruby_b, = bool.classify_pair(queries_a, tris, bb, queries_b, tris, bb, backend: :ruby)
  rust_a, rust_b, = bool.classify_pair(queries_a, tris, bb, queries_b, tris, bb, backend: :rust, worker_path: WORKER_BIN)
  raise "Parity mismatch on a_classes at #{tris.length} tris" unless ruby_a == rust_a
  raise "Parity mismatch on b_classes at #{tris.length} tris" unless ruby_b == rust_b

  ruby_times = []
  rust_times = []
  rust_compute_times = []

  5.times do
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    bool.classify_pair(queries_a, tris, bb, queries_b, tris, bb, backend: :ruby)
    ruby_times << ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0)

    t1 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    res = kernel.classify_boolean(
      a_tris: tris, a_bounds: bb, b_tris: tris, b_bounds: bb,
      a_queries: queries_a, b_queries: queries_b, worker_path: WORKER_BIN
    )
    rust_times << ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t1) * 1000.0)
    rust_compute_times << res['compute_ms']
  end

  ruby_med = median(ruby_times)
  rust_med = median(rust_times)
  compute_med = median(rust_compute_times)
  speedup = ruby_med / rust_med

  results << {
    'triangles_per_mesh' => tris.length,
    'total_triangles' => tris.length * 2,
    'queries' => queries_a.length + queries_b.length,
    'parity_exact' => true,
    'ruby_samples_ms' => ruby_times.map { |v| v.round(3) },
    'rust_e2e_samples_ms' => rust_times.map { |v| v.round(3) },
    'ruby_median_ms' => ruby_med.round(3),
    'rust_e2e_median_ms' => rust_med.round(3),
    'rust_compute_median_ms' => compute_med.round(3),
    'speedup_x' => speedup.round(2)
  }
end

report = {
  'benchmark' => 'cadops_boolean_classifier_ruby_vs_rust',
  'ruby_version' => RUBY_VERSION,
  'worker_bin' => WORKER_BIN,
  'results' => results
}

FileUtils.mkdir_p(File.dirname(OUTPUT_JSON))
File.write(OUTPUT_JSON, "#{JSON.pretty_generate(report)}\n", encoding: 'UTF-8')

puts format('%-12s | %-12s | %-15s | %-14s | %-10s', 'Segitiga/Obj', 'Ruby (ms)', 'Rust E2E (ms)', 'Rust Inti (ms)', 'Percepatan')
puts '-' * 75
results.each do |row|
  puts format(
    '%-12d | %-12.2f | %-15.2f | %-14.2f | %.2fx',
    row['triangles_per_mesh'],
    row['ruby_median_ms'],
    row['rust_e2e_median_ms'],
    row['rust_compute_median_ms'],
    row['speedup_x']
  )
end
puts "BENCHMARK_PARITY_OK -> #{OUTPUT_JSON}"
