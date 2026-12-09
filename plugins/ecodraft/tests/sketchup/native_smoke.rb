
# frozen_string_literal: true

require 'json'
require 'securerandom'

module EcoDraftNativeSmoke
  module_function

  def record(report, dir, name, status, details = nil)
    report['checks'] << { 'name' => name, 'ok' => !!status, 'details' => details }
    persist(report, dir)
    raise "Pemeriksaan gagal: #{name}" unless status
  end

  def persist(report, dir)
    File.write(File.join(dir, 'native-result.json'), JSON.pretty_generate(report) + "\n", encoding: 'utf-8')
  end

  def poll(dispatch, dir, report, tool, started, &success)
    id = started.fetch('job_id')
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 45.0
    timer = UI.start_timer(0.15, true) do
      begin
        payload = dispatch.call(tool, { 'job_id' => id })
        running = %w[running cancelling].include?(payload['state'])
        next if running && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline

        UI.stop_timer(timer)
        record(report, dir, tool + '_' + report['checks'].length.to_s, payload['state'] == 'succeeded', payload['error'] || payload['state'])
        success.call(payload.fetch('result'))
      rescue StandardError => error
        UI.stop_timer(timer)
        fail_report(report, dir, error)
      end
    end
  end

  def fail_report(report, dir, error)
    report['status'] = 'failed'
    report['error'] = error.message
    report['backtrace'] = error.backtrace&.first(10)
    persist(report, dir)
  end

  def fixture(model, dir)
    model.start_operation('EcoDraft disposable fixture', true)
    begin
    part = model.definitions.add('Panel fixture EcoDraft')
    w = 600.0 / 25.4
    h = 300.0 / 25.4
    thick = 18.0 / 25.4
    face = part.entities.add_face([0, 0, 0], [w, 0, 0], [w, h, 0], [0, h, 0])
    face.pushpull(thick)
    z = 21.0 / 25.4
    part.entities.add_circle([104.0 / 25.4, 82.0 / 25.4, z], Z_AXIS, 20.0 / 25.4, 32)
    part.entities.add_arc([500.0 / 25.4, 200.0 / 25.4, z], X_AXIS, Z_AXIS, 30.0 / 25.4, 0, Math::PI / 2, 18)
    a = model.entities.add_instance(part, Geom::Transformation.new)
    a.name = 'Panel samping'
    painted = model.materials.add('Warna uji EcoDraft')
    painted.color = Sketchup::Color.new(173, 91, 38)
    a.material = painted
    a.set_attribute('bima_bom', 'material', 'Multipleks')
    a.set_attribute('bima_bom', 'grain', 'x')
    mirror_root = model.entities.add_group
    parent = mirror_root
    4.times { parent = parent.entities.add_group }
    transform = Geom::Transformation.translation([1280.0 / 25.4, 0, 0]) * Geom::Transformation.scaling(-1.0, 1.0, 1.0)
    b = parent.entities.add_instance(part, transform)
    b.name = 'Panel cermin'
    b.set_attribute('EcoCAD_Meta', 'dominant_material', 'Kayu solid')
    cut = model.entities.add_section_plane([0, 150.0 / 25.4, 0], [0, -1, 0])
    cut.activate if cut
    if defined?(Bima::JoineryStudio::StorageManager)
      uuid = SecureRandom.uuid
      polygon = 16.times.map do |i|
        angle = Math::PI * i / 8
        [(104 + 5 * Math.cos(angle)) / 25.4, (82 + 5 * Math.sin(angle)) / 25.4, z]
      end
      participants = { 'host' => [a.persistent_id], 'guest' => [mirror_root.persistent_id, b.persistent_id] }.transform_values do |ids|
        { 'path_persistent_ids' => ids, 'stock_bounds_local' => [[0, 0, 0], [w, h, thick]] }
      end
      record = {
        'schema_version' => 2, 'joint_uuid' => uuid, 'joint_type' => 'dowel', 'participants' => participants,
        'relative_transform_snapshot' => Geom::Transformation.new.to_a, 'params' => { 'diameter_mm' => 10 },
        'operations' => [{ 'target' => 'host', 'action' => 'cut', 'profile' => polygon, 'extrusion' => [0, 0, -thick] }]
      }
      model.set_attribute('JoineryStudio_Registry', uuid, JSON.generate(record))
      a.set_attribute('JoineryStudio_Meta', 'joints_summary', JSON.generate(uuid => 'dowel'))
    end
    model.commit_operation
    rescue StandardError
      model.abort_operation
      raise
    end
    model.selection.clear
    model.selection.add([a, mirror_root, cut].compact)
    model.save(File.join(dir, 'panel-native-fixture.skp'))
  end

  def verify(model, dir, report)
    plugins = File.join(dir, 'Plugins')
    $LOAD_PATH.unshift(plugins) unless $LOAD_PATH.include?(plugins)
    require File.join(plugins, 'ecodraft.rb') unless defined?(BimaPlugin_ecodraft::VERSION)
    require File.join(plugins, 'ecodraft', 'main.rb') unless defined?(BimaPlugin_ecodraft::Workspace)
    require File.join(plugins, 'luciansvon_sketchup_mcp', 'registry.rb') unless defined?(Luciansvon::SketchUpMcp::Registry)
    require File.join(plugins, 'luciansvon_sketchup_mcp', 'commands.rb') unless defined?(Luciansvon::SketchUpMcp::Commands)
    BimaPlugin_ecodraft::EcosystemBridge.register!
    actual = BimaPlugin_ecodraft::Extractor.method(:snapshot).source_location.first
    record(report, dir, 'packaged_source', File.expand_path(actual).start_with?(File.expand_path(plugins)), actual)
    fixture(model, dir)

    commands = Luciansvon::SketchUpMcp::Commands.new
    commands.read_only = true
    mid = commands.call('get_model_info', {}).fetch('model_id')
    roster = commands.call('list_ecosystem_plugins', { 'model_id' => mid })
    eco = roster['plugins'].select { |plugin| plugin['id'] == 'ecodraft' }
    record(report, dir, 'registry_single_entry', eco.size == 1 && eco[0]['version'] == BimaPlugin_ecodraft::VERSION,
      eco.map { |plugin| { 'id' => plugin['id'], 'version' => plugin['version'], 'tools' => plugin['tools'].size } })
    handler = lambda do |name, args|
      response = commands.call('call_plugin_tool', { 'model_id' => mid, 'plugin_id' => 'ecodraft', 'tool_name' => name, 'arguments' => args })
      response.fetch('result')
    end
    caps = handler.call('backend_status', {})
    record(report, dir, 'rust_worker', caps['available'] && caps['schema_version'] == 1 && caps['target'] == 'x86_64-pc-windows-msvc', caps)
    BimaPlugin_ecodraft::EcosystemBridge.register!
    snapshot = BimaPlugin_ecodraft::Extractor.snapshot(model, scope: 'selection')
    ids = snapshot.fetch('curves').map { |curve| [curve['part'], Math.sqrt(curve.fetch('u').sum { |n| n * n })] }
    record(report, dir, 'arc_radii_and_nested_mirror', ids.count { |_, r| (r - 20).abs < 0.01 } == 2 &&
      ids.count { |_, r| (r - 30).abs < 0.01 } == 2 && ids.any? { |id, _| id.split('.').length == 6 }, ids)
    record(report, dir, 'section_plane', snapshot.fetch('plane', []).size == 4, snapshot['plane'])
    colors = snapshot.fetch('triangles').filter_map { |triangle| triangle['color'] }.uniq
    record(report, dir, 'sketchup_material_rgb', colors.include?([173, 91, 38]), colors)
    if defined?(Bima::JoineryStudio::StorageManager)
      joint = snapshot.fetch('joints').find { |item| item['label'] == 'dowel' }
      record(report, dir, 'joinery_local_profile_center', joint && (joint['diameter'] - 10).abs < 0.01 &&
        joint.fetch('origin').zip([104, 82, 21]).all? { |actual, target| (actual - target).abs < 0.01 }, joint)
    end
    File.write(File.join(dir, 'native-snapshot.json'), JSON.pretty_generate(snapshot) + "\n", encoding: 'utf-8')

    started = handler.call('draft_start', {
      'scope' => 'selection', 'options' => { 'scale' => 0.05, 'sheets' => 3, 'views' => [{ 'kind' => 'top', 'render' => 'hybrid' }] }
    })
    poll(handler, dir, report, 'draft_job_status', started) do |result|
      record(report, dir, 'three_a3_sheets_in_read_only', result.fetch('sheets').size == 3 &&
        result['sheets'].all? { |sheet| sheet['width'] == 420 && sheet['height'] == 297 }, result['sheets'])
      prior = ENV['LOCALAPPDATA']
      begin
        ENV['LOCALAPPDATA'] = dir
        job = handler.call('draft_export_start', { 'file_name' => 'native-panel', 'options' => { 'format' => 'pdf' } })
      ensure
        ENV['LOCALAPPDATA'] = prior
      end
      poll(handler, dir, report, 'draft_job_status', job) do |export|
        path = export.fetch('path')
        record(report, dir, 'pdf_from_hub', File.binread(path, 5) == '%PDF-' && File.size(path) == export['bytes'], export)
        doc = BimaPlugin_ecodraft::Workspace.document(model)
        view = doc.fetch('sheets').first.fetch('views').first.fetch('view')
        fills = view.fetch('marks').select { |mark| mark['fill'] }
        record(report, dir, 'hybrid_with_model_color', view.dig('spec', 'render') == 'hybrid' &&
          fills.any? { |mark| mark['color'] == [173, 91, 38] } &&
          view.fetch('marks').any? { |mark| mark['kind'] == 'line' && mark['layer'] == '02_VISIBLE' }, fills.size)
        file = File.join(dir, 'panel-native.ecodraft')
        BimaPlugin_ecodraft::Store.save_project(file, doc)
        record(report, dir, 'native_save_open', BimaPlugin_ecodraft::Store.open_project(file).fetch('sheets').size == 3, file)
        verify_dialog(doc, dir, report)
      end
    end
  end

  def verify_dialog(doc, dir, report)
    panel = BimaPlugin_ecodraft::Panel.new
    dialog = panel.instance_variable_get(:@dialog)
    attempt = 0
    dialog.add_action_callback('ecodraft_verify') do |_context, raw|
      begin
        data = JSON.parse(raw)
        record(report, dir, 'native_html_dialog', data['ready'] && data['tabs'] == 3 && data['board'], data)
        scroll = data.fetch('scroll')
        record(report, dir, 'native_inspector_scroll', scroll['offset'] > 0 && scroll['height'] < scroll['content'] &&
          scroll['bottom'] < scroll['dialog_height'], scroll)
        record(report, dir, 'native_commands_and_repeat', data['suggested'] && data['persistent'] &&
          data['dimension'] && data['escape'], data)
        report['status'] = 'pass'
        persist(report, dir)
      rescue StandardError => error
        fail_report(report, dir, error)
      ensure
        dialog.close
      end
    end
    panel.show
    timer = UI.start_timer(0.5, true) do
      attempt += 1
      payload = JSON.generate('type' => 'document', 'document' => doc)
      dialog.execute_script(<<~JS)
        if (window.EcoDraft && window.sketchup && typeof sketchup.ecodraft_verify === 'function' && !window.ecodraftVerified) {
          window.ecodraftVerified = true;
          window.EcoDraft.receive(#{payload});
          requestAnimationFrame(() => {
            const entry = document.getElementById('command-input');
            const key = name => entry.dispatchEvent(new KeyboardEvent('keydown', {key:name,bubbles:true,cancelable:true}));
            const enter = value => { entry.value = value; key('Enter'); };
            const tool = document.querySelector('.tool[data-cmd=DLI]');
            entry.value = 'DI';
            entry.dispatchEvent(new Event('input', {bubbles:true}));
            const suggested = entry.getAttribute('aria-expanded') === 'true'
              && document.getElementById('command-suggestions').textContent.includes('Ukur jarak');
            key('Escape');
            tool.click();
            ['40,200','140,200','90,180','40,215','140,215','90,228'].forEach(enter);
            const persistent = tool.getAttribute('aria-pressed') === 'true';
            const dimension = document.getElementById('state').textContent === 'Dimensi linier';
            key('Escape');
            const inspector = document.querySelector(".inspector-scroll");
            document.querySelectorAll("#tab-sheet details").forEach(detail => detail.open = true);
            inspector.scrollTop = 100;
            const scroll = {
              offset: inspector.scrollTop, height: inspector.clientHeight, content: inspector.scrollHeight,
              bottom: inspector.getBoundingClientRect().bottom, dialog_height: window.innerHeight
            };
            sketchup.ecodraft_verify(JSON.stringify({
              scroll,
              ready: document.getElementById('project-name').textContent !== 'Papan gambar SketchUp',
              tabs: document.querySelectorAll('#sheet-tabs button').length,
              board: document.getElementById('empty').hidden,
              suggested, persistent, dimension,
              escape: document.getElementById('select-tool').getAttribute('aria-pressed') === 'true'
            }));
          });
        }
      JS
      if report['status'] != 'starting'
        UI.stop_timer(timer)
      elsif attempt >= 45
        UI.stop_timer(timer)
        dialog.close
        fail_report(report, dir, RuntimeError.new('HTML panel belum merespons setelah 22,5 detik.'))
      end
    end
  end

  def run
    dir = ENV['BIMA_ECODRAFT_NATIVE_DIR']
    return unless dir && File.directory?(dir)

    File.write(File.join(dir, 'ruby-started.json'), JSON.generate('pid' => Process.pid, 'version' => Sketchup.version))
    attempts = 0
    timer = UI.start_timer(0.4, true) do
      attempts += 1
      marker = File.join(dir, 'launch.json')
      unless File.file?(marker)
        next if attempts < 100

        UI.stop_timer(timer)
        fail_report({ 'status' => 'failed', 'checks' => [] }, dir, Errno::ENOENT.new(marker))
        next
      end
      launch = JSON.parse(File.read(marker, encoding: 'bom|utf-8'))
      model = Sketchup.active_model
      expected = launch['fixture'].to_s
      disposable = model && !model.path.to_s.empty? && File.expand_path(model.path).casecmp?(File.expand_path(expected))
      next if !disposable && attempts < 150

      UI.stop_timer(timer)
      next unless launch['pid'] == Process.pid && !launch.fetch('existing_pids').include?(Process.pid)
      report = { 'status' => 'starting', 'pid' => Process.pid, 'sketchup' => Sketchup.version, 'ruby' => RUBY_VERSION, 'checks' => [] }
      persist(report, dir)
      begin
        raise 'Model fixture belum kosong dari berkas terpasang.' unless model&.valid? && disposable
        verify(model, dir, report)
      rescue StandardError => error
        fail_report(report, dir, error)
      end
    end
  end
end

EcoDraftNativeSmoke.run
