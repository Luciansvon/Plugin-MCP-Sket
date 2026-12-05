# frozen_string_literal: true

require 'tempfile'
require_relative 'outline_union'
require_relative '../core/registry/storage_manager'
require_relative '../core/registry/sync_checker'
require_relative '../core/math/vector3'

module Bima
  module JoineryStudio
    module Dxf25dExporter
      module_function

      def parts(model, record_id: nil)
        selected = record_id ? StorageManager.read(model, record_id) : nil
        records = StorageManager.list(model)
        requested = selected ? selected.fetch('participants').values.map { |part| JointRecord.path_id(part) } : nil
        grouped = {}
        records.each do |record|
          next if requested && !record.fetch('participants', {}).values.any? { |part| requested.include?(JointRecord.path_id(part)) }

          unless SyncChecker.status(model: model, record: record) == 'synced'
            raise ArgumentError, 'Sinkronkan sambungan yang akan diekspor ke DXF.'
          end
          SyncChecker.pair(model, record).each do |role, occurrence|
            next if requested && !requested.include?(occurrence.id)

            entry = grouped[occurrence.id] ||= { occurrence: occurrence, cuts: [] }
            record.fetch('operations').each do |operation|
              next unless operation.fetch('target') == role.to_s && operation.fetch('action') == 'cut'

              entry[:cuts] << operation.merge('joint_type' => record.fetch('joint_type'))
            end
          end
        end
        raise ArgumentError, 'Buat sambungan dulu sebelum mengekspor DXF.' if grouped.empty?

        grouped.values.flat_map { |entry| projections(entry.fetch(:occurrence), entry.fetch(:cuts)) }
      end

      def projections(occurrence, cuts)
        matrix = occurrence.transformation.to_a
        mm_scales = 3.times.map { |index| Math3D::Vector3.length(matrix[index * 4, 3]) * MM_PER_INCH }
        setups = cuts.group_by { |operation| setup(operation.fetch('extrusion')) }
        if setups.empty?
          axis = occurrence.box.half_sizes.each_with_index.min.last
          setups[[axis, 1]] = []
        end
        setups.map do |(axis, side), operations|
          project_part(occurrence, operations, mm_scales, axis, side)
        end
      end

      def setup(vector)
        axis = (0...3).max_by { |index| vector[index].abs }
        peak = vector[axis].abs
        if peak <= 1e-8 || (0...3).any? { |index| index != axis && vector[index].abs > peak * 1e-6 }
          raise ArgumentError, 'DXF 2.5D memerlukan potongan yang tegak lurus pada sisi part.'
        end
        [axis, vector[axis].negative? ? 1 : -1]
      end

      def project_part(occurrence, operations, mm_scales, axis, side)
        u = (axis + 1) % 3
        v = (axis + 2) % 3
        project = ->(point) { [point[u] * mm_scales[u] * side, point[v] * mm_scales[v]] }
        faces = occurrence.entity.definition.entities.grep(Sketchup::Face)
        polygons = faces.filter_map do |face|
          ring = face.outer_loop.vertices.map { |vertex| project.call(vertex.position.to_a) }
          ring if OutlineUnion.area(ring).abs > OutlineUnion::EPSILON
        end
        outlines = OutlineUnion.loops(polygons)
        raise ArgumentError, "Kontur luar #{occurrence.label} tidak terbaca." if outlines.empty?

        minimum, maximum = occurrence.stock_bounds
        thick = (maximum[axis] - minimum[axis]) * mm_scales[axis]
        outline_layer = "CUT_OUTSIDE_Z#{number(thick)}"
        profile = outlines.map { |outline| { layer: outline_layer, points: outline } }
        operations.each do |operation|
          points = operation.fetch('profile').map { |point| project.call(point) }
          depth = operation.fetch('extrusion')[axis].abs * mm_scales[axis]
          profile << cut_entity(operation.fetch('joint_type'), points, depth)
        end
        { label: occurrence.label, entities: profile }
      end

      def cut_entity(type, points, depth)
        if points.size >= 12 && %w[dowel_domino cam_lock mortise_tenon].include?(type)
          center = points.transpose.map { |coordinates| coordinates.sum.to_f / coordinates.length }
          radii = points.map { |point| OutlineUnion.distance(point, center) }
          radius = radii.sum / points.length
          if radii.max - radii.min <= 1e-5
            return { layer: "DRILL_D#{number(radius * 2)}_Z#{number(depth)}", center: center, radius: radius }
          end
        end
        label = type == 'dado_rabbet' ? 'POCKET_DADO' : 'POCKET_MORTISE'
        { layer: "#{label}_Z#{number(depth)}", points: points }
      end

      def export(parts:, path:)
        raise ArgumentError, 'Nama ekspor harus berakhiran .dxf.' unless File.extname(path).downcase == '.dxf'

        Tempfile.create(['joinery-', '.dxf'], File.dirname(path)) do |file|
          file.binmode
          file.write(document(parts))
          file.flush
          file.close
          File.rename(file.path, path)
        end
      end

      def document(parts)
        lines = [0, 'SECTION', 2, 'HEADER', 9, '$ACADVER', 1, 'AC1015', 9, '$INSUNITS', 70, 4, 0, 'ENDSEC']
        layers = parts.flat_map { |part| part.fetch(:entities).map { |entity| entity.fetch(:layer) } }.uniq
        handles = (16..).each
        lines.concat([0, 'SECTION', 2, 'TABLES',
                      0, 'TABLE', 2, 'LTYPE', 5, '1', 330, '0', 100, 'AcDbSymbolTable', 70, 1,
                      0, 'LTYPE', 5, '2', 330, '1', 100, 'AcDbSymbolTableRecord', 100, 'AcDbLinetypeTableRecord',
                      2, 'CONTINUOUS', 70, 0, 3, 'Solid line', 72, 65, 73, 0, 40, 0, 0, 'ENDTAB',
                      0, 'TABLE', 2, 'LAYER', 5, '3', 330, '0', 100, 'AcDbSymbolTable', 70, layers.length + 1])
        (['0'] + layers).each do |layer|
          lines.concat([0, 'LAYER', 5, handles.next.to_s(16).upcase, 330, '3',
                        100, 'AcDbSymbolTableRecord', 100, 'AcDbLayerTableRecord',
                        2, layer, 70, 0, 62, 7, 6, 'CONTINUOUS'])
        end
        lines.concat([0, 'ENDTAB', 0, 'ENDSEC', 0, 'SECTION', 2, 'ENTITIES'])
        x = 0.0
        parts.each do |part|
          entities = part.fetch(:entities)
          outside = entities.select { |entity| entity.fetch(:layer).start_with?('CUT_OUTSIDE_') }
          points = outside.flat_map { |entity| entity.fetch(:points) }
          min_x, max_x = points.map(&:first).minmax
          min_y = points.map(&:last).min
          lines.concat([999, part.fetch(:label).encode('ASCII', invalid: :replace, undef: :replace).gsub(/[\r\n]/, ' ')])
          entities.each { |entity| add_entity(lines, entity, [x - min_x, -min_y], handles.next.to_s(16).upcase) }
          x += max_x - min_x + 20.0
        end
        lines.concat([0, 'ENDSEC', 0, 'EOF']).join("\r\n") + "\r\n"
      end

      def add_entity(lines, entity, offset, handle)
        layer = entity.fetch(:layer)
        if entity[:center]
          center = entity.fetch(:center)
          lines.concat([0, 'CIRCLE', 5, handle, 100, 'AcDbEntity', 8, layer, 100, 'AcDbCircle',
                        10, number(center[0] + offset[0]), 20, number(center[1] + offset[1]),
                        30, 0, 40, number(entity.fetch(:radius))])
        else
          points = entity.fetch(:points)
          lines.concat([0, 'LWPOLYLINE', 5, handle, 100, 'AcDbEntity', 8, layer, 100, 'AcDbPolyline', 90, points.length, 70, 1])
          points.each { |point| lines.concat([10, number(point[0] + offset[0]), 20, number(point[1] + offset[1])]) }
        end
      end

      def number(value)
        format('%.6f', value.to_f).sub(/0+\z/, '').sub(/\.\z/, '')
      end
    end
  end
end
