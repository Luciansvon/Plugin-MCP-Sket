
# frozen_string_literal: true

require 'weakref'
require_relative 'backend'
require_relative 'extractor'

module BimaPlugin_ecodraft
  module Workspace
    class Revision < Sketchup::ModelObserver
      attr_reader :number

      def initialize
        @number = 0
      end

      def increment(_model)
        @number += 1
      end

      alias onTransactionCommit increment
      alias onTransactionUndo increment
      alias onTransactionRedo increment
      alias onActivePathChanged increment
    end

    module_function

    def revisions
      @revisions ||= ObjectSpace::WeakMap.new
    end

    def revision(model)
      revisions[model] ||= Revision.new.tap { |observer| model.add_observer(observer) }
    end

    def guard(model)
      observer = revision(model)
      tick = observer.number
      -> { Sketchup.active_model.equal?(model) && observer.number == tick }
    end

    def document(model)
      return unless @document_owner&.weakref_alive? && @document_owner.__getobj__.equal?(model)

      @document
    end

    def remember(model, document)
      @document_owner = WeakRef.new(model)
      @document = Store.validate!(document)
    end

    def draft(model, scope, options)
      unless options.is_a?(Hash)
        raise Backend::Error.new('invalid_options', 'Opsi gambar harus berupa objek.')
      end

      current = guard(model)
      scene = Extractor.snapshot(model, scope: scope)
      options = { 'date' => Time.now.strftime('%Y-%m-%d') }.merge(options)
      Backend.start(model, { 'operation' => 'draft', 'scene' => scene, 'options' => options }, guard: current)
    end

    def export(model, document, options, path)
      Store.validate!(document)
      unless options.is_a?(Hash) && Store::FORMATS.include?(options['format'])
        raise Backend::Error.new('invalid_format', 'Pilih PDF, DXF, SVG, atau PNG.')
      end

      Backend.start(model, { 'operation' => 'export', 'document' => document, 'options' => options },
                    destination: path, guard: -> { Sketchup.active_model.equal?(model) })
    end

    def status(model, id, full: false, cache_document: true)
      state = Backend.status(model, id)
      result = state['result']
      if result && result['document']
        doc = result.fetch('document')
        remember(model, doc) if cache_document
        unless full
          state['result'] = {
            'project' => doc['project'], 'sheets' => doc['sheets'].map { |sheet| sheet.slice('id', 'title', 'width', 'height') },
            'warnings' => doc['warnings']
          }
        end
      end
      state
    end

    def select_part(model, source)
      key = source.to_s.split('/', 2).first.to_s.split('.')
      active = Array(model.active_path).map { |entity| entity.persistent_id.to_s }
      return false unless key.first(active.length) == active

      pid = Integer(key[active.length], exception: false)
      return false unless pid

      selected = model.find_entity_by_persistent_id(pid)
      return false unless selected && selected.valid?

      model.selection.clear
      model.selection.add(selected)
      true
    end
  end
end
