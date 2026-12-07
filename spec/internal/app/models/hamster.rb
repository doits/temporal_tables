# frozen_string_literal: true

class Hamster < ActiveRecord::Base
  self.primary_key = :uuid

  include TemporalTables::HistoryHook
  include TemporalTables::Whodunnit

  has_one :hamster_wheel, foreign_key: :hamster_uuid, inverse_of: :hamster, dependent: nil
end
