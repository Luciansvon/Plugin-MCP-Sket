# frozen_string_literal: true

module Luciansvon
  module PaletteCraftSU
    module ColorHarmony
      HEX_PATTERN = /\A#[0-9a-fA-F]{6}\z/.freeze
      HARMONY_SCHEMES = %w[monochrome analogous complementary triadic split_complementary].freeze
      FURNITURE_STYLES = %w[japandi minimalis_hangat modern_gelap skandinavia tropis industrial].freeze

      STYLE_PROFILES = {
        'japandi' => [
          { h: [32, 46], s: [14, 30], l: [74, 86] },
          { h: [26, 40], s: [24, 42], l: [52, 66] },
          { h: [105, 145], s: [14, 28], l: [36, 50] },
          { h: [28, 42], s: [12, 24], l: [24, 36] }
        ],
        'minimalis_hangat' => [
          { h: [32, 45], s: [10, 22], l: [82, 92] },
          { h: [28, 40], s: [16, 30], l: [64, 76] },
          { h: [16, 30], s: [32, 50], l: [44, 58] },
          { h: [25, 38], s: [14, 26], l: [28, 42] }
        ],
        'modern_gelap' => [
          { h: [210, 235], s: [8, 20], l: [18, 30] },
          { h: [25, 38], s: [20, 36], l: [32, 46] },
          { h: [36, 48], s: [48, 72], l: [52, 66] },
          { h: [210, 230], s: [10, 22], l: [72, 84] }
        ],
        'skandinavia' => [
          { h: [36, 48], s: [10, 24], l: [85, 94] },
          { h: [30, 42], s: [24, 42], l: [68, 80] },
          { h: [195, 220], s: [26, 48], l: [46, 62] },
          { h: [155, 180], s: [18, 34], l: [40, 54] }
        ],
        'tropis' => [
          { h: [28, 42], s: [28, 48], l: [46, 62] },
          { h: [34, 48], s: [22, 40], l: [74, 86] },
          { h: [152, 178], s: [38, 62], l: [34, 48] },
          { h: [16, 30], s: [45, 68], l: [50, 64] }
        ],
        'industrial' => [
          { h: [205, 225], s: [6, 16], l: [26, 38] },
          { h: [22, 36], s: [26, 44], l: [38, 52] },
          { h: [14, 26], s: [48, 68], l: [44, 56] },
          { h: [35, 48], s: [8, 18], l: [68, 80] }
        ]
      }.freeze

      module_function

      def valid_hex?(hex)
        hex.is_a?(String) && HEX_PATTERN.match?(hex.strip)
      end

      def normalize_hex(hex)
        raise ArgumentError, "Kode HEX tidak valid: #{hex.inspect}" unless valid_hex?(hex)

        hex.strip.upcase
      end

      def hex_to_rgb(hex)
        clean = normalize_hex(hex).delete_prefix('#')
        clean.scan(/../).map { |part| part.to_i(16) }
      end

      def rgb_to_hex(red, green, blue)
        channels = [red, green, blue].map { |v| clamp(v.round, 0, 255) }
        format('#%02X%02X%02X', *channels)
      end

      def rgb_to_hsl(red, green, blue)
        r = clamp(red.to_f / 255.0, 0.0, 1.0)
        g = clamp(green.to_f / 255.0, 0.0, 1.0)
        b = clamp(blue.to_f / 255.0, 0.0, 1.0)

        max = [r, g, b].max
        min = [r, g, b].min
        l = (max + min) / 2.0

        if (max - min).abs < 1e-9
          return [0.0, 0.0, (l * 100.0).round(2)]
        end

        d = max - min
        s = l > 0.5 ? d / (2.0 - max - min) : d / (max + min)

        h = if max == r
              ((g - b) / d) + (g < b ? 6.0 : 0.0)
            elsif max == g
              ((b - r) / d) + 2.0
            else
              ((r - g) / d) + 4.0
            end
        h /= 6.0

        [(h * 360.0).round(2), (s * 100.0).round(2), (l * 100.0).round(2)]
      end

      def hsl_to_rgb(hue, saturation, lightness)
        h = (hue.to_f % 360.0) / 360.0
        s = clamp(saturation.to_f / 100.0, 0.0, 1.0)
        l = clamp(lightness.to_f / 100.0, 0.0, 1.0)

        if s <= 1e-9
          gray = (l * 255.0).round
          return [gray, gray, gray]
        end

        q = l < 0.5 ? l * (1.0 + s) : l + s - (l * s)
        p = (2.0 * l) - q
        [
          (hue_to_channel(p, q, h + (1.0 / 3.0)) * 255.0).round,
          (hue_to_channel(p, q, h) * 255.0).round,
          (hue_to_channel(p, q, h - (1.0 / 3.0)) * 255.0).round
        ]
      end

      def hex_to_hsl(hex)
        rgb_to_hsl(*hex_to_rgb(hex))
      end

      def hsl_to_hex(hue, saturation, lightness)
        rgb_to_hex(*hsl_to_rgb(hue, saturation, lightness))
      end

      def generate_harmony(base_hex, scheme, current_slots: nil, locks: nil)
        h, s, l = hex_to_hsl(base_hex)
        base_sat = clamp(s, 14.0, 78.0)
        base_lit = clamp(l, 22.0, 82.0)

        generated = case scheme.to_s
                    when 'monochrome'
                      [
                        hsl_to_hex(h, clamp(base_sat * 0.75, 10.0, 70.0), clamp(base_lit + 18.0, 18.0, 90.0)),
                        normalize_hex(base_hex),
                        hsl_to_hex(h, clamp(base_sat + 10.0, 15.0, 85.0), clamp(base_lit - 16.0, 14.0, 78.0)),
                        hsl_to_hex(h, clamp(base_sat * 0.55, 8.0, 55.0), clamp(base_lit - 28.0, 10.0, 68.0))
                      ]
                    when 'analogous'
                      [
                        normalize_hex(base_hex),
                        hsl_to_hex(h + 26.0, clamp(base_sat * 0.9, 12.0, 76.0), clamp(base_lit + 8.0, 20.0, 86.0)),
                        hsl_to_hex(h - 28.0, clamp(base_sat + 12.0, 18.0, 84.0), clamp(base_lit - 10.0, 18.0, 74.0)),
                        hsl_to_hex(h + 12.0, clamp(base_sat * 0.55, 10.0, 50.0), clamp(base_lit - 22.0, 14.0, 68.0))
                      ]
                    when 'complementary'
                      [
                        hsl_to_hex(h, clamp(base_sat * 0.72, 10.0, 68.0), clamp(base_lit + 12.0, 22.0, 88.0)),
                        normalize_hex(base_hex),
                        hsl_to_hex(h + 180.0, clamp(base_sat + 10.0, 20.0, 82.0), clamp(base_lit - 4.0, 22.0, 72.0)),
                        hsl_to_hex(h + 180.0, clamp(base_sat * 0.5, 10.0, 48.0), clamp(base_lit - 22.0, 14.0, 65.0))
                      ]
                    when 'triadic'
                      [
                        normalize_hex(base_hex),
                        hsl_to_hex(h + 120.0, clamp(base_sat * 0.8, 16.0, 70.0), clamp(base_lit + 6.0, 24.0, 82.0)),
                        hsl_to_hex(h + 240.0, clamp(base_sat + 8.0, 20.0, 78.0), clamp(base_lit - 8.0, 20.0, 72.0)),
                        hsl_to_hex(h, clamp(base_sat * 0.45, 8.0, 42.0), clamp(base_lit - 24.0, 14.0, 68.0))
                      ]
                    when 'split_complementary'
                      [
                        normalize_hex(base_hex),
                        hsl_to_hex(h + 150.0, clamp(base_sat * 0.8, 16.0, 72.0), clamp(base_lit + 6.0, 24.0, 84.0)),
                        hsl_to_hex(h + 210.0, clamp(base_sat + 10.0, 20.0, 82.0), clamp(base_lit - 8.0, 20.0, 72.0)),
                        hsl_to_hex(h + 180.0, clamp(base_sat * 0.42, 8.0, 40.0), clamp(base_lit - 22.0, 14.0, 66.0))
                      ]
                    else
                      raise ArgumentError, "Skema harmoni tidak dikenal: #{scheme}"
                    end

        merge_with_locks(generated, current_slots, locks)
      end

      def smart_random(style, current_slots: nil, locks: nil, rng: Random.new)
        key = style.to_s
        profile = STYLE_PROFILES[key]
        raise ArgumentError, "Gaya furnitur tidak dikenal: #{style}" unless profile

        generated = profile.map do |band|
          h = rng.rand(band[:h][0].to_f..band[:h][1].to_f)
          s = rng.rand(band[:s][0].to_f..band[:s][1].to_f)
          l = rng.rand(band[:l][0].to_f..band[:l][1].to_f)
          hsl_to_hex(h, s, l)
        end

        merge_with_locks(generated, current_slots, locks)
      end

      def adjust_nuance(colors, warmth: 0, tone: 0, locks: nil)
        warmth_val = clamp(warmth.to_f, -50.0, 50.0)
        tone_val = clamp(tone.to_f, -30.0, 30.0)
        lock_flags = normalize_locks(locks, colors.length)

        colors.each_with_index.map do |hex, idx|
          normalized = normalize_hex(hex)
          next normalized if lock_flags[idx]

          r, g, b = hex_to_rgb(normalized)
          if warmth_val != 0.0
            factor = warmth_val / 50.0
            if factor > 0.0
              r += (24.0 * factor)
              g += (8.0 * factor)
              b -= (22.0 * factor)
            else
              r += (18.0 * factor)
              g += (4.0 * factor)
              b -= (24.0 * factor)
            end
          end

          h, s, l = rgb_to_hsl(clamp(r.round, 0, 255), clamp(g.round, 0, 255), clamp(b.round, 0, 255))
          l = clamp(l + tone_val, 4.0, 96.0)
          hsl_to_hex(h, s, l)
        end
      end

      def merge_with_locks(generated, current_slots, locks)
        return generated unless current_slots && locks

        lock_flags = normalize_locks(locks, generated.length)
        generated.each_with_index.map do |hex, idx|
          if lock_flags[idx] && valid_hex?(current_slots[idx])
            normalize_hex(current_slots[idx])
          else
            hex
          end
        end
      end

      def normalize_locks(locks, count)
        roles = %w[primary secondary accent detail]
        if locks.is_a?(Array)
          Array.new(count) { |idx| !!locks[idx] }
        elsif locks.is_a?(Hash)
          Array.new(count) do |idx|
            role = roles[idx]
            !!(locks[idx] || locks[idx.to_s] || (role && (locks[role] || locks[role.to_sym])))
          end
        else
          Array.new(count, false)
        end
      end

      def hue_to_channel(p, q, t)
        t += 1.0 if t < 0.0
        t -= 1.0 if t > 1.0
        return p + ((q - p) * 6.0 * t) if t < (1.0 / 6.0)
        return q if t < 0.5
        return p + ((q - p) * ((2.0 / 3.0) - t) * 6.0) if t < (2.0 / 3.0)

        p
      end

      def clamp(value, min, max)
        return min if value < min
        return max if value > max

        value
      end
    end
  end
end
