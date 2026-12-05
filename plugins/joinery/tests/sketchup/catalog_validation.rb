# frozen_string_literal: true

require_relative 'native_support'

module JoineryCatalogNative
  Test = JoineryNativeTest
  MM = 25.4
  DXF_CASES = { %w[dado_rabbet through] => 'through-dado.dxf', %w[dowel_domino dowel] => 'dowel-array.dxf' }.freeze

  module_function

  def run(model)
    package = Test.path('package')
    Test.assert('isolated candidate package exists', File.file?(File.join(package, 'joinery_studio.rb')))
    unless defined?(Luciansvon::SketchUpMcp::Commands)
      hub = File.expand_path('../../extension/luciansvon_sketchup_mcp', Test::ROOT)
      require File.join(hub, 'registry.rb')
      require File.join(hub, 'commands.rb')
    end
    load File.join(package, 'joinery_studio.rb')
    load File.join(package, 'joinery_studio', 'main.rb')
    studio = Bima::JoineryStudio
    @input = JSON.parse(File.read(studio::JointDiagram::EXAMPLES_PATH, encoding: 'UTF-8'))
    covered = @input.map { |fixture| [fixture.fetch('kind'), fixture.fetch('variant')] }.uniq.sort
    expected = studio::Joints::Catalog.types.flat_map { |kind, variants| variants.map { |variant| [kind, variant] } }.sort
    Test.assert('fixtures cover every advertised catalog variant', covered == expected, { covered: covered, expected: expected })
    @cases = []
    run_next(model, studio, 0)
  end

  def run_next(model, studio, index)
    if index >= @input.length
      File.write(Test.path('catalog-results.json'), JSON.pretty_generate(@cases))
      Test.assert('every catalog case applied, regenerated and undid', @cases.all? { |entry| entry[:passed] },
                  @cases.reject { |entry| entry[:passed] })
      verify_hub(model, studio)
      Test.finish
      return
    end

    fixture = @input.fetch(index)
    label = fixture.values_at('kind', 'variant').join('/')
    entry = { kind: fixture.fetch('kind'), variant: fixture.fetch('variant'), original_volume_mm3: nil, passed: false }
    begin
      run_case(model, studio, fixture, entry)
      entry[:passed] = true
    rescue StandardError => error
      entry[:error] = error.full_message(highlight: false).lines.first(4).join
    end
    @cases << entry
    File.write(Test.path('catalog-results.json'), JSON.pretty_generate(@cases))
    Test.persist("tested_#{label}")
    UI.start_timer(0.01, false) { Test.guard { run_next(model, studio, index + 1) } }
  end

  def run_case(model, studio, fixture, entry)
    parts = create_fixture(model, fixture)
    baseline = studio::StorageManager.list(model).map { |record| record.fetch('joint_uuid') }.sort
    before = metrics(parts)
    entry[:original_volume_mm3] = before
    pair = parts.transform_values { |part| studio::Tools::Occurrence.from_path([part]) }
    spec = studio::ApplyJoint.preview(pair: pair, kind: entry[:kind], variant: entry[:variant], params: fixture.fetch('params'))
    expected = expected_volumes(studio, before, spec.fetch(:operations), fixture.fetch('variant'))
    record = studio::ApplyJoint.call(
      model: model, pair: pair, kind: entry[:kind], variant: entry[:variant], params: fixture.fetch('params')
    )
    uuid = record.fetch('joint_uuid')
    compare_metrics!(metrics(parts), expected, 'Apply volume mismatch')
    assert_manifold!(parts)
    entry[:applied_volume_mm3] = metrics(parts)
    entry[:uuid] = uuid

    edited = studio::ApplyJoint.regenerate(model: model, uuid: uuid)
    raise 'Regenerate replaced joint identity' unless edited.fetch('joint_uuid') == uuid

    compare_metrics!(metrics(parts), expected, 'Regenerate volume mismatch')
    assert_manifold!(parts)
    if (export = DXF_CASES[fixture.values_at('kind', 'variant')])
      dxf = studio::Dxf25dExporter
      dxf.export(parts: dxf.parts(model, record_id: uuid), path: Test.path(export))
      entry[:dxf] = export
    end
    Sketchup.undo
    compare_metrics!(metrics(parts), expected, 'Undo of Regenerate changed applied geometry')
    Sketchup.undo
    compare_metrics!(metrics(parts), before, 'Undo of Apply did not restore stock')
    final_ids = studio::StorageManager.list(model).map { |saved| saved.fetch('joint_uuid') }.sort
    raise 'Undo of Apply did not restore registry' unless final_ids == baseline
  ensure
    if parts
      model.start_operation('QA: clean catalog fixture', true)
      model.entities.erase_entities(parts.values.select(&:valid?))
      model.commit_operation
    end
  end

  def create_fixture(model, fixture)
    model.start_operation('QA: catalog fixture', true)
    begin
      result = %i[host guest].to_h do |role|
        box = model.entities.add_group
        low = fixture.fetch("#{role}_min_mm").map { |value| value / MM }
        high = fixture.fetch("#{role}_max_mm").map { |value| value / MM }
        face = box.entities.add_face(
          [low[0], low[1], low[2]], [low[0], high[1], low[2]],
          [high[0], high[1], low[2]], [high[0], low[1], low[2]]
        )
        raise 'Fixture face is missing' unless face

        face.reverse! if face.normal.z.negative?
        face.pushpull(high[2] - low[2])
        angle = fixture.fetch("#{role}_rotation_deg", 0.0).degrees
        position = fixture.fetch("#{role}_origin_mm", [0, 0, 0]).map { |value| value / MM }
        rotation = Geom::Transformation.rotation(ORIGIN, Z_AXIS, angle)
        box.transformation = Geom::Transformation.translation(position) * rotation
        box.name = "QA #{fixture['kind']} #{fixture['variant']} #{role}"
        [role, box]
      end
      model.commit_operation
      result
    rescue StandardError
      model.abort_operation
      raise
    end
  end

  def expected_volumes(studio, before, operations, variant)
    math = studio::Math3D::Vector3
    expected = operations.each_with_object(before.dup) do |operation, values|
      points = operation.fetch(:profile)
      origin = points.first
      volume = points.drop(1).each_cons(2).sum do |a, b|
        triangle = math.cross(math.subtract(a, origin), math.subtract(b, origin))
        math.dot(triangle, operation.fetch(:extrusion)) / 2.0
      end.abs * MM**3
      role = operation.fetch(:target)
      values[role] += operation.fetch(:action) == :add ? volume : -volume
    end
    if %w[drawbore cam_lock].include?(variant)
      operations.select { |operation| operation.fetch(:action) == :cut }
                .group_by { |operation| operation.fetch(:target) }.each do |role, cuts|
        expected[role] += cuts.combination(2).sum { |first, second| intersection_volume(math, first, second) } * MM**3
      end
    end
    expected
  end

  def intersection_volume(math, first, second)
    planes = (prism_planes(math, first) + prism_planes(math, second))
             .uniq { |normal, distance| (normal + [distance]).map { |value| value.round(9) } }
    vertices = planes.combination(3).filter_map do |a, b, c|
      u, v, w = [a.first, b.first, c.first]
      first_cross = math.cross(v, w)
      determinant = math.dot(u, first_cross)
      next if determinant.abs < 1e-9

      vectors = [first_cross, math.cross(w, u), math.cross(u, v)].zip([a.last, b.last, c.last])
      total = vectors.reduce([0.0, 0.0, 0.0]) { |sum, (axis, length)| math.add(sum, math.scale(axis, length)) }
      point = math.scale(total, 1.0 / determinant)
      point if planes.all? { |normal, distance| math.dot(normal, point) <= distance + 1e-7 }
    end.uniq { |point| point.map { |value| value.round(7) } }
    return 0.0 if vertices.length < 4

    origin = average(vertices)
    planes.sum do |normal, distance|
      face = vertices.select { |point| (math.dot(normal, point) - distance).abs <= 1e-7 }
      next 0.0 if face.length < 3

      center = average(face)
      first_axis = math.subtract(face.first, center)
      side_axis = math.cross(normal, first_axis)
      ordered = face.sort_by do |point|
        delta = math.subtract(point, center)
        Math.atan2(math.dot(delta, side_axis), math.dot(delta, first_axis))
      end.map { |point| math.subtract(point, origin) }
      ordered.drop(1).each_cons(2).sum { |a, b| math.dot(ordered.first, math.cross(a, b)) / 6.0 }
    end.abs
  end

  def prism_planes(math, operation)
    profile = operation.fetch(:profile)
    cap = profile.map { |point| math.add(point, operation.fetch(:extrusion)) }
    sides = profile.each_index.map do |index|
      successor = (index + 1) % profile.length
      [profile[index], profile[successor], cap[successor]]
    end
    center = average(profile + cap)
    ([profile.take(3), cap.take(3)] + sides).map do |first, second, third|
      normal = math.cross(math.subtract(second, first), math.subtract(third, second))
      magnitude = math.length(normal)
      next if magnitude < 1e-10

      sign = math.dot(normal, math.subtract(center, first)).positive? ? -1.0 : 1.0
      unit = math.scale(normal, sign / magnitude)
      [unit, math.dot(unit, first)]
    end.compact
  end

  def average(points)
    points.transpose.map { |values| values.sum.fdiv(points.length) }
  end

  def metrics(parts)
    parts.transform_values { |part| (part.volume * MM**3).round(6) }
  end

  def compare_metrics!(actual, expected, message)
    unless expected.all? { |role, volume| (actual.fetch(role) - volume).abs <= [1e-3, volume.abs * 1e-5].max }
      raise "#{message}: #{actual.inspect} expected #{expected.inspect}"
    end
  end

  def assert_manifold!(parts)
    parts.each_value do |part|
      solid = part.definition.respond_to?(:manifold?) ? part.definition.manifold? : part.manifold?
      raise "#{part.name} is not a closed solid" unless solid
    end
  end

  def verify_hub(model, studio)
    host, guest = Test.fixture_parts(model)
    model.selection.clear
    model.selection.add([host, guest])
    hub = Luciansvon::SketchUpMcp::Commands.new
    model_id = hub.call('get_model_info', {}).fetch('model_id')
    dimensions = {
      'width_mm' => 10, 'height_mm' => 25, 'depth_mm' => 20,
      'cheek_clearance_mm' => 0, 'edge_clearance_mm' => 0, 'end_clearance_mm' => 0, 'chamfer_mm' => 0
    }
    arguments = { 'model_id' => model_id, 'plugin_id' => 'joinery_studio', 'tool_name' => 'apply_joint',
                  'arguments' => { 'kind' => 'mortise_tenon', 'variant' => 'blind', 'params' => dimensions } }
    before = metrics(host: host, guest: guest)
    hub.read_only = true
    blocked = false
    begin
      hub.call('call_plugin_tool', arguments)
    rescue Luciansvon::SketchUpMcp::CommandError => error
      blocked = error.code == 'read_only_mode'
    end
    Test.assert('native Hub rejects Apply in read-only mode', blocked && studio::StorageManager.list(model).empty?)
    hub.read_only = false
    result = hub.call('call_plugin_tool', arguments).fetch('result')
    uuid = result.fetch('joint').fetch('joint_uuid')
    Test.assert('native Hub Apply writes a real joint', result['ok'] && studio::StorageManager.read(model, uuid))
    compare_metrics!(metrics(host: host, guest: guest), { host: before[:host] - 5000, guest: before[:guest] + 5000 },
                     'MCP Apply measured volumes')
    Sketchup.undo
    Test.assert('one native Hub Undo restores geometry and data', metrics(host: host, guest: guest) == before &&
                studio::StorageManager.list(model).empty?)
    model.selection.clear
  end

  Test.start('all catalog variants in SketchUp Desktop') { |model| run(model) }
end
