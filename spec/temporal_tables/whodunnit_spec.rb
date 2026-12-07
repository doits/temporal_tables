# frozen_string_literal: true

require 'spec_helper'

describe TemporalTables::Whodunnit do
  before { Current.user = 'Agatha' }

  it 'records updated_by without building the history class' do
    familiar = Familiar.create!(name: 'Greebo')
    Current.user = 'Magrat'
    familiar.update!(name: 'Greebo the Second')

    expect(familiar.reload.updated_by).to eq('Magrat')
    expect(ActiveRecord::Base.connection.select_values('select updated_by from familiars_h order by eff_from'))
      .to eq(%w[Agatha Magrat])
    expect(Object.const_defined?(:FamiliarHistory)).to be(false)
  end

  it 'leaves updated_by alone on a table without history' do
    spellbook = Spellbook.create!(title: 'The Octavo', updated_by: 'the Librarian')
    spellbook.update!(title: 'The Necrotelicomnicon')

    expect(spellbook.reload.updated_by).to eq('the Librarian')
  end

  # rubocop:disable Rails/SkipsModelValidations
  describe 'an UPDATE or DELETE that does not set updated_by' do
    let!(:greebo) { Familiar.create!(name: 'Greebo') }
    let!(:you) { Familiar.create!(name: 'You') }

    before { skip 'PostgreSQL only' unless TemporalTables::DatabaseHelper.adapter_name == 'postgresql' }

    def deleters
      ActiveRecord::Base.connection.select_rows(<<~SQL)
        select name, eff_deleted_by from familiars_h where eff_to < '#{TemporalTables::END_OF_TIME}' order by name
      SQL
    end

    def writers
      ActiveRecord::Base.connection.select_rows(<<~SQL)
        select name, updated_by from familiars_h where eff_to = '#{TemporalTables::END_OF_TIME}' order by name
      SQL
    end

    def delete_you_by_sql
      ActiveRecord::Base.connection.execute "delete from familiars where id = #{you.id}"
    end

    def rename_you_by_sql
      ActiveRecord::Base.connection.execute "update familiars set name = 'You Bastard' where id = #{you.id}"
    end

    it 'names the writer of update_columns, on the record too' do
      Current.user = 'Magrat'
      greebo.update_columns(name: 'Greebo the Second')

      expect(greebo.updated_by).to eq('Magrat')
      expect(writers).to eq([['Greebo the Second', 'Magrat'], %w[You Agatha]])
    end

    it 'names the writer of an update_all' do
      Current.user = 'Magrat'
      Familiar.where(id: you.id).update_all("name = 'You Bastard'")

      expect(writers).to eq([%w[Greebo Agatha], ['You Bastard', 'Magrat']])
    end

    it 'stores nil for an update_all without a user' do
      Current.user = nil
      Familiar.update_all(status: 'published')

      expect(writers).to eq([['Greebo', nil], ['You', nil]])
    end

    it 'stores nil for raw SQL after an update_all in the same transaction' do
      ActiveRecord::Base.transaction do
        Familiar.where(id: greebo.id).update_all(status: 'published')
        rename_you_by_sql
      end

      expect(writers).to eq([%w[Greebo Agatha], ['You Bastard', nil]])
    end

    it 'stores nil for raw SQL after an update_all that raised before its statement' do
      ActiveRecord::Base.transaction do
        expect { Familiar.update_all({}) }.to raise_error(ArgumentError)
        rename_you_by_sql
      end

      expect(writers).to eq([%w[Greebo Agatha], ['You Bastard', nil]])
    end

    it 'records who destroyed or deleted the record' do
      Current.user = 'Magrat'
      greebo.destroy!
      Current.user = 'Nanny Ogg'
      you.delete

      expect(deleters).to eq([%w[Greebo Magrat], ['You', 'Nanny Ogg']])
    end

    it 'records who deleted the rows of a delete_all' do
      Current.user = 'Magrat'
      Familiar.delete_all

      expect(deleters).to eq([%w[Greebo Magrat], %w[You Magrat]])
    end

    it 'records who removed the join row of a has_many :through' do
      spellbook = Spellbook.create!(title: 'The Octavo', authors: [Person.create!(name: 'Rincewind')])
      Current.user = 'Magrat'
      spellbook.authors = []

      expect(ActiveRecord::Base.connection.select_values('select eff_deleted_by from spellbook_authors_h'))
        .to eq(['Magrat'])
    end

    it 'records nil without a user' do
      Current.user = nil
      greebo.destroy!

      expect(deleters).to eq([['Greebo', nil]])
    end

    it 'records nil for raw SQL after a destroy in the same transaction' do
      ActiveRecord::Base.transaction do
        greebo.destroy!
        delete_you_by_sql
      end

      expect(deleters).to eq([%w[Greebo Agatha], ['You', nil]])
    end

    it 'records nil for raw SQL after a destroy that raised' do
      hamster = Hamster.create!(name: 'Fluffy')
      HamsterWheel.create!(hamster: hamster)

      ActiveRecord::Base.transaction do
        expect { ActiveRecord::Base.transaction(requires_new: true) { hamster.destroy! } }
          .to raise_error(ActiveRecord::InvalidForeignKey)
        delete_you_by_sql
      end

      expect(deleters).to eq([['You', nil]])
    end
  end
  # rubocop:enable Rails/SkipsModelValidations
end
