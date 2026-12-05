# frozen_string_literal: true

require_relative 'native_support'

module JoineryNativeGeometryMatrix
  Test = JoineryNativeTest
  MM = Test::MM_PER_INCH
  ATTRIBUTE = 'JoineryNativeTest'
  MORTISE = { 'width_mm' => 10, 'height_mm' => 25, 'depth_mm' => 20,
               'cheek_clearance_mm' => 0, 'edge_clearance_mm' => 0, 'end_clearance_mm' => 0, 'chamfer_mm' => 0 }.freeze

  module_function

  def run(model)
    directory = Test.path('package')
    directory = File.join(Test::ROOT, 'src') unless File.directory?(directory)
    require File.join(directory, 'joinery_studio', 'config', 'constants.rb')
    require File.join(directory, 'joinery_studio', 'core', 'geometry', 'apply_joint.rb')
    require File.join(directory, 'joinery_studio', 'core', 'geometry', 'axes_protector.rb')
    implementation = studio::Geometry::SolidOperator.method(:apply!).source_location.first
    Test.assert('native SolidOperator source loaded', implementation.start_with?(directory.tr('\\', '/')), implementation)
    base = Test.fixture_parts(model)
    round_area = 0.5 * 24 * 4**2 * Math.sin(2 * Math::PI / 24)
    cases = [
      ['half_lap', 'cross_lap', [[[0, 0, 0], [200, 50, 24]], [[75, -75, 0], [125, 125, 24]]],
       { 'depth_mm' => 12 }, [-30_000, -30_000]],
      ['dado_rabbet', 'through', [[[0, 0, 0], [300, 250, 18]], [[100, 0, 18], [118, 250, 150]]],
       { 'depth_mm' => 6, 'cheek_clearance_mm' => 0, 'edge_clearance_mm' => 0 }, [-27_000, 27_000]],
      ['bridle_joint', 'corner', [[[0, 0, 0], [200, 50, 24]], [[150, 0, 0], [200, 200, 24]]],
       { 'width_mm' => 8, 'cheek_clearance_mm' => 0 }, [-20_000, -40_000]],
      ['dowel_domino', 'dowel', [[[0, 0, 0], [45, 45, 280]], [[45, 10, 180], [345, 35, 235]]],
       { 'tool_diameter_mm' => 8, 'count' => 2, 'spacing_mm' => 24, 'depth_mm' => 14, 'guest_depth_mm' => 17 },
       [-2 * round_area * 14, -2 * round_area * 17]]
    ]
    failures = cases.filter_map do |kind, variant, bounds, params, expected|
      independent_case("#{kind}-#{variant}") { catalog_case(model, base, kind, variant, bounds, params, expected) }
    end
    failures << independent_case('unrelated chamfer and second joint') { coexistence(model, *base) }
    failures << independent_case('nested rotation, mirror and scale') { edit_context(model, base.first) }
    failures << independent_case('make unique and symmetric mirrored fixtures') { shared_parts(model) }
    failures << independent_case('normalize mirrored scale in active parent edit') { normalize_scale(model) }
    failures << independent_case('collision preview and validated repairs') { collision_suggestions(model, *base) }
    failures << independent_case('default chamfer with real solid geometry') { default_chamfer(model, *base) }
    failures.compact!
    Test.assert('all independent native geometry cases completed', failures.empty?, failures)
    Test.finish
  end

  def independent_case(name)
    yield
    nil
  rescue StandardError => error
    "#{name}: #{error.full_message(highlight: false)}"
  ensure
    Test.persist('running')
  end

  def studio
    Bima::JoineryStudio
  end

  def catalog_case(model, base, kind, variant, bounds, params, expected)
    name = "#{kind}-#{variant}"
    reversible(model, name) do
      base.each { |group| group.hidden = true }
      parts = bounds.each_with_index.map { |corners, index| box(model.entities, *corners, "#{name}-#{index + 1}") }
      before = parts.map { |part| volume(part) }
      identities = parts.map(&:persistent_id)
      record = studio::ApplyJoint.call(model: model, pair: pair(*parts), kind: kind, variant: variant, params: params,
                                      manage_operation: false)
      actual = parts.zip(before).map { |part, baseline| volume(part) - baseline }
      tolerance = kind == 'dowel_domino' ? 0.4 : 0.01
      matches = actual.zip(expected).all? { |measured, goal| (measured - goal).abs <= tolerance }
      Test.assert("#{name} exact volume changes mm³", matches, actual.map { |v| v.round(4) })
      Test.assert("#{name} preserves two solid part IDs", parts.all? { |part| manifold?(part) } && identities == parts.map(&:persistent_id))
      Test.assert("#{name} registered joint", studio::StorageManager.read(model, record.fetch('joint_uuid')).fetch('subtype') == variant)
      parts.last.transform!(Geom::Transformation.translation(inches(explode_direction(kind))))
      Test.viewport(Test.camera(model), "#{name}.png")
    end
  end

  def explode_direction(kind)
    case kind
    when 'half_lap' then [0, -95, 50]
    when 'dado_rabbet' then [70, 0, 65]
    when 'bridle_joint' then [0, 75, 55]
    else [100, 0, 0]
    end
  end

  def coexistence(model, host, guest)
    reversible(model, 'independent chamfer and second mortise') do
      chamfer = [[0, 0, 280], [12, 0, 280], [0, 0, 268]]
      initial = volume(host)
      direct(host, [operation(:cut, chamfer, [0, 45, 0])])
      Test.assert('manual chamfer removed 3,240 mm³', near?(initial - volume(host), 3240))
      face = host.definition.entities.grep(Sketchup::Face).find do |item|
        near?(item.normal.x.abs, Math.sqrt(0.5)) && near?(item.normal.z.abs, Math.sqrt(0.5))
      end
      Test.assert('sloped authored chamfer face exists', face)
      face.set_attribute(ATTRIBUTE, 'chamfer', 'author work')
      material = model.materials.add('Independent chamfer color')
      material.color = Sketchup::Color.new('#8C632E')
      face.material = material

      other = box(model.entities, [45, 10, 100], [345, 35, 155], 'Other rail')
      first = studio::ApplyJoint.call(model: model, pair: pair(host, guest), kind: 'mortise_tenon', variant: 'blind',
                                     params: MORTISE, manage_operation: false)
      second = studio::ApplyJoint.call(model: model, pair: pair(host, other), kind: 'mortise_tenon', variant: 'blind',
                                      params: MORTISE, manage_operation: false)
      second_id = second.fetch('joint_uuid')
      id = first.fetch('joint_uuid')
      studio::ApplyJoint.regenerate(model: model, uuid: id, params: MORTISE.merge('depth_mm' => 18), manage_operation: false)

      expected = initial - 3240 - 4500 - 5000
      Test.assert('depth edit preserves both cuts and unrelated chamfer volume', near?(volume(host), expected), volume(host))
      preserved = face.valid? && face.get_attribute(ATTRIBUTE, 'chamfer') == 'author work' && face.material == material
      Test.assert('depth edit preserves authored chamfer identity and material', preserved)
      unchanged = studio::StorageManager.read(model, second_id)
      tagged = host.definition.entities.any? { |entity| entity.get_attribute(studio::StorageManager::GEOMETRY, 'jid') == second_id }
      Test.assert('second mortise UUID, depth and face tags preserved', unchanged.dig('params', 'depth_mm') == 20.0 && tagged)
      Test.assert('all three parts remain closed solids', [host, guest, other].all? { |part| manifold?(part) })
    end
  end

  def edit_context(model, source)
    model.start_operation('Disposable nested parts', true)
    upper = model.entities.add_group
    middle = upper.entities.add_group
    lower = middle.entities.add_group
    part = lower.entities.add_instance(source.definition, Geom::Transformation.new)
    part.make_unique
    rotate = Geom::Transformation.rotation([0, 0, 0], [0, 0, 1], 17.5.degrees)
    mirror_scale = Geom::Transformation.scaling(-1.25, 0.8, 1.1)
    upper.transformation = Geom::Transformation.translation([35, 0, 0]) * rotate * mirror_scale
    middle.transformation = Geom::Transformation.rotation([0, 0, 0], [0, 0, 1], 90.degrees)
    lower.transformation = Geom::Transformation.translation([3, -2, 5])
    path = [upper, middle, lower, part]
    world_before = studio::Tools::Occurrence.from_path(path).transformation
    model.commit_operation

    model.active_path = path.take(3)
    active = studio::Tools::Occurrence.from_path(path)
    Test.assert('nested occurrence stays in world coordinates while editing', active.transformation.to_a.zip(world_before.to_a).all? do |now, then_value|
      (now - then_value).abs < 1e-9
    end)
    reversible(model, 'Nested joint native cuts') do
      identity = part.persistent_id
      initial = local_volume(model, part)
      first = operation(:cut, [[45, 12, 190], [45, 20, 190], [45, 20, 200], [45, 12, 200]], [-20, 2, 0], world_before)
      second = operation(:cut, [[45, 26, 220], [45, 34, 220], [45, 34, 230], [45, 26, 230]], [-12, 0, 0], world_before)
      studio::Geometry::SolidOperator.apply!(occurrence: active, operations: [first, second])
      removed = initial - local_volume(model, part)
      Test.assert('oblique and straight prisms removed 2,560 mm³ locally', near?(removed, 2560), removed)
      Test.assert('nested component and original source remain manifold', part.persistent_id == identity && manifold?(part) && manifold?(source))
      Test.assert('mirrored part cut was localized without changing the shared stock', near?(volume(source), 567_000))
      Test.assert('workspace did not change the active edit path', model.active_path == path.take(3))
    end
  ensure
    model.active_path = nil if model.active_path
    if upper&.valid?
      model.start_operation('Remove disposable nested parts', true)
      upper.erase!
      model.commit_operation
    end
  end

  def shared_parts(model)
    model.start_operation('QA: four paired copies', true)
    host_origin = box(model.entities, [0, 0, 0], [45, 45, 280], 'Shared leg stock')
    guest_origin = box(model.entities, [45, 10, 180], [345, 35, 235], 'Shared rail stock')
    host_definition = host_origin.definition
    guest_definition = guest_origin.definition
    assemblies = (0...4).map do |index|
      offset = Geom::Transformation.translation([0, (500 * index).mm, 0])
      transform = index.even? ? offset : offset * Geom::Transformation.scaling(-1, 1, 1)
      [host_definition, guest_definition].map { |definition| model.entities.add_instance(definition, transform) }
    end
    model.entities.erase_entities([host_origin, guest_origin])
    model.commit_operation
    originals = assemblies.map { |parts| parts.map { |part| volume(part).round(2) } }
    selected = pair(*assemblies.first)
    Test.assert('four matching instances detected for each role', studio::InstancingGuard.check(pair: selected) == { host_count: 4, guest_count: 4 })

    studio::ApplyJoint.call(model: model, pair: selected, kind: 'mortise_tenon', variant: 'blind', params: MORTISE, instancing: 'make_unique')
    unique = assemblies.map { |parts| parts.map { |part| volume(part).round(2) } }
    Test.assert('Make Unique limits cuts to one of four pairs', unique.first == [562_000.0, 417_500.0] &&
                unique.drop(1) == originals.drop(1) && assemblies.first.map(&:definition) != assemblies.last.map(&:definition), unique)
    Sketchup.undo
    Test.assert('Undo restores the original shared definitions and stock', assemblies.all? { |parts| parts.map(&:definition) == [host_definition, guest_definition] } &&
                assemblies.map { |parts| parts.map { |part| volume(part).round(2) } } == originals)

    studio::ApplyJoint.call(model: model, pair: pair(*assemblies.first), kind: 'mortise_tenon', variant: 'blind', params: MORTISE, instancing: 'symmetric')
    symmetric = assemblies.map { |parts| parts.map { |part| volume(part).round(2) } }
    Test.assert('symmetric apply cuts all four pairs, including mirrored copies',
                symmetric.all? { |measured| measured == [562_000.0, 417_500.0] } && assemblies.flatten.all? { |part| manifold?(part) }, symmetric)
    Test.assert('symmetric apply creates four separate parametric records', studio::StorageManager.list(model).length == 4)
    Sketchup.undo
    Test.assert('one Undo restores all four symmetric pairs', studio::StorageManager.list(model).empty? &&
                assemblies.map { |parts| parts.map { |part| volume(part).round(2) } } == originals)
  ensure
    if assemblies
      model.start_operation('QA: clean four paired copies', true)
      model.entities.erase_entities(assemblies.flatten.select(&:valid?))
      model.commit_operation
    end
  end

  def normalize_scale(model)
    model.start_operation('QA: scaled parent', true)
    parent = model.entities.add_group
    host = box(parent.entities, [0, 0, 0], [45, 45, 280], 'Scaled leg')
    rail = box(parent.entities, [45, 10, 180], [345, 35, 235], 'Scaled rail')
    rotate = Geom::Transformation.rotation(ORIGIN, Z_AXIS, 17.5.degrees)
    parent.transformation = Geom::Transformation.translation([38, 0, 0]) * rotate *
                            Geom::Transformation.scaling(-1.25, 0.8, 1.1)
    model.commit_operation
    model.active_path = [parent]

    pair = { host: host, guest: rail }.transform_values { |part| studio::Tools::Occurrence.from_path([parent, part]) }
    protector = studio::Geometry::AxesProtector
    Test.assert('preflight offers scale normalization for unique mirrored pair',
                protector.preflight(model: model, pair: pair) == { scaled: true, can_normalize: true })
    before = pair.transform_values { |part| part.box.half_sizes }
    normalized = protector.normalize(model: model, pair: pair)
    unchanged = normalized.all? do |role, part|
      part.id == pair.fetch(role).id && manifold?(part.entity) && part.box.half_sizes.zip(before.fetch(role)).all? do |size, old|
        (size - old).abs < 1e-6
      end
    end
    mirrored = normalized.values.all? do |part|
      studio::Math3D::MatrixDecomposer.analyze(part.transformation.to_a).mirrored?
    end
    Test.assert('scale normalization preserves physical size, part IDs, mirror and edit context',
                unchanged && mirrored && model.active_path == [parent])
    Test.assert('normalized pair no longer needs scale compensation',
                protector.preflight(model: model, pair: normalized) == { scaled: false, can_normalize: false })
    Sketchup.undo
    restored = pair.transform_values { |part| studio::Tools::Occurrence.from_path(part.path.to_a) }
    Test.assert('one Undo restores both previous transforms', restored.all? do |role, part|
      part.transformation.to_a == pair.fetch(role).transformation.to_a
    end)
  ensure
    model.active_path = nil if model.active_path
    if parent&.valid?
      model.start_operation('QA: clean scaled parent', true)
      parent.erase!
      model.commit_operation
    end
  end

  def collision_suggestions(model, host, rail)
    reversible(model, 'QA: two intersecting mortises') do
      other = box(model.entities, [22.7, 45, 180], [34.7, 345, 235], 'Crossing rail')
      first = studio::ApplyJoint.call(model: model, pair: pair(host, other), kind: 'mortise_tenon', variant: 'blind',
                                      params: MORTISE.merge('width_mm' => 5.4), manage_operation: false)
      original_volume = volume(host)
      parameters = { pair: pair(host, rail), kind: 'mortise_tenon', variant: 'blind', params: MORTISE, model: model }
      candidate = studio::ApplyJoint.preview(**parameters)
      warning = candidate.fetch(:warnings).find { |item| item[:code] == 'mortise_collision' }
      Test.assert('native preview finds crossing cuts without editing the model',
                  warning && warning[:severity] == 'critical' && warning[:joint_uuids] == [first.fetch('joint_uuid')] &&
                    near?(volume(host), original_volume) && studio::StorageManager.list(model).length == 1)
      repairs = candidate.fetch(:suggestions).to_h { |item| [item.fetch(:id), item] }
      mitred = repairs.fetch('mitred')
      shorten = repairs.fetch('shorten')
      Test.assert('preview offers verified front 45° mitre and 13 mm depth',
                  mitred.fetch(:params).fetch('mitre_side') == 'front' && shorten.fetch(:params).fetch('depth_mm') == 13.0, repairs)
      repairs.each_value do |repair|
        trial = studio::ApplyJoint.preview(**parameters.merge(variant: repair.fetch(:variant), params: repair.fetch(:params)))
        raise 'Repair still contains a critical warning' if trial.fetch(:warnings).any? { |item| item[:severity] == 'critical' }
      end
      studio::ApplyJoint.call(**parameters.merge(variant: mitred.fetch(:variant), params: mitred.fetch(:params), manage_operation: false))
      Test.assert('applying the mitre keeps the existing mortise and all parts solid',
                  [host, rail, other].all? { |part| manifold?(part) } && studio::StorageManager.list(model).length == 2 &&
                    studio::StorageManager.read(model, first.fetch('joint_uuid')).fetch('subtype') == 'blind')
    end
  end

  def default_chamfer(model, host, rail)
    reversible(model, 'QA: default tip chamfer') do
      before = volume(rail)
      params = MORTISE.reject { |key, _| key == 'chamfer_mm' }
      record = studio::ApplyJoint.call(model: model, pair: pair(host, rail), kind: 'mortise_tenon', variant: 'blind',
                                       params: params, manage_operation: false)
      applied = volume(rail) - before
      Test.assert('1.5 mm chamfer removes 74.25 mm³ from the rectangular tenon',
                  record.dig('params', 'chamfer_mm') == 1.5 && near?(applied, 4925.75) && manifold?(rail), applied)
      regenerated = studio::ApplyJoint.regenerate(model: model, uuid: record.fetch('joint_uuid'), manage_operation: false)
      Test.assert('Regenerate reproduces the chamfer and joint identity',
                  regenerated.fetch('joint_uuid') == record.fetch('joint_uuid') && near?(volume(rail) - before, 4925.75))
    end
  end

  def operation(action, profile, offset, transform = Geom::Transformation.new)
    points = profile.map { |point| Geom::Point3d.new(*inches(point)).transform(transform).to_a.map(&:to_f) }
    extrusion = Geom::Vector3d.new(*inches(offset)).transform(transform).to_a.map(&:to_f)
    { target: :host, action: action, profile: points, extrusion: extrusion }
  end

  def direct(part, operations)
    occurrence = studio::Tools::Occurrence.from_path([part])
    studio::Geometry::SolidOperator.apply!(occurrence: occurrence, operations: operations)
  end

  def pair(host, guest)
    { host: studio::Tools::Occurrence.from_path([host]), guest: studio::Tools::Occurrence.from_path([guest]) }
  end

  def box(entities, minimum, maximum, name)
    x0, y0, z0 = inches(minimum)
    x1, y1, z1 = inches(maximum)
    group = entities.add_group
    group.name = name
    face = group.entities.add_face([[x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0]])
    face.pushpull((z1 - z0) * face.normal.z, true)
    group
  end

  def reversible(model, name)
    model.start_operation(name, true)
    yield
  ensure
    model.abort_operation
  end

  def volume(part)
    part.volume.to_f.abs * MM**3
  end

  def local_volume(model, part)
    temporary = model.entities.add_instance(part.definition, Geom::Transformation.new)
    volume(temporary)
  ensure
    temporary.erase! if temporary&.valid?
  end

  def near?(measured, expected)
    (measured - expected).abs < 0.01
  end

  def manifold?(part)
    part.definition.respond_to?(:manifold?) ? part.definition.manifold? : part.manifold?
  end

  def inches(coordinates)
    coordinates.map { |coordinate| coordinate / MM }
  end

  Test.start('Native catalog geometry and nested editing', immediate: true) { |model| run(model) }
end
