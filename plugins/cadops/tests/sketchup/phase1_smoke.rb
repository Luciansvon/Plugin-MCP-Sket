# frozen_string_literal: true

require 'json'

module CadOpsNativeSmoke
  module_function

  def run
    artifact_dir = File.expand_path(ARGV.last.to_s)
    return unless File.directory?(artifact_dir)

    report = {
      'status' => 'starting',
      'pid' => Process.pid,
      'sketchup_version' => Sketchup.version,
      'ruby_version' => RUBY_VERSION,
      'checks' => []
    }
    write_report(artifact_dir, report)

    attempts = 0
    timer = UI.start_timer(0.25, true) do
      attempts += 1
      begin
        manifest_path = File.join(artifact_dir, 'launch.json')
        next if !File.file?(manifest_path) && attempts < 720

        launch = JSON.parse(File.read(manifest_path, encoding: 'bom|utf-8'))
        if launch['existing_pids'].include?(Process.pid)
          UI.stop_timer(timer)
          raise 'Native smoke harus berjalan di proses SketchUp terpisah.'
        end

        model = Sketchup.active_model
        expected_fixture = launch['fixture'].to_s
        fixture_ok = expected_fixture.empty? || (!model.nil? && !model.path.empty? && File.expand_path(model.path).casecmp?(File.expand_path(expected_fixture)))
        next if (!model || !fixture_ok) && attempts < 720

        UI.stop_timer(timer)
        raise 'Model aktif atau fixture disposable SketchUp tidak terbuka.' unless model && model.valid? && fixture_ok

        execute_checks(model, artifact_dir, report)
      rescue StandardError => error
        UI.stop_timer(timer)
        report['status'] = 'failed'
        report['error'] = error.message
        report['backtrace'] = error.backtrace&.first(8)
        write_report(artifact_dir, report)
      end
    end
  end

  def execute_checks(model, artifact_dir, report)
    unless defined?(Bima::CadOps::API)
      loader = File.expand_path('../../src/cadops_studio.rb', __dir__)
      main_file = File.expand_path('../../src/cadops_studio/main.rb', __dir__)
      require loader
      require main_file
    end

    api_source = Bima::CadOps::API.method(:inspect_target).source_location
    report['api_source_location'] = api_source

    caps = Bima::CadOps::API.capabilities
    record_check(report, 'capabilities_su2027', caps['entities_builder'] && caps['overlay'] && caps['procedure'], caps)

    registered = defined?(Luciansvon::SketchUpMcp::Registry) &&
                 Luciansvon::SketchUpMcp::Registry.registered?('cadops_studio')
    record_check(report, 'mcp_registry_connected', !!registered, { registered: registered })

    gw_group = model.entities.add_group
    gw_group.name = 'Uji_EntitiesBuilder_CadOps'
    specs = [
      { outer: [[0, 0, 0], [10, 0, 0], [10, 10, 0], [0, 10, 0]] },
      { outer: [[0, 0, 1], [10, 0, 1], [10, 10, 1], [0, 10, 1]] }
    ]
    created_faces = Bima::CadOps::GeometryWriter.write_faces(gw_group.entities, specs)
    record_check(report, 'geometry_writer_faces', created_faces.length == 2, { faces: created_faces.length })

    w = 600.0 / 25.4
    d = 400.0 / 25.4
    h = 18.0 / 25.4
    part = model.entities.add_group
    part.name = 'Daun_Meja_Uji'
    base = part.entities.add_face([0, 0, 0], [w, 0, 0], [w, d, 0], [0, d, 0])
    base.pushpull(-h)
    part.entities.add_edges([0, 0, h + 1], [1, 0, h + 1])

    model.selection.clear
    model.selection.add(part)

    inspect_res = Bima::CadOps::API.inspect_target(model)
    record_check(
      report,
      'inspect_target',
      inspect_res.dig('target', 'name') == 'Daun_Meja_Uji' &&
        inspect_res.dig('target', 'world_bounds_mm') == [600.0, 400.0, 18.0] &&
        inspect_res.dig('mesh', 'stray_edges') == 1,
      inspect_res
    )

    topo_res = Bima::CadOps::API.select_topology(model, predicate: 'top_perimeter')
    record_check(report, 'select_topology_top_perimeter', topo_res['count'] == 4, topo_res)

    preflight_bad = Bima::CadOps::API.preflight_check(
      model,
      operation: 'bevel',
      params: { 'distance_mm' => 12.0 }
    )
    record_check(
      report,
      'preflight_rejects_oversize_bevel',
      preflight_bad['status'] == 'critical' && !preflight_bad['can_proceed'],
      preflight_bad
    )

    sandbox_faces = 0
    Bima::CadOps::TransactionGuard.with_scaled_sandbox(model, part.definition, scale: 100.0) do |entities, factor|
      sandbox_faces = entities.grep(Sketchup::Face).length
      raise 'Faktor skala tidak sesuai' unless factor == 100.0
    end
    leftover = model.entities.any? { |e| e.valid? && e.respond_to?(:name) && e.name == '__CadOps_Sandbox__' }
    record_check(report, 'scaled_sandbox_cleanup', sandbox_faces == 6 && !leftover, { sandbox_faces: sandbox_faces, leftover: leftover })

    lock_res = Bima::CadOps::API.lock_raw_stock(model, manage_operation: true)
    record_check(
      report,
      'lock_raw_stock',
      lock_res.dig('metadata', 'raw_stock_locked') == true &&
        lock_res.dig('metadata', 'raw_stock_bounds_mm') == [600.0, 400.0, 18.0],
      lock_res
    )

    sanitize_res = Bima::CadOps::API.sanitize_mesh(model, manage_operation: true)
    record_check(
      report,
      'sanitize_mesh',
      sanitize_res['ok'] && sanitize_res['removed_stray_edges'] == 1 && sanitize_res.dig('after', 'stray_edges') == 0,
      sanitize_res
    )

    Bima::CadOps.open_panel
    controller = Bima::CadOps.instance_variable_get(:@dialog_controller)
    dialog = controller&.instance_variable_get(:@dialog)
    record_check(report, 'native_panel_open', !!(dialog && dialog.visible?))

    panel_attempts = 0
    ptimer = UI.start_timer(0.25, true) do
      panel_attempts += 1
      begin
        ready = controller.instance_variable_get(:@ready)
        if ready || panel_attempts >= 80
          UI.stop_timer(ptimer)
          record_check(report, 'native_panel_ready', !!ready, { ready: !!ready, attempts: panel_attempts })
          report['status'] = 'ok'
          write_report(artifact_dir, report)
        end
      rescue StandardError => error
        UI.stop_timer(ptimer)
        report['status'] = 'failed'
        report['error'] = error.message
        report['backtrace'] = error.backtrace&.first(8)
        write_report(artifact_dir, report)
      end
    end
  end

  def record_check(report, name, passed, detail = nil)
    entry = { 'check' => name, 'passed' => !!passed }
    entry['detail'] = detail if detail
    report['checks'] << entry
    raise "Check failed: #{name}" unless passed
  end

  def write_report(dir, report)
    File.write(File.join(dir, 'result.json'), JSON.pretty_generate(report))
  end
end

CadOpsNativeSmoke.run
