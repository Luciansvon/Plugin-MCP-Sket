# frozen_string_literal: true

# Open a new unsaved model with no entities or open edit context. If the template has
# a scale figure, remove it in that test model before opening the Ruby Console.
# Run these two lines in the SketchUp Ruby Console, using your local checkout path:
#   load 'C:/path/to/Plugin-MCP-Sket/tests/sketchup_smoke.rb'
#   Luciansvon::SketchUpMcp::Smoke.run
# The console reports the PNG path and verifies that Undo restored the blank model.

require 'tmpdir'
require_relative '../extension/luciansvon_sketchup_mcp/commands' unless defined?(Luciansvon::SketchUpMcp::Commands)

module Luciansvon
  module SketchUpMcp
    module Smoke
      module_function

      def run
        model = Sketchup.active_model
        unless model && model.path.empty? && model.entities.length.zero? && Array(model.active_path).empty?
          raise 'Open a new unsaved model with no entities or active group before running this smoke test.'
        end

        view = model.active_view
        original_camera = snapshot_camera(view.camera)
        original_materials = model.materials.map(&:name).sort
        commands = Commands.new
        token = { 'model_id' => commands.call('get_model_info', {}).fetch('model_id') }
        undo_checks = []
        change = lambda do |command, arguments, &undo_check|
          result = commands.call(command, token.merge(arguments))
          undo_checks << undo_check
          result
        end

        begin
          box = change.call('create_box', 'name' => 'Smoke box', 'width_mm' => 240, 'depth_mm' => 140,
                            'height_mm' => 40, 'origin_mm' => [10, 20, 30]) do
            check(model.entities.length.zero?, 'undo removes the box')
          end
          box_id = box.fetch('id')
          check_bounds(box.fetch('bounds_mm'), [10, 20, 30], [250, 160, 70])
          check_solid(group(model, box_id))

          cylinder = change.call('create_cylinder', 'name' => 'Smoke cylinder', 'radius_mm' => 30,
                                 'height_mm' => 90, 'origin_mm' => [330, 90, 30], 'segments' => 32) do
            check(model.entities.length == 1 && group(model, box_id), 'undo removes only the cylinder')
          end
          check_bounds(cylinder.fetch('bounds_mm'), [300, 60, 30], [360, 120, 120], 0.2)
          check_solid(group(model, cylinder.fetch('id')))

          moved = change.call('move_group', 'group_id' => box_id, 'delta_mm' => [25, -10, 5]) do
            original_box = commands.call('list_groups', token).fetch('groups').find { |item| item['id'] == box_id }
            check_bounds(original_box.fetch('bounds_mm'), [10, 20, 30], [250, 160, 70])
          end
          check_bounds(moved.fetch('bounds_mm'), [35, 10, 35], [275, 150, 75])

          name = "Smoke oak #{SecureRandom.hex(4)}"
          material = change.call('create_material', 'name' => name, 'color_hex' => '#A47551', 'opacity' => 0.85) do
            check(model.materials[name].nil?, 'undo removes the material')
          end
          check(material.fetch('color_hex') == '#A47551' && (material.fetch('opacity') - 0.85).abs < 0.01,
                'material has the requested color and opacity')
          change.call('apply_material', 'group_id' => box_id, 'material_name' => name) do
            check(group(model, box_id).material.nil?, 'undo removes the material assignment')
          end
          check(group(model, box_id).material&.name == name, 'material is on the box')

          commands.call('set_camera', token.merge('view' => 'isometric'))
          camera = view.camera
          isometric_direction = Geom::Vector3d.new(-1, 1, -1).normalize
          check(!camera.perspective? && camera.direction.dot(isometric_direction) > 0.999, 'isometric camera is active')
          directory = Dir.mktmpdir('sketchup-mcp-smoke-')
          preview = commands.call('render_view', token.merge('width_px' => 640, 'height_px' => 480),
                                  render_directory: directory)
          path = preview.fetch('path')
          header = File.binread(path, 24)
          check(File.dirname(File.realpath(path)) == File.realpath(directory) &&
                header.start_with?("\x89PNG\r\n\x1A\n".b) && header.byteslice(16, 8).unpack('NN') == [640, 480],
                'PNG is 640 x 480 in the smoke test directory')
        ensure
          check(Sketchup.active_model.equal?(model), 'the test model is still active before Undo')
          begin
            undo_checks.reverse_each do |verify_undo|
              Sketchup.undo
              verify_undo.call
            end
          ensure
            view.camera = original_camera if original_camera
            view.invalidate
          end
          check(model.entities.length.zero? && model.materials.map(&:name).sort == original_materials,
                'the model is blank and its original materials are restored')
        end

        puts "SketchUp #{Sketchup.version} smoke PASS. Two solids, material, camera, PNG, and five undo operations."
        puts "Preview #{path}"
        path
      end

      def snapshot_camera(camera)
        return nil unless camera

        copy = Sketchup::Camera.new(camera.eye, camera.target, camera.up, camera.perspective?)
        if camera.perspective?
          copy.fov = camera.fov
        else
          copy.height = camera.height
        end
        copy
      end

      def group(model, id)
        model.entities.grep(Sketchup::Group).find { |entity| entity.persistent_id.to_s == id }
      end

      def check_solid(group)
        check(group && group.manifold?, 'group is a closed solid')
        center = group.definition.bounds.center
        faces = group.entities.grep(Sketchup::Face)
        check(faces.length >= 6 && faces.all? { |face| face.normal.dot(face.bounds.center - center).positive? },
              'solid faces point outward')
      end

      def check_bounds(bounds, minimum, maximum, tolerance = 0.01)
        actual = bounds.fetch('min') + bounds.fetch('max')
        expected = minimum + maximum
        check(actual.zip(expected).all? { |value, reference| (value - reference).abs <= tolerance },
              "group bounds in mm match #{expected.inspect}, measured #{actual.inspect}")
      end

      def check(condition, expectation)
        raise "SketchUp smoke failed. Expected #{expectation}." unless condition
      end
    end
  end
end
