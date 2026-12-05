# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require 'zlib'
require_relative 'color_harmony'

module Luciansvon
  module PaletteCraftSU
    module TextureGenerator
      PATTERNS = {
        'wood_grain' => { label: 'Serat Kayu Alami', size_mm: 600, dim: 128 },
        'hpl_fine' => { label: 'HPL Serat Halus', size_mm: 600, dim: 128 },
        'fabric_linen' => { label: 'Tenun Kain / Linen', size_mm: 150, dim: 96 },
        'terrazzo' => { label: 'Batu / Terrazzo', size_mm: 400, dim: 128 },
        'duco_satin' => { label: 'Duco Halus', size_mm: 300, dim: 96 }
      }.freeze

      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze

      module_function

      def list_patterns
        PATTERNS.map { |id, spec| { 'id' => id, 'label' => spec[:label], 'size_mm' => spec[:size_mm] } }
      end

      def default_output_dir
        local = ENV['LOCALAPPDATA'].to_s.strip
        return File.join(local, 'BimaSketchUpMCP', 'palette_textures') unless local.empty?

        File.join(Dir.tmpdir, 'palette_craft_textures')
      end

      def generate(pattern_id, hex, output_dir: nil)
        pid = pattern_id.to_s.strip
        spec = PATTERNS[pid]
        raise ArgumentError, "Pola tekstur tidak dikenal: #{pattern_id}" unless spec
        raise ArgumentError, 'Kode HEX warna dasar tidak valid.' unless ColorHarmony.valid_hex?(hex)

        norm_hex = ColorHarmony.normalize_hex(hex)
        rgb = ColorHarmony.hex_to_rgb(norm_hex)
        dir = (output_dir && !output_dir.to_s.strip.empty?) ? output_dir.to_s : default_output_dir
        FileUtils.mkdir_p(dir)

        filename = "#{pid}-#{norm_hex.delete_prefix('#').downcase}.png"
        path = File.join(dir, filename)
        unless File.file?(path) && File.size?(path).to_i > 0
          png_bytes = build_png_bytes(pid, rgb, spec[:dim])
          write_atomic(path, png_bytes)
        end

        {
          'ok' => true,
          'pattern' => pid,
          'label' => spec[:label],
          'hex' => norm_hex,
          'path' => path,
          'filename' => filename,
          'size_mm' => spec[:size_mm]
        }
      end

      def build_png_bytes(pattern_id, base_rgb, dim)
        rows = case pattern_id
               when 'wood_grain' then render_wood_grain(base_rgb, dim)
               when 'hpl_fine' then render_hpl_fine(base_rgb, dim)
               when 'fabric_linen' then render_fabric_linen(base_rgb, dim)
               when 'terrazzo' then render_terrazzo(base_rgb, dim)
               when 'duco_satin' then render_duco_satin(base_rgb, dim)
               else render_duco_satin(base_rgb, dim)
               end

        raw_scanlines = rows.map { |row| "\x00".b + row.pack('C*') }.join
        ihdr = [dim, dim, 8, 2, 0, 0, 0].pack('N2C5')
        idat = Zlib::Deflate.deflate(raw_scanlines)

        PNG_SIGNATURE + png_chunk('IHDR', ihdr) + png_chunk('IDAT', idat) + png_chunk('IEND', ''.b)
      end

      def render_wood_grain(base_rgb, dim)
        tau = 2.0 * Math::PI
        Array.new(dim) do |y|
          ny = y.to_f / dim
          row = Array.new(dim * 3)
          0.upto(dim - 1) do |x|
            nx = x.to_f / dim
            wave = Math.sin(tau * (ny * 7.0 + 0.14 * Math.sin(tau * nx * 2.0) + 0.06 * Math.cos(tau * nx * 5.0)))
            ring = 0.5 * wave + 0.3 * Math.sin(tau * (ny * 15.0 + 0.09 * Math.sin(tau * nx)))
            pore = (((x * 37 + y * 13) ^ (x * 7)) & 31) == 0 ? -0.14 : 0.0
            delta = ring * 0.16 + pore
            write_pixel(row, x, base_rgb, delta)
          end
          row
        end
      end

      def render_hpl_fine(base_rgb, dim)
        tau = 2.0 * Math::PI
        Array.new(dim) do |y|
          ny = y.to_f / dim
          row = Array.new(dim * 3)
          0.upto(dim - 1) do |x|
            nx = x.to_f / dim
            stripe = 0.55 * Math.sin(tau * (ny * 22.0 + 0.03 * Math.sin(tau * nx))) +
                     0.35 * Math.sin(tau * (ny * 43.0))
            micro = ((((x * 19 + y * 53) & 15) / 15.0) - 0.5) * 0.04
            write_pixel(row, x, base_rgb, stripe * 0.08 + micro)
          end
          row
        end
      end

      def render_fabric_linen(base_rgb, dim)
        tau = 2.0 * Math::PI
        Array.new(dim) do |y|
          ny = y.to_f / dim
          row = Array.new(dim * 3)
          0.upto(dim - 1) do |x|
            nx = x.to_f / dim
            warp = Math.sin(tau * nx * (dim / 4.0))
            weft = Math.sin(tau * ny * (dim / 4.0))
            weave = ((x / 2 + y / 2).even? ? warp * 0.7 + weft * 0.3 : weft * 0.7 + warp * 0.3)
            noise = ((((x * 29 ^ y * 41) & 7) / 7.0) - 0.5) * 0.05
            write_pixel(row, x, base_rgb, weave * 0.11 + noise)
          end
          row
        end
      end

      def render_terrazzo(base_rgb, dim)
        chips = generate_terrazzo_chips(dim)
        Array.new(dim) do |y|
          row = Array.new(dim * 3)
          0.upto(dim - 1) do |x|
            delta = ((((x * 17 + y * 31) & 15) / 15.0) - 0.5) * 0.04
            chips.each do |cx, cy, r2, tone_shift|
              dx = wrapped_dist(x, cx, dim)
              dy = wrapped_dist(y, cy, dim)
              if (dx * dx + dy * dy) <= r2
                delta = tone_shift
                break
              end
            end
            write_pixel(row, x, base_rgb, delta)
          end
          row
        end
      end

      def render_duco_satin(base_rgb, dim)
        tau = 2.0 * Math::PI
        Array.new(dim) do |y|
          ny = y.to_f / dim
          row = Array.new(dim * 3)
          0.upto(dim - 1) do |x|
            nx = x.to_f / dim
            sheen = Math.sin(tau * (nx + ny)) * 0.025
            micro = ((((x * 11 + y * 23) & 7) / 7.0) - 0.5) * 0.025
            write_pixel(row, x, base_rgb, sheen + micro)
          end
          row
        end
      end

      def generate_terrazzo_chips(dim)
        seed = 0x517C_C1B7
        tones = [-0.26, -0.15, 0.16, 0.28].freeze
        Array.new(28) do |i|
          seed = (seed * 1_103_515_245 + 12_345) & 0x7FFF_FFFF
          cx = seed % dim
          seed = (seed * 1_103_515_245 + 12_345) & 0x7FFF_FFFF
          cy = seed % dim
          radius = 3 + (i % 5)
          [cx, cy, radius * radius, tones[i % tones.length]]
        end
      end

      def wrapped_dist(a, b, span)
        d = (a - b).abs
        d > (span / 2.0) ? span - d : d
      end

      def write_pixel(row, x, base_rgb, delta)
        idx = x * 3
        row[idx] = adjust_channel(base_rgb[0], delta)
        row[idx + 1] = adjust_channel(base_rgb[1], delta)
        row[idx + 2] = adjust_channel(base_rgb[2], delta)
      end

      def adjust_channel(channel, delta)
        value = if delta >= 0.0
                  channel + (255 - channel) * delta
                else
                  channel * (1.0 + delta)
                end
        value.round.clamp(0, 255)
      end

      def png_chunk(type, data)
        chunk_body = type.b + data.b
        [data.bytesize].pack('N') + chunk_body + [Zlib.crc32(chunk_body)].pack('N')
      end

      def write_atomic(path, bytes)
        dir = File.dirname(path)
        tmp = File.join(dir, ".tex-#{Process.pid}-#{Thread.current.object_id}.tmp")
        File.binwrite(tmp, bytes)
        File.rename(tmp, path)
      ensure
        File.delete(tmp) if tmp && File.exist?(tmp)
      end
    end
  end
end
