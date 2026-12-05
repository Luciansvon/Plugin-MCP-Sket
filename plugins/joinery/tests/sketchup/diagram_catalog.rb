# frozen_string_literal: true

require_relative 'native_support'

module JoineryNativeDiagram
  Test = JoineryNativeTest

  module_function

  def run(model)
    package = Test.path('package')
    Test.assert('candidate RBZ extracted', File.file?(File.join(package, 'joinery_studio.rb')))
    load File.join(package, 'joinery_studio.rb')
    load File.join(package, 'joinery_studio', 'main.rb')
    studio = Bima::JoineryStudio
    studio.instance_variable_set(:@dialog_controller, nil)
    studio.open_panel
    controller = studio.instance_variable_get(:@dialog_controller)
    dialog = controller.instance_variable_get(:@dialog)
    bind_dowel_report(model, dialog)
    dialog.add_action_callback('qa_catalog_diagrams') do |_, json|
      Test.guard do
        report = JSON.parse(json)
        Test.assert('native catalog selection and drawing completed', report['error'].nil?, report['error'])
        Test.assert('24 unique nonblank illustrations with guidance before model picks',
                    report.values_at('variants', 'distinct', 'guided', 'picks') == [24, 24, 24, '0 dari 2'], report)
        Test.assert('dado example uses a distinct picture and active controls',
                    report['screenshot_example'] == 'dado_rabbet/rabbet' && report['preview'] == 'Contoh penempatan')
        Test.persist('diagram_captured')
        wait_for_capture(model, controller, dialog)
      end
    end
    Test.assert('real HtmlDialog opened from tested package', dialog.visible? &&
                studio.method(:open_panel).source_location.first.start_with?(package.tr('\\', '/')))
    when_ready(controller) { dialog.execute_script(catalog_script(studio::Joints::Catalog.types)) }
  end

  def when_ready(controller, attempts = 0, &work)
    return yield if controller.instance_variable_get(:@ready)

    Test.assert('CEF ready before timeout', attempts < 30) if attempts >= 30
    later(0.3) { when_ready(controller, attempts + 1, &work) }
  end

  def catalog_script(catalog)
    <<~JS
      (async () => {
        const get = (id) => document.getElementById(id);
        const canvas = get('contact-diagram');
        const drawings = new Set();
        let checked = 0;
        let guided = 0;
        async function wait(condition) {
          for (let attempt = 0; attempt < 100; attempt++) {
            if (condition()) return;
            await new Promise((resolve) => setTimeout(resolve, 25));
          }
          throw new Error('Timed out switching ' + canvas.dataset.joint);
        }
        async function choose(family, subtype) {
          const button = get('joint-kind').querySelector('[data-kind="' + family + '"]');
          if (button.getAttribute('aria-pressed') !== 'true') button.click();
          await wait(() => button.getAttribute('aria-pressed') === 'true');
          const selector = get('joint-variant');
          if (selector.value !== subtype) {
            selector.value = subtype;
            selector.dispatchEvent(new Event('change'));
          }
          await wait(() => canvas.dataset.joint === family + '/' + subtype);
        }
        try {
          for (const [family, variants] of Object.entries(#{JSON.generate(catalog)})) {
            for (const subtype of variants) {
              await choose(family, subtype);
              if (canvas.dataset.source !== 'example') throw new Error('Expected a sample before viewport picks');
              const pixels = canvas.getContext('2d').getImageData(0, 0, canvas.width, canvas.height).data;
              if (!pixels.some((value, index) => index % 4 === 3 && value > 0)) throw new Error('Blank canvas');
              drawings.add(canvas.toDataURL());
              if (['guide-host', 'guide-guest', 'guide-note'].every((id) => get(id).textContent.trim())) guided++;
              checked++;
            }
          }
          await choose('dado_rabbet', 'rabbet');
          get('joint-guide').open = true;
          document.querySelector('main').scrollTop = 0;
          window.sketchup.qa_catalog_diagrams(JSON.stringify({ variants: checked, distinct: drawings.size, guided,
            picks: get('pick-count').textContent, screenshot_example: canvas.dataset.joint,
            preview: get('diagram-label').textContent }));
        } catch (error) {
          window.sketchup.qa_catalog_diagrams(JSON.stringify({ error: error.message }));
        }
      })();
    JS
  end

  def wait_for_capture(model, controller, dialog, attempt = 0)
    if File.file?(Test.path('desktop.png')) || attempt >= 40
      return inspect_actual_dowel(model, controller, dialog)
    end

    later(0.25) { wait_for_capture(model, controller, dialog, attempt + 1) }
  end

  def inspect_actual_dowel(model, controller, dialog)
    host, guest = Test.fixture_parts(model)
    view = Test.camera(model)
    dialog.execute_script("document.querySelector('[data-kind=dowel_domino]').click(); document.getElementById('start-pick').click();")
    later(0.65) do
      tool = controller.instance_variable_get(:@tool)
      Test.assert('native select tool active', tool&.active?)
      Test.pick(tool, view, host)
      Test.pick(tool, view, guest)
      Test.persist('dowel_picked')
      later(0.35) { dialog.execute_script(dowel_script) }
    end
    later(8) { Test.assert('native dowel report received in time', @dowel_reported) unless @dowel_reported }
  end

  def bind_dowel_report(model, dialog)
    @dowel_reported = false
    dialog.add_action_callback('qa_dowel_profile') do |_, json|
      @dowel_reported = true
      Test.guard do
        report = JSON.parse(json)
        diagram = report.values_at('source', 'joint', 'label', 'blocked', 'keys')
        Test.assert('actual dowel preview replaces the sample and allows Apply',
                    diagram == ['model', 'dowel_domino/dowel', 'Profil potong model', 'false', 'Potong'], report)
        Test.assert('changing drill diameter changes actual canvas without applying the joint', report['changed'] == true &&
                    Bima::JoineryStudio::StorageManager.list(model).empty?, report)
        Test.viewport(model.active_view, 'dowel-viewport.png')
        Test.finish
      end
    end
  end

  def dowel_script
    <<~JS
      (() => {
        const get = (id) => document.getElementById(id);
        const canvas = get('contact-diagram');
        const first = canvas.toDataURL();
        window.sketchup.set_joint_parameter('tool_diameter_mm', 6);
        setTimeout(() => window.sketchup.qa_dowel_profile(JSON.stringify({
          source: canvas.dataset.source, joint: canvas.dataset.joint, label: get('diagram-label').textContent,
          blocked: get('apply-joint').getAttribute('aria-disabled'),
          keys: [...get('diagram-key').children].filter((item) => !item.hidden).map((item) => item.textContent.trim()).join('/'),
          changed: canvas.toDataURL() !== first
        })), 700);
      })();
    JS
  end

  def later(seconds, &work)
    UI.start_timer(seconds, false) { Test.guard(&work) }
  end

  Test.start('Real HtmlDialog joinery catalog and dowel preview') { |model| run(model) }
end
