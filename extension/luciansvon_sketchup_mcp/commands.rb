# frozen_string_literal: true

require 'pathname'
require 'securerandom'

module Luciansvon
  module SketchUpMcp
    class CommandError < StandardError
      attr_reader :code

      def initialize(code, message)
        super(message)
        @code = code
      end
    end

    class Commands
      MM_PER_INCH = 25.4
      DIMENSIONS_MM = 1..100_000
      COORDINATES_MM = -1_000_000..1_000_000
      POLYGON_POINTS = 3..64
      SCALE_RANGE = 0.01..100.0
      BATCH_LIMIT = 25
      MAX_RENDERS = 20
      MAX_ASSET_BYTES = 250 * 1024 * 1024
      MAX_IMAGE_BYTES = 50 * 1024 * 1024
      PREVIEW_STREAM_LIMIT = 12 * 1024 * 1024
      IMPORT_SCALE_RANGE = 0.0001..10_000.0
      ASSET_EXTENSIONS = %w[.skp .glb .gltf .dae .3ds .stl .usdz].freeze
      IMAGE_EXTENSIONS = %w[.jpg .jpeg .png].freeze
      RENDER_STAGES = %w[rendering done error].freeze
      EXPORT_FORMATS = {
        'usdz' => '.usdz',
        'obj' => '.obj',
        'fbx' => '.fbx',
        'dae' => '.dae'
      }.freeze
      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze

      ARGUMENTS = {
        'get_model_info' => [].freeze,
        'list_groups' => %w[model_id limit offset].freeze,
        'create_box' => %w[model_id name width_mm depth_mm height_mm origin_mm].freeze,
        'create_cylinder' => %w[model_id name radius_mm height_mm origin_mm segments].freeze,
        'create_polygon' => %w[model_id name points_mm height_mm origin_mm].freeze,
        'move_group' => %w[model_id group_id delta_mm].freeze,
        'rotate_group' => %w[model_id group_id axis angle_deg pivot_mm].freeze,
        'scale_group' => %w[model_id group_id factors pivot_mm].freeze,
        'duplicate_group' => %w[model_id group_id delta_mm count name_prefix].freeze,
        'rename_group' => %w[model_id group_id name].freeze,
        'delete_group' => %w[model_id group_id].freeze,
        'create_material' => %w[model_id name color_hex opacity].freeze,
        'create_textured_material' => %w[
          model_id name diffuse_path width_mm height_mm
          normal_path roughness_path ao_path metallic_path opacity overwrite
        ].freeze,
        'apply_material' => %w[model_id group_id material_name].freeze,
        'list_materials' => %w[model_id limit offset].freeze,
        'import_asset' => %w[model_id file_path name origin_mm target_height_mm rotation_z_deg].freeze,
        'export_model' => %w[model_id format].freeze,
        'get_selection' => %w[model_id].freeze,
        'select_group' => %w[model_id group_id zoom].freeze,
        'select_groups' => %w[model_id group_ids zoom].freeze,
        'new_model' => %w[model_id clear_template].freeze,
        'close_model' => %w[model_id ignore_changes].freeze,
        'open_plugin_panel' => %w[model_id plugin_id].freeze,
        'set_camera' => %w[model_id view perspective].freeze,
        'render_view' => %w[model_id width_px height_px transparent].freeze,
        'push_render_preview' => %w[model_id stage progress label path width_px height_px].freeze,
        'undo' => %w[model_id].freeze,
        'run_batch' => %w[model_id name steps].freeze,
        'list_ecosystem_plugins' => %w[model_id].freeze,
        'call_plugin_tool' => %w[model_id plugin_id tool_name arguments].freeze,
        'reload_ecosystem_plugins' => %w[model_id plugin_ids].freeze
      }.freeze
      MODEL_WRITES = %w[
        create_box create_cylinder create_polygon move_group rotate_group scale_group
        duplicate_group rename_group delete_group create_material create_textured_material
        apply_material import_asset undo run_batch
      ].freeze
      BATCH_ALLOWED = %w[
        create_box create_cylinder create_polygon move_group rotate_group scale_group
        duplicate_group rename_group delete_group create_material apply_material
      ].freeze
      ROTATION_AXES = {
        'x' => [1, 0, 0].freeze,
        'y' => [0, 1, 0].freeze,
        'z' => [0, 0, 1].freeze
      }.freeze
      CAMERA_VIEWS = {
        'isometric' => [[1, -1, 1].freeze, [0, 0, 1].freeze].freeze,
        'front' => [[0, -1, 0].freeze, [0, 0, 1].freeze].freeze,
        'right' => [[1, 0, 0].freeze, [0, 0, 1].freeze].freeze,
        'top' => [[0, 0, 1].freeze, [0, 1, 0].freeze].freeze
      }.freeze

      attr_reader :read_only

      def initialize
        @read_only = false
        @in_batch_operation = false
        @scratch_model_object_ids = {}
      end

      def read_only=(flag)
        @read_only = !!flag
      end

      def reset_model(active_model = nil)
        return if active_model && @model.equal?(active_model)

        @model = @model_id = nil
      end

      def call(command, arguments, render_directory: nil)
        raise CommandError.new('command_busy', 'SketchUp is handling another command.') if @dispatching

        @dispatching = true
        begin
          dispatch(command, arguments, render_directory)
        ensure
          @dispatching = false
        end
      end

      private

      def dispatch(command, arguments, render_directory)
        allowed = ARGUMENTS[command]
        raise CommandError.new('unknown_command', 'Unknown SketchUp command.') unless allowed

        unless arguments.is_a?(Hash) && (arguments.keys - allowed).empty?
          invalid('Arguments must be an object with only supported fields.')
        end

        model = Sketchup.active_model
        unless model
          reset_model
          raise CommandError.new('no_active_model', 'Open a SketchUp model first.')
        end
        unless @model.equal?(model)
          @model_id = SecureRandom.hex(16)
          @model = model
        end

        return get_model_info(model) if command == 'get_model_info'

        model_id = arguments['model_id']
        unless model_id.is_a?(String) && /\A[0-9a-f]{32}\z/.match?(model_id)
          invalid('model_id must be the ID returned by get_model_info.')
        end
        raise CommandError.new('model_changed', 'Call get_model_info again.') unless model_id == @model_id

        if MODEL_WRITES.include?(command)
          if @read_only
            raise CommandError.new('read_only_mode', 'Model is locked in read-only mode. Unlock it in the SketchUp MCP panel.')
          end
          if editing_group?(model)
            raise CommandError.new('editing_group', 'Close the open group or component before editing the model.')
          end
        end

        return render_view(model, arguments, render_directory) if command == 'render_view'
        return export_model(model, arguments, render_directory) if command == 'export_model'
        return push_render_preview(model, arguments, render_directory) if command == 'push_render_preview'

        result = send(command, model, arguments)
        if MODEL_WRITES.include?(command) && defined?(Registry)
          Registry.notify_model_changed(model, command)
        end
        result
      rescue CommandError
        raise
      rescue StandardError => error
        warn "SketchUp MCP #{command}: #{error.class}: #{error.message}"
        raise CommandError.new('operation_failed', "SketchUp could not complete #{command}.")
      end

      def get_model_info(model)
        {
          'model_id' => @model_id,
          'title' => model.title,
          'sketchup_version' => Sketchup.version,
          'editing_group' => editing_group?(model),
          'units' => 'mm',
          'read_only' => !!@read_only
        }
      end

      def list_groups(model, arguments)
        limit = integer(arguments.fetch('limit', 50), 'limit', 1..100)
        offset = integer(arguments.fetch('offset', 0), 'offset', 0..)
        groups = root_groups(model)
        page = offset < groups.length ? groups.slice(offset, limit) : []
        next_offset = offset + page.length
        {
          'model_id' => @model_id,
          'groups' => page.map { |group| group_data(group) },
          'next_offset' => next_offset < groups.length ? next_offset : nil
        }
      end

      def create_box(model, arguments)
        name, height, origin = extrusion_arguments(arguments)
        width = length_inches(arguments, 'width_mm')
        depth = length_inches(arguments, 'depth_mm')
        profile = [[0, 0, 0], [width, 0, 0], [width, depth, 0], [0, depth, 0]]
        center = Geom::Point3d.new(width / 2, depth / 2, height / 2)

        in_operation(model, 'MCP Create Box') do
          group = new_group(model, name)
          face = group.entities.add_face(profile)
          extrude(group, face, height, center)
          translate_group(model, group, origin)
          group_data(group)
        end
      end

      def create_cylinder(model, arguments)
        name, height, origin = extrusion_arguments(arguments)
        radius = length_inches(arguments, 'radius_mm')
        segments = integer(arguments.fetch('segments', 32), 'segments', 8..64)
        center = Geom::Point3d.new(0, 0, height / 2)

        in_operation(model, 'MCP Create Cylinder') do
          group = new_group(model, name)
          entities = group.entities
          edges = entities.add_circle([0, 0, 0], [0, 0, 1], radius, segments)
          unless edges.is_a?(Array) && edges.length == segments
            operation_failed('Could not create the cylinder profile.')
          end
          extrude(group, entities.add_face(edges), height, center)
          translate_group(model, group, origin)
          group_data(group)
        end
      end

      def create_polygon(model, arguments)
        name, height, origin = extrusion_arguments(arguments)
        points = polygon_points_inches(arguments['points_mm'])

        in_operation(model, 'MCP Create Polygon') do
          group = new_group(model, name)
          face = group.entities.add_face(points)
          operation_failed('Could not create the polygon face.') unless face

          # Orient base face downward (-Z) and negative-pushpull so concave profiles extrude upward (+Z) cleanly.
          check_result(face.reverse!, 'Could not orient the polygon face.') if face.normal.z.positive?
          check_result(face.pushpull(-height), 'Could not extrude the polygon profile.')
          operation_failed('SketchUp did not create a closed solid.') unless group.manifold?
          translate_group(model, group, origin)
          group_data(group)
        end
      end

      def move_group(model, arguments)
        group = editable_group(model, arguments['group_id'])
        delta = coordinates_inches(arguments['delta_mm'], 'delta_mm')

        in_operation(model, 'MCP Move Group') do
          translate_group(model, group, delta)
          group_data(group)
        end
      end

      def rotate_group(model, arguments)
        group = editable_group(model, arguments['group_id'])
        axis_name = arguments['axis']
        axis_vec = ROTATION_AXES[axis_name]
        invalid('axis must be x, y, or z.') unless axis_vec

        angle_deg = number(arguments['angle_deg'], 'angle_deg', -360.0..360.0)
        pivot = optional_pivot(group, arguments['pivot_mm'])

        in_operation(model, 'MCP Rotate Group') do
          rotation = Geom::Transformation.rotation(pivot, Geom::Vector3d.new(axis_vec), angle_deg * Math::PI / 180.0)
          unless model.entities.transform_entities(rotation, [group])
            operation_failed('Could not rotate the SketchUp group.')
          end
          group_data(group)
        end
      end

      def scale_group(model, arguments)
        group = editable_group(model, arguments['group_id'])
        factors = arguments['factors']
        invalid('factors must contain three scale factors.') unless factors.is_a?(Array) && factors.length == 3

        sx, sy, sz = factors.map { |factor| number(factor, 'factors', SCALE_RANGE) }
        pivot = optional_pivot(group, arguments['pivot_mm'])

        in_operation(model, 'MCP Scale Group') do
          scaling = Geom::Transformation.scaling(pivot, sx, sy, sz)
          unless model.entities.transform_entities(scaling, [group])
            operation_failed('Could not scale the SketchUp group.')
          end
          group_data(group)
        end
      end

      def duplicate_group(model, arguments)
        source = find_root_group(model, arguments['group_id'])
        delta = coordinates_inches(arguments.fetch('delta_mm', [0, 0, 0]), 'delta_mm')
        count = integer(arguments.fetch('count', 1), 'count', 1..20)
        raw_prefix = arguments['name_prefix']
        prefix = raw_prefix.nil? ? nil : name_argument(raw_prefix, 'name_prefix')

        in_operation(model, 'MCP Duplicate Group') do
          copies = (1..count).map do |index|
            copy = source.copy
            operation_failed('Could not duplicate the SketchUp group.') unless copy

            if prefix
              suffix = count > 1 ? " #{index}" : ''
              copy_name = prefix.slice(0, 80 - suffix.length) + suffix
              check_result(copy.public_send(:name=, copy_name), 'Could not name the duplicated group.')
            end
            if delta.any? { |axis| !axis.zero? }
              step = delta.map { |axis| axis * index }
              translate_group(model, copy, step)
            end
            group_data(copy)
          end
          { 'model_id' => @model_id, 'groups' => copies }
        end
      end

      def rename_group(model, arguments)
        group = editable_group(model, arguments['group_id'])
        name = name_argument(arguments['name'], 'name')

        in_operation(model, 'MCP Rename Group') do
          check_result(group.public_send(:name=, name), 'Could not rename the SketchUp group.')
          group_data(group)
        end
      end

      def delete_group(model, arguments)
        group = editable_group(model, arguments['group_id'])
        id = group.persistent_id.to_s

        in_operation(model, 'MCP Delete Group') do
          check_result(group.erase!, 'Could not delete the SketchUp group.')
          { 'id' => id, 'deleted' => true }
        end
      end

      def create_material(model, arguments)
        name = name_argument(arguments['name'], 'name')
        hex = arguments['color_hex']
        unless hex.is_a?(String) && /\A#[0-9a-fA-F]{6}\z/.match?(hex)
          invalid('color_hex must use #RRGGBB.')
        end
        opacity = number(arguments.fetch('opacity', 1.0), 'opacity', 0.0..1.0)
        materials = model.materials
        if materials[name]
          raise CommandError.new('already_exists', 'A material with this name already exists.')
        end

        in_operation(model, 'MCP Create Material') do
          material = materials.add(name)
          operation_failed('SketchUp did not create the requested material.') unless material && material.name == name

          rgb = [hex[1, 2], hex[3, 2], hex[5, 2]].map { |part| part.to_i(16) }
          check_result(material.public_send(:color=, Sketchup::Color.new(*rgb)), 'Could not set the material color.')
          check_result(material.public_send(:alpha=, opacity), 'Could not set the material opacity.')
          material_data(material)
        end
      end

      def create_textured_material(model, arguments)
        name = name_argument(arguments['name'], 'name')
        diffuse_real = validate_local_file(arguments['diffuse_path'], 'diffuse_path', IMAGE_EXTENSIONS, MAX_IMAGE_BYTES)
        optional_maps = optional_pbr_paths(arguments)
        width_mm = number(arguments.fetch('width_mm', 1000.0), 'width_mm', DIMENSIONS_MM)
        height_mm = number(arguments.fetch('height_mm', 1000.0), 'height_mm', DIMENSIONS_MM)
        opacity = number(arguments.fetch('opacity', 1.0), 'opacity', 0.0..1.0)
        overwrite = boolean_argument(arguments.fetch('overwrite', false), 'overwrite')

        materials = model.materials
        existing = materials[name]
        if existing && !overwrite
          raise CommandError.new('already_exists', 'A material with this name already exists.')
        end

        in_operation(model, 'MCP Create Textured Material') do
          material = existing || materials.add(name)
          operation_failed('SketchUp did not create the requested material.') unless material && material.name == name

          check_result(material.public_send(:texture=, diffuse_real), 'Could not assign the diffuse texture.')
          operation_failed('SketchUp could not load the diffuse texture.') unless material.texture
          material.texture.size = [width_mm / MM_PER_INCH, height_mm / MM_PER_INCH] if material.texture.respond_to?(:size=)
          check_result(material.public_send(:alpha=, opacity), 'Could not set the material opacity.')
          pbr_applied = apply_pbr_maps(material, optional_maps)

          material_data(material).merge(
            'textured' => true,
            'pbr' => pbr_applied,
            'width_mm' => width_mm,
            'height_mm' => height_mm
          )
        end
      end

      def apply_material(model, arguments)
        group = editable_group(model, arguments['group_id'])
        name = name_argument(arguments['material_name'], 'material_name')
        material = model.materials[name]
        raise CommandError.new('not_found', 'Material could not be found in the model.') unless material

        in_operation(model, 'MCP Apply Material') do
          check_result(group.public_send(:material=, material), 'Could not set the group material.')
          result = group_data(group)
          operation_failed('SketchUp did not apply the requested material.') unless result['material'] == material.name

          result
        end
      end

      def list_materials(model, arguments)
        limit = integer(arguments.fetch('limit', 50), 'limit', 1..100)
        offset = integer(arguments.fetch('offset', 0), 'offset', 0..)
        collection = model.materials
        materials = collection.respond_to?(:values) ? collection.values : collection.to_a
        page = offset < materials.length ? materials.slice(offset, limit) : []
        next_offset = offset + page.length
        {
          'model_id' => @model_id,
          'materials' => page.map { |material| material_data(material) },
          'next_offset' => next_offset < materials.length ? next_offset : nil
        }
      end

      def import_asset(model, arguments)
        real_path = validate_local_file(arguments['file_path'], 'file_path', ASSET_EXTENSIONS, MAX_ASSET_BYTES)
        name = name_argument(arguments['name'], 'name')
        origin = coordinates_inches(arguments.fetch('origin_mm', [0, 0, 0]), 'origin_mm')
        raw_height = arguments['target_height_mm']
        target_height_mm = raw_height.nil? ? nil : number(raw_height, 'target_height_mm', DIMENSIONS_MM)
        rotation_z_deg = number(arguments.fetch('rotation_z_deg', 0.0), 'rotation_z_deg', -360.0..360.0)

        in_operation(model, 'MCP Import Asset') do
          definition = load_asset_definition(model, real_path)
          group = new_group(model, name)
          instance = group.entities.add_instance(definition, Geom::Transformation.new)
          operation_failed('Could not place an instance of the imported asset.') unless instance

          place_imported_group(model, group, origin, target_height_mm, rotation_z_deg)
          group_data(group)
        end
      end

      def get_selection(model, _arguments)
        selection = model.selection
        selected_groups = root_groups(model).select { |group| selection.include?(group) }
        {
          'model_id' => @model_id,
          'groups' => selected_groups.map { |group| group_data(group) },
          'total_selected' => selection.length
        }
      end

      def select_group(model, arguments)
        group = find_root_group(model, arguments['group_id'])
        zoom = boolean_argument(arguments.fetch('zoom', false), 'zoom')

        selection = model.selection
        selection.clear
        selection.add(group)
        if zoom
          view = model.active_view
          view.zoom(group) if view.respond_to?(:zoom)
          refresh_view(view)
        end
        group_data(group)
      end

      def select_groups(model, arguments)
        raw_ids = arguments['group_ids']
        unless raw_ids.is_a?(Array) && raw_ids.length <= 100
          invalid('group_ids must be an array of at most 100 persistent group IDs.')
        end

        zoom = boolean_argument(arguments.fetch('zoom', false), 'zoom')
        groups = raw_ids.map { |gid| find_root_group(model, gid) }
        selection = model.selection
        selection.clear
        groups.each { |group| selection.add(group) }
        if zoom && !groups.empty?
          view = model.active_view
          view.zoom(groups) if view.respond_to?(:zoom)
          refresh_view(view)
        end
        {
          'model_id' => @model_id,
          'groups' => groups.map { |group| group_data(group) },
          'total_selected' => selection.length
        }
      end

      def new_model(model, arguments)
        clear_template = boolean_argument(arguments.fetch('clear_template', true), 'clear_template')
        if Sketchup.respond_to?(:platform) && Sketchup.platform == :platform_win && Sketchup.version.to_i < 26 &&
           ((model.respond_to?(:path) && !model.path.to_s.strip.empty?) || model.entities.length.positive?)
          raise CommandError.new(
            'unsupported_action',
            'Opening a separate model tab requires SketchUp 2026+ on Windows (or macOS).'
          )
        end
        unless Sketchup.respond_to?(:file_new)
          raise CommandError.new('unsupported_action', 'This SketchUp version does not support Sketchup.file_new.')
        end

        previous_model = model
        created = Sketchup.file_new
        operation_failed('SketchUp could not create a new model tab.') if created.equal?(false)

        new_active = Sketchup.active_model
        if new_active.nil? || new_active.equal?(previous_model)
          operation_failed('SketchUp did not switch to a new blank model tab.')
        end

        new_path = new_active.respond_to?(:path) ? new_active.path.to_s.strip : ''
        @scratch_model_object_ids[new_active.object_id] = true if new_path.empty?

        cleared_count = 0
        if clear_template && new_path.empty? &&
           new_active.entities.respond_to?(:clear!) && new_active.entities.length.positive?
          cleared_count = new_active.entities.length
          in_operation(new_active, 'MCP Clear Template') { new_active.entities.clear! }
        end

        @model = new_active
        @model_id = SecureRandom.hex(16)
        {
          'model_id' => @model_id,
          'title' => new_active.title.to_s,
          'sketchup_version' => Sketchup.version,
          'editing_group' => editing_group?(new_active),
          'units' => 'mm',
          'read_only' => !!@read_only,
          'created' => true,
          'cleared_entities' => cleared_count
        }
      end

      def close_model(model, arguments)
        ignore_changes = boolean_argument(arguments.fetch('ignore_changes', true), 'ignore_changes')
        model_path = model.respond_to?(:path) ? model.path.to_s.strip : ''
        unless model_path.empty?
          raise CommandError.new(
            'protected_model',
            'Refusing to close a saved model file. Only unsaved scratch tabs can be closed via MCP.'
          )
        end
        unless @scratch_model_object_ids[model.object_id]
          raise CommandError.new('protected_model', 'Only scratch tabs created by new_model can be closed via MCP.')
        end
        unless model.respond_to?(:close)
          raise CommandError.new(
            'unsupported_action',
            'This SketchUp version does not support closing a model tab via Ruby API.'
          )
        end

        closed = model.close(ignore_changes)
        operation_failed('SketchUp could not close the scratch model tab.') if closed.equal?(false)

        @scratch_model_object_ids.delete(model.object_id)
        reset_model
        active = Sketchup.active_model
        if active
          @model = active
          @model_id = SecureRandom.hex(16)
        end
        {
          'closed' => true,
          'active_model_id' => @model_id,
          'active_title' => active ? active.title.to_s : nil
        }
      end

      def set_camera(model, arguments)
        name = arguments.fetch('view', 'isometric')
        directions = CAMERA_VIEWS[name]
        invalid('view must be isometric, front, right, or top.') unless directions
        perspective = arguments.fetch('perspective', false)
        invalid('perspective must be true or false.') unless [true, false].include?(perspective)

        direction, up = directions
        bounds = model.bounds
        target = bounds.valid? ? bounds.center : Geom::Point3d.new(0, 0, 0)
        distance = bounds.valid? ? [bounds.diagonal.to_f * 2, 1.0].max : 1.0
        eye = target + Geom::Vector3d.new(direction.map { |axis| axis * distance })
        camera = Sketchup::Camera.new(eye, target, Geom::Vector3d.new(up), perspective)
        view = model.active_view
        previous_camera = snapshot_camera(view.camera)

        begin
          check_result(view.public_send(:camera=, camera), 'Could not set the SketchUp camera.')
          if bounds.valid? && bounds.diagonal.to_f.positive?
            check_result(view.zoom_extents, 'Could not frame the model in the view.')
          end
          refresh_view(view)
        rescue StandardError
          view.camera = previous_camera if previous_camera
          raise
        end
        { 'view' => name, 'perspective' => perspective }
      end

      def render_view(model, arguments, render_directory)
        width = integer(arguments.fetch('width_px', 1280), 'width_px', 128..2048)
        height = integer(arguments.fetch('height_px', 960), 'height_px', 128..2048)
        transparent = arguments.fetch('transparent', false)
        invalid('transparent must be true or false.') unless [true, false].include?(transparent)
        unless render_directory && Dir.exist?(render_directory)
          operation_failed('The preview output directory is unavailable.')
        end

        real_dir = File.realpath(render_directory)
        path = File.join(real_dir, "preview-#{SecureRandom.hex(16)}.png")
        File.open(path, File::WRONLY | File::CREAT | File::EXCL) { |_file| }
        begin
          view = model.active_view
          refresh_view(view)
          written = view.write_image(filename: path, width: width, height: height, antialias: true,
                                     transparent: transparent)
          operation_failed('Could not write the SketchUp preview.') unless written

          unless File.binread(path, PNG_SIGNATURE.bytesize) == PNG_SIGNATURE
            operation_failed('The SketchUp preview is not a PNG.')
          end
          image = Sketchup::ImageRep.new
          check_result(image.load_file(path), 'Could not decode the SketchUp preview.')
          unless image.width == width && image.height == height
            operation_failed('SketchUp returned unexpected preview dimensions.')
          end

          completed = true
          prune_old_renders(real_dir)
          { 'path' => path, 'width_px' => image.width, 'height_px' => image.height }
        ensure
          remove_failed_preview(path) unless completed
        end
      end

      def export_model(model, arguments, render_directory)
        format = arguments.fetch('format', 'usdz')
        ext = EXPORT_FORMATS[format]
        invalid('format must be usdz, obj, fbx, or dae.') unless ext
        unless render_directory && Dir.exist?(render_directory)
          operation_failed('The export output directory is unavailable.')
        end

        real_dir = File.realpath(render_directory)
        path = File.join(real_dir, "scene-#{SecureRandom.hex(12)}#{ext}")
        completed = false
        begin
          exported = begin
                       model.export(path, show_summary: false)
                     rescue ArgumentError, TypeError
                       model.export(path)
                     end
          operation_failed("SketchUp could not export the model as #{format}.") unless exported && File.file?(path) && File.size(path).positive?

          completed = true
          { 'path' => path, 'format' => format, 'bytes' => File.size(path) }
        ensure
          remove_failed_preview(path) unless completed
        end
      end

      def push_render_preview(_model, arguments, render_directory)
        stage = arguments.fetch('stage', 'rendering')
        invalid('stage must be rendering, done, or error.') unless RENDER_STAGES.include?(stage)
        progress = integer(arguments.fetch('progress', 0), 'progress', 0..100)
        label = preview_label_argument(arguments.fetch('label', 'Render studio'))

        raw_path = arguments['path']
        real_path = nil
        unless raw_path.nil?
          unless render_directory && Dir.exist?(render_directory)
            operation_failed('The render directory is unavailable.')
          end
          candidate = validate_local_file(raw_path, 'path', IMAGE_EXTENSIONS, PREVIEW_STREAM_LIMIT)
          real_dir = File.realpath(render_directory)
          invalid('path must reside inside the SketchUp MCP render directory.') unless File.dirname(candidate) == real_dir
          real_path = candidate
        end

        raw_w = arguments['width_px']
        raw_h = arguments['height_px']
        width_px = raw_w.nil? ? nil : integer(raw_w, 'width_px', 128..4096)
        height_px = raw_h.nil? ? nil : integer(raw_h, 'height_px', 128..4096)

        result = {
          'shown' => true,
          'stage' => stage,
          'progress' => progress,
          'label' => label
        }
        result['path'] = real_path if real_path
        result['width_px'] = width_px if width_px
        result['height_px'] = height_px if height_px
        result
      end

      def undo(_model, _arguments)
        check_result(Sketchup.undo, 'Could not undo the last SketchUp action.')
        { 'model_id' => @model_id, 'undone' => true }
      end

      def list_ecosystem_plugins(_model, _arguments)
        plugins = defined?(Registry) ? Registry.list_plugins : []
        { 'model_id' => @model_id, 'plugins' => plugins }
      end

      def reload_ecosystem_plugins(_model, arguments)
        raise CommandError.new('plugin_not_installed', 'Ecosystem registry is not available.') unless defined?(Registry)

        plugin_ids = arguments['plugin_ids']
        unless plugin_ids.nil? || (plugin_ids.is_a?(Array) && plugin_ids.all? { |item| item.is_a?(String) })
          invalid('plugin_ids must be an array of plugin IDs.')
        end

        { 'model_id' => @model_id, 'results' => Registry.reload_plugins(plugin_ids) }
      end

      def open_plugin_panel(_model, arguments)
        raise CommandError.new('plugin_not_installed', 'Ecosystem registry is not available.') unless defined?(Registry)

        res = Registry.open_plugin_panel(arguments['plugin_id'])
        {
          'model_id' => @model_id,
          'plugin_id' => res.fetch('plugin_id'),
          'opened' => !!res.fetch('opened')
        }
      end

      def call_plugin_tool(model, arguments)
        raise CommandError.new('plugin_not_installed', 'Ecosystem registry is not available.') unless defined?(Registry)

        plugin_id = arguments['plugin_id']
        tool_name = arguments['tool_name']
        unless plugin_id.is_a?(String) && Registry::PLUGIN_ID_PATTERN.match?(plugin_id)
          invalid('plugin_id must be a valid lowercase plugin identifier.')
        end
        unless tool_name.is_a?(String) && Registry::TOOL_NAME_PATTERN.match?(tool_name)
          invalid('tool_name must be a valid lowercase tool identifier.')
        end

        tool_args = arguments['arguments']
        tool_args = {} if tool_args.nil?
        invalid('arguments must be an object.') unless tool_args.is_a?(Hash)

        unless Registry.registered?(plugin_id)
          raise CommandError.new('plugin_not_installed', "Plugin #{plugin_id} is not installed or active in SketchUp.")
        end

        tool = Registry.find_tool(plugin_id, tool_name)
        raise CommandError.new('unknown_plugin_tool', "Unknown tool #{tool_name} on plugin #{plugin_id}.") unless tool

        if tool[:writes_model]
          raise CommandError.new('read_only_mode', 'Model is locked in read-only mode. Unlock it in the SketchUp MCP panel.') if @read_only
          if !tool[:allow_in_edit_mode] && editing_group?(model)
            raise CommandError.new('editing_group', 'Close the open group or component before editing the model.')
          end
        end

        result = if tool[:writes_model] && tool[:auto_undo]
                   in_operation(model, "MCP #{plugin_id}: #{tool_name}") { tool[:handler].call(model, tool_args) }
                 else
                   tool[:handler].call(model, tool_args)
                 end

        Registry.notify_model_changed(model, "plugin:#{plugin_id}.#{tool_name}") if tool[:writes_model]

        {
          'model_id' => @model_id,
          'plugin_id' => plugin_id,
          'tool_name' => tool_name,
          'result' => result.is_a?(Hash) ? result : { 'value' => result }
        }
      end

      def run_batch(model, arguments)
        name = name_argument(arguments.fetch('name', 'MCP Batch'), 'name')
        steps = arguments['steps']
        invalid("steps must contain between 1 and #{BATCH_LIMIT} commands.") unless steps.is_a?(Array) && steps.length.between?(1, BATCH_LIMIT)

        validated_steps = steps.map.with_index do |step, index|
          unless step.is_a?(Hash) && (step.keys - %w[command arguments]).empty?
            invalid("Step #{index} must be an object with command and arguments.")
          end
          cmd = step['command']
          invalid("Step #{index} command is not supported in batch.") unless BATCH_ALLOWED.include?(cmd)

          step_args = step['arguments']
          allowed_fields = ARGUMENTS[cmd] - ['model_id']
          unless step_args.is_a?(Hash) && (step_args.keys - allowed_fields).empty?
            invalid("Step #{index} arguments contain unsupported fields.")
          end
          [cmd, step_args]
        end

        results = []
        in_operation(model, name) do
          @in_batch_operation = true
          begin
            validated_steps.each do |cmd, raw_args|
              step_args = resolve_batch_args(raw_args, results)
              results << send(cmd, model, step_args)
            end
          ensure
            @in_batch_operation = false
          end
        end
        { 'model_id' => @model_id, 'name' => name, 'results' => results }
      end

      def resolve_batch_args(raw_args, results)
        resolved = raw_args.dup
        group_ref = resolved['group_id']
        if group_ref.is_a?(String) && (match = /\A\$step_([0-9]+)\z/.match(group_ref))
          index = match[1].to_i
          prior = results[index]
          unless prior.is_a?(Hash) && prior['id'].is_a?(String)
            invalid("Invalid batch group reference: #{group_ref}.")
          end
          resolved['group_id'] = prior['id']
        end
        resolved
      end

      def snapshot_camera(camera)
        return nil unless camera
        return camera unless camera.respond_to?(:eye) && camera.respond_to?(:target) && camera.respond_to?(:up)

        perspective = camera.respond_to?(:perspective?) ? camera.perspective? : false
        copy = Sketchup::Camera.new(camera.eye, camera.target, camera.up, perspective)
        if perspective && camera.respond_to?(:fov) && copy.respond_to?(:fov=)
          copy.fov = camera.fov
        elsif !perspective && camera.respond_to?(:height) && copy.respond_to?(:height=)
          copy.height = camera.height
        end
        copy
      rescue StandardError
        camera
      end

      def refresh_view(view)
        return unless view

        if view.respond_to?(:refresh)
          view.refresh
        elsif view.respond_to?(:invalidate)
          view.invalidate
        end
      end

      def prune_old_renders(directory)
        files = Dir.children(directory)
                   .select { |entry| /\Apreview-[0-9a-f]+\.png\z/.match?(entry) }
                   .map { |entry| File.join(directory, entry) }
                   .select { |file| File.file?(file) }
        return if files.length <= MAX_RENDERS

        ordered = files.sort_by { |file| [File.mtime(file), file] }
        ordered.first(ordered.length - MAX_RENDERS).each do |stale|
          File.delete(stale)
        rescue SystemCallError
          nil
        end
      rescue SystemCallError
        nil
      end

      def remove_failed_preview(path)
        File.delete(path)
      rescue Errno::ENOENT
        nil
      rescue SystemCallError => error
        warn "SketchUp MCP could not remove an incomplete preview: #{error.message}"
      end

      def editing_group?(model)
        path = model.active_path
        !path.nil? && !path.empty?
      end

      def root_groups(model)
        model.entities.grep(Sketchup::Group)
      end

      def find_root_group(model, id)
        invalid('group_id must be a string of digits.') unless id.is_a?(String) && /\A[0-9]+\z/.match?(id)

        group = root_groups(model).find { |candidate| candidate.persistent_id.to_s == id }
        raise CommandError.new('not_found', 'No top-level group has this ID.') unless group

        group
      end

      def editable_group(model, id)
        group = find_root_group(model, id)
        raise CommandError.new('group_locked', 'Unlock the group in SketchUp before editing it.') if group.locked?

        group
      end

      def group_pivot(group)
        bounds = group.bounds
        return bounds.center if bounds.valid? && bounds.respond_to?(:center)

        Geom::Point3d.new(group.transformation.origin)
      end

      def optional_pivot(group, raw_pivot)
        return group_pivot(group) if raw_pivot.nil?

        Geom::Point3d.new(coordinates_inches(raw_pivot, 'pivot_mm'))
      end

      def group_data(group)
        bounds = group.bounds
        if bounds.valid?
          minimum = point_mm(bounds.min)
          maximum = point_mm(bounds.max)
        else
          minimum = maximum = point_mm(group.transformation.origin)
        end
        {
          'id' => group.persistent_id.to_s,
          'name' => group.name,
          'material' => group.material&.name,
          'bounds_mm' => { 'min' => minimum, 'max' => maximum }
        }
      end

      def material_data(material)
        color = material.color
        {
          'name' => material.name,
          'color_hex' => color ? format('#%02X%02X%02X', color.red, color.green, color.blue) : '#FFFFFF',
          'opacity' => material.respond_to?(:alpha) ? material.alpha.to_f : 1.0
        }
      end

      def new_group(model, name)
        group = model.entities.add_group
        operation_failed('Could not create a top-level group.') unless group

        check_result(group.public_send(:name=, name), 'Could not name the group.')
        group
      end

      def extrusion_arguments(arguments)
        name = name_argument(arguments['name'], 'name')
        height = length_inches(arguments, 'height_mm')
        origin = coordinates_inches(arguments.fetch('origin_mm', [0, 0, 0]), 'origin_mm')
        [name, height, origin]
      end

      def polygon_points_inches(value)
        unless value.is_a?(Array) && POLYGON_POINTS.cover?(value.length)
          invalid("points_mm must contain between #{POLYGON_POINTS.min} and #{POLYGON_POINTS.max} 2D points.")
        end

        points = value.map do |pair|
          invalid('Each polygon point must contain two coordinates [x, y] in mm.') unless pair.is_a?(Array) && pair.length == 2

          [number(pair[0], 'points_mm', COORDINATES_MM), number(pair[1], 'points_mm', COORDINATES_MM)]
        end

        area2 = 0.0
        points.each_with_index do |(x1, y1), index|
          x2, y2 = points[(index + 1) % points.length]
          invalid('Consecutive polygon points must be distinct.') if (x2 - x1).abs < 1e-6 && (y2 - y1).abs < 1e-6

          area2 += x1 * y2 - x2 * y1
        end
        invalid('points_mm must define a non-degenerate polygon with positive area.') if area2.abs < 1e-3

        points.map { |x, y| [x / MM_PER_INCH, y / MM_PER_INCH, 0.0] }
      end

      def extrude(group, face, height, center)
        operation_failed('Could not create the extrusion face.') unless face

        # A new face on SketchUp's ground plane can face down regardless of winding.
        check_result(face.reverse!, 'Could not orient the extrusion face.') if face.normal.z.negative?
        check_result(face.pushpull(height), 'Could not extrude the profile.')
        operation_failed('SketchUp did not create a closed solid.') unless group.manifold?

        group.entities.grep(Sketchup::Face).each do |surface|
          facing = surface.normal.dot(surface.bounds.center - center)
          operation_failed('Could not determine the solid face orientation.') if facing.zero?
          check_result(surface.reverse!, 'Could not orient a solid face.') if facing.negative?
        end
      end

      def translate_group(model, group, delta)
        translation = Geom::Transformation.translation(Geom::Vector3d.new(delta))
        unless model.entities.transform_entities(translation, [group])
          operation_failed('Could not move the SketchUp group.')
        end
      end

      def in_operation(model, name)
        return yield if @in_batch_operation

        operation_failed('Could not start a SketchUp undo operation.') unless model.start_operation(name, true)

        begin
          result = yield
          committed = model.commit_operation
          operation_failed('Could not commit the SketchUp operation.') unless committed

          result
        ensure
          abort_operation(model) unless committed
        end
      end

      def abort_operation(model)
        return if model.abort_operation

        warn 'SketchUp MCP could not abort the model operation.'
      rescue StandardError => error
        warn "SketchUp MCP could not abort the model operation: #{error.message}"
      end

      def name_argument(value, name)
        if value.is_a?(String) && value.valid_encoding? && value.length.between?(1, 80) && !value.include?("\0")
          return value
        end

        invalid("#{name} must be a string between 1 and 80 characters without NUL characters.")
      end

      def preview_label_argument(value)
        if value.is_a?(String) && value.valid_encoding? && value.length.between?(1, 120) && !value.include?("\0")
          return value
        end

        invalid('label must be a string between 1 and 120 characters without NUL characters.')
      end

      def integer(value, name, range)
        return value if value.is_a?(Integer) && range.cover?(value)

        invalid("#{name} must be an integer in #{range}.")
      end

      def number(value, name, range)
        if (value.is_a?(Integer) || value.is_a?(Float)) && value.finite? && range.cover?(value)
          return value.to_f
        end

        invalid("#{name} must be a finite number in #{range}.")
      end

      def coordinates_inches(value, name)
        invalid("#{name} must contain three coordinates in mm.") unless value.is_a?(Array) && value.length == 3

        value.map { |coordinate| number(coordinate, name, COORDINATES_MM) / MM_PER_INCH }
      end

      def length_inches(arguments, name)
        number(arguments[name], name, DIMENSIONS_MM) / MM_PER_INCH
      end

      def point_mm(point)
        point.to_a.map { |coordinate| coordinate.to_f * MM_PER_INCH }
      end

      def check_result(result, message)
        operation_failed(message) if result.equal?(false)
      end

      def boolean_argument(value, name)
        return value if [true, false].include?(value)

        invalid("#{name} must be true or false.")
      end

      def validate_local_file(value, field, allowed_extensions, max_bytes)
        unless value.is_a?(String) && value.valid_encoding? && value.length.between?(1, 512) && !value.include?("\0")
          invalid("#{field} must be a valid local file path.")
        end
        invalid("#{field} must be an absolute path.") unless Pathname.new(value).absolute?

        ext = File.extname(value).downcase
        unless allowed_extensions.include?(ext)
          raise CommandError.new('unsupported_format', "Unsupported format #{ext} for #{field}.")
        end
        raise CommandError.new('file_not_found', "File does not exist: #{value}") unless File.file?(value)

        real = File.realpath(value)
        size = File.size(real)
        invalid("#{field} size is out of allowed bounds.") unless size.between?(1, max_bytes)
        real
      rescue Errno::ENOENT, Errno::EACCES
        raise CommandError.new('file_not_found', "File could not be accessed: #{value}")
      end

      def optional_pbr_paths(arguments)
        {
          roughness: arguments['roughness_path'],
          metallic: arguments['metallic_path'],
          normal: arguments['normal_path'],
          ao: arguments['ao_path']
        }.each_with_object({}) do |(slot, raw_path), resolved|
          next if raw_path.nil?

          resolved[slot] = validate_local_file(raw_path, "#{slot}_path", IMAGE_EXTENSIONS, MAX_IMAGE_BYTES)
        end
      end

      def apply_pbr_maps(material, maps)
        return false if maps.empty?

        if defined?(Sketchup::Material::WORKFLOW_PBR_METALLIC_ROUGHNESS) && material.respond_to?(:workflow=)
          material.workflow = Sketchup::Material::WORKFLOW_PBR_METALLIC_ROUGHNESS
        end
        applied = false
        specs = {
          roughness: [:roughness_texture=, :roughness_enabled=],
          metallic: [:metallic_texture=, :metalness_enabled=],
          normal: [:normal_texture=, :normal_enabled=],
          ao: [:ao_texture=, :ao_enabled=]
        }
        specs.each do |slot, (tex_setter, enable_setter)|
          path = maps[slot]
          next unless path && material.respond_to?(tex_setter)

          material.public_send(tex_setter, path)
          if slot == :normal && defined?(Sketchup::Material::NORMAL_STYLE_OPENGL) && material.respond_to?(:normal_style=)
            material.normal_style = Sketchup::Material::NORMAL_STYLE_OPENGL
          end
          material.public_send(enable_setter, true) if material.respond_to?(enable_setter)
          applied = true
        end
        applied
      end

      def load_asset_definition(model, real_path)
        ext = File.extname(real_path).downcase
        definitions = model.definitions
        definition = if ext == '.skp'
                       definitions.load(real_path)
                     elsif definitions.respond_to?(:import)
                       import_definition(definitions, real_path, ext)
                     else
                       raise CommandError.new(
                         'unsupported_format',
                         "SketchUp #{Sketchup.version} does not support importing #{ext} files."
                       )
                     end
        operation_failed("SketchUp could not import #{File.basename(real_path)}.") unless definition
        definition
      end

      def import_definition(definitions, real_path, ext)
        definitions.import(real_path, show_summary: false)
      rescue ArgumentError
        definitions.import(real_path)
      rescue RuntimeError => error
        raise CommandError.new('unsupported_format', "SketchUp could not import #{ext}: #{error.message}")
      end

      def place_imported_group(model, group, origin, target_height_mm, rotation_z_deg)
        bounds = group.bounds
        if bounds.valid?
          min_pt = bounds.min.to_a
          max_pt = bounds.max.to_a
          cx = (min_pt[0].to_f + max_pt[0].to_f) / 2.0
          cy = (min_pt[1].to_f + max_pt[1].to_f) / 2.0
          min_z = min_pt[2].to_f
          translate_group(model, group, [-cx, -cy, -min_z]) if cx.abs > 1e-6 || cy.abs > 1e-6 || min_z.abs > 1e-6

          current_h = max_pt[2].to_f - min_z
          if target_height_mm && current_h > 1e-6
            factor = (target_height_mm / MM_PER_INCH) / current_h
            invalid('Calculated scale factor is outside allowed bounds.') unless IMPORT_SCALE_RANGE.cover?(factor)
            scaling = Geom::Transformation.scaling(Geom::Point3d.new(0, 0, 0), factor, factor, factor)
            unless model.entities.transform_entities(scaling, [group])
              operation_failed('Could not scale the imported asset.')
            end
          end
        end

        unless rotation_z_deg.zero?
          rotation = Geom::Transformation.rotation(
            Geom::Point3d.new(0, 0, 0),
            Geom::Vector3d.new([0, 0, 1]),
            rotation_z_deg * Math::PI / 180.0
          )
          operation_failed('Could not rotate the imported asset.') unless model.entities.transform_entities(rotation, [group])
        end
        translate_group(model, group, origin) if origin.any? { |axis| !axis.zero? }
      end

      def invalid(message)
        raise CommandError.new('invalid_arguments', message)
      end

      def operation_failed(message)
        raise CommandError.new('operation_failed', message)
      end
    end
  end
end
