# frozen_string_literal: true

require 'fileutils'
require 'digest/sha2'
require 'json'
require 'securerandom'
require 'tmpdir'

module BimaPlugin_sket_cnc
  module Exporter
    module_function

    GCODE_EXTENSIONS = %w[.nc .tap .ngc .gcode].freeze
    DXF_EXTENSIONS = %w[.dxf].freeze
    ALLOWED_EXPORT_EXTENSIONS = (GCODE_EXTENSIONS + DXF_EXTENSIONS).freeze
    WINDOWS_DEVICE_NAME = /\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\z/i.freeze
    GCODE_HINT_SUFFIX = /(_lembar\d+(?:_sisi_(?:atas|bawah))?|_sisi_(?:atas|bawah))\z/i.freeze
    TRANSACTION_PREFIX = '.sket-cnc-txn-'
    JOURNAL_NAME = 'recovery.json'
    LOCK = Mutex.new

    # Pure preflight: no directory or file is created here.
    def validate_target!(path, allowed_extensions = nil)
      raw = path.to_s
      raise ArgumentError, 'Lokasi simpan berkas tidak boleh kosong.' if raw.strip.empty?
      raise ArgumentError, 'Nama berkas mengandung byte NUL.' if raw.include?("\0")
      raise ArgumentError, 'Path tidak boleh mengandung "..".' if raw.split(%r{[\\/]}).include?('..')
      validate_windows_path!(raw)

      if allowed_extensions
        ext = File.extname(raw)
        unless allowed_extensions.any? { |allowed| ext.casecmp(allowed).zero? }
          raise ArgumentError, "Ekstensi '#{ext}' tidak diizinkan untuk ekspor ini."
        end
      end

      full = File.expand_path(raw)
      dir = File.dirname(full)
      reject_symlink_ancestors!(dir)
      raise ArgumentError, 'Direktori tujuan bukan folder.' if File.exist?(dir) && !File.directory?(dir)
      raise ArgumentError, 'Target adalah symlink.' if File.symlink?(full)
      raise ArgumentError, 'Target bukan berkas biasa.' if File.exist?(full) && !File.file?(full)
      full
    end

    def validate_windows_path!(raw)
      normalized = raw.tr('\\', '/')
      if normalized.match?(%r{\A//[?.]/}i)
        raise ArgumentError, 'Prefix path perangkat Windows tidak diizinkan.'
      end
      raise ArgumentError, 'UNC tidak diizinkan sebagai tujuan ekspor.' if normalized.start_with?('//')

      drive_absolute = raw.match?(/\A[A-Za-z]:[\\\/]/)
      path_without_drive = drive_absolute ? raw[2..] : raw
      raise ArgumentError, 'ADS NTFS tidak diizinkan pada nama berkas.' if path_without_drive.include?(':')

      normalized.split('/').each do |component|
        next if component.empty? || component.match?(/\A[A-Za-z]:\z/)

        clean = component.sub(/[ .]+\z/, '')
        base = clean.split('.', 2).first.to_s.rstrip
        raise ArgumentError, "Nama perangkat Windows '#{base}' tidak diizinkan." if WINDOWS_DEVICE_NAME.match?(base)
      end
    end

    def reject_symlink_ancestors!(path)
      cursor = File.expand_path(path)
      loop do
        raise ArgumentError, 'Direktori induk adalah symlink.' if File.symlink?(cursor)

        parent = File.dirname(cursor)
        break if parent == cursor

        cursor = parent
      end
    end

    def ensure_parent!(full)
      dir = File.dirname(full)
      FileUtils.mkdir_p(dir)
      reject_symlink_ancestors!(dir)
      File.realpath(dir)
      dir
    end

    def write_atomic(path, content, allowed_extensions = nil)
      bytes = encode_content(content)
      raise ArgumentError, 'Isi berkas kosong.' if bytes.empty?

      full = validate_target!(path, allowed_extensions)
      ensure_parent!(full)
      LOCK.synchronize do
        recover_transactions!(File.dirname(full))
        publish_set!([full], [bytes])
      end
      path
    end

    def export_dxf(path:, dxf_content:)
      bytes = encode_content(dxf_content)
      raise ArgumentError, 'Data DXF kosong. Tata papan terlebih dahulu.' if bytes.strip.empty?

      write_atomic(path, bytes, DXF_EXTENSIONS)
      { 'path' => path, 'bytes' => bytes.bytesize }
    end

    def export_gcode(base_path:, gcode_files:)
      raise ArgumentError, 'Belum ada kode mesin CNC yang dihitung.' unless gcode_files.is_a?(Array) && !gcode_files.empty?

      base_target = validate_target!(base_path, GCODE_EXTENSIONS)
      dir = File.dirname(base_target)
      ext = File.extname(base_target)
      stem = File.basename(base_target, ext)
      contents = gcode_files.map do |file|
        content = file.is_a?(Hash) ? file['content'].to_s : ''
        raise ArgumentError, 'Isi kode mesin CNC kosong.' if content.strip.empty?

        encode_content(content)
      end

      target_paths = if gcode_files.length == 1
                       [base_target]
                     else
                       suffixes = gcode_files.map { |file| filename_suffix(file) }
                       if suffixes.map(&:downcase).uniq.length != suffixes.length
                         raise ArgumentError, 'filename_hint kode mesin harus unik untuk setiap lembar dan sisi.'
                       end

                       root = stem.downcase.end_with?(suffixes.first.downcase) ? stem[0...-suffixes.first.length] : stem
                       root = 'sket_cnc' if root.to_s.empty?
                       suffixes.map { |suffix| File.join(dir, "#{root}#{suffix}#{ext}") }
                     end
      canonical_targets = target_paths.map { |target| canonical_path(target) }
      if canonical_targets.uniq.length != canonical_targets.length
        raise ArgumentError, 'Nama keluaran kode mesin bertabrakan.'
      end
      target_paths.each { |target| validate_target!(target, GCODE_EXTENSIONS) }

      written = LOCK.synchronize do
        ensure_parent!(base_target)
        recover_transactions!(dir)
        target_paths.each { |target| validate_target!(target, GCODE_EXTENSIONS) }
        publish_set!(target_paths, contents)
      end
      { 'files' => written.each_with_index.map { |path, index|
        { 'side' => gcode_files[index]['side'], 'path' => path, 'lines' => gcode_files[index]['line_count'].to_i }
      } }
    end

    def filename_suffix(file)
      raise ArgumentError, 'Format filename_hint keluaran CNC tidak valid.' unless file.is_a?(Hash)

      hint = file['filename_hint'].to_s.tr('\\', '/')
      basename = File.basename(hint)
      ext = File.extname(basename)
      hint_stem = ext.empty? ? basename : basename[0...-ext.length]
      suffix = hint_stem.match(GCODE_HINT_SUFFIX)&.captures&.first
      raise ArgumentError, 'filename_hint harus memuat nomor lembar atau sisi yang unik.' unless suffix

      side = file['side'].to_s
      suffix_side = suffix.match(/_sisi_(atas|bawah)\z/i)&.captures&.first
      expected_side = { 'top' => 'atas', 'bottom' => 'bawah' }[side]
      if expected_side && suffix_side && expected_side != suffix_side.downcase
        raise ArgumentError, 'Sisi filename_hint tidak cocok dengan keluaran CAM.'
      end
      raise ArgumentError, 'Sisi keluaran CNC harus top atau bottom.' unless %w[top bottom].include?(side)

      suffix
    end

    def encode_content(content)
      value = content.to_s
      value = value.dup.force_encoding(Encoding::UTF_8) if value.encoding == Encoding::BINARY
      value.encode(Encoding::UTF_8).b
    rescue EncodingError
      raise ArgumentError, 'Isi berkas harus dapat dikodekan sebagai UTF-8.'
    end

    def canonical_path(path)
      File.expand_path(path).tr('\\', '/').downcase
    end

    def publish_set!(targets, contents)
      dir = File.dirname(targets.first)
      transaction = File.join(dir, "#{TRANSACTION_PREFIX}#{SecureRandom.hex(12)}")
      Dir.mkdir(transaction)
      entries = targets.each_with_index.map do |target, index|
        basename = File.basename(target)
        backup = "backup-#{index}"
        stage = "stage-#{index}"
        existing = File.file?(target)
        FileUtils.copy_file(target, File.join(transaction, backup)) if existing
        File.binwrite(File.join(transaction, stage), contents[index])
        { 'target' => basename, 'backup' => existing ? backup : nil, 'stage' => stage,
          'stage_sha256' => Digest::SHA256.hexdigest(contents[index]),
          'backup_sha256' => existing ? Digest::SHA256.file(File.join(transaction, backup)).hexdigest : nil }
      end
      write_journal!(transaction, 'committing', entries)

      begin
        entries.each do |entry|
          target = File.join(dir, entry['target'])
          stage = File.join(transaction, entry['stage'])
          File.unlink(target) if File.file?(target)
          File.rename(stage, target)
          write_journal!(transaction, 'committing', entries)
        end
        write_journal!(transaction, 'committed', entries)
      rescue StandardError => error
        begin
          rollback_transaction!(transaction, dir, entries)
        rescue StandardError => recovery_error
          raise IOError, "Ekspor gagal dan pemulihan tertahan di #{transaction}: #{recovery_error.message}"
        end
        raise error
      end

      FileUtils.remove_entry(transaction)
      targets
    rescue StandardError
      FileUtils.remove_entry(transaction) if transaction && File.directory?(transaction) && !File.file?(File.join(transaction, JOURNAL_NAME))
      raise
    end

    def write_journal!(transaction, state, entries)
      journal = File.join(transaction, JOURNAL_NAME)
      temp = File.join(transaction, "#{JOURNAL_NAME}.tmp")
      File.open(temp, 'wb') do |file|
        file.write(JSON.generate('version' => 2, 'state' => state, 'entries' => entries))
        file.flush
        file.fsync
      end
      File.rename(temp, journal)
    ensure
      File.unlink(temp) if temp && File.file?(temp)
    end

    def recover_transactions!(dir)
      Dir.children(dir).grep(/\A#{Regexp.escape(TRANSACTION_PREFIX)}[a-f0-9]{24}\z/i).each do |name|
        transaction = File.join(dir, name)
        next unless File.directory?(transaction) && !File.symlink?(transaction)

        journal_path = File.join(transaction, JOURNAL_NAME)
        # An empty or half-created directory can belong to a concurrent
        # exporter. Only a complete, validated journal proves ownership.
        next unless File.file?(journal_path) && !File.symlink?(journal_path)

        data = JSON.parse(File.binread(journal_path, 1024 * 1024))
        entries = data['entries']
        unless data['version'] == 2 && %w[committing committed].include?(data['state']) &&
               entries.is_a?(Array) && !entries.empty? && safe_journal_entries?(entries) &&
               safe_transaction_contents?(transaction, entries)
          raise IOError, "Jurnal pemulihan tidak valid: #{transaction}"
        end
        temp = File.join(transaction, "#{JOURNAL_NAME}.tmp")
        if temp_committed_state?(transaction, dir, entries, temp)
          FileUtils.remove_entry(transaction)
          next
        end
        # A stale or partial temp file must not block recovery once the journal
        # and directory ownership have been verified.
        discard_journal_temp!(transaction)
        if data['state'] == 'committing'
          rollback_transaction!(transaction, dir, entries)
        else
          FileUtils.remove_entry(transaction)
        end
      rescue JSON::ParserError, SystemCallError, IOError => error
        raise IOError, "Pemulihan ekspor gagal di #{transaction}: #{error.message}"
      end
    end

    def safe_journal_target?(target)
      return false unless target.is_a?(String) && !target.empty?
      return false if %w[. ..].include?(target)
      return false if target.match?(%r{[\\/\x00-\x1f\x7f:]})
      return false if target.end_with?(' ', '.')
      return false unless File.basename(target) == target

      clean = target.sub(/[ .]+\z/, '')
      base = clean.split('.', 2).first.to_s.rstrip
      return false if WINDOWS_DEVICE_NAME.match?(base)

      ext = File.extname(target)
      ALLOWED_EXPORT_EXTENSIONS.any? { |allowed| ext.casecmp(allowed).zero? }
    end

    def safe_journal_entries?(entries)
      targets = []
      stages = []
      backups = []
      return false unless entries.all? do |entry|
        valid = entry.is_a?(Hash) && safe_journal_target?(entry['target']) &&
          entry['stage'].is_a?(String) && entry['stage'].match?(/\Astage-\d+\z/) &&
          entry['stage_sha256'].is_a?(String) && entry['stage_sha256'].match?(/\A[a-f0-9]{64}\z/) &&
          (entry['backup'].nil? || (entry['backup'].match?(/\Abackup-\d+\z/) &&
            entry['backup_sha256'].is_a?(String) && entry['backup_sha256'].match?(/\A[a-f0-9]{64}\z/)))
        next false unless valid

        targets << entry['target'].downcase
        stages << entry['stage']
        backups << entry['backup'] if entry['backup']
        true
      end
      targets.uniq.length == targets.length && stages.uniq.length == stages.length && backups.uniq.length == backups.length
    end

    def safe_transaction_contents?(transaction, entries)
      required = [JOURNAL_NAME] + entries.map { |entry| entry['backup'] }.compact
      # Only this exact temp name is ours; a broad *.tmp pattern would let an
      # unrelated file inside the directory block or survive recovery.
      optional = entries.map { |entry| entry['stage'] } + ["#{JOURNAL_NAME}.tmp"]
      restore_files = Dir.children(transaction).grep(/\Arestore-[a-f0-9]{12}\z/)
      allowed = required + optional + restore_files
      present = Dir.children(transaction)
      return false unless (required - present).empty? && (present - allowed).empty?

      return false unless present.all? do |name|
        path = File.join(transaction, name)
        File.file?(path) && !File.symlink?(path)
      end
      restore_hashes = entries.map { |entry| entry['backup_sha256'] }.compact
      restore_files.all? { |name| restore_hashes.include?(Digest::SHA256.file(File.join(transaction, name)).hexdigest) }
    rescue SystemCallError
      false
    end

    def temp_committed_state?(transaction, dir, entries, temp)
      return false unless File.file?(temp) && !File.symlink?(temp)

      temp_data = JSON.parse(File.binread(temp, 1024 * 1024))
      return false unless temp_data.is_a?(Hash) && temp_data['version'] == 2 &&
                          temp_data['state'] == 'committed' && temp_data['entries'] == entries

      entries.all? do |entry|
        target = File.join(dir, entry['target'])
        File.dirname(File.expand_path(target)) == File.expand_path(dir) &&
          File.file?(target) && !File.symlink?(target) &&
          Digest::SHA256.file(target).hexdigest == entry['stage_sha256']
      end
    rescue JSON::ParserError, SystemCallError
      false
    end

    def discard_journal_temp!(transaction)
      temp = File.join(transaction, "#{JOURNAL_NAME}.tmp")
      File.unlink(temp) if File.file?(temp) && !File.symlink?(temp)
    rescue SystemCallError
      nil
    end

    def rollback_transaction!(transaction, dir, entries)
      entries.reverse_each do |entry|
        raise IOError, "target pemulihan tidak valid: #{entry['target']}" unless safe_journal_target?(entry['target'])

        target = File.join(dir, entry['target'])
        next unless File.dirname(File.expand_path(target)) == File.expand_path(dir)

        backup = entry['backup'] && File.join(transaction, entry['backup'])
        stage = File.join(transaction, entry['stage'])
        staged_hash = entry['stage_sha256']
        backup_hash = entry['backup_sha256']
        stage_exists = File.file?(stage) && !File.symlink?(stage)
        backup_exists = backup && File.file?(backup) && !File.symlink?(backup)
        if backup && backup_exists && Digest::SHA256.file(backup).hexdigest == backup_hash
          if File.exist?(target)
            raise IOError, "target berubah selama pemulihan: #{target}" unless File.file?(target) && !File.symlink?(target)
            target_hash = Digest::SHA256.file(target).hexdigest
            next if target_hash == backup_hash
            raise IOError, "target berubah selama pemulihan: #{target}" unless target_hash == staged_hash
          end
          restore = File.join(transaction, "restore-#{SecureRandom.hex(6)}")
          FileUtils.copy_file(backup, restore)
          replace_file(restore, target)
        elsif backup
          raise IOError, "backup pemulihan tidak valid: #{backup}"
        elsif !stage_exists && File.exist?(target)
          raise IOError, "target berubah selama pemulihan: #{target}" unless File.file?(target) && !File.symlink?(target) &&
            Digest::SHA256.file(target).hexdigest == staged_hash
          File.unlink(target)
        end
      end
      FileUtils.remove_entry(transaction)
      true
    rescue StandardError => error
      raise IOError, "#{error.message} (salinan pemulihan: #{transaction})"
    end

    def replace_file(source, target)
      File.unlink(target) if File.file?(target)
      File.rename(source, target)
    end
  end
end
