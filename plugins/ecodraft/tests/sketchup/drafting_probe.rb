# frozen_string_literal: true

require 'json'

# The caller loads this test with a scratch folder and MCP-created fixture ID.
module EcoDraftDraftingProbe
  module_function

  def run(output, fixture_id)
    model = Sketchup.active_model
    fixture = model&.find_entity_by_persistent_id(fixture_id)
    unless model&.path.to_s.empty? && fixture.is_a?(Sketchup::Group) && fixture.name == 'EcoDraft Uji 600'
      raise 'MCP drawing fixture is not the active model.'
    end

    board = BimaPlugin_ecodraft::Panel.new
    dialog = board.instance_variable_get(:@dialog)
    destination = File.join(output, 'native-drafting.json')
    result = nil
    dialog.add_action_callback('ecodraft_drafting_probe') do |_context, raw|
      result = JSON.parse(raw)
      document = result.delete('document')
      if document
        BimaPlugin_ecodraft::Store.save_project(File.join(output, 'native-drafting.ecodraft'), document)
      end
      File.write(destination, JSON.pretty_generate(result.merge(
        'sketchup' => Sketchup.version, 'version' => BimaPlugin_ecodraft::VERSION
      )) + "\n", encoding: 'UTF-8')
    rescue StandardError => error
      File.write(destination, JSON.generate('ok' => false, 'error' => error.message), encoding: 'UTF-8')
    end

    source = File.read(File.join(File.dirname(__FILE__), 'drafting_scenario.js'), encoding: 'UTF-8')
    board.show
    attempts = 0
    timer = UI.start_timer(0.25, true) do
      attempts += 1
      if result || attempts > 80
        UI.stop_timer(timer)
        File.write(destination, JSON.generate('ok' => false, 'error' => 'Fixture timed out.')) unless result
        dialog.close
      else
        dialog.execute_script(source)
      end
    end
  end
end
