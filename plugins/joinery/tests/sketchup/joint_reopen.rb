# frozen_string_literal: true

require_relative 'native_support'

module JoineryNativeReopen
  Test = JoineryNativeTest
  MM = Test::MM_PER_INCH

  module_function

  def run(model)
    source = File.join(Test.path('package'), 'joinery_studio')
    require File.join(source, 'core', 'registry', 'storage_manager.rb')
    require File.join(source, 'core', 'registry', 'sync_checker.rb')
    require File.join(source, 'exporters', 'cutlist_bridge.rb')
    require File.join(source, 'exporters', 'dxf_25d_exporter.rb')

    studio = Bima::JoineryStudio
    store = studio::StorageManager
    records = store.list(model)
    Test.assert('one persisted joinery record reopened from disk', records.length == 1)
    record = records.first
    uuid = record.fetch('joint_uuid')
    Test.assert('valid UUID and schema from reopened .skp', store::UUID.match?(uuid) && record['schema_version'] == 2, uuid)
    Test.assert('reopened joint is synced', studio::SyncChecker.status(model: model, record: record) == 'synced')
    Test.assert('saved mortise is 18 mm deep after edit', record.dig('params', 'depth_mm') == 18.0)

    pair = studio::SyncChecker.pair(model, record)
    parts = pair.values_at(:host, :guest).map(&:entity)
    measured = parts.map { |part| (part.volume.to_f * MM**3).round(2) }
    Test.assert('persistent part paths resolve to closed solids with exact volumes',
                parts.all? { |part| manifold?(part) } && measured == [562_500.0, 417_000.0], measured)
    references = parts.all? do |part|
      JSON.parse(part.get_attribute(store::META, 'joints_summary', '{}')).key?(uuid)
    end
    Test.assert('both reopened part attributes reference the persisted UUID', references)

    write_dxf(model, studio)
    verify_bom(model, uuid) if File.directory?(Test.path('bom-package'))
    verify_open_cut_list(model, parts.last) if File.directory?(Test.path('opencutlist-package'))
    Test.finish
  end

  def write_dxf(model, studio)
    native = studio::Dxf25dExporter
    path = Test.path('reopened-joinery.dxf')
    native.export(parts: native.parts(model), path: path)
    bytes = File.binread(path)
    Test.assert('DXF exported from reopened model with regular line endings',
                bytes.include?('POCKET_MORTISE_Z18') && !bytes.include?("\r\r\n"))
  end

  def verify_bom(model, uuid)
    source = File.join(Test.path('bom-package'), 'bima_furniture_bom')
    load File.join(source, 'scanner.rb')
    load File.join(source, 'calculator.rb')
    scanner = BimaFurnitureBom::Scanner
    calculator = BimaFurnitureBom::Calculator
    scan = scanner.scan(model, scope: 'model')
    report = calculator.calculate(scan)
    File.write(Test.path('bom-report.json'), JSON.pretty_generate(report))
    Test.assert('native scan and report come from extracted BOM package',
                [scanner.method(:scan), calculator.method(:calculate)].all? do |method|
                  method.source_location.first.start_with?(source)
                end)
    rail = report.fetch('joinery_parts', []).find { |part| part.fetch('name') == 'Rel' }
    matches = rail && near?(rail['net_shoulder_length_mm'], 300) && near?(rail['gross_length_mm'], 318) &&
              rail.fetch('joints_summary').key?(uuid)
    Test.assert('BOM native rail net 300, gross 318 mm and same UUID', matches,
                { rail: rail, hardware: scan.fetch('hardware'), parts: scan.fetch('parts').map { |part| part.fetch('name') } })
    row = report.fetch('parts').find { |part| part.fetch('ids').include?(rail.fetch('id')) }
    Test.assert('BOM cut row uses physical 318 mm gross length', row && near?(row.values_at('cut_x', 'cut_y').max, 318), row)
  end

  def verify_open_cut_list(model, rail)
    package = Test.path('opencutlist-package')
    source = File.join(package, 'ladb_opencutlist', 'ruby')
    load File.join(package, 'ladb_opencutlist.rb')
    require File.join(source, 'main.rb')
    require File.join(source, 'worker', 'cutlist', 'cutlist_generate_worker.rb')
    ocl = Ladb::OpenCutList

    model.start_operation('QA: OpenCutList component fixture', true)
    begin
      component = rail.to_component
      component.definition.name = 'Rel OpenCutList'
      material = model.materials.add('Plywood QA')
      settings = ocl::MaterialAttributes.new(material)
      settings.type = ocl::MaterialAttributes::TYPE_SHEET_GOOD
      settings.grained = true
      settings.write_to_attributes
      component.material = material
      model.commit_operation
    rescue StandardError
      model.abort_operation
      raise
    end

    worker = ocl::CutlistGenerateWorker.new(auto_orient: false, active_entity: component, active_path: [component])
    report = worker.run
    result = report.get_parts.find { |part| part.name == 'Rel OpenCutList' }
    size = result&.def&.size
    measured = size && [size.length, size.width, size.thickness].map { |length| (length.to_f * MM).round(4) }
    axes = size&.axes&.map(&:to_a)
    grained = ocl::MaterialAttributes.new(material).grained
    details = { errors: report.errors, dimensions_mm: measured, axes: axes, grained: grained }
    File.write(Test.path('opencutlist-readback.json'), JSON.pretty_generate(details))
    Test.assert('released OpenCutList reads gross 318 mm along red axis and correct cross-section',
                report.errors.empty? && measured&.first == 318.0 && measured.drop(1).sort == [25.0, 55.0] &&
                  axes == [X_AXIS, Y_AXIS, Z_AXIS].map(&:to_a) && grained,
                details)
  rescue LoadError => error
    raise "OpenCutList fixture could not load: #{error.message}"
  end

  def manifold?(part)
    part.definition.respond_to?(:manifold?) ? part.definition.manifold? : part.manifold?
  end

  def near?(value, expected)
    value && (value - expected).abs < 0.01
  end

  Test.start('reopened saved joint, native BOM and DXF', immediate: true) { |model| run(model) }
end
