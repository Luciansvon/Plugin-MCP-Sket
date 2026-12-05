# frozen_string_literal: true

require_relative '../config/constants'

module Bima
  module CadOps
    module SemanticSelector
      EDGE_PREDICATES = %w[
        hard_edges
        top_perimeter
        bottom_perimeter
        vertical_outer
        long_edges
        convex_edges
        concave_edges
        boundary_open_edges
        all_edges
      ].freeze unless const_defined?(:EDGE_PREDICATES, false)

      FACE_PREDICATES = %w[
        largest_face
        axis_aligned_face
        material_match
        coplanar_group
      ].freeze unless const_defined?(:FACE_PREDICATES, false)

      AXIS_VECTORS = {
        '+X' => [1.0, 0.0, 0.0],
        '-X' => [-1.0, 0.0, 0.0],
        '+Y' => [0.0, 1.0, 0.0],
        '-Y' => [0.0, -1.0, 0.0],
        '+Z' => [0.0, 0.0, 1.0],
        '-Z' => [0.0, 0.0, -1.0]
      }.freeze unless const_defined?(:AXIS_VECTORS, false)

      module_function

      def query(definition, predicate:, options: {})
        raise ArgumentError, 'Definisi objek tidak valid.' unless definition && definition.respond_to?(:entities)

        pred = predicate.to_s.strip
        opts = normalize_options(options)

        if EDGE_PREDICATES.include?(pred)
          matched = select_edges(definition, pred, opts)
          {
            'kind' => 'edges',
            'predicate' => pred,
            'count' => matched.length,
            'entities' => matched,
            'summary' => summarize_edges(matched)
          }
        elsif FACE_PREDICATES.include?(pred)
          matched = select_faces(definition, pred, opts)
          {
            'kind' => 'faces',
            'predicate' => pred,
            'count' => matched.length,
            'entities' => matched,
            'summary' => summarize_faces(matched)
          }
        else
          raise ArgumentError, "Predikat topologi tidak dikenal: #{pred.inspect}."
        end
      end

      def select_edges(definition, predicate, opts = {})
        edges = definition.entities.grep(Sketchup::Edge).select(&:valid?)
        return [] if edges.empty?

        bounds = definition.bounds
        tol = boundary_tolerance(bounds)

        case predicate
        when 'all_edges'
          edges
        when 'boundary_open_edges'
          edges.select { |edge| edge.faces.length == 1 }
        when 'hard_edges'
          min_angle = Float(opts.fetch('min_angle_deg', 30.0))
          edges.select { |edge| dihedral_angle_deg(edge) >= min_angle }
        when 'convex_edges'
          edges.select { |edge| edge_convexity(edge) == :convex }
        when 'concave_edges'
          edges.select { |edge| edge_convexity(edge) == :concave }
        when 'top_perimeter'
          max_z = bounds.max.z.to_f
          edges.select do |edge|
            p1, p2 = edge_points(edge)
            (p1[2] - max_z).abs <= tol && (p2[2] - max_z).abs <= tol
          end
        when 'bottom_perimeter'
          min_z = bounds.min.z.to_f
          edges.select do |edge|
            p1, p2 = edge_points(edge)
            (p1[2] - min_z).abs <= tol && (p2[2] - min_z).abs <= tol
          end
        when 'vertical_outer'
          edges.select do |edge|
            p1, p2 = edge_points(edge)
            dir = vec_normalize(vec_sub(p2, p1))
            next false unless dir

            dir[2].abs >= 0.98 && on_xy_outer_bounds?(p1, p2, bounds, tol)
          end
        when 'long_edges'
          lengths = edges.map { |edge| edge_length(edge) }.select(&:positive?)
          return [] if lengths.empty?

          threshold = Float(opts.fetch('min_ratio', 0.65)) * lengths.max
          edges.select { |edge| edge_length(edge) >= threshold }
        else
          []
        end
      end

      def select_faces(definition, predicate, opts = {})
        faces = definition.entities.grep(Sketchup::Face).select(&:valid?)
        return [] if faces.empty?

        case predicate
        when 'largest_face'
          best = faces.max_by { |face| face.area.to_f }
          best ? [best] : []
        when 'axis_aligned_face'
          axis_key = opts.fetch('axis', '+Z').to_s.upcase
          target_axis = AXIS_VECTORS[axis_key]
          raise ArgumentError, "Arah sumbu tidak valid: #{axis_key.inspect}. Gunakan +X, -X, +Y, -Y, +Z, atau -Z." unless target_axis

          faces.select do |face|
            n = face_normal_arr(face)
            vec_dot(n, target_axis) >= 0.995
          end
        when 'material_match'
          target_name = opts.fetch('material', '').to_s.strip.downcase
          raise ArgumentError, 'Parameter material wajib diisi untuk predikat material_match.' if target_name.empty?

          faces.select do |face|
            mat = face.respond_to?(:material) ? face.material : nil
            mat_name = mat ? (mat.respond_to?(:display_name) ? mat.display_name : mat.name).to_s.strip.downcase : ''
            mat_name == target_name
          end
        when 'coplanar_group'
          ref = faces.max_by { |face| face.area.to_f }
          return [] unless ref

          ref_n = face_normal_arr(ref)
          ref_pt = face_centroid(ref)
          faces.select do |face|
            n = face_normal_arr(face)
            next false if vec_dot(n, ref_n).abs < 0.999

            dist = vec_dot(vec_sub(face_centroid(face), ref_pt), ref_n).abs
            dist <= SKETCHUP_TOLERANCE_IN
          end
        else
          []
        end
      end

      def dihedral_angle_deg(edge)
        faces = edge.faces
        return 0.0 unless faces.length == 2

        n1 = face_normal_arr(faces[0])
        n2 = face_normal_arr(faces[1])
        dot = [[vec_dot(n1, n2), -1.0].max, 1.0].min
        Math.acos(dot) * 180.0 / Math::PI
      end

      def edge_convexity(edge)
        faces = edge.faces
        return :boundary unless faces.length == 2

        n1 = face_normal_arr(faces[0])
        n2 = face_normal_arr(faces[1])
        return :coplanar if vec_dot(n1, n2) >= 0.9999

        c1 = face_centroid(faces[0])
        c2 = face_centroid(faces[1])
        delta = vec_sub(c2, c1)
        signed = vec_dot(n1, delta)
        return :convex if signed < -LINEAR_EPSILON
        return :concave if signed > LINEAR_EPSILON

        :coplanar
      end

      def summarize_edges(edges)
        lengths_mm = edges.map { |edge| edge_length(edge) * MM_PER_INCH }
        {
          'total_length_mm' => lengths_mm.sum.round(2),
          'min_length_mm' => lengths_mm.empty? ? 0.0 : lengths_mm.min.round(2),
          'max_length_mm' => lengths_mm.empty? ? 0.0 : lengths_mm.max.round(2)
        }
      end

      def summarize_faces(faces)
        areas_mm2 = faces.map { |face| face.area.to_f * (MM_PER_INCH**2) }
        {
          'total_area_mm2' => areas_mm2.sum.round(2)
        }
      end

      def on_xy_outer_bounds?(p1, p2, bounds, tol)
        on_x = (p1[0] - bounds.min.x.to_f).abs <= tol || (p1[0] - bounds.max.x.to_f).abs <= tol
        on_y = (p1[1] - bounds.min.y.to_f).abs <= tol || (p1[1] - bounds.max.y.to_f).abs <= tol
        (on_x || on_y) && (vec_len(vec_sub(p2, p1)) > LINEAR_EPSILON)
      end

      def boundary_tolerance(bounds)
        span = [bounds.width.to_f, bounds.height.to_f, bounds.depth.to_f].max
        [SKETCHUP_TOLERANCE_IN, span * 1e-4].max
      end

      def edge_points(edge)
        [point_arr(edge.start.position), point_arr(edge.end.position)]
      end

      def edge_length(edge)
        return edge.length.to_f if edge.respond_to?(:length)

        p1, p2 = edge_points(edge)
        vec_len(vec_sub(p2, p1))
      end

      def point_arr(pt)
        pt.respond_to?(:to_a) ? pt.to_a.first(3).map(&:to_f) : [pt[0].to_f, pt[1].to_f, pt[2].to_f]
      end

      def face_normal_arr(face)
        vec_normalize(point_arr(face.normal)) || [0.0, 0.0, 1.0]
      end

      def face_centroid(face)
        verts = face.vertices
        return [0.0, 0.0, 0.0] if verts.empty?

        sum = [0.0, 0.0, 0.0]
        verts.each do |v|
          p = point_arr(v.position)
          sum[0] += p[0]
          sum[1] += p[1]
          sum[2] += p[2]
        end
        n = verts.length.to_f
        [sum[0] / n, sum[1] / n, sum[2] / n]
      end

      def normalize_options(options)
        return {} unless options.is_a?(Hash)

        options.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end

      def vec_sub(a, b)
        [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
      end

      def vec_dot(a, b)
        (a[0] * b[0]) + (a[1] * b[1]) + (a[2] * b[2])
      end

      def vec_cross(a, b)
        [
          (a[1] * b[2]) - (a[2] * b[1]),
          (a[2] * b[0]) - (a[0] * b[2]),
          (a[0] * b[1]) - (a[1] * b[0])
        ]
      end

      def vec_len(v)
        Math.sqrt((v[0]**2) + (v[1]**2) + (v[2]**2))
      end

      def vec_normalize(v)
        len = vec_len(v)
        return nil if len <= LINEAR_EPSILON

        [v[0] / len, v[1] / len, v[2] / len]
      end
    end
  end
end
