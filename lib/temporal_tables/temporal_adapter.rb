# frozen_string_literal: true

require 'digest'

module TemporalTables
  module TemporalAdapter # rubocop:disable Metrics/ModuleLength
    def create_table(table_name, **options, &block)
      valid_options = options.except(:temporal, :temporal_bypass)

      super(table_name, **valid_options, &block)

      return if options[:temporal_bypass]

      auto_create_table =
        TemporalTables.create_by_default &&
        !TemporalTables.skipped_temporal_tables.include?(table_name.to_sym) &&
        table_name.to_s !~ /_h$/

      return unless options[:temporal] || auto_create_table

      add_temporal_table table_name, **options
    end

    def add_temporal_table(table_name, **options) # rubocop:disable Metrics/MethodLength, Metrics/AbcSize, Metrics/CyclomaticComplexity, Metrics/PerceivedComplexity
      create_table(
        temporal_name(table_name),
        # The live table's key options (id type, default, limit) must not reach history_id.
        **options.slice(:options, :comment, :charset, :collation, :force, :if_not_exists)
                 .merge(id: :bigint, primary_key: 'history_id', temporal_bypass: true)
      ) do |t|
        t.datetime :eff_from, null: false, limit: 6
        t.datetime :eff_to,   null: false, limit: 6, default: TemporalTables::END_OF_TIME
        t.datetime :eff_edited_from, limit: 6
        t.string :eff_edited_column
        t.column :eff_deleted_by, TemporalTables.updated_by_type if TemporalTables.add_updated_by_field

        columns(table_name).each do |c|
          column_options = { limit: c.limit, precision: c.precision, scale: c.scale, array: c.try(:array) }.compact
          column_type = c.type
          if column_type == :enum
            enum_type = c.sql_type_metadata.sql_type
            if t.respond_to?(:enum)
              column_options[:enum_type] = enum_type
            else
              column_type = enum_type
            end
          end

          t.column c.name, column_type, **column_options
        end
      end

      if TemporalTables.add_updated_by_field
        raise "#{table_name} updated_by column exists already" if column_exists?(table_name, :updated_by)

        change_table table_name do |t|
          t.column :updated_by, TemporalTables.updated_by_type
        end
      end

      original_primary_key = original_primary_key(table_name)
      temporal_table_index_name = index_name(temporal_name(table_name), [original_primary_key, :eff_to])
      if temporal_table_index_name.length > index_name_length
        temporal_table_index_name = truncated_index_name(temporal_table_index_name)
      end
      add_index temporal_name(table_name), [original_primary_key, :eff_to], name: temporal_table_index_name
      create_temporal_triggers table_name, original_primary_key
      create_temporal_indexes table_name
    end

    def remove_temporal_table(table_name)
      return unless table_exists?(temporal_name(table_name))

      drop_temporal_triggers table_name
      drop_table temporal_name(table_name)

      return unless TemporalTables.add_updated_by_field && column_exists?(table_name, :updated_by)

      remove_column table_name, :updated_by
    end

    def drop_table(table_name, **options)
      remove_temporal_table(table_name)

      super(table_name, **options)
    end

    def rename_table(name, new_name, **options)
      drop_temporal_triggers name if table_exists?(temporal_name(name))

      super(name, new_name, **options)

      return unless table_exists?(temporal_name(name))

      super(temporal_name(name), temporal_name(new_name), **options)
      rename_temporal_indexes name, new_name
      create_temporal_triggers new_name, original_primary_key(new_name)
    end

    # The history copies are named after the live indexes, which Rails renames
    # with the table, so rename_table's own index renaming misses them.
    def rename_temporal_indexes(name, new_name)
      indexes(new_name).each do |index|
        old_index_name = temporal_index_name(index_name(name, index.columns))
        next unless index_name_exists?(temporal_name(new_name), old_index_name)

        rename_index temporal_name(new_name), old_index_name, temporal_index_name(index.name)
      end
    end

    def add_column(table_name, column_name, type, **options)
      super(table_name, column_name, type, **options)

      return unless table_exists?(temporal_name(table_name))

      # the history copy of a generated column is a plain one
      history_type = type == :virtual ? options.fetch(:type) : type
      super temporal_name(table_name), column_name, history_type, **options.except(:null, :default, :type, :as, :stored)
      create_temporal_triggers table_name, original_primary_key(table_name)
    end

    def remove_columns(table_name, *column_names, **options)
      temporal = table_exists?(temporal_name(table_name))
      drop_updated_by_triggers table_name if temporal
      super(table_name, *column_names, **options)

      return unless temporal

      super temporal_name(table_name), *column_names, **options
      create_temporal_triggers table_name, original_primary_key(table_name)
    end

    def remove_column(table_name, column_name, type = nil, **options)
      temporal = table_exists?(temporal_name(table_name))
      drop_updated_by_triggers table_name if temporal
      super(table_name, column_name, type, **options)

      return unless temporal

      super temporal_name(table_name), column_name, type, **options
      create_temporal_triggers table_name, original_primary_key(table_name)
    end

    def change_column(table_name, column_name, type, **options) # rubocop:disable Metrics/MethodLength
      temporal = table_exists?(temporal_name(table_name))
      drop_updated_by_triggers table_name if temporal
      super(table_name, column_name, type, **options)

      return unless temporal

      super temporal_name(table_name), column_name, type, **options.except(:null, :default)
      if column_name.to_s == 'updated_by' && column_exists?(temporal_name(table_name), :eff_deleted_by)
        deleted_by_options = options.except(:null, :default, :using)
        # a using expression names updated_by
        deleted_by_options[:cast_as] = type if options[:using]
        super temporal_name(table_name), :eff_deleted_by, type, **deleted_by_options
      end
      # replaced functions drop the plans PostgreSQL cached with the old type
      create_temporal_triggers table_name, original_primary_key(table_name)
    end

    def rename_column(table_name, column_name, new_column_name)
      super(table_name, column_name, new_column_name)

      return unless table_exists?(temporal_name(table_name))

      super temporal_name(table_name), column_name, new_column_name
      create_temporal_triggers table_name, original_primary_key(table_name)
    end

    def add_index(table_name, column_name, **options)
      super(table_name, column_name, **options)

      return unless table_exists?(temporal_name(table_name))

      idx_name = temporal_index_name(options[:name] || index_name(table_name, column: column_name))
      super temporal_name(table_name), column_name, **options.except(:unique).merge(name: idx_name)
    end

    def remove_index(table_name, column_name = nil, **options)
      original_index_name = index_name_for_remove(table_name, column_name, options)
      super(table_name, column_name, **options)

      return unless table_exists?(temporal_name(table_name))

      idx_name = temporal_index_name(options[:name] || original_index_name)
      super temporal_name(table_name), column_name, name: idx_name
    end

    def create_temporal_indexes(table_name) # rubocop:disable Metrics/MethodLength
      indexes = ActiveRecord::Base.connection.indexes(table_name)

      indexes.each do |index|
        index_name = temporal_index_name(index.name)

        next if temporal_index_exists?(table_name, index_name)

        add_index(
          temporal_name(table_name),
          index.columns,
          # exclude unique constraints for temporal tables
          name: index_name,
          length: index.lengths,
          order: index.orders,
          using: index.using,
          opclass: index.opclasses
        )
      end
    end

    def temporal_name(table_name)
      "#{table_name}_h"
    end

    def create_temporal_triggers(_table_name, _primary_key)
      raise NotImplementedError, 'create_temporal_triggers is not implemented'
    end

    def drop_temporal_triggers(_table_name)
      raise NotImplementedError, 'drop_temporal_triggers is not implemented'
    end

    # Only PostgreSQL names the writer to the triggers.
    def with_updated_by(_updated_by)
      yield
    end

    # Only PostgreSQL has a trigger on the updated_by column, which refuses its
    # removal and type change; create_temporal_triggers makes it anew.
    def drop_updated_by_triggers(_table_name); end

    # Index names max out at 63 characters. If appending _h to the index name would surpass that limit,
    # we can trim the index name and append a deterministically generated 5 character hash as well as _h.
    def temporal_index_name(index_name)
      "#{index_name.length < 62 ? index_name : truncated_index_name(index_name, 2)}_h"
    end

    def truncated_index_name(index_name, required_padding = 0)
      max_length = index_name_length - required_padding
      index_name_hash = Digest::SHA1.base64digest(index_name.to_s)[0, 5]
      "#{index_name[0, max_length - 6]}_#{index_name_hash}"
    end

    def temporal_index_exists?(table_name, index_name)
      index_name_exists?(temporal_name(table_name), index_name)
    end

    def original_primary_key(table_name)
      original_primary_key = primary_key(table_name)
      raise 'temporal_adapter requires that the table has a single primary key' unless original_primary_key.is_a? String

      original_primary_key
    end
  end
end
