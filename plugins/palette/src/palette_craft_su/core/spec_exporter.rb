# frozen_string_literal: true

require 'base64'
require 'cgi'
require 'time'

module Luciansvon
  module PaletteCraftSU
    module SpecExporter
      PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
      ROLE_LABELS = {
        'primary' => '60% Utama',
        'secondary' => '30% Sekunder',
        'accent' => '10% Aksen',
        'detail' => 'Slot 4 / Detail',
        'backing' => 'Interior / Backing',
        'edging' => 'Edging'
      }.freeze

      module_function

      def build_html(spec)
        data = stringify_keys(spec)
        title = escape(data['title'].to_s.strip.empty? ? 'Kartu Spesifikasi Material' : data['title'].to_s)
        finish = escape(data['render_finish'].to_s.strip.empty? ? 'Matte' : data['render_finish'].to_s)
        timestamp = escape(data['generated_at'] || Time.now.strftime('%Y-%m-%d %H:%M'))
        slots = normalize_slots_for_report(data['slots'] || data)
        targets = Array(data['targets'])

        cards_html = slots.map do |slot|
          hex = escape(slot['hex'] || '#CCCCCC')
          role_label = escape(ROLE_LABELS[slot['role']] || slot['role'].to_s)
          cat = escape(slot['category'].to_s.empty? ? 'Warna Solid' : slot['category'].to_s)
          tier = escape(slot['price_tier'].to_s.empty? ? '-' : slot['price_tier'].to_s)
          bom = escape(slot['bom_code'].to_s.empty? ? '-' : slot['bom_code'].to_s)
          edging = escape(slot['edging_code'].to_s.empty? ? '-' : slot['edging_code'].to_s)
          <<~HTML
            <article class="card">
              <div class="swatch" style="background:#{hex}"></div>
              <div class="meta">
                <div class="role">#{role_label}</div>
                <div class="hex">#{hex}</div>
                <dl>
                  <dt>Kategori</dt><dd>#{cat}</dd>
                  <dt>Tier</dt><dd>#{tier}</dd>
                  <dt>Kode BOM</dt><dd>#{bom}</dd>
                  <dt>Edging</dt><dd>#{edging}</dd>
                </dl>
              </div>
            </article>
          HTML
        end.join("\n")

        rows_html = targets.map do |target|
          t = stringify_keys(target)
          <<~HTML
            <tr>
              <td>#{escape(t['name'])}</td>
              <td>#{escape(ROLE_LABELS[t['role']] || t['role'])}</td>
              <td>#{escape(t['area_sq_m'])} m²</td>
              <td>#{escape(t['thickness_mm'])} mm</td>
            </tr>
          HTML
        end.join("\n")

        targets_section = if targets.empty?
                            ''
                          else
                            <<~HTML
                              <section class="targets">
                                <h2>Pemetaan Objek Terpilih</h2>
                                <table>
                                  <thead><tr><th>Komponen</th><th>Peran</th><th>Luas</th><th>Ketebalan</th></tr></thead>
                                  <tbody>#{rows_html}</tbody>
                                </table>
                              </section>
                            HTML
                          end

        <<~HTML
          <!doctype html>
          <html lang="id">
          <head>
            <meta charset="utf-8">
            <title>#{title} · #{NAME}</title>
            <style>
              body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif; margin: 32px; color: #1c2637; background: #f8fafc; }
              header { display: flex; justify-content: space-between; align-items: baseline; border-bottom: 2px solid #d5dce8; padding-bottom: 12px; margin-bottom: 24px; }
              h1 { font-size: 22px; margin: 0; }
              .subtitle { font-size: 13px; color: #4e5b70; }
              .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 16px; }
              .card { background: #fff; border: 1px solid #d5dce8; border-radius: 12px; overflow: hidden; }
              .swatch { height: 92px; border-bottom: 1px solid #d5dce8; }
              .meta { padding: 12px; }
              .role { font-size: 12px; font-weight: 700; color: #184ea5; text-transform: uppercase; letter-spacing: .04em; }
              .hex { font: 700 16px/1.3 ui-monospace, Consolas, monospace; margin: 4px 0 10px; }
              dl { display: grid; grid-template-columns: 78px 1fr; gap: 4px 8px; margin: 0; font-size: 12px; }
              dt { color: #4e5b70; }
              dd { margin: 0; font-weight: 600; }
              .targets { margin-top: 28px; background: #fff; border: 1px solid #d5dce8; border-radius: 12px; padding: 16px; }
              .targets h2 { font-size: 15px; margin: 0 0 12px; }
              table { width: 100%; border-collapse: collapse; font-size: 13px; }
              th, td { text-align: left; padding: 8px; border-bottom: 1px solid #e6ebf2; }
              @media print { body { background: #fff; margin: 16px; } }
            </style>
          </head>
          <body>
            <header>
              <div>
                <h1>#{title}</h1>
                <div class="subtitle">#{NAME} #{VERSION} · Render Finish: #{finish}</div>
              </div>
              <div class="subtitle">#{timestamp}</div>
            </header>
            <section class="grid">
              #{cards_html}
            </section>
            #{targets_section}
          </body>
          </html>
        HTML
      end

      def export_html(spec_or_html, path: nil)
        html = spec_or_html.is_a?(String) ? spec_or_html : build_html(spec_or_html)
        target_path = resolve_output_path(path, 'Simpan Kartu Spesifikasi HTML', 'kartu-spesifikasi.html', 'HTML|*.html||')
        return { 'ok' => false, 'cancelled' => true } unless target_path

        File.write(target_path, html.encode('UTF-8').gsub("\r\n", "\n"), encoding: 'UTF-8')
        { 'ok' => true, 'path' => target_path }
      end

      def export_png(data_url, path: nil)
        raise ArgumentError, 'Data PNG tidak valid.' unless data_url.is_a?(String)

        prefix = 'data:image/png;base64,'
        raise ArgumentError, 'Format data URL harus PNG base64.' unless data_url.start_with?(prefix)

        binary = Base64.decode64(data_url.delete_prefix(prefix))
        raise ArgumentError, 'Header file PNG tidak valid.' unless binary.start_with?(PNG_SIGNATURE)

        target_path = resolve_output_path(path, 'Simpan Kartu Spesifikasi PNG', 'kartu-spesifikasi.png', 'PNG|*.png||')
        return { 'ok' => false, 'cancelled' => true } unless target_path

        File.binwrite(target_path, binary)
        { 'ok' => true, 'path' => target_path }
      end

      def resolve_output_path(path, dialog_title, default_name, filter)
        return path if path && !path.to_s.strip.empty?

        if defined?(UI) && UI.respond_to?(:savepanel)
          chosen = UI.savepanel(dialog_title, default_export_dir, default_name)
          return nil if chosen.nil? || chosen.to_s.strip.empty?

          ext = File.extname(default_name)
          return chosen.end_with?(ext) ? chosen : "#{chosen}#{ext}"
        end

        File.join(default_export_dir, default_name)
      end

      def default_export_dir
        home = ENV['USERPROFILE'] || ENV['HOME'] || Dir.pwd
        docs = File.join(home, 'Documents')
        File.directory?(docs) ? docs : home
      end

      def normalize_slots_for_report(raw)
        if raw.is_a?(Hash) && raw.key?('primary')
          %w[primary secondary accent detail backing edging].filter_map do |role|
            entry = raw[role]
            next unless entry

            item = entry.is_a?(Hash) ? stringify_keys(entry) : { 'hex' => entry.to_s }
            item['role'] = role
            item
          end
        elsif raw.is_a?(Array)
          %w[primary secondary accent detail].each_with_index.filter_map do |role, idx|
            entry = raw[idx]
            next unless entry

            item = entry.is_a?(Hash) ? stringify_keys(entry) : { 'hex' => entry.to_s }
            item['role'] ||= role
            item
          end
        else
          []
        end
      end

      def escape(value)
        CGI.escapeHTML(value.to_s)
      end

      def stringify_keys(hash)
        return {} unless hash.is_a?(Hash)

        hash.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v }
      end
    end
  end
end
