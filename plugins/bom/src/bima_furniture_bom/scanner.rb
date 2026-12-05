# frozen_string_literal: true

module BimaFurnitureBom
  class Scanner
    DICTIONARY = 'bima_bom'
    SIDES = %w[left right top bottom].freeze
    INCH_TO_MM = 25.4
    PANEL_MAX_THICKNESS = 50.0
    COORDINATE_TOLERANCE = 1e-6
    HARDWARE_PATTERN = {
      'hinge' => /(?:^|[^[:alnum:]])(?:engsel|hinge)[0-9]*(?:$|[^[:alnum:]])/i,
      'handle' => /(?:^|[^[:alnum:]])(?:handle|tarikan)[0-9]*(?:$|[^[:alnum:]])/i,
      'drawer_slide' => /(?:^|[^[:alnum:]])(?:rel[_\s-]?laci|rel|slide|runner)[0-9]*(?:$|[^[:alnum:]])/i
    }.freeze
    FASTENER_PATTERN = /(?:^|[^[:alnum:]])(?:hardware|baut|bolt|bolts|sekrup|skrup|screw|screws|mur|nut|washer|pin|dowel|pasak|paku|nail|cam[_\s-]?lock|minifix|jcbc|ba[0-9]{4,}[a-z0-9]*)(?:$|[^[:alnum:]])/i
    DOOR_PATTERN = /(?:^|[^[:alnum:]])(?:pintu|door)[0-9]*(?:$|[^[:alnum:]])/i
    DRAWER_PATTERN = /(?:^|[^[:alnum:]])(?:laci|drawer)[0-9]*(?:$|[^[:alnum:]])/i
    HPL_PATTERN = /(?:^|[^[:alnum:]])hpl(?:$|[^[:alnum:]])/i

    def self.scan(model, scope: 'selection')
      new(model).scan(scope)
    end

    def initialize(model)
      @model = model
      @parts = []
      @hardware = Hash.new(0)
      @drawer_count = 0
      @warnings = []
    end

    def scan(scope)
      raise ArgumentError, 'Pilih sumber Pilihan atau Model.' unless %w[selection model].include?(scope)

      active_path = Array(@model.active_path)
      if scope == 'model' && !active_path.empty?
        raise ArgumentError, 'Tutup mode edit grup atau komponen sebelum memindai seluruh model.'
      end
      root_path = scope == 'selection' ? active_path : []
      roots = scope == 'selection' ? @model.selection : @model.entities
      roots.each do |entity|
        next unless instance?(entity)

        # Direct children in the open edit context already expose world transforms.
        visit(entity, root_path, nil, inherited_material(root_path))
      end
      name = @model.title.to_s.strip
      { 'model' => name.empty? ? 'Model tanpa nama' : name, 'scope' => scope,
        'parts' => @parts, 'hardware' => @hardware, 'drawers' => @drawer_count, 'warnings' => @warnings }
    end

    private

    def instance?(entity)
      entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance)
    end

    def visit(entity, parent_path, parent_transform, inherited, inside_drawer: false)
      return unless entity.valid? && !entity.hidden? && tag_visible?(entity.layer)

      definition = entity.definition
      path = parent_path + [entity]
      id = path.map(&:persistent_id).join('.')
      tag = entity.layer&.name.to_s
      name = entity.name.to_s.strip
      name = definition.name.to_s.strip if name.empty?
      name = "Panel #{id}" if name.empty?
      role = metadata(entity, 'role').to_s
      return if role == 'ignore'

      hints = "#{name} #{tag}"
      joinery = ::Bima::JoineryStudio::CutlistBridge.describe(part: entity) if defined?(::Bima::JoineryStudio::CutlistBridge)
      infer_hardware = role.empty? && !joinery
      hardware = HARDWARE_PATTERN.keys.find { |key| key == role }
      hardware ||= HARDWARE_PATTERN.find { |_, pattern| pattern.match?(hints) }&.first if infer_hardware
      if hardware
        @hardware[hardware] += 1
        return
      end
      return if infer_hardware && FASTENER_PATTERN.match?(hints)

      is_drawer = role == 'drawer' || (role.empty? && DRAWER_PATTERN.match?(hints))
      @drawer_count += 1 if is_drawer && !inside_drawer

      local_transform = entity.transformation
      transform = parent_transform ? parent_transform * local_transform : local_transform
      material = material_name(entity.material)
      material = inherited if material.empty?
      children = []
      faces = []
      definition.entities.each do |child|
        children << child if instance?(child)
        faces << child if child.is_a?(Sketchup::Face)
      end
      if faces.any?
        bounds = children.empty? ? definition.bounds : bounds_for_faces(faces)
        add_panel(entity, id, name, tag, role, material, bounds, faces, transform, is_drawer: is_drawer, joinery: joinery)
      end
      children.each { |child| visit(child, path, transform, material, inside_drawer: inside_drawer || is_drawer) }
    end

    def add_panel(entity, id, name, tag, role, material, bounds, faces, transform, is_drawer: false, joinery: nil)
      return unless bounds.valid?

      vectors = transform.to_a.each_slice(4).first(3).map { |axis| axis.first(3) }
      scales = vectors.map { |axis| Math.sqrt(axis.sum { |value| value * value }) }
      local_sizes = [bounds.width, bounds.height, bounds.depth]
      sizes = local_sizes.zip(scales).map { |length, scale| (length.to_f * scale * INCH_TO_MM).round(3) }
      if sizes.any? { |size| !size.finite? || size <= 0 }
        @warnings << "#{name}: volume atau skala panel nol."
        return
      end

      thin_axis = sizes.each_index.min_by { |axis| sizes[axis] }
      x_axis, y_axis = [0, 1, 2] - [thin_axis]
      x, y, thickness = sizes.values_at(x_axis, y_axis, thin_axis)
      explicit = joinery || %w[panel door drawer].include?(role)
      is_flat_panel = thickness <= PANEL_MAX_THICKNESS && [x, y].min >= thickness * 3
      is_rail_bar = thickness <= PANEL_MAX_THICKNESS &&
                    [x, y].min >= 18.0 &&
                    [x, y].max >= 120.0 &&
                    [x, y].max >= thickness * 4
      return unless explicit || is_flat_panel || is_rail_bar

      if skewed?(vectors, scales)
        @warnings << "#{name}: sumbu panel berubah miring karena kombinasi rotasi dan skala."
        return
      end

      surfaces = outer_materials(faces, bounds, thin_axis, material)
      core = metadata(entity, 'material').to_s.strip
      if core.empty?
        core = ([material] + surfaces).find { |paint| !paint.empty? && !HPL_PATTERN.match?(paint) }.to_s
      end
      core = ([material] + surfaces).find { |paint| !paint.empty? }.to_s if core.empty?
      core = 'Material belum ditentukan' if core.empty?
      grain = metadata(entity, 'grain').to_s
      hpl_front, hpl_back = surfaces.map { |paint| HPL_PATTERN.match?(paint) ? paint : '' }
      part = {
        'id' => id, 'name' => name, 'tag' => tag, 'x' => x, 'y' => y, 'thickness' => thickness,
        'material' => core, 'grain' => %w[x y].include?(grain) ? grain : 'none',
        'edges' => SIDES.map { |side| stored_edge(entity, side) },
        'faces' => [metadata(entity, 'hpl_front') || hpl_front, metadata(entity, 'hpl_back') || hpl_back].map(&:to_s),
        'door' => role == 'door' || (role.empty? && DOOR_PATTERN.match?("#{name} #{tag}")),
        'drawer' => is_drawer,
        'note' => metadata(entity, 'machining').to_s
      }
      part['joinery'] = joinery if joinery
      @parts << part
    end

    def skewed?(vectors, scales)
      [[0, 1], [0, 2], [1, 2]].any? do |i, j|
        dot = vectors[i].zip(vectors[j]).sum { |first, second| first * second }
        dot.abs > scales[i] * scales[j] * COORDINATE_TOLERANCE
      end
    end

    def bounds_for_faces(faces)
      box = Geom::BoundingBox.new
      faces.each do |face|
        box.add(face.bounds.min, face.bounds.max)
      end
      box
    end

    def outer_materials(faces, bounds, axis, inherited)
      ends = [bounds.max.to_a.fetch(axis), bounds.min.to_a.fetch(axis)]
      ends.each_with_index.map do |plane, side|
        outer = faces.filter_map do |face|
          normal = face.normal.to_a.fetch(axis)
          next if normal.abs < 0.999

          low = face.bounds.min.to_a.fetch(axis)
          high = face.bounds.max.to_a.fetch(axis)
          next if (low - plane).abs > COORDINATE_TOLERANCE || (high - plane).abs > COORDINATE_TOLERANCE

          front = side.zero? ? normal.positive? : normal.negative?
          paint = material_name(front ? face.material : face.back_material)
          [face.area, paint.empty? ? inherited : paint]
        end
        outer.max_by(&:first)&.last.to_s
      end
    end

    def metadata(entity, key)
      own = entity.get_attribute(DICTIONARY, key)
      return own unless own.nil? && entity.definition.respond_to?(:get_attribute)

      entity.definition.get_attribute(DICTIONARY, key)
    end

    def stored_edge(entity, side)
      number = Float(metadata(entity, "edge_#{side}"), exception: false)
      number && (0..25).cover?(number) ? number : 0.0
    end

    def inherited_material(path)
      path.reverse_each do |entity|
        name = material_name(entity.material)
        return name unless name.empty?
      end
      ''
    end

    def material_name(material)
      material ? material.display_name.to_s.strip : ''
    end

    def tag_visible?(tag)
      while tag
        return false unless tag.visible?

        tag = tag.respond_to?(:folder) ? tag.folder : nil
      end
      true
    end
  end
end
