# frozen_string_literal: true

module Bima
  module CadOps
    module Engines
      module BevelProfiles
        BUILTIN_PROFILES = [
          { id: 'fillet', name: 'Fillet', supports_segments: true },
          { id: 'chamfer', name: 'Chamfer', supports_segments: false },
          { id: 'cove', name: 'Cove', supports_segments: true },
          { id: 'ogee', name: 'Ogee', supports_segments: true },
          { id: 'step', name: 'Step', supports_segments: false },
          { id: 'double_step', name: '2-Step', supports_segments: false },
          { id: 'bead', name: 'Bead', supports_segments: true }
        ].freeze unless const_defined?(:BUILTIN_PROFILES, false)

        module_function

        def all_profiles
          BUILTIN_PROFILES.map { |p| p.transform_keys(&:to_s) }
        end

        def find_profile(profile_id)
          pid = profile_id.to_s.strip
          BUILTIN_PROFILES.find { |p| p[:id] == pid } || BUILTIN_PROFILES.first
        end

        def supports_segments?(profile_id)
          !!find_profile(profile_id)[:supports_segments]
        end

        def points_for(profile_id, segments: 6, flip: false, invert: false)
          segs = [[segments.to_i, 1].max, 24].min
          raw = raw_points_for(find_profile(profile_id)[:id], segments: segs)
          pts = invert ? apply_invert(raw, profile_id) : raw
          pts = apply_flip(pts) if flip
          deduplicate_points(pts)
        end

        def raw_points_for(id, segments:)
          case id
          when 'chamfer'
            [[1.0, 0.0], [0.0, 1.0]]
          when 'fillet'
            quarter_fillet_points(segments)
          when 'cove'
            quarter_cove_points(segments)
          when 'ogee'
            ogee_points(segments)
          when 'step'
            [[1.0, 0.0], [1.0, 1.0], [0.0, 1.0]]
          when 'double_step'
            [[1.0, 0.0], [1.0, 0.5], [0.5, 0.5], [0.5, 1.0], [0.0, 1.0]]
          when 'bead'
            bead_points(segments)
          else
            [[1.0, 0.0], [0.0, 1.0]]
          end
        end

        def quarter_fillet_points(segs)
          (0..segs).map do |i|
            t = (Math::PI * 0.5 * i) / segs
            [1.0 - Math.sin(t), 1.0 - Math.cos(t)]
          end
        end

        def quarter_cove_points(segs)
          (0..segs).map do |i|
            t = (Math::PI * 0.5 * i) / segs
            [Math.cos(t), Math.sin(t)]
          end
        end

        def ogee_points(segs)
          s = [segs, 4].max
          half_a = [s / 2, 2].max
          half_b = [s - half_a, 2].max
          pts = []
          (0..half_a).each do |i|
            ang = (-Math::PI * 0.5) - ((Math::PI * 0.5 * i) / half_a)
            pts << [1.0 + (0.5 * Math.cos(ang)), 0.5 + (0.5 * Math.sin(ang))]
          end
          (1..half_b).each do |i|
            ang = (Math::PI * 0.5 * i) / half_b
            pts << [0.5 * Math.cos(ang), 0.5 + (0.5 * Math.sin(ang))]
          end
          pts
        end

        def bead_points(segs)
          q = 0.18
          c = 0.65
          r = Math.hypot(1.0 - c, q - c)
          ang_start = Math.atan2(q - c, 1.0 - c)
          ang_end = Math.atan2(1.0 - c, q - c) - (2.0 * Math::PI)
          s = [segs, 4].max
          pts = [[1.0, 0.0]]
          (0..s).each do |i|
            ang = ang_start + ((ang_end - ang_start) * i / s.to_f)
            pts << [c + (r * Math.cos(ang)), c + (r * Math.sin(ang))]
          end
          pts << [0.0, 1.0]
          pts
        end

        def apply_flip(pts)
          pts.reverse.map { |u, v| [v, u] }
        end

        def apply_invert(pts, profile_id)
          pid = profile_id.to_s
          if %w[step double_step].include?(pid)
            return pts.map { |u, v| [1.0 - v, 1.0 - u] }.reverse
          end

          pts.map { |u, v| [1.0 - u, 1.0 - v] }.reverse
        end

        def deduplicate_points(pts)
          out = []
          pts.each do |u, v|
            if out.empty? || (out.last[0] - u).abs > 1e-6 || (out.last[1] - v).abs > 1e-6
              out << [u.round(6), v.round(6)]
            end
          end
          out
        end
      end
    end
  end
end
