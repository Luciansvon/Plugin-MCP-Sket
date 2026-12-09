
# frozen_string_literal: true

require 'minitest/autorun'
require 'minitest/mock'
require_relative '../src/ecodraft/backend'
require_relative '../src/ecodraft/extractor'

module Sketchup
  class ModelObserver; end

  class ArcCurve
    attr_accessor :radius, :start_angle, :end_angle, :center, :xaxis, :yaxis
  end
end

require_relative '../src/ecodraft/workspace'

class TestEcoDraftStore < Minitest::Test
  Store = BimaPlugin_ecodraft::Store

  def document(title)
    {
      'schema_version' => 1, 'options' => { 'paper' => 'A3' },
      'sheets' => [{ 'id' => 'one', 'title' => title, 'width' => 420.0, 'height' => 297.0, 'views' => [] }]
    }
  end

  def test_project_replaces_an_existing_file_and_keeps_unicode
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'fixture.ecodraft')
      Store.save_project(path, document('Awal'))
      Store.save_project(path, document('Lubang Ø20'))
      assert_equal document('Lubang Ø20'), Store.open_project(path)
      assert_equal ['fixture.ecodraft'], Dir.children(dir)
    end
  end

  def test_bad_version_or_parse_error_is_rejected
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'fixture.ecodraft')
      File.write(path, 'broken')
      assert_equal 'invalid_document', assert_raises(BimaPlugin_ecodraft::Backend::Error) { Store.open_project(path) }.code
      assert_raises(BimaPlugin_ecodraft::Backend::Error) { Store.save_project(path, { 'schema_version' => 99 }) }
      assert_equal 'broken', File.read(path)
    end
  end

  def test_destination_uses_a_normalized_export_directory
    base = ENV.fetch('LOCALAPPDATA', Dir.home)
    expected = File.join(File.expand_path(base), 'EcoDraft', 'Exports', 'ecodraft-Meja-20.pdf')
    assert_equal expected, Store.destination('Meja 20', 'pdf')
  end

  def test_preview_response_leaves_the_current_document_in_workspace
    workspace = BimaPlugin_ecodraft::Workspace
    model = Object.new
    workspace.remember(model, document('Lembar asli'))
    state = { 'result' => { 'document' => document('Calon tampak') } }
    BimaPlugin_ecodraft::Backend.stub(:status, state) do
      assert_equal 'Calon tampak', workspace.status(model, 'preview', full: true, cache_document: false)
                                              .dig('result', 'document', 'sheets', 0, 'title')
    end
    assert_equal 'Lembar asli', workspace.document(model).dig('sheets', 0, 'title')
  end
end

class TestEcoDraftBackend < Minitest::Test
  Backend = BimaPlugin_ecodraft::Backend

  def test_cancel_reaps_a_running_worker_and_returns_a_status
    owner = Object.new
    Dir.mktmpdir do |dir|
      job_path = File.join(dir, 'job')
      Dir.mkdir(job_path)
      pid = Process.spawn(RbConfig.ruby, '-e', 'sleep 30')
      job = Backend::Job.new(id: 'cancel-fixture', owner: owner, directory: job_path, pid: pid,
                             deadline: Backend.now + 10, state: 'running')
      Backend.instance_variable_set(:@job, job)
      begin
        cancelled = Backend.cancel(owner, job.id)
        assert_equal 'cancelling', cancelled.fetch('state')
        deadline = Backend.now + 3
        while job.pid && Backend.now < deadline
          sleep 0.02
          Backend.tick
        end
        assert_nil job.pid
        assert_equal 'cancelled', Backend.status(owner, job.id).fetch('state')
        refute File.exist?(job_path)
      ensure
        if job.pid
          Process.kill('KILL', job.pid)
          Process.wait(job.pid)
        end
        Backend.instance_variable_set(:@job, nil)
      end
    end
  end
end

class TestEcoDraftExtractor < Minitest::Test
  Extractor = BimaPlugin_ecodraft::Extractor
  Edge = Struct.new(:persistent_id, :curve)

  def test_tessellated_circle_is_enumerated_once_per_instance
    curve = Sketchup::ArcCurve.new
    curve.radius = 20 / Extractor::INCH_TO_MM
    curve.start_angle = 0
    curve.end_angle = 2 * Math::PI
    axis = Object.new
    def axis.normalize = self
    curve.xaxis = curve.yaxis = axis
    edges = Array.new(96) { |i| Edge.new(i + 100, curve) }
    reads = 0
    curve.define_singleton_method(:edges) { reads += 1; edges }
    result = { 'curves' => [] }
    Extractor.stub(:world_point, [12, 34, 0]) do
      Extractor.stub(:world_vector, ->(_axis, _transform, radius) { [radius * Extractor::INCH_TO_MM, 0, 0] }) do
        %w[first second].each do |path|
          seen = {}
          edges.reverse_each { |edge| Extractor.add_edge(edge, nil, path, seen, result) }
        end
      end
    end
    assert_equal 2, reads
    assert_equal %w[first second], result['curves'].map { |arc| arc['part'] }
    result['curves'].each do |arc|
      assert_equal '100', arc['id']
      assert_in_delta 20, arc['u'][0]
      assert_in_delta 2 * Math::PI, arc['sweep']
    end
  end

  CameraStub = Struct.new(:eye, :target, :up, :perspective) do
    def perspective? = perspective
  end
  PageStub = Struct.new(:persistent_id, :name, :camera, :use_camera) do
    def use_camera? = use_camera
  end
  ViewStub = Struct.new(:camera)

  def test_scenes_include_saved_pages_and_active_view
    cam_iso = CameraStub.new([100.0, -100.0, 100.0], [0.0, 0.0, 0.0], [0.0, 0.0, 1.0], false)
    cam_front = CameraStub.new([0.0, -200.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 1.0], false)
    cam_active = CameraStub.new([50.0, -50.0, 80.0], [0.0, 0.0, 0.0], [0.0, 0.0, 1.0], true)
    pages = [
      PageStub.new(11, 'Tampak Isometri', cam_iso, true),
      PageStub.new(12, 'Tampak Depan', cam_front, true),
      PageStub.new(13, 'Tanpa Kamera', cam_front, false)
    ]
    model = Object.new
    model.define_singleton_method(:pages) { pages }
    model.define_singleton_method(:active_view) { ViewStub.new(cam_active) }

    scenes = Extractor.scenes(model)
    assert_equal 3, scenes.length
    assert_equal %w[scene:11 scene:12 scene:active], scenes.map { |s| s['id'] }
    assert_equal ['Tampak Isometri', 'Tampak Depan', 'Tampak terakhir'], scenes.map { |s| s['name'] }
    assert_equal false, scenes[0]['camera']['perspective']
    assert_equal true, scenes[2]['camera']['perspective']
    assert_in_delta(-1.0, scenes[1]['camera']['direction'][1], 1e-6)
  end
end
