# frozen_string_literal: true

begin
  postgres = ActiveRecord::Base.connection.instance_of?(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter)
rescue NameError
  postgres = false
end

ActiveRecord::Schema.define do
  if postgres
    enable_extension 'pgcrypto'
    enable_extension 'pg_trgm'
    execute <<-SQL
      CREATE TYPE cat_breed AS ENUM ('ragdoll', 'persian', 'sphynx');
    SQL
  end

  create_table :covens, force: true do |t|
    t.string :name
  end
  add_temporal_table :covens

  create_table :people, temporal: true, force: true do |t|
    t.belongs_to :coven
    t.string :name
  end
  add_index :people, :name, unique: true

  create_table :familiars, temporal: true, force: true do |t|
    t.string :name
    t.string :species
    t.string :status
    t.integer :lock_version, null: false, default: 0
    t.timestamps
  end

  create_table :spellbooks, force: true do |t|
    t.string :title
    t.string :updated_by
  end

  create_table :spellbook_authors, temporal: true, force: true do |t|
    t.belongs_to :spellbook
    t.belongs_to :person
  end

  create_table :warts, temporal: true, force: true do |t|
    t.belongs_to :person
  end
  add_column :warts, :hairiness, :integer

  create_table :flying_machines, temporal: true, force: true do |t|
    t.belongs_to :person
    t.string :type
    t.string :model
  end
  add_index :flying_machines, :model, unique: true
  remove_index :flying_machines, :model

  create_table :cats, id: (postgres ? :uuid : :integer), temporal: true, force: true do |t|
    t.string :name
    t.string :color
    t.column :breed, (postgres ? :cat_breed : :string), null: false, default: 'ragdoll'
    t.string :nicknames, array: true if postgres
  end

  create_table :cat_lives, id: (postgres ? :uuid : :integer), temporal: true do |t|
    t.belongs_to :cat, type: (postgres ? :uuid : :integer)
    t.timestamp :started_at
    t.timestamp :ended_at
    t.string :death_reason
  end

  create_table :dogs, primary_key: 'dog_id', temporal: true do |t|
    t.string :name
  end
  add_index :dogs, :name, name: 'name_index_with_a_name_that_happens_to_be_exactly_63_chars_long'
  remove_index :dogs, name: :name_index_with_a_name_that_happens_to_be_exactly_63_chars_long

  create_table :a_very_very_very_very_very_long_table_name, temporal: true do |t|
    t.string :name
  end

  create_table :birds, id: (postgres ? :uuid : :integer), temporal: true, force: true do |t|
    t.string :name
  end

  create_table :nests, id: (postgres ? :uuid : :integer), temporal: true do |t|
    t.belongs_to :bird, type: (postgres ? :uuid : :integer)
    t.integer :height
  end

  if postgres
    create_table :hamsters, id: false do |t|
      t.column :uuid, :uuid, default: 'gen_random_uuid()'
      t.string :name
      t.index "((uuid)::text || ' '::text || (name)::text) gin_trgm_ops",
              name: :uuid_name_index_with_opclass_and_using, opclass: :gin_trgm_ops, using: :gin
    end
    execute 'ALTER TABLE hamsters ADD PRIMARY KEY (uuid);'
    add_temporal_table :hamsters
  else
    create_table :hamsters, primary_key: :uuid, temporal: true do |t|
      t.string :name
    end
  end

  create_table :hamster_wheels, id: (postgres ? :uuid : :integer), temporal: true do |t|
    t.column :hamster_uuid, (postgres ? :uuid : :bigint), null: false
    t.foreign_key :hamsters, column: :hamster_uuid, primary_key: :uuid
  end

  if postgres
    create_table :potions, temporal: true, force: true do |t|
      t.decimal :strength
      t.string :label
      t.json :recipe
      t.point :origin
      t.xml :effects
      t.datetime :updated_at
    end
  end
end
