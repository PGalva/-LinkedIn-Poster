# frozen_string_literal: true

# The contract EVERY history store must pass (same idea as LLMContract for AI adapters).
# Included by test/history/memory_test.rb (History::Memory) and
# test/integration/active_record_history_test.rb (the SQLite store).
#
# The including test defines #store, returning a fresh, empty store.
module HistoryContract
  def new_comment(**overrides)
    store.create(kind: "comment", suggested_text: "Great point about design tokens.", angle: "question",
                 provider: "fake", post_url: "https://linkedin.com/feed/update/1", post_author: "Ana",
                 post_excerpt: "Design tokens...", **overrides)
  end

  def test_create_assigns_id_and_date
    entry = new_comment

    refute_nil entry.id
    assert_kind_of Time, entry.created_at
    assert_equal "suggested", entry.status
    assert_equal "Ana", entry.post_author
  end

  def test_find_returns_what_was_stored
    entry = new_comment

    assert_equal entry.suggested_text, store.find(entry.id).suggested_text
    assert_equal entry.id, store.find(entry.id.to_s).id # ids may arrive as strings from a URL
    assert_nil store.find(999_999)
  end

  def test_update_changes_only_what_is_given
    entry = new_comment
    updated = store.update(entry.id, status: "published", published_text: "Edited", kept_ratio: 0.5,
                                     published_at: Time.now)

    assert_equal "published", updated.status
    assert_equal "Edited", updated.published_text
    assert_in_delta 0.5, updated.kept_ratio
    assert_equal entry.suggested_text, updated.suggested_text
    assert_equal "published", store.find(entry.id).status
  end

  def test_update_unknown_id_raises_not_found
    assert_raises(LinkedinPoster::History::NotFound) { store.update(999_999, status: "published") }
  end

  def test_invalid_kind_is_rejected
    assert_raises(LinkedinPoster::ValidationError) { store.create(kind: "tweet", suggested_text: "x") }
  end

  def test_since_filters_by_creation_time
    entry = new_comment

    assert_equal [entry.id], store.since(entry.created_at - 60).map(&:id)
    assert_empty store.since(entry.created_at + 3600)
  end

  def test_recent_is_newest_first_and_filters_by_kind
    first = new_comment
    post = store.create(kind: "post", suggested_text: "My post", idea: "an idea")
    last = new_comment

    assert_equal [last.id, post.id, first.id], store.recent(limit: 10).map(&:id)
    assert_equal [post.id], store.recent(limit: 10, kind: "post").map(&:id)
    assert_equal 1, store.recent(limit: 1).size
  end
end
