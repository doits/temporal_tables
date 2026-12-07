# frozen_string_literal: true

class SpellbookAuthor < ActiveRecord::Base
  include TemporalTables::HistoryHook
  include TemporalTables::Whodunnit

  belongs_to :spellbook
  belongs_to :person
end
