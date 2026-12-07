# frozen_string_literal: true

module TemporalTables
  # Writes updated_by onto the row itself with every INSERT and UPDATE, so the
  # trigger copies it into each history version, and names to the triggers
  # the writer of an UPDATE or DELETE that does not set it.
  module Whodunnit
    # Asks the schema cache rather than the history class, which would build
    # every history class its associations reach.
    def self.records?(model)
      TemporalTables.updated_by_proc && model.include?(Whodunnit) && model.column_names.include?('updated_by') &&
        model.connection_pool.with_connection do |connection|
          connection.schema_cache.data_source_exists?("#{model.table_name}_h")
        end
    end

    # For an UPDATE or DELETE that does not set updated_by itself; cast as a
    # save casts it.
    def self.writing(model, record = nil, &block)
      return yield unless records?(model)

      type = model.type_for_attribute('updated_by')
      writer = type.serialize(type.cast(TemporalTables.updated_by_proc.call(record)))
      model.connection_pool.with_connection do |connection|
        connection.with_updated_by(writer, &block)
      end
    end

    # update_column, too
    def update_columns(attributes)
      Whodunnit.writing(self.class, self) { super }
    end

    private

    def _create_record(*)
      _write_attribute('updated_by', TemporalTables.updated_by_proc.call(self)) if record_updated_by?

      super
    end

    # Reached only once all callbacks have run and a row is actually written,
    # touches included.
    def _update_row(attribute_names, attempted_action = 'update')
      return super unless record_updated_by?

      _write_attribute('updated_by', TemporalTables.updated_by_proc.call(self))
      # as optimistic locking does with its column, so dirty tracking takes it
      # for written rather than left pending
      @_touch_attr_names << 'updated_by' if attempted_action == 'touch'

      super(attribute_names | ['updated_by'], attempted_action)
    end

    # The delete trigger writes the writer into the version it closes.
    def _delete_row
      Whodunnit.writing(self.class, self) { super }
    end

    def record_updated_by?
      has_attribute?(:updated_by) && Whodunnit.records?(self.class)
    end
  end
end
