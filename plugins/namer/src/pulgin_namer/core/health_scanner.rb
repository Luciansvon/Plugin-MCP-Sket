# frozen_string_literal: true

# Model hygiene diagnostics and quick-fix actions (loose geometry, reversed faces, unnamed, outliers, scale).
module PulginNamer
  module Core
    module HealthScanner
      OUTLIER_DISTANCE_INCHES = 50_000.0 / 25.4 # 50 meters (~1968.5 inches)
      MAX_FINDINGS = 120

      module_function

      def count_loose_geometry(entities)
        entities.count { |e| e.is_a?(Sketchup::Edge) || e.is_a?(Sketchup::Face) }
      end

      def editing_group?(model)
        model.respond_to?(:active_path) && model.active_path && !model.active_path.empty?
      end

      def select_loose_geometry(model)
        return { ok: false, error: 'no_active_model', message: 'Buka model SketchUp terlebih dahulu.' } unless model && model.valid?
        if editing_group?(model)
          return {
            ok: false,
            error: 'editing_group',
            message: 'Keluar dari mode edit grup/komponen terlebih dahulu sebelum memilih geometri lepas model.'
          }
        end

        loose = model.entities.select { |e| e.valid? && (e.is_a?(Sketchup::Edge) || e.is_a?(Sketchup::Face)) }
        if loose.empty?
          return { ok: false, error: 'not_found', message: 'Tidak ada garis atau bidang lepas di lapisan utama model.' }
        end

        model.selection.clear
        model.selection.add(loose)
        { ok: true, selected_count: loose.length }
      end

      def group_loose_geometry(model, name = 'Geometri_Lepas', manage_operation: true)
        return { ok: false, error: 'no_active_model', message: 'Buka model SketchUp terlebih dahulu.' } unless model && model.valid?
        if editing_group?(model)
          return {
            ok: false,
            error: 'editing_group',
            message: 'Keluar dari mode edit grup/komponen terlebih dahulu sebelum membungkus geometri lepas model.'
          }
        end

        loose = model.entities.select { |e| e.valid? && (e.is_a?(Sketchup::Edge) || e.is_a?(Sketchup::Face)) }
        if loose.empty?
          return { ok: false, error: 'not_found', message: 'Tidak ada garis atau bidang lepas untuk dibungkus.' }
        end

        clean_name = name.to_s.strip
        clean_name = 'Geometri_Lepas' if clean_name.empty?
        group = nil

        Namer.run_operation(model, 'Sket Namer: Bungkus Geometri Lepas', manage_operation) do
          group = model.entities.add_group(loose)
          group.name = clean_name if group && group.respond_to?(:name=)
        end

        unless group && group.valid?
          return { ok: false, error: 'operation_failed', message: 'Gagal membungkus geometri lepas menjadi grup.' }
        end

        {
          ok: true,
          grouped_count: loose.length,
          id: group.respond_to?(:persistent_id) ? group.persistent_id.to_s : group.entityID.to_s,
          name: clean_name
        }
      end

      def scan(model)
        unless model && model.valid?
          return {
            ok: false,
            error: 'no_active_model',
            message: 'Buka model SketchUp terlebih dahulu.'
          }
        end

        loose_edges = 0
        loose_faces = 0
        model.entities.each do |ent|
          next unless ent.valid?

          if ent.is_a?(Sketchup::Edge)
            loose_edges += 1
          elsif ent.is_a?(Sketchup::Face)
            loose_faces += 1
          end
        end

        reversed_faces = []
        unnamed_objects = []
        far_outliers = []
        non_uniform_scaled = []

        scan_recursive(
          model.entities,
          [],
          Geom::Transformation.new,
          [],
          {},
          reversed_faces,
          unnamed_objects,
          far_outliers,
          non_uniform_scaled
        )

        loose_total = loose_edges + loose_faces
        total_issues = loose_total +
                       reversed_faces.length +
                       unnamed_objects.length +
                       far_outliers.length +
                       non_uniform_scaled.length

        {
          ok: true,
          status: total_issues.zero? ? 'sehat' : 'perlu_rapikan',
          summary: {
            loose_geometry: loose_total,
            loose_edges: loose_edges,
            loose_faces: loose_faces,
            reversed_faces_groups: reversed_faces.length,
            unnamed_objects: unnamed_objects.length,
            far_outliers: far_outliers.length,
            non_uniform_scaled: non_uniform_scaled.length,
            total_issues: total_issues
          },
          loose_geometry: { edges: loose_edges, faces: loose_faces, total: loose_total },
          reversed_faces: reversed_faces.first(MAX_FINDINGS),
          unnamed_objects: unnamed_objects.first(MAX_FINDINGS),
          far_outliers: far_outliers.first(MAX_FINDINGS),
          non_uniform_scaled: non_uniform_scaled.first(MAX_FINDINGS)
        }
      end

      def scan_recursive(
        entities,
        parents,
        parent_tr,
        parent_names,
        visited_defs,
        reversed_faces,
        unnamed_objects,
        far_outliers,
        non_uniform_scaled
      )
        entities.each do |ent|
          next unless ent && ent.valid? && Inspector.container_entity?(ent)

          path_ids = parents + [ent.persistent_id]
          path_str = path_ids.join('.')
          world_tr = ent.respond_to?(:transformation) ? (parent_tr * ent.transformation) : parent_tr
          info = Inspector.inspect_entity(ent, world_tr: world_tr, context_names: parent_names)
          info[:path] = path_str

          if info[:unnamed]
            unnamed_objects << {
              id: info[:id],
              path: path_str,
              name: info[:name],
              context: info[:context],
              kind: 'unnamed',
              issue: 'Belum diberi nama khusus'
            }
          end

          if info[:non_uniform_scale]
            non_uniform_scaled << {
              id: info[:id],
              path: path_str,
              name: info[:name],
              context: info[:context],
              kind: 'scale',
              issue: 'Skala sumbu tidak seragam (disarankan Reset Scale)'
            }
          end

          wb = Inspector.world_bounds(ent, world_tr: world_tr)
          if wb.valid? && !wb.empty?
            dist_in = wb.center.distance(Geom::Point3d.new(0, 0, 0))
            if dist_in > OUTLIER_DISTANCE_INCHES
              dist_m = ((dist_in * Inspector::MM_PER_INCH) / 1000.0).round(1)
              far_outliers << {
                id: info[:id],
                path: path_str,
                name: info[:name],
                context: info[:context],
                kind: 'outlier',
                distance_m: dist_m,
                issue: "Jarak #{dist_m} m dari titik pusat (rawan terpotong kamera)"
              }
            end
          end

          rev_count = count_suspected_reversed_faces(ent)
          if rev_count.positive?
            reversed_faces << {
              id: info[:id],
              path: path_str,
              name: info[:name],
              context: info[:context],
              kind: 'reversed',
              count: rev_count,
              issue: "#{rev_count} indikasi bidang terbalik"
            }
          end

          defn = ent.respond_to?(:definition) ? ent.definition : nil
          next unless defn && !visited_defs[defn.entityID]

          visited_defs[defn.entityID] = true
          scan_recursive(
            defn.entities,
            path_ids,
            world_tr,
            parent_names + [info[:name]],
            visited_defs,
            reversed_faces,
            unnamed_objects,
            far_outliers,
            non_uniform_scaled
          )
          visited_defs.delete(defn.entityID)
        end
      end

      def count_suspected_reversed_faces(entity)
        defn = entity.respond_to?(:definition) ? entity.definition : nil
        return 0 unless defn

        faces = defn.entities.grep(Sketchup::Face)
        return 0 if faces.empty?

        if entity.respond_to?(:manifold?) && entity.manifold? && entity.respond_to?(:volume)
          return faces.length if entity.volume < 0
          return 0
        end

        flagged_face_ids = {}
        face_lookup = {}
        faces.each do |face|
          face_lookup[face.entityID] = true
          if face.respond_to?(:material) && face.respond_to?(:back_material) && face.material.nil? && !face.back_material.nil?
            flagged_face_ids[face.entityID] = true
          end
        end

        edges = defn.entities.grep(Sketchup::Edge)
        edges.each do |edge|
          next unless edge.respond_to?(:faces) && edge.respond_to?(:reversed_in?)

          edge_faces = edge.faces
          next unless edge_faces.length == 2

          f1, f2 = edge_faces
          next unless face_lookup[f1.entityID] && face_lookup[f2.entityID]

          if edge.reversed_in?(f1) == edge.reversed_in?(f2)
            flagged_face_ids[f1.entityID] = true
            flagged_face_ids[f2.entityID] = true
          end
        end

        flagged_face_ids.length
      rescue StandardError
        0
      end
    end
  end
end
