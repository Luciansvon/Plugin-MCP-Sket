# frozen_string_literal: true

require 'json'
require 'digest'

module JoineryNativeTest
  ROOT = File.expand_path('../..', __dir__)
  MM_PER_INCH = 25.4

  module_function

  def start(suite, immediate: false, &work)
    directory = File.expand_path(ARGV.last.to_s)
    artifacts = File.join(ROOT, '.artifacts', 'native') + File::SEPARATOR
    return unless directory.start_with?(artifacts) && File.directory?(directory)

    @directory = directory
    @fixture = File.join(@directory, 'kontak-dua-balok-disposable.skp')
    @log = { suite: suite, version: Sketchup.version, ruby: RUBY_VERSION, pid: Process.pid, checks: [] }
    persist('starting')
    manifest = path('launch.json')
    model = Sketchup.active_model
    if immediate && File.file?(manifest) && model && fixture_loaded?(model)
      return guard { run_fixture(model, manifest, &work) }
    end

    attempts = 0
    timer = UI.start_timer(0.25, true) do
      attempts += 1
      guard do
        model = Sketchup.active_model
        ready = File.file?(manifest) && model && fixture_loaded?(model)
        next if !ready && attempts < 80

        UI.stop_timer(timer)
        raise 'Native suite can run only on the disposable fixture opened by its CLI.' unless ready

        run_fixture(model, manifest, &work)
      end
    end
  end

  def run_fixture(model, manifest)
    launch = JSON.parse(File.read(manifest, encoding: 'bom|utf-8'))
    if Process.pid != launch.fetch('pid') || launch.fetch('existing_pids').include?(Process.pid)
      raise 'Native suite did not receive a separate SketchUp process.'
    end

    @log[:fixture] = model.path
    @log[:fixture_sha256_before] = Digest::SHA256.file(@fixture).hexdigest
    assert('fixture hash matches launch', @log[:fixture_sha256_before] == launch.fetch('fixture_sha256'))
    yield model
  end

  def fixture_loaded?(model)
    !model.path.empty? && File.expand_path(model.path).casecmp?(@fixture)
  end

  def assert(description, condition, detail = nil)
    @log[:checks] << { check: description, passed: !!condition, detail: detail }.compact
    raise "#{description}#{detail && " (#{detail.inspect})"}" unless condition
  end

  def guard
    yield
  rescue StandardError => error
    @log[:error] = error.full_message(highlight: false)
    persist('failed')
    nil
  end

  def finish
    @log[:fixture_sha256_after] = Digest::SHA256.file(@fixture).hexdigest
    assert('fixture was not saved over', @log[:fixture_sha256_before] == @log[:fixture_sha256_after])
    persist('passed')
  end

  def path(name)
    File.join(@directory, name)
  end

  def persist(status)
    @log[:status] = status
    File.write(path('result.json'), JSON.pretty_generate(@log))
  end

  def fixture_parts(model)
    parts = model.entities.grep(Sketchup::Group).sort_by { |group| group.bounds.min.x.to_f }
    assert('two fixture groups', parts.length == 2, parts.map(&:name))
    parts
  end

  def camera(model)
    view = model.active_view
    center = model.bounds.center
    eye = center.offset(Geom::Vector3d.new(15, -28, 19))
    view.camera = Sketchup::Camera.new(eye, center, [0, 0, 1], false)
    view.zoom_extents
    view.refresh
    view
  end

  def viewport(view, name)
    view.refresh
    image = path(name)
    written = view.write_image(filename: image, source: :framebuffer)
    assert("wrote native image #{name}", written && File.size?(image))
  end

  def pick(tool, view, group)
    helper = view.pick_helper
    faces = group.definition.entities.grep(Sketchup::Face)
    coord = faces.filter_map do |face|
      screen = view.screen_coords(face.bounds.center.transform(group.transformation))
      next unless screen.x.between?(0, view.vpwidth - 1) && screen.y.between?(0, view.vpheight - 1)

      helper.do_pick(screen.x, screen.y)
      screen if helper.best_picked == group
    end.first
    assert("native viewport pick #{group.name}", coord, coord && [coord.x.to_f, coord.y.to_f])
    tool.onMouseMove(0, coord.x, coord.y, view)
    tool.onLButtonDown(0, coord.x, coord.y, view)
  end
end
