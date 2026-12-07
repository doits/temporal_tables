# frozen_string_literal: true

class Spellbook < ActiveRecord::Base
  include TemporalTables::Whodunnit

  has_many :spellbook_authors, dependent: nil
  has_many :authors, through: :spellbook_authors, source: :person
end
