# frozen_string_literal: true

require_relative 'native_support'

module JoineryNativeBlind
  Test = JoineryNativeTest
  PROFILE_MM = [[45, 17.5, 195], [45, 17.5, 220], [45, 27.5, 220], [45, 27.5, 195]].freeze
  VOLUME_MM3 = 10 * 25 * 20
  ATTRIBUTE = 'JoineryNativeTest'

  module_function

  def run(model)
    load File.join(Test::ROOT, 'src', 'joinery_studio', 'core', 'geometry', 'solid_operator.rb')
    host, guest = Test.fixture_parts(model)
    operation(model, 'Native test surface properties') do
      tag = model.layers.add('Joinery Native Part')
      wood = model.materials.add('Joinery Native Wood')
      wood.color = Sketchup::Color.new('#D4AA7A')
      host.layer = tag
      guest.layer = tag
      host.material = wood
      guest.material = wood
      untouched_face(host).material = wood
      untouched_face(host).set_attribute(ATTRIBUTE, 'face', 'unrelated work')
    end

    start = [host, guest].map { |part| snapshot(part) }
    original_face = untouched_face(host)
    delta = { host: -VOLUME_MM3, guest: VOLUME_MM3 }
    specs = { host: spec(:host, :cut), guest: spec(:guest, :add) }
    Test.assert('input fixtures are manifold', start.all? { |part| part[:manifold] }, start)

    verify_partial_failure(model, host, guest, specs, start)
    operation(model, 'Joinery native blind mortise and tenon') do
      Test.assert('operator returns original host instance', apply(host, specs[:host]) == host)
      Test.assert('operator returns original guest instance', apply(guest, specs[:guest]) == guest)
    end

    finish = [host, guest].map { |part| snapshot(part) }
    Test.assert('both parts remain manifold', finish.all? { |part| part[:manifold] }, finish)
    start.zip(finish).each do |before, after|
      Test.assert("preserved identity and local origin of #{before[:name]}", stable_properties(before) == stable_properties(after))
    end
    Test.assert('host mortise removes 5,000 mm³', close?(finish[0][:volume_mm3] - start[0][:volume_mm3], delta[:host]))
    Test.assert('guest tenon adds 5,000 mm³', close?(finish[1][:volume_mm3] - start[1][:volume_mm3], delta[:guest]))
    Test.assert('host stock bounds are retained', start[0][:bounds_mm] == finish[0][:bounds_mm])
    Test.assert('tenon extends the guest to x = 25 mm', finish[1][:bounds_mm] == [[25.0, 10.0, 180.0], [345.0, 35.0, 235.0]])
    face = untouched_face(host)
    preserved = original_face.valid? && face == original_face && face.material == host.material &&
                face.get_attribute(ATTRIBUTE, 'face') == 'unrelated work'
    Test.assert('unaffected face preserves PID, material and author data', preserved,
                { pid: face.persistent_id, original_valid: original_face.valid?, material: face.material&.name,
                  data: face.get_attribute(ATTRIBUTE, 'face') })
    Test.assert('both 10 × 25 mm end faces are at x = 25 mm', end_face(host) && end_face(guest))
    Test.assert('temporary CSG groups were removed', model.entities.grep(Sketchup::Group).sort_by(&:persistent_id) == [host, guest].sort_by(&:persistent_id))
    verify_inverse(model, host, guest, start, finish)
    save_geometry(model)
    capture_exploded(model, guest)
    Test.finish
  end

  def verify_partial_failure(model, host, guest, specs, start)
    disconnected = spec(:guest, :add, profile: PROFILE_MM.map { |x, y, z| [x, y + 1000, z] })
    model.start_operation('Joinery fixture rollback', true)
    begin
      apply(host, specs[:host])
      Test.assert('host changed before the simulated second-part failure', snapshot(host) != start[0])
      error = begin
        apply(guest, disconnected)
        nil
      rescue ArgumentError => exception
        exception.message
      end
      Test.assert('disconnected guest addition rejected', error, error)
    ensure
      model.abort_operation
    end
    Test.assert('caller abort restored both original solids', [host, guest].map { |part| snapshot(part) } == start)
  end

  def verify_inverse(model, host, guest, start, finish)
    model.start_operation('Joinery fixture inverse', true)
    begin
      apply(host, spec(:host, :add))
      apply(guest, spec(:guest, :cut))
      repaired = [host, guest].map { |part| snapshot(part) }
      Test.assert('inverting both prisms restores stock dimensions and volume', repaired.zip(start).all? do |current, baseline|
        current[:manifold] && current[:bounds_mm] == baseline[:bounds_mm] && close?(current[:volume_mm3], baseline[:volume_mm3])
      end, repaired)
    ensure
      model.abort_operation
    end
    Test.assert('aborting inverse preserves the applied joint', [host, guest].map { |part| snapshot(part) } == finish)
  end

  def operation(model, name)
    model.start_operation(name, true)
    result = yield
    model.commit_operation
    result
  rescue StandardError
    model.abort_operation
    raise
  end

  def spec(target, action, profile: PROFILE_MM)
    { target: target, action: action, profile: profile.map { |point| point.map { |mm| mm / Test::MM_PER_INCH } },
      extrusion: [-20 / Test::MM_PER_INCH, 0.0, 0.0] }
  end

  def apply(part, operation)
    studio = Bima::JoineryStudio
    occurrence = studio::Tools::Occurrence.from_path([part])
    studio::Geometry::SolidOperator.apply!(occurrence: occurrence, operations: [operation])
  end

  def snapshot(part)
    bounds = part.bounds
    { name: part.name, pid: part.persistent_id, definition: part.definition.persistent_id,
      transform: part.transformation.to_a, layer: part.layer.name, material: part.material&.name,
      bounds_mm: [bounds.min, bounds.max].map { |point| point.to_a.map { |inch| (inch.to_f * Test::MM_PER_INCH).round(5) } },
      volume_mm3: (part.volume.to_f * Test::MM_PER_INCH**3).round(5), manifold: part.definition.manifold? }
  end

  def stable_properties(snapshot)
    snapshot.reject { |key, _value| %i[bounds_mm volume_mm3 manifold].include?(key) }
  end

  def close?(actual, expected)
    (actual - expected).abs < 0.01
  end

  def untouched_face(part)
    part.definition.entities.grep(Sketchup::Face).max_by { |face| face.bounds.center.z }
  end

  def end_face(part)
    part.definition.entities.grep(Sketchup::Face).find do |face|
      center = face.bounds.center.transform(part.transformation)
      close?(center.x.to_f * Test::MM_PER_INCH, 25.0) && close?(face.area * Test::MM_PER_INCH**2, 250.0)
    end
  end

  def save_geometry(model)
    output = Test.path('blind-mortise-tenon-applied.skp')
    Test.assert('result model is a new file', !File.exist?(output))
    Test.assert('saved new result .skp', model.save_copy(output) && File.size?(output))
  end

  def capture_exploded(model, guest)
    model.start_operation('Native test exploded view', true)
    begin
      displacement = Geom::Transformation.translation([80 / Test::MM_PER_INCH, 0, 0])
      guest.transform!(displacement)
      view = Test.camera(model)
      Test.viewport(view, 'blind-exploded.png')
    ensure
      model.abort_operation
    end
  end

  Test.start('blind mortise and tenon geometry') { |model| run(model) }
end
