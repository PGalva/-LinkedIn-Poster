# frozen_string_literal: true

# History port (lib/linkedin_poster/history/memory.rb) backed by SQLite through ActiveRecord.
#
# This is the ONLY place that knows about the Suggestion model. It turns rows into
# Domain::HistoryEntry objects and ActiveRecord errors into History errors, so services
# and controllers never depend on the database. It passes the same contract test as
# History::Memory (test/integration/active_record_history_test.rb).
class ActiveRecordHistory
  FIELDS = (LinkedinPoster::Domain::HistoryEntry.members - %i[id created_at]).freeze

  def create(**attrs)
    to_entry(Suggestion.create!(attrs.slice(*FIELDS)))
  rescue ActiveRecord::RecordInvalid => e
    raise LinkedinPoster::ValidationError, e.record.errors.full_messages.join(", ")
  rescue ActiveRecord::ActiveRecordError => e
    raise LinkedinPoster::History::Error, "history storage failed: #{e.message}"
  end

  def find(id)
    record = Suggestion.find_by(id: Integer(id, exception: false))
    record && to_entry(record)
  rescue ActiveRecord::ActiveRecordError => e
    raise LinkedinPoster::History::Error, "history storage failed: #{e.message}"
  end

  def update(id, **attrs)
    record = Suggestion.find_by(id: Integer(id, exception: false)) or
      raise LinkedinPoster::History::NotFound, "no history entry with id #{id}"
    record.update!(attrs.slice(*FIELDS))
    to_entry(record)
  rescue ActiveRecord::RecordInvalid => e
    raise LinkedinPoster::ValidationError, e.record.errors.full_messages.join(", ")
  rescue ActiveRecord::ActiveRecordError => e
    raise LinkedinPoster::History::Error, "history storage failed: #{e.message}"
  end

  def since(time)
    Suggestion.where(created_at: time..).order(:created_at, :id).map { to_entry(_1) }
  rescue ActiveRecord::ActiveRecordError => e
    raise LinkedinPoster::History::Error, "history storage failed: #{e.message}"
  end

  def recent(limit:, kind: nil)
    scope = kind ? Suggestion.where(kind:) : Suggestion.all
    scope.order(created_at: :desc, id: :desc).limit(limit).map { to_entry(_1) }
  rescue ActiveRecord::ActiveRecordError => e
    raise LinkedinPoster::History::Error, "history storage failed: #{e.message}"
  end

  private

  def to_entry(record)
    LinkedinPoster::Domain::HistoryEntry.new(**record.attributes.symbolize_keys.slice(*LinkedinPoster::Domain::HistoryEntry.members))
  end
end
