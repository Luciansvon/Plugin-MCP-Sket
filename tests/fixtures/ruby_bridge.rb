# frozen_string_literal: true

require 'zlib'
require_relative '../../extension/luciansvon_sketchup_mcp/commands'
require_relative '../../extension/luciansvon_sketchup_mcp/bridge'

module SmokeModel
  ID = '0123456789abcdef0123456789abcdef'
  CommandError = Luciansvon::SketchUpMcp::CommandError

  def self.png_chunk(name, data)
    [data.bytesize].pack('N') + name + data + [Zlib.crc32(name + data)].pack('N')
  end

  def self.render(directory, args)
    width = args.fetch('width_px')
    height = args.fetch('height_px')
    alpha = args.fetch('transparent') ? 0 : 255
    row = "\0".b + [53, 72, 104, alpha].pack('C*') * width
    header = [width, height, 8, 6, 0, 0, 0].pack('NNC5')
    path = File.join(directory, "smoke-#{SecureRandom.hex(8)}.png")
    png = "\x89PNG\r\n\x1a\n".b + png_chunk('IHDR', header) +
          png_chunk('IDAT', Zlib.deflate(row * height)) + png_chunk('IEND', ''.b)
    File.binwrite(path, png)
    { path: path, width_px: width, height_px: height }
  end

  def self.handle(command, args, directory)
    if command == 'get_model_info'
      return {
        model_id: ID,
        title: 'Smoke desk',
        sketchup_version: '23.0',
        editing_group: false,
        units: 'mm',
        read_only: false
      }
    end
    raise CommandError.new('model_changed', 'Call get_model_info again.') unless args.fetch('model_id') == ID

    case command
    when 'create_material'
      { name: args.fetch('name'), color_hex: args.fetch('color_hex'), opacity: args.fetch('opacity') }
    when 'render_view'
      render(directory, args)
    else
      raise CommandError.new('invalid_command', 'Command unavailable in the smoke fixture.')
    end
  end
end

STDOUT.sync = true
bridge = Luciansvon::SketchUpMcp::Bridge.new(&SmokeModel.method(:handle))
begin
  puts "READY #{bridge.start}"
  monitor = Thread.new { STDIN.read }
  while monitor.alive?
    bridge.poll
    sleep(0.005)
  end
ensure
  bridge.stop
end
