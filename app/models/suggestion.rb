# frozen_string_literal: true

# A row in the suggestions table. Only ActiveRecordHistory touches this class:
# the rest of the app works with LinkedinPoster::Domain::HistoryEntry.
class Suggestion < ApplicationRecord
  validates :kind, inclusion: { in: LinkedinPoster::Domain::HistoryEntry::KINDS }
  validates :status, inclusion: { in: LinkedinPoster::Domain::HistoryEntry::STATUSES }
  validates :suggested_text, presence: true
end
