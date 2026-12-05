# frozen_string_literal: true

require_relative 'native_support'

module JoineryNativePreview
  module_function

  def run(model)
    host, guest = Test.fixture_parts(model)
    view = Test.camera(model)
    package = Test.path('package')
    if File.directory?(package)
      load File.join(package, 'joinery_studio.rb')
      load File.join(package, 'joinery_studio', 'main.rb')
      Bima::JoineryStudio.instance_variable_set(:@dialog_controller, nil)
    end
    studio = Bima::JoineryStudio
    studio.open_panel
    controller = studio.instance_variable_get(:@dialog_controller)
    dialog = controller.instance_variable_get(:@dialog)
    Test.assert('native HtmlDialog visible', dialog.visible?,
                { path: studio.method(:open_panel).source_location.first, version: studio::VERSION })
    dialog.add_action_callback('joinery_native_preview_report') do |_context, status, heading, gap, left, right|
      Test.guard do
        Test.assert('native panel readback', status == 'contact' && heading == 'Kontak bidang' && gap == '0,00 mm',
                    { status: status, heading: heading, gap: gap, host: left, guest: right })
        Test.viewport(view, 'viewport.png')
        Test.persist('contact_captured')
        wait_for_capture(model, view, controller, host, guest)
      end
    end

    attempts = 0
    timer = UI.start_timer(0.3, true) do
      attempts += 1
      Test.guard do
        ready = controller.instance_variable_get(:@ready)
        next unless ready || attempts >= 60

        UI.stop_timer(timer)
        Test.assert('panel_ready JavaScript callback', ready)
        dialog.execute_script("document.getElementById('start-pick').click()")
        UI.start_timer(0.5, false) do
          Test.guard do
            tool = controller.instance_variable_get(:@tool)
            Test.assert('panel button activated Joinery tool', tool&.active?)
            Test.pick(tool, view, host)
            Test.pick(tool, view, guest)
            state = tool.state
            Test.assert('native tool contact', state[:phase] == 'review' && state[:status] == 'contact' && state[:gap_mm].zero?, state)
            result = tool.instance_variable_get(:@result)
            sides = polygon_sides_mm(result.polygon)
            Test.assert('contact polygon measures 25 × 55 mm', sides == [25.0, 25.0, 55.0, 55.0], sides)
            dialog.execute_script(<<~JS)
              window.sketchup.joinery_native_preview_report(
                document.getElementById('inspection').dataset.status,
                document.getElementById('result-heading').textContent,
                document.getElementById('gap-reading').textContent,
                document.getElementById('host-name').textContent,
                document.getElementById('guest-name').textContent
              );
            JS
          end
        end
      end
    end
  end

  def polygon_sides_mm(polygon)
    (polygon + [polygon.first]).each_cons(2).map do |first, second|
      distance = Geom::Point3d.new(*first).distance(Geom::Point3d.new(*second))
      (distance.to_f * Test::MM_PER_INCH).round(3)
    end.sort
  end

  def wait_for_capture(model, view, controller, host, guest)
    attempts = 0
    timer = UI.start_timer(0.25, true) do
      attempts += 1
      next if !File.file?(Test.path('desktop.png')) && attempts < 120

      UI.stop_timer(timer)
      Test.guard do
        tool = controller.instance_variable_get(:@tool)
        before = tool.state
        tool.onKeyDown(9, 1, 0, view)
        swapped = tool.state
        Test.assert('Tab swaps the visible part roles', swapped[:host] == before[:guest] && swapped[:guest] == before[:host])
        tool.onKeyDown(27, 1, 0, view)
        Test.assert('Esc clears preview', tool.state[:phase] == 'pick_host' && !tool.state[:can_reset])
        native_cases(model, host, guest)
        Test.finish
      end
    end
  end

  def native_cases(model, host, guest)
    model.start_operation('Disposable preview cases', true)
    hub = Luciansvon::SketchUpMcp::Commands.new
    hub.read_only = true
    model_id = hub.call('get_model_info', {}).fetch('model_id')
    original = guest.transformation
    [0.0, 0.8, 1.1].each do |gap|
      guest.transformation = Geom::Transformation.translation([gap / Test::MM_PER_INCH, 0, 0]) * original
      [0.0, 1.0].each do |tolerance|
        read = analyze_selection(hub, model_id, model, [host, guest], tolerance)
        expected = gap.zero? ? 'contact' : (gap <= tolerance ? 'gap' : 'separated')
        match = read['status'] == expected && (!%w[contact gap].include?(expected) || (read.fetch('gap_mm') - gap).abs < 1e-5)
        Test.assert("Hub native read-only gap #{gap} mm at tolerance #{tolerance} mm", match, read)
      end
    end
    guest.transformation = Geom::Transformation.translation([0, 35 / Test::MM_PER_INCH, 0]) * original
    edge = analyze_selection(hub, model_id, model, [host, guest], 1)
    Test.assert('native edge contact has no polygon area', edge['status'] == 'edge_contact' && edge['contact_polygon_world_mm'].empty?, edge)
    guest.transformation = original
    verify_nested_cases(model, host, guest)
  ensure
    model.selection.clear
    model.abort_operation
  end

  def analyze_selection(hub, model_id, model, selected, tolerance)
    model.selection.clear
    model.selection.add(selected)
    args = { 'model_id' => model_id, 'plugin_id' => 'joinery_studio', 'tool_name' => 'analyze_selection',
             'arguments' => { 'tolerance_mm' => tolerance } }
    hub.call('call_plugin_tool', args).fetch('result')
  end

  def verify_nested_cases(model, host, guest)
    upper = model.entities.add_group
    lower = upper.entities.add_group
    parts = [host, guest].map { |source| lower.entities.add_instance(source.definition, source.transformation) }
    studio = Bima::JoineryStudio
    transforms = [17.5, 45, 90].to_h { |angle| ["rotation #{angle}°", Geom::Transformation.rotation([0, 0, 0], [0, 0, 1], angle.degrees)] }
    transforms['mirror'] = Geom::Transformation.scaling(-1, 1, 1)
    transforms['orthogonal scale'] = Geom::Transformation.scaling(1.5, 0.8, 2)
    transforms.each do |label, transform|
      upper.transformation = transform
      occurrences = parts.map { |part| studio::Tools::Occurrence.from_path([upper, lower, part]) }
      result = studio::Math3D::ContactAnalyzer.analyze(*occurrences.map(&:box))
      expected = label == 'orthogonal scale' ? [20.0, 20.0, 110.0, 110.0] : [25.0, 25.0, 55.0, 55.0]
      sides = polygon_sides_mm(result.polygon) if result.status == :contact
      Test.assert("native nested #{label}", result.status == :contact && sides == expected, sides)
    end
    upper.transformation = Geom::Transformation.new([1, 0, 0, 0, 0.2, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
    message = begin
      studio::Tools::Occurrence.from_path([upper, lower, parts.first])
      nil
    rescue ArgumentError => error
      error.message
    end
    Test.assert('native nested shear rejected', message&.include?('terdistorsi'), message)
  end

  Test = JoineryNativeTest
  Test.start('viewport and panel') { |model| run(model) }
end
