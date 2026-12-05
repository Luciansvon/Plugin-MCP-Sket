# frozen_string_literal: true

module Luciansvon
  module PaletteCraftSU
    class SelectionWatcher < Sketchup::SelectionObserver
      DELAY_SECONDS = 0.15

      class AppModels < Sketchup::AppObserver
        def initialize(selection_watcher)
          @selection_watcher = selection_watcher
        end

        def onOpenModel(_model)
          @selection_watcher.schedule
        end

        alias_method :onNewModel, :onOpenModel
        alias_method :onActivateModel, :onOpenModel
      end

      def initialize(&refresh)
        @refresh = refresh
        @app_models = AppModels.new(self)
      end

      def start
        @running = true
        Sketchup.add_observer(@app_models)
        follow_model(Sketchup.active_model)
      end

      def stop
        @running = false
        Sketchup.remove_observer(@app_models)
        UI.stop_timer(@timer) if @timer
        @timer = nil
        follow_model(nil)
      end

      def schedule
        return unless @running

        UI.stop_timer(@timer) if @timer
        @timer = UI.start_timer(DELAY_SECONDS, false) do
          @timer = nil
          if @running
            follow_model(Sketchup.active_model)
            @refresh.call
          end
        end
      end

      def onSelectionBulkChange(_selection)
        schedule
      end

      alias_method :onSelectionCleared, :onSelectionBulkChange

      def onSelectionAdded(_selection, _entity)
        schedule
      end

      alias_method :onSelectionRemoved, :onSelectionAdded
      # SketchUp documents this second spelling for older selection callbacks.
      alias_method :onSelectedRemoved, :onSelectionAdded

      private

      def follow_model(model)
        return if @model == model

        @selection&.remove_observer(self)
        @model = model
        @selection = model&.selection
        @selection&.add_observer(self)
      end
    end
  end
end
