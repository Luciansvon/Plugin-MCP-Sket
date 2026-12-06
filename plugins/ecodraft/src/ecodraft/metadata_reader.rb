
# frozen_string_literal: true

require 'json'

module BimaPlugin_ecodraft
  module MetadataReader
    module_function

    def attributes(entity, dictionary, *keys)
      definition = entity.definition if entity.respond_to?(:definition)
      keys.to_h do |key|
        value = entity.get_attribute(dictionary, key)
        value = definition.get_attribute(dictionary, key) if value.nil? && definition&.respond_to?(:get_attribute)
        [key, value]
      end
    end

    def read(entity, id, dimensions)
      namer = attributes(entity, 'pulgin_namer', 'vis_state', 'category')
      bom = attributes(entity, 'bima_bom', 'role', 'material', 'grain', 'edge_left', 'edge_right', 'edge_top', 'edge_bottom')
      cad = attributes(entity, 'EcoCAD_Meta', 'dominant_material', 'raw_stock_bounds_mm')
      joinery = attributes(entity, 'JoineryStudio_Meta', 'joints_summary', 'net_shoulder_length_mm', 'gross_length_mm')
      label = entity.name.to_s.strip
      label = entity.definition.name.to_s.strip if label.empty? && entity.respond_to?(:definition)
      {
        'id' => id,
        'label' => label.empty? ? "Bagian #{id}" : safe_string(label),
        'material' => safe_string(bom['material'] || cad['dominant_material'] || entity.material&.name),
        'grain' => safe_string(bom['grain']),
        'edging' => %w[left right top bottom].filter_map do |side|
          value = bom["edge_#{side}"]
          "#{side} #{safe_string(value)}" unless value.nil? || value.to_s.empty?
        end,
        'joints' => object(joinery['joints_summary']).keys.first(100).map { |key| safe_string(key) },
        'role' => safe_string(bom['role'] || namer['category']),
        'dimensions' => dimensions,
        'count' => 1,
        'raw_stock_bounds' => parsed(cad['raw_stock_bounds_mm']),
        'visibility' => safe_string(namer['vis_state'])
      }
    end

    def bom_rows(model, scope)
      return [] unless defined?(::BimaFurnitureBom::EcosystemBridge)

      report = ::BimaFurnitureBom::EcosystemBridge.scan_bom(model, { 'scope' => scope })
      Array(report['parts'])
    rescue ArgumentError, KeyError, TypeError, JSON::ParserError
      []
    end

    def joint_rows(model, transformations)
      return [] unless defined?(::Bima::JoineryStudio::StorageManager)

      ::Bima::JoineryStudio::StorageManager.list(model).flat_map do |record|
        uuid = record['joint_uuid']
        participants = record['participants'] || {}
        participants.flat_map do |role, part|
          path = Array(part['path_persistent_ids']).join('.')
          transform = transformations[path]
          next [] unless transform

          operations = Array(record['operations']).select { |item| item['target'] == role }
          operations.filter_map.with_index do |operation, index|
            polygon = Array(operation['profile'])
            next if polygon.size < 3 || !polygon.all? { |point| point.is_a?(Array) && point.size == 3 && point.all? { |n| n.is_a?(Numeric) && n.finite? } }

            center = 3.times.map { |axis| polygon.sum { |point| point[axis].to_f } / polygon.size }
            world_center = Extractor.world_point(Geom::Point3d.new(center), transform)
            vectors = polygon.map do |point|
              world = Extractor.world_point(Geom::Point3d.new(point), transform)
              Math.sqrt(world.zip(world_center).sum { |left, right| (left - right)**2 })
            end
            average = vectors.sum / vectors.size
            circular = polygon.size >= 8 && average.positive? && vectors.all? { |radius| (radius - average).abs <= average * 0.025 }
            {
              'id' => "#{safe_string(uuid)}:#{index}", 'part' => path, 'origin' => world_center,
              'label' => safe_string(record['joint_type']), 'diameter' => circular ? 2.0 * average : 0.0
            }
          end
        end
      end
    rescue ArgumentError, KeyError, TypeError
      []
    end

    def parsed(value)
      value.is_a?(String) && value.bytesize < 32_768 ? JSON.parse(value) : nil
    rescue JSON::ParserError
      nil
    end

    def object(value)
      result = parsed(value)
      result.is_a?(Hash) ? result : {}
    end

    def safe_string(value)
      value.to_s.encode(Encoding::UTF_8, invalid: :replace, undef: :replace).slice(0, 240)
    end
  end
end
