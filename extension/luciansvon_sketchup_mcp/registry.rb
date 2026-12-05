# frozen_string_literal: true

# Load-order-independent plug-and-play registry for ecosystem SketchUp extensions.
module Luciansvon
  module SketchUpMcp
    module Registry
      PLUGIN_ID_PATTERN = /\A[a-z][a-z0-9_]{1,40}\z/.freeze
      TOOL_NAME_PATTERN = /\A[a-z][a-z0-9_]{1,60}\z/.freeze

      @plugins ||= {}
      @listeners ||= []

      module_function

      def register(spec)
        raise ArgumentError, 'Plugin spec must be a Hash.' unless spec.is_a?(Hash)

        id = fetch_field(spec, :id).to_s.strip
        raise ArgumentError, "Invalid ecosystem plugin id: #{id.inspect}" unless PLUGIN_ID_PATTERN.match?(id)

        name = fetch_field(spec, :name).to_s.strip
        raise ArgumentError, "Plugin #{id} must have a non-empty name." if name.empty?

        version = (fetch_field(spec, :version) || '0.1.0').to_s.strip
        description = fetch_field(spec, :description).to_s.strip
        on_model_changed = fetch_field(spec, :on_model_changed)
        open_panel = fetch_field(spec, :open_panel)
        source_dir = fetch_field(spec, :source_dir)&.to_s&.strip
        source_dir = nil if source_dir.nil? || source_dir.empty?
        on_reload = fetch_field(spec, :on_reload)

        raw_tools = Array(fetch_field(spec, :tools))
        tools = {}
        raw_tools.each do |tool|
          raise ArgumentError, "Each tool in #{id} must be a Hash." unless tool.is_a?(Hash)

          tname = fetch_field(tool, :name).to_s.strip
          raise ArgumentError, "Invalid tool name in #{id}: #{tname.inspect}" unless TOOL_NAME_PATTERN.match?(tname)

          handler = fetch_field(tool, :handler)
          raise ArgumentError, "Tool #{id}.#{tname} must provide a callable handler." unless handler.respond_to?(:call)

          tools[tname] = {
            name: tname,
            description: fetch_field(tool, :description).to_s.strip,
            writes_model: !!fetch_field(tool, :writes_model),
            auto_undo: fetch_field(tool, :auto_undo).nil? ? true : !!fetch_field(tool, :auto_undo),
            allow_in_edit_mode: !!fetch_field(tool, :allow_in_edit_mode),
            parameters: normalize_parameters(fetch_field(tool, :parameters)),
            handler: handler
          }
        end

        @plugins[id] = {
          id: id,
          name: name,
          version: version,
          description: description,
          on_model_changed: on_model_changed,
          open_panel: open_panel,
          source_dir: source_dir,
          on_reload: on_reload,
          tools: tools
        }

        notify_listeners
        true
      end

      def flush_queue
        queue = $BIMA_SKETCHUP_MCP_REGISTRY_QUEUE
        return 0 unless queue.is_a?(Array) && !queue.empty?

        count = 0
        until queue.empty?
          spec = queue.shift
          next unless spec.is_a?(Hash)

          begin
            register(spec)
            count += 1
          rescue StandardError => error
            warn "SketchUp MCP Registry failed to register queued plugin: #{error.message}"
          end
        end
        count
      end

      def registered?(plugin_id)
        flush_queue
        @plugins.key?(plugin_id.to_s)
      end

      def find_tool(plugin_id, tool_name)
        flush_queue
        plugin = @plugins[plugin_id.to_s]
        return nil unless plugin

        plugin[:tools][tool_name.to_s]
      end

      def list_plugins
        flush_queue
        @plugins.values.sort_by { |p| p[:id] }.map do |plugin|
          {
            'id' => plugin[:id],
            'name' => plugin[:name],
            'version' => plugin[:version],
            'description' => plugin[:description],
            'tools' => plugin[:tools].values.sort_by { |t| t[:name] }.map do |tool|
              {
                'name' => tool[:name],
                'description' => tool[:description],
                'writes_model' => tool[:writes_model],
                'parameters' => tool[:parameters]
              }
            end
          }
        end
      end

      def summary
        flush_queue
        @plugins.values.sort_by { |p| p[:id] }.map do |plugin|
          {
            'id' => plugin[:id],
            'name' => plugin[:name],
            'version' => plugin[:version],
            'tool_count' => plugin[:tools].length,
            'can_open_panel' => plugin[:open_panel].respond_to?(:call)
          }
        end
      end

      def open_plugin_panel(plugin_id)
        flush_queue
        id = plugin_id.to_s.strip
        unless PLUGIN_ID_PATTERN.match?(id)
          raise CommandError.new('invalid_arguments', 'ID pengaya tidak valid.')
        end

        plugin = @plugins[id]
        raise CommandError.new('plugin_not_installed', "Pengaya #{id} tidak terpasang.") unless plugin

        opener = plugin[:open_panel]
        raise CommandError.new('unsupported_action', "Pengaya #{plugin[:name]} tidak memiliki panel.") unless opener.respond_to?(:call)

        opener.call
        { 'opened' => true, 'plugin_id' => id }
      end

      def reload_plugins(plugin_ids = nil)
        flush_queue
        plugins_root = File.realpath(File.expand_path('..', __dir__)).tr('\\', '/')
        self_dir = File.realpath(__dir__).tr('\\', '/')
        discover_ecosystem_plugins(plugins_root, self_dir)

        targets = if plugin_ids.nil? || (plugin_ids.is_a?(Array) && plugin_ids.empty?)
                    @plugins.keys.sort
                  else
                    Array(plugin_ids).map do |pid|
                      id = pid.to_s.strip
                      unless PLUGIN_ID_PATTERN.match?(id)
                        raise CommandError.new('invalid_arguments', "ID pengaya tidak valid: #{id}")
                      end
                      raise CommandError.new('plugin_not_installed', "Pengaya #{id} tidak terpasang.") unless @plugins.key?(id)

                      id
                    end.uniq
                  end

        results = targets.map do |pid|
          plugin = @plugins[pid]
          source_dir = plugin[:source_dir].to_s.strip
          if source_dir.empty? || !File.directory?(source_dir)
            next({
              'id' => pid,
              'name' => plugin[:name],
              'status' => 'skipped',
              'files_loaded' => 0,
              'reason' => 'source_dir belum didaftarkan'
            })
          end

          real_dir = File.realpath(source_dir).tr('\\', '/')
          unless valid_plugin_source_dir?(real_dir, plugins_root, self_dir)
            next({
              'id' => pid,
              'name' => plugin[:name],
              'status' => 'skipped',
              'files_loaded' => 0,
              'reason' => 'source_dir harus berada di subdirektori Plugins SketchUp selain luciansvon_sketchup_mcp'
            })
          end

          files_to_load = reload_file_list(plugins_root, real_dir)
          begin
            prev_verbose = $VERBOSE
            $VERBOSE = nil
            files_to_load.each { |file| Kernel.load(file) }
            flush_queue
            updated = @plugins[pid] || plugin
            reload_cb = updated[:on_reload]
            reload_cb.call if reload_cb.respond_to?(:call)
            {
              'id' => pid,
              'name' => updated[:name],
              'status' => 'reloaded',
              'files_loaded' => files_to_load.length,
              'version' => updated[:version]
            }
          rescue StandardError => error
            {
              'id' => pid,
              'name' => plugin[:name],
              'status' => 'error',
              'files_loaded' => 0,
              'reason' => error.message
            }
          ensure
            $VERBOSE = prev_verbose
          end
        end

        notify_listeners
        results
      end

      def notify_model_changed(model, command)
        flush_queue
        @plugins.each_value do |plugin|
          cb = plugin[:on_model_changed]
          next unless cb.respond_to?(:call)

          cb.call(model, command)
        rescue StandardError => error
          warn "SketchUp MCP Registry on_model_changed failed for #{plugin[:id]}: #{error.message}"
        end
      end

      def on_registry_changed(&block)
        @listeners << block if block
      end

      def reset!
        @plugins.clear
        @listeners.clear
      end

      def notify_listeners
        @listeners.each do |listener|
          listener.call
        rescue StandardError
          nil
        end
      end

      def fetch_field(hash, sym)
        return hash[sym] if hash.key?(sym)

        hash[sym.to_s]
      end

      def normalize_parameters(raw)
        return {} unless raw.is_a?(Hash)

        raw.each_with_object({}) { |(k, v), acc| acc[k.to_s] = v.to_s }
      end

      def valid_plugin_source_dir?(real_dir, plugins_root, self_dir)
        return false if real_dir == plugins_root
        return false if real_dir == self_dir || real_dir.start_with?("#{self_dir}/")

        real_dir.start_with?("#{plugins_root}/")
      end

      def reload_file_list(plugins_root, real_dir)
        slug = File.basename(real_dir)
        root_loader = File.join(plugins_root, "#{slug}.rb")
        files = []
        files << root_loader if File.file?(root_loader) && !File.symlink?(root_loader)

        all_rb = Dir.glob(File.join(real_dir, '**', '*.rb'))
        main_files, non_main = all_rb.partition { |path| File.basename(path) == 'main.rb' }
        files.concat(non_main.sort)
        files.concat(main_files.sort)
        files
      end

      def plugin_dir_registered?(slug, candidate_real)
        return true if @plugins.key?(slug)

        @plugins.each_value.any? do |plugin|
          dir = plugin[:source_dir].to_s.strip
          next false if dir.empty? || !File.directory?(dir)

          real_dir = File.realpath(dir).tr('\\', '/')
          real_dir == candidate_real || real_dir.start_with?("#{candidate_real}/")
        rescue SystemCallError
          false
        end
      end

      def opt_in_ecosystem_dir?(candidate_real)
        Dir.glob(File.join(candidate_real, '**', '*.rb')).any? do |rb_path|
          File.file?(rb_path) && File.binread(rb_path).include?('$BIMA_SKETCHUP_MCP_REGISTRY_QUEUE')
        rescue StandardError
          false
        end
      end

      def discover_ecosystem_plugins(plugins_root, self_dir)
        return unless File.directory?(plugins_root)

        self_name = File.basename(self_dir)
        Dir.children(plugins_root).sort.each do |slug|
          next if slug.start_with?('.') || slug == self_name

          candidate = File.join(plugins_root, slug)
          next unless File.directory?(candidate) && !File.symlink?(candidate)

          candidate_real = File.realpath(candidate).tr('\\', '/')
          next if candidate_real == self_dir
          next if plugin_dir_registered?(slug, candidate_real)

          loader_file = File.join(plugins_root, "#{slug}.rb")
          next unless File.file?(loader_file) && !File.symlink?(loader_file)
          next unless opt_in_ecosystem_dir?(candidate_real)

          prev_verbose = $VERBOSE
          begin
            $VERBOSE = nil
            Kernel.load(loader_file)
            flush_queue
            unless plugin_dir_registered?(slug, candidate_real)
              main_file = File.join(candidate_real, 'main.rb')
              if File.file?(main_file) && !File.symlink?(main_file)
                Kernel.load(main_file)
                flush_queue
              end
            end
          rescue StandardError => error
            warn "SketchUp MCP Registry failed to discover #{slug}: #{error.message}"
          ensure
            $VERBOSE = prev_verbose
          end
        end
      end
    end
  end
end
