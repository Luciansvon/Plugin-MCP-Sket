# frozen_string_literal: true

require_relative '../../tools/occurrence'

module Bima
  module JoineryStudio
    module Geometry
      module SolidOperator
        ANGULAR_EPSILON = 1e-8 unless const_defined?(:ANGULAR_EPSILON, false)
        LINEAR_EPSILON = 1e-7 unless const_defined?(:LINEAR_EPSILON, false)
        WELD_EPSILON = 0.001 unless const_defined?(:WELD_EPSILON, false) # SketchUp's modeling tolerance, in inches.
        PRECISION_SCALE = 100.0 unless const_defined?(:PRECISION_SCALE, false)
        Prism = Struct.new(:action, :points, :offset, :area_vector, keyword_init: true) unless const_defined?(:Prism, false)

        class << self
          # The caller owns instancing policy and the SketchUp transaction.
          def apply!(occurrence:, operations:)
            unless occurrence.is_a?(Tools::Occurrence) && occurrence.valid?
              raise ArgumentError, 'Jalur bagian sudah tidak berlaku. Pilih ulang dari viewport.'
            end

            path = occurrence.path.to_a
            part = path.last
            if path.any?(&:locked?) || Array(part.model.active_path).include?(part)
              raise ArgumentError, "#{occurrence.label}: buka kunci bagian dan keluar dari edit bagian sebelum Apply."
            end

            unless operations.is_a?(Array) && operations.all? { |item| item.is_a?(Hash) && %i[host guest].include?(item[:target]) } &&
                   operations.map { |item| item[:target] }.uniq.length <= 1
              raise ArgumentError, 'Operasi harus ditujukan pada satu bagian sambungan.'
            end
            return part if operations.empty?

            inverse = occurrence.transformation.inverse
            prisms = operations.map { |operation| build_prism(operation, inverse) }
            validate_solid!(part)
            prisms.each { |prism| apply_prism!(part, prism) }
            part
          rescue ArgumentError
            raise
          rescue RuntimeError, TypeError => error
            raise ArgumentError, "SketchUp gagal mengerjakan geometri #{occurrence.label}: #{error.message}"
          end

          private

          def build_prism(operation, inverse)
            action = operation[:action]
            profile = operation[:profile]
            unless %i[cut add].include?(action) && profile.is_a?(Array) && profile.length >= 3
              raise ArgumentError, 'Operasi memerlukan profil tertutup untuk menambah atau memotong kayu.'
            end

            points = profile.map { |point| Geom::Point3d.new(*coordinates(point)).transform(inverse) }
            offset = Geom::Vector3d.new(*coordinates(operation[:extrusion])).transform(inverse)
            area_vector = polygon_area_vector(points)
            normal = area_vector.normalize
            unless area_vector.length.to_f > LINEAR_EPSILON**2 &&
                   points.all? { |point| points.first.vector_to(point).dot(normal).abs <= LINEAR_EPSILON } &&
                   offset.dot(normal).abs > LINEAR_EPSILON
              raise ArgumentError, 'Profil sambungan harus datar, berluas positif, dan memiliki kedalaman potong.'
            end
            Prism.new(action: action, points: points, offset: offset, area_vector: area_vector)
          end

          def coordinates(value)
            numbers = value.map { |item| Float(item, exception: false) } if value.is_a?(Array) && value.length == 3
            return numbers if numbers&.all? { |item| item&.finite? }

            raise ArgumentError, 'Titik dan arah sambungan harus memiliki tiga koordinat inci yang valid.'
          end

          def polygon_area_vector(points)
            origin = points.first
            doubled = points.drop(1).each_cons(2).reduce(Geom::Vector3d.new(0, 0, 0)) do |area, (first, second)|
              area + origin.vector_to(first).cross(origin.vector_to(second))
            end
            Geom::Vector3d.new(doubled.x * 0.5, doubled.y * 0.5, doubled.z * 0.5)
          end

          def apply_prism!(part, prism)
            workspace = part.model.entities.add_group
            result = stage_at_model_size(workspace.entities, part.definition, prism)
            if result
              replace_changed_faces(part, result)
            else
              apply_scaled_prism!(workspace.entities, part, prism)
            end
            validate_solid!(part, volume: false)
          ensure
            workspace.erase! if workspace&.valid?
          end

          def stage_at_model_size(workspace, definition, prism)
            normal = prism.area_vector.normalize
            short_profile = prism.points.each_index.any? do |index|
              prism.points[index].distance(prism.points[index - 1]).to_f <= WELD_EPSILON
            end
            short_stock = definition.entities.grep(Sketchup::Edge).any? { |edge| edge.length.to_f <= WELD_EPSILON }
            return if short_profile || short_stock || prism.offset.dot(normal).abs <= WELD_EPSILON

            stage_prism(workspace, definition, prism).first
          rescue ArgumentError
            raise if prism.points.length == 4 && prism.offset.normalize.cross(normal).length.to_f <= ANGULAR_EPSILON

            workspace.clear!
            nil
          end

          def stage_prism(workspace, definition, prism, stock_transform = Geom::Transformation.new)
            source = copy_solid(workspace, definition, stock_transform)
            initial = validate_solid!(source)
            if pushpull_candidate?(source, prism)
              result = try_pushpull(workspace, source, prism, initial)
            end
            result ||= combine(workspace, source, prism)
            final = validate_solid!(result)
            validate_change!(prism, initial, final)
            [result, initial, final]
          end

          def apply_scaled_prism!(workspace, part, prism)
            factor = PRECISION_SCALE
            scaling = Geom::Transformation.scaling(part.definition.bounds.center, factor, factor, factor)
            restore = scaling.inverse
            points = prism.points.map { |point| point.transform(scaling) }
            scaled_prism = Prism.new(action: prism.action, points: points, offset: prism.offset.transform(scaling),
                                     area_vector: polygon_area_vector(points))
            result, before, after = stage_prism(workspace, part.definition, scaled_prism, scaling)

            # Weld only while the geometry is enlarged, then restore the vertices without exploding them again.
            entities = part.definition.entities
            transform_stock!(entities, scaling)
            replace_changed_faces(part, result)
            expected_faces = indexed_faces(entities, restore).keys.sort
            transform_stock!(entities, restore)
            part.definition.invalidate_bounds

            expected_volume = after / factor**3
            changed_volume = (after - before).abs / factor**3
            tolerance = [volume_tolerance(changed_volume), expected_volume * 1e-12].max
            unless indexed_faces(entities).keys.sort == expected_faces &&
                   volume_matches?(part.definition, workspace, expected_volume, tolerance: tolerance)
              raise ArgumentError, 'Ukuran geometri berubah saat dikembalikan ke ukuran part.'
            end
          rescue ArgumentError => error
            raise ArgumentError, "Gagal membentuk profil dengan skala sementara 100×: #{error.message}"
          end

          def transform_stock!(entities, transformation)
            return if entities.transform_entities(transformation, entities.to_a)

            raise ArgumentError, 'SketchUp tidak dapat menskalakan geometri part.'
          end

          def copy_solid(entities, definition, transform = Geom::Transformation.new)
            group = entities.add_group
            group.entities.add_instance(definition, transform).explode
            group
          end

          def pushpull_candidate?(source, prism)
            return false unless prism.points.length == 4

            source.definition.entities.grep(Sketchup::Face).any? do |face|
              normal = face.normal
              unit_offset = prism.offset.normalize
              direction = unit_offset.dot(normal)
              direction_ok = prism.action == :cut ? direction.negative? : direction.positive?
              direction_ok && unit_offset.cross(normal).length.to_f <= ANGULAR_EPSILON &&
                face.loops.length == 1 && face.vertices.length == 4 && prism.points.all? do |point|
                  face.classify_point(point) == Sketchup::Face::PointInside
                end
            end
          end

          def try_pushpull(entities, source, prism, initial)
            candidate = copy_solid(entities, source.definition)
            face = candidate.entities.add_face(prism.points)
            if face && (face.area - prism.area_vector.length.to_f).abs <= LINEAR_EPSILON
              face.pushpull(prism.offset.dot(face.normal))
              final = validate_solid!(candidate)
              changed = (final - initial).abs
              expected = prism.area_vector.dot(prism.offset).abs
              if (changed - expected).abs <= volume_tolerance(expected)
                validate_change!(prism, initial, final)
                return candidate
              end
            end
            candidate.erase!
            nil
          rescue ArgumentError, RuntimeError
            candidate.erase! if candidate&.valid?
            nil
          end

          def combine(entities, source, prism)
            tool = build_tool(entities, prism)
            validate_solid!(tool)
            # SketchUp subtract consumes the receiver as the cutter and keeps the argument's remainder.
            result = prism.action == :cut ? tool.subtract(source) : source.union(tool)
            raise ArgumentError, 'Profil tidak dapat digabungkan dengan solid menggunakan Solid Tools SketchUp.' unless result&.valid?

            result
          end

          def build_tool(entities, prism)
            tool = entities.add_group
            bottom = prism.points
            bottom = bottom.reverse if prism.area_vector.dot(prism.offset).negative?
            top = bottom.map { |point| point + prism.offset }
            add_oriented_face(tool.entities, bottom.reverse, prism.offset.reverse)
            add_oriented_face(tool.entities, top, prism.offset)
            bottom.each_index do |index|
              following = (index + 1) % bottom.length
              outward = bottom[index].vector_to(bottom[following]).cross(prism.offset)
              add_oriented_face(tool.entities, [bottom[index], bottom[following], top[following], top[index]], outward)
            end
            tool
          end

          def add_oriented_face(entities, points, outward)
            face = entities.add_face(points)
            raise ArgumentError, 'SketchUp gagal membuat bidang profil. Periksa ukuran sisi terkecil.' unless face

            face.reverse! if face.normal.dot(outward).negative?
          end

          def validate_solid!(group, volume: true)
            definition = group.definition
            faces = definition.entities.grep(Sketchup::Face)
            edges = definition.entities.grep(Sketchup::Edge)
            manifold = definition.respond_to?(:manifold?) ? definition.manifold? : group.manifold?
            if !manifold || faces.empty? || definition.entities.length != faces.length + edges.length ||
               connected_face_count(faces.first) != faces.length
              raise ArgumentError, 'Bagian harus tetap berupa satu solid tertutup berisi bidang dan tepi.'
            end
            return true unless volume

            size = group.volume.to_f.abs
            raise ArgumentError, 'SketchUp tidak dapat mengukur volume solid.' unless size.finite? && size.positive?

            size
          end

          def connected_face_count(face)
            pending = [face]
            visited = { face => true }
            until pending.empty?
              pending.pop.edges.each do |edge|
                edge.faces.each do |neighbor|
                  next if visited[neighbor]

                  visited[neighbor] = true
                  pending << neighbor
                end
              end
            end
            visited.size
          end

          def validate_change!(prism, initial, final)
            change = prism.action == :cut ? initial - final : final - initial
            maximum = prism.area_vector.dot(prism.offset).abs
            tolerance = volume_tolerance(maximum)
            return if change > tolerance && change <= maximum + tolerance

            raise ArgumentError, 'Profil tidak mengubah volume kayu sesuai arah atau ukuran potong yang diminta.'
          end

          def volume_tolerance(size)
            [size * 1e-5, LINEAR_EPSILON**2].max
          end

          def replace_changed_faces(part, result)
            entities = part.definition.entities
            replacement = result.definition.entities
            transform = result.transformation
            expected_volume = result.volume.to_f.abs
            final_faces = indexed_faces(replacement, transform)
            final_edges = indexed_edges(replacement, transform)
            original_faces = indexed_faces(entities)
            original_edges = indexed_edges(entities)

            entities.erase_entities((original_faces.keys - final_faces.keys).map { |key| original_faces.fetch(key) })
            removed_edges = (original_edges.keys - final_edges.keys).map { |key| original_edges.fetch(key) }
            entities.erase_entities(removed_edges.select(&:valid?))

            # Transfer just the changed faces so untouched faces keep their materials, attributes and identity.
            preserved = (original_faces.keys & final_faces.keys).map { |key| final_faces.fetch(key) }
            replacement.erase_entities(preserved)
            replacement.erase_entities(replacement.grep(Sketchup::Edge).select { |edge| edge.faces.empty? })
            entities.add_instance(result.definition, transform).explode
            part.definition.invalidate_bounds

            actual_keys = indexed_faces(entities).keys
            expected_only = final_faces.keys - actual_keys
            actual_only = actual_keys - final_faces.keys
            return if expected_only.empty? && actual_only.empty?

            # Explode can subdivide a seam and move the new vertex within SketchUp's weld tolerance.
            if equivalent_boundaries?(expected_only, actual_only) &&
               volume_matches?(part.definition, result.parent.entities, expected_volume)
              return
            end

            raise ArgumentError, 'Geometri hasil tidak cocok dengan solid terukur di SketchUp.'
          end

          def equivalent_boundaries?(expected, actual)
            return false unless expected.length == actual.length

            expected.all? do |edges|
              match = actual.index do |other_edges|
                edges.all? { |edge| covered_edge?(edge, other_edges) } && other_edges.all? { |edge| covered_edge?(edge, edges) }
              end
              match && actual.delete_at(match)
            end
          end

          def covered_edge?(edge, candidates)
            math = Math3D::Vector3
            start, finish = edge
            direction = math.subtract(finish, start)
            length = math.length(direction)
            return false if length.zero?

            axis = math.scale(direction, 1.0 / length)
            # Face signatures are stored on the LINEAR_EPSILON coordinate grid.
            tolerance = WELD_EPSILON / LINEAR_EPSILON
            intervals = candidates.filter_map do |endpoints|
              positions = endpoints.map { |point| math.subtract(point, start) }
              next unless positions.all? { |point| math.length(math.cross(point, axis)) <= tolerance }

              positions.map { |point| math.dot(point, axis) }.minmax
            end

            covered = 0.0
            intervals.sort.each do |low, high|
              break if low > covered + tolerance

              covered = [covered, high].max
              return true if covered >= length - tolerance
            end
            false
          end

          def volume_matches?(definition, workspace, expected, tolerance: volume_tolerance(expected))
            reference = workspace.add_instance(definition, Geom::Transformation.new)
            (reference.volume.to_f.abs - expected).abs <= tolerance
          ensure
            reference.erase! if reference&.valid?
          end

          def indexed_faces(entities, transform = nil)
            entities.grep(Sketchup::Face).to_h do |face|
              [face.edges.map { |edge| edge_key(edge, transform) }.sort, face]
            end
          end

          def indexed_edges(entities, transform = nil)
            entities.grep(Sketchup::Edge).to_h { |edge| [edge_key(edge, transform), edge] }
          end

          def edge_key(edge, transform)
            edge.vertices.map do |vertex|
              point = vertex.position
              point = point.transform(transform) if transform
              point.to_a.map { |coordinate| (coordinate.to_f / LINEAR_EPSILON).round }
            end.sort
          end
        end
      end
    end
  end
end
