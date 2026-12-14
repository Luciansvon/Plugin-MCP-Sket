# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require 'json'
require_relative '../src/sket_cnc/backend'
require_relative '../src/sket_cnc/exporter'

class SketCncIoTest < Minitest::Test
  Backend = BimaPlugin_sket_cnc::Backend
  Exporter = BimaPlugin_sket_cnc::Exporter

  def setup
    Backend.instance_variable_set(:@job, nil)
    Backend.instance_variable_set(:@cleanup_attempts, {})
  end

  def teardown
    Backend.instance_variable_set(:@job, nil)
    Backend.instance_variable_set(:@cleanup_attempts, {})
  end

  def test_hot_reload_upgrades_old_job_and_keeps_prior_response_readable
    previous = Backend.send(:remove_const, :Job)
    legacy = Struct.new(:id, :owner, :directory, :pid, :deadline, :state, :stop_reason, :detail, keyword_init: true)
    Backend.const_set(:Job, legacy)
    Dir.mktmpdir do |dir|
      job = legacy.new(id: 'old', owner: 'panel', directory: dir, pid: 123, state: 'running')
      Backend.instance_variable_set(:@job, job)
      File.binwrite(File.join(dir, 'response.json'), JSON.generate(schema_version: 1, job_id: 'old',
                                                                state: 'succeeded', result: { ok: true }))
      load File.expand_path('../src/sket_cnc/backend.rb', __dir__)
      assert_equal 'new.tmp', Backend::Job.new(response_path: 'new.tmp').response_path
      Backend.apply_response!
      assert_equal 'succeeded', job.state
      assert_equal({ 'ok' => true }, job.detail)
      upgraded = Backend::Job
      load File.expand_path('../src/sket_cnc/backend.rb', __dir__)
      assert_same upgraded, Backend::Job
    end
  ensure
    Backend.send(:remove_const, :Job) if Backend.const_defined?(:Job, false)
    Backend.const_set(:Job, previous)
  end

  def test_empty_and_nil_size_response_fail_cleanly
    Dir.mktmpdir('sket-cnc-response-') do |dir|
      path = File.join(dir, 'empty.json')
      File.binwrite(path, '')
      error = assert_raises(Backend::Error) { Backend.read_response_file(path) }
      assert_equal 'invalid_response', error.code

      File.stub(:size, nil) do
        File.stub(:binread, ->(*) { flunk 'must validate size before reading' }) do
          error = assert_raises(Backend::Error) { Backend.read_response_file(path) }
          assert_equal 'invalid_response', error.code
        end
      end
    end
  end

  def test_async_job_finishes_once_and_accepts_equal_owner_strings
    Dir.mktmpdir('sket-cnc-job-') do |dir|
      response = { 'schema_version' => Backend::SCHEMA_VERSION, 'job_id' => 'job-1',
                   'state' => 'succeeded', 'result' => { 'ok' => true } }
      job_dir = File.join(dir, 'job')
      Dir.mkdir(job_dir)
      response_path = File.join(job_dir, 'response.json.abc123.tmp')
      File.binwrite(response_path, JSON.generate(response))
      job = Backend::Job.new(id: 'job-1', owner: +'panel-owner', directory: job_dir,
                             response_path: response_path, pid: 42, state: 'running')
      Backend.instance_variable_set(:@job, job)

      assert_same job, Backend.find_job(+'panel-owner', +'job-1')
      Backend.finish(true)
      Backend.finish(true)
      assert_equal 'succeeded', job.state
      assert_equal({ 'ok' => true }, job.detail)
      assert_nil job.pid
      refute Dir.exist?(job_dir)
    end
  end

  def test_owner_from_another_model_is_rejected
    job = Backend::Job.new(id: 'job-2', owner: Object.new, directory: 'unused', state: 'running')
    Backend.instance_variable_set(:@job, job)
    error = assert_raises(Backend::Error) { Backend.find_job(Object.new, 'job-2') }
    assert_equal 'unknown_job', error.code
  end

  def test_concurrent_starts_leave_exactly_one_active_job
    gate = Queue.new
    Backend.stub(:worker_image!, 'MZ') do
      Process.stub(:spawn, ->(*) { 4242 }) do
        wait_calls = 0
        Process.stub(:waitpid2, ->(pid, _flags) {
          wait_calls += 1
          wait_calls == 1 ? nil : [pid, nil]
        }) do
          Process.stub(:kill, ->(*) { 1 }) do
            workers = %w[one two].map do |operation|
              Thread.new do
                gate << :ready
                Backend.start('panel', { 'op' => operation })
              rescue Backend::Error => error
                error.code
              end
            end
            workers.length.times { gate.pop }
            results = workers.map(&:value)
            assert_equal 1, results.count { |result| result.is_a?(Hash) && result['state'] == 'running' }
            assert_equal 1, results.count('backend_busy')
            assert_equal 'running', Backend.instance_variable_get(:@job).state
          end
        end
      end
    ensure
      Backend.cancel_current
    end
  end

  def test_spawn_failure_cleans_partial_job_directory
    Backend.stub(:worker_image!, 'MZ') do
      Process.stub(:spawn, ->(*) { raise Errno::EACCES }) do
        error = assert_raises(Backend::Error) { Backend.start('panel', { 'op' => 'fail' }) }
        assert_equal 'backend_launch_failed', error.code
        assert_nil Backend.instance_variable_get(:@job)
      end
    end
  end

  def test_cleanup_removes_only_owned_files_including_nonce_response
    Dir.mktmpdir('sket-cnc-cleanup-') do |root|
      dir = File.join(root, 'job')
      Dir.mkdir(dir)
      %w[worker.exe request.json response.json.abcdef0123456789.tmp
         response.json.abcdef0123456789.tmp.1234-99999.tmp unrelated.txt].each do |name|
        File.binwrite(File.join(dir, name), 'x')
      end
      refute Backend.cleanup(dir)
      assert_equal ['unrelated.txt'], Dir.children(dir)
    end
  end

  def test_export_rolls_back_second_failure_with_old_and_new_files
    Dir.mktmpdir('sket-cnc-export-') do |dir|
      first = File.join(dir, 'cabinet_lembar1_sisi_atas.nc')
      second = File.join(dir, 'cabinet_lembar1_sisi_bawah.nc')
      File.binwrite(first, 'old-first')
      original_rename = File.method(:rename)
      injected = false
      File.stub(:rename, lambda { |source, target|
        if target == second && !injected
          injected = true
          raise Errno::ENOSPC
        end
        original_rename.call(source, target)
      }) do
        assert_raises(Errno::ENOSPC) do
          Exporter.export_gcode(base_path: first, gcode_files: gcode_pair)
        end
      end
      assert_equal 'old-first', File.binread(first)
      refute File.exist?(second)
      assert_equal [File.basename(first)], Dir.children(dir)
    end
  end

  def test_existing_files_are_restored_after_permission_failure
    Dir.mktmpdir('sket-cnc-export-existing-') do |dir|
      first = File.join(dir, 'cabinet_lembar1_sisi_atas.nc')
      second = File.join(dir, 'cabinet_lembar1_sisi_bawah.nc')
      File.binwrite(first, 'before-first')
      File.binwrite(second, 'before-second')
      original_rename = File.method(:rename)
      injected = false
      File.stub(:rename, lambda { |source, target|
        if target == second && !injected
          injected = true
          raise Errno::EACCES
        end
        original_rename.call(source, target)
      }) do
        assert_raises(Errno::EACCES) do
          Exporter.export_gcode(base_path: first, gcode_files: gcode_pair)
        end
      end
      assert_equal 'before-first', File.binread(first)
      assert_equal 'before-second', File.binread(second)
      assert_equal %w[cabinet_lembar1_sisi_atas.nc cabinet_lembar1_sisi_bawah.nc].sort, Dir.children(dir).sort
    end
  end

  def test_case_insensitive_duplicate_suffixes_are_rejected_without_creating_folder
    Dir.mktmpdir('sket-cnc-preflight-') do |root|
      missing = File.join(root, 'not-created', 'part_lembar1_sisi_atas.nc')
      files = gcode_pair
      files[1]['filename_hint'] = 'part_lembar1_sisi_ATAS.nc'
      assert_raises(ArgumentError) { Exporter.export_gcode(base_path: missing, gcode_files: files) }
      refute File.exist?(File.dirname(missing))
    end
  end

  def test_rejects_unc_ads_and_devices_without_creating_target_folder
    Dir.mktmpdir('sket-cnc-invalid-path-') do |root|
      ["//server/share/a.nc", File.join(root, 'bad.nc:stream'), File.join(root, 'CON.nc')].each do |path|
        assert_raises(ArgumentError) { Exporter.validate_target!(path, Exporter::GCODE_EXTENSIONS) }
      end
      error = assert_raises(ArgumentError) { Exporter.validate_target!("//./C:/bad.nc") }
      assert_match(/Prefix path perangkat/, error.message)
      refute File.exist?(File.join(root, 'missing'))
    end
  end

  def test_recovery_journal_rolls_back_interrupted_publish_before_retry
    Dir.mktmpdir('sket-cnc-recovery-') do |dir|
      old_path = File.join(dir, 'old.nc')
      new_path = File.join(dir, 'new.nc')
      transaction = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'a' * 24}")
      Dir.mkdir(transaction)
      File.binwrite(old_path, 'partially-published')
      File.binwrite(File.join(transaction, 'backup-0'), 'original')
      entries = [
        { 'target' => 'old.nc', 'backup' => 'backup-0', 'stage' => 'stage-0',
          'stage_sha256' => Digest::SHA256.hexdigest('partially-published'),
          'backup_sha256' => Digest::SHA256.hexdigest('original') },
        { 'target' => 'new.nc', 'backup' => nil, 'stage' => 'stage-1',
          'stage_sha256' => Digest::SHA256.hexdigest('partially-published-new'), 'backup_sha256' => nil }
      ]
      File.binwrite(new_path, 'partially-published-new')
      File.binwrite(File.join(transaction, Exporter::JOURNAL_NAME),
                    JSON.generate('version' => 2, 'state' => 'committing', 'entries' => entries))

      Exporter.export_dxf(path: File.join(dir, 'retry.dxf'), dxf_content: "0\nSECTION\n")
      assert_equal 'original', File.binread(old_path)
      refute File.exist?(new_path)
      assert File.file?(File.join(dir, 'retry.dxf'))
      refute File.exist?(transaction)
    end
  end

  def test_recovery_rejects_journal_target_outside_export_dir
    Dir.mktmpdir('sket-cnc-traversal-') do |root|
      dir = File.join(root, 'export')
      Dir.mkdir(dir)
      victim = File.join(root, 'victim.nc')
      sentinel = 'SENTINEL'
      File.binwrite(victim, sentinel)

      tx = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'f' * 24}")
      Dir.mkdir(tx)
      entries = [
        { 'target' => '../victim.nc', 'backup' => nil, 'stage' => 'stage-0',
          'stage_sha256' => Digest::SHA256.hexdigest(sentinel), 'backup_sha256' => nil }
      ]
      File.binwrite(File.join(tx, Exporter::JOURNAL_NAME),
                    JSON.generate('version' => 2, 'state' => 'committing', 'entries' => entries))

      refute Exporter.send(:safe_journal_entries?, entries)
      assert_raises(IOError) { Exporter.send(:recover_transactions!, dir) }
      assert_equal sentinel, File.binread(victim)
    end
  end

  def test_unknown_empty_or_partial_staging_is_preserved
    Dir.mktmpdir('sket-cnc-unknown-stage-') do |dir|
      transaction = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'b' * 24}")
      Dir.mkdir(transaction)
      File.binwrite(File.join(transaction, 'user-data.txt'), 'keep')

      Exporter.export_dxf(path: File.join(dir, 'retry.dxf'), dxf_content: "0\nSECTION\n")

      assert_equal 'keep', File.binread(File.join(transaction, 'user-data.txt'))
      assert File.file?(File.join(dir, 'retry.dxf'))
    end
  end

  def test_recovery_removes_journal_temp_but_preserves_unrelated_staging
    Dir.mktmpdir('sket-cnc-temp-recovery-') do |dir|
      owned = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'c' * 24}")
      Dir.mkdir(owned)
      entries = [
        { 'target' => 'gone.nc', 'backup' => nil, 'stage' => 'stage-0',
          'stage_sha256' => Digest::SHA256.hexdigest('payload'), 'backup_sha256' => nil }
      ]
      File.binwrite(File.join(owned, Exporter::JOURNAL_NAME),
                    JSON.generate('version' => 2, 'state' => 'committed', 'entries' => entries))
      File.binwrite(File.join(owned, "#{Exporter::JOURNAL_NAME}.tmp"), 'leftover')

      unknown = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'d' * 24}")
      Dir.mkdir(unknown)
      File.binwrite(File.join(unknown, 'user-data.txt'), 'keep')

      Exporter.export_dxf(path: File.join(dir, 'retry.dxf'), dxf_content: "0\nSECTION\n")

      refute Dir.exist?(owned)
      assert_equal 'keep', File.binread(File.join(unknown, 'user-data.txt'))
      assert File.file?(File.join(dir, 'retry.dxf'))
    end
  end

  def test_recovery_preserves_export_when_crash_happened_after_committed_temp_fsync
    Dir.mktmpdir('sket-cnc-committed-temp-') do |dir|
      target = File.join(dir, 'cabinet_lembar1_sisi_atas.nc')
      new_bytes = "G21\nG0 Z5.000\nM30\n"
      old_bytes = "G21\nM30\n"
      File.binwrite(target, new_bytes)

      tx = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'e' * 24}")
      Dir.mkdir(tx)
      File.binwrite(File.join(tx, 'backup-0'), old_bytes)
      entries = [
        { 'target' => 'cabinet_lembar1_sisi_atas.nc', 'backup' => 'backup-0', 'stage' => 'stage-0',
          'stage_sha256' => Digest::SHA256.hexdigest(new_bytes),
          'backup_sha256' => Digest::SHA256.hexdigest(old_bytes) }
      ]
      File.binwrite(File.join(tx, Exporter::JOURNAL_NAME),
                    JSON.generate('version' => 2, 'state' => 'committing', 'entries' => entries))
      File.binwrite(File.join(tx, "#{Exporter::JOURNAL_NAME}.tmp"),
                    JSON.generate('version' => 2, 'state' => 'committed', 'entries' => entries))

      Exporter.export_dxf(path: File.join(dir, 'retry.dxf'), dxf_content: "0\nSECTION\n")

      assert_equal new_bytes, File.binread(target)
      refute Dir.exist?(tx)
    end
  end

  def test_dxf_byte_count_uses_encoded_utf8_bytes
    Dir.mktmpdir('sket-cnc-dxf-') do |dir|
      result = Exporter.export_dxf(path: File.join(dir, 'part.dxf'), dxf_content: "0\nÃ˜\n")
      assert_equal File.binread(result['path']).bytesize, result['bytes']
    end
  end

  def test_recovery_rejects_disallowed_extension_and_device_names_r07
    Dir.mktmpdir('sket-cnc-journal-ext-') do |dir|
      ['drawing.skp', 'CON.nc', 'job.nc:ads'].each do |bad_target|
        entries = [
          { 'target' => bad_target, 'backup' => nil, 'stage' => 'stage-0',
            'stage_sha256' => Digest::SHA256.hexdigest('x'), 'backup_sha256' => nil }
        ]
        refute Exporter.send(:safe_journal_entries?, entries), "#{bad_target} should be rejected"
      end

      skp_file = File.join(dir, 'drawing.skp')
      File.binwrite(skp_file, 'SKP-MODEL-BYTES')
      tx = File.join(dir, "#{Exporter::TRANSACTION_PREFIX}#{'1' * 24}")
      Dir.mkdir(tx)
      bad_entries = [
        { 'target' => 'drawing.skp', 'backup' => nil, 'stage' => 'stage-0',
          'stage_sha256' => Digest::SHA256.hexdigest('SKP-MODEL-BYTES'), 'backup_sha256' => nil }
      ]
      File.binwrite(File.join(tx, Exporter::JOURNAL_NAME),
                    JSON.generate('version' => 2, 'state' => 'committing', 'entries' => bad_entries))
      assert_raises(IOError) { Exporter.send(:recover_transactions!, dir) }
      assert_equal 'SKP-MODEL-BYTES', File.binread(skp_file)
    end
  end

  private

  def gcode_pair
    [
      { 'side' => 'top', 'filename_hint' => 'cabinet_lembar1_sisi_atas.nc', 'line_count' => 2, 'content' => "G21\nM30\n" },
      { 'side' => 'bottom', 'filename_hint' => 'cabinet_lembar1_sisi_bawah.nc', 'line_count' => 2, 'content' => "G21\nM30\n" }
    ]
  end
end
