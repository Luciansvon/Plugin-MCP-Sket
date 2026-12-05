# frozen_string_literal: true

require_relative 'native_support'

module JoineryLifecycleNative
  Test = JoineryNativeTest
  PARAMS = {
    'width_mm' => 10.0, 'height_mm' => 25.0, 'depth_mm' => 20.0,
    'cheek_clearance_mm' => 0.0, 'edge_clearance_mm' => 0.0, 'end_clearance_mm' => 0.0, 'chamfer_mm' => 0.0
  }.freeze

  module_function

  def run(model)
    source = Test.path('package')
    Test.assert('RBZ content extracted for test', File.file?(File.join(source, 'joinery_studio.rb')))
    load File.join(source, 'joinery_studio.rb')
    load File.join(source, 'joinery_studio', 'main.rb')
    studio = Bima::JoineryStudio
    studio.instance_variable_set(:@dialog_controller, nil)
    expected_version = File.read(File.join(source, 'joinery_studio.rb'))[/VERSION = '([^']+)'/, 1]
    Test.assert('candidate version and path', expected_version == studio::VERSION && studio.method(:open_panel).source_location.first.start_with?(source.tr('\\', '/')))
    host, guest = Test.fixture_parts(model)
    before = volumes(host, guest)
    view = Test.camera(model)
    controller, dialog = open_panel(studio)
    later(1.5) do
      Test.assert('candidate CEF callbacks bound', controller.instance_variable_get(:@ready))
      dialog.execute_script("document.getElementById('start-pick').click()")
      later do
        tool = controller.instance_variable_get(:@tool)
        Test.assert('panel selected candidate tool', tool && tool.active?)
        Test.pick(tool, view, host)
        Test.pick(tool, view, guest)
        dialog.execute_script(PARAMS.map { |key, value| "window.sketchup.set_joint_parameter(#{key.to_json}, #{value});" }.join)
        later do
          Test.viewport(view, 'joint-preview.png')
          dialog.execute_script("document.getElementById('apply-joint').click()")
          later do
            report_apply(model, host, guest, before, studio, dialog)
          end
        end
      end
    end
  end

  def open_panel(studio)
    studio.open_panel
    controller = studio.instance_variable_get(:@dialog_controller)
    [controller, controller.instance_variable_get(:@dialog)]
  end

  def later(seconds = 0.6, &work)
    UI.start_timer(seconds, false) { Test.guard(&work) }
  end

  def report_apply(model, host, guest, before, studio, dialog)
    checks = studio::StorageManager
    records = checks.list(model)
    controller = studio.instance_variable_get(:@dialog_controller)
    message = controller.instance_variable_get(:@joint).message
    Test.assert('one genuine model mutation from Apply button', records.length == 1, message)
    record = records.first
    id = record.fetch('joint_uuid')
    measured = volumes(host, guest)
    Test.assert('Apply changes volumes by exactly 5000 mm³', measured == [before[0] - 5000, before[1] + 5000], measured)
    Test.assert('positive solid volume kept after Apply', manifold?(host) && manifold?(guest))
    Test.assert('MCP can read saved production data', checks.read(model, id).fetch('production_meta').fetch('guest').fetch('gross_length_mm').round(3) == 320.0)
    Test.viewport(model.active_view, 'joint-applied.png')
    Sketchup.undo
    later do
      Test.assert('one Undo restores both parts and registry', volumes(host, guest) == before && checks.list(model).empty?)
      Sketchup.send_action('editRedo:')
      later do
        Test.assert('one Redo restores same UUID and geometry', volumes(host, guest) == measured && checks.read(model, id)['joint_uuid'] == id)
        verify_edits(model, host, guest, before, id, studio, dialog, [18, 16, 18])
      end
    end
  end

  def verify_edits(model, host, guest, before, id, studio, dialog, depths)
    if depths.empty?
      Sketchup.undo
      later do
        verify_depth(model, host, guest, before, id, studio, 16, 'one Undo after three edits')
        Sketchup.send_action('editRedo:')
        later do
          verify_depth(model, host, guest, before, id, studio, 18, 'one Redo after three edits')
          report_sync(model, host, guest, before, id, studio, dialog)
        end
      end
      return
    end

    edit_depth(dialog, id, depths.first) do
      verify_depth(model, host, guest, before, id, studio, depths.first)
      verify_edits(model, host, guest, before, id, studio, dialog, depths.drop(1))
    end
  end

  def edit_depth(dialog, id, depth, &work)
    dialog.execute_script("window.sketchup.edit_joint(#{id.to_json});")
    later do
      dialog.execute_script("window.sketchup.set_joint_parameter('depth_mm', #{depth});")
      later do
        dialog.execute_script("document.getElementById('apply-joint').click()")
        later(&work)
      end
    end
  end

  def verify_depth(model, host, guest, before, id, studio, depth, label = 'Edit applies')
    record = studio::StorageManager.read(model, id)
    controller = studio.instance_variable_get(:@dialog_controller)
    message = controller.instance_variable_get(:@joint).message
    change = depth * 10 * 25
    Test.assert("#{label} #{depth} mm depth and keeps UUID", record.dig('params', 'depth_mm') == depth &&
                volumes(host, guest) == [before[0] - change, before[1] + change] && manifold?(host) && manifold?(guest),
                { message: message, volume_mm3: volumes(host, guest), params: record['params'] })
  end

  def report_sync(model, host, guest, before, id, studio, dialog)
    storage = studio::StorageManager
    record = storage.read(model, id)
    expected = [before[0] - 4500, before[1] + 4500]
    model.start_operation('QA: geser rel', true)
    guest.transformation = Geom::Transformation.translation([0, 0, 25.mm]) * guest.transformation
    model.commit_operation
    Test.assert('rel bergeser 25 mm, sambungan berubah stale', studio::SyncChecker.status(model: model, record: record) == 'stale')
    later do
      dialog.execute_script("document.getElementById('sync-all-joints').click()")
      later { verify_sync_and_save(model, host, guest, expected, storage, id, studio, record) }
    end
  end

  def verify_sync_and_save(model, host, guest, expected, storage, id, studio, record)
    updated = storage.read(model, id)
    Test.assert('Sync All restores contact with same UUID and volumes', studio::SyncChecker.status(model: model, record: updated) == 'synced' &&
                volumes(host, guest) == expected && manifold?(host) && manifold?(guest))
    Test.assert('new mortise profile shifted by 25 mm', shift_in_host(record, updated) == 25.0)
    parts = studio::Dxf25dExporter.parts(model)
    studio::Dxf25dExporter.export(parts: parts, path: Test.path('native-joinery.dxf'))
    Test.assert('native DXF has outline and mortise layer', File.read(Test.path('native-joinery.dxf')).match?(/CUT_OUTSIDE_Z.*POCKET_MORTISE_Z18/m))
    saved_path = Test.path('lifecycle-after-sync.skp')
    Test.assert('saved separate model with joint', model.save(saved_path))
    Test.assert('saved file and joint ID valid', File.size?(saved_path) && storage.read(model, id)['joint_uuid'] == id)
    Test.viewport(model.active_view, 'joint-synced.png')
    Test.finish
  end

  def shift_in_host(old, new)
    first = old.fetch('operations').find { |item| item['target'] == 'host' }.fetch('profile').first.last
    second = new.fetch('operations').find { |item| item['target'] == 'host' }.fetch('profile').first.last
    ((second - first) * 25.4).round(4)
  end

  def manifold?(group)
    group.definition.respond_to?(:manifold?) ? group.definition.manifold? : group.manifold?
  end

  def volumes(host, guest)
    [host, guest].map { |group| (group.volume.to_f * 25.4**3).round(2) }
  end

  Test.start('Apply, Undo, Redo, Edit, Sync, DXF and save in SketchUp') { |model| run(model) }
end
