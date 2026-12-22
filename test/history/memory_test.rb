# frozen_string_literal: true

require_relative "../test_helper"
require_relative "history_contract"

class MemoryHistoryTest < Minitest::Test
  include TestSupport
  include HistoryContract

  # Each call to the clock is one second later, so "newest first" is deterministic.
  def store
    @store ||= begin
      tick = Time.new(2026, 12, 22, 10, 0, 0)
      History::Memory.new(clock: -> { tick += 1 })
    end
  end
end

class KeptRatioTest < Minitest::Test
  include TestSupport

  def ratio(suggested, published) = Text::KeptRatio.new.call(suggested, published)

  def test_posted_as_suggested
    assert_in_delta 1.0, ratio("Great point about tokens.", "Great point about tokens.")
  end

  def test_order_and_case_do_not_matter
    assert_in_delta 1.0, ratio("Tokens matter a lot", "a lot, TOKENS matter")
  end

  def test_rewritten_text_keeps_little
    assert_in_delta 0.25, ratio("one two three four", "one five six seven")
  end

  def test_repeated_words_count_once_each
    assert_in_delta 0.5, ratio("very very good day", "very good")
  end

  def test_empty_suggestion
    assert_in_delta 0.0, ratio("", "anything")
  end
end

class HistoryServicesTest < Minitest::Test
  include TestSupport

  def setup
    @now = Time.new(2026, 12, 22, 15, 0, 0)
    clock_time = @now
    @history = History::Memory.new(clock: -> { clock_time })
    @set_clock = ->(t) { clock_time = t }
  end

  def suggestion = Domain::CommentSuggestion.new(text: "Which tokens did you start with?", angle: "Question", provider: "fake")

  def test_records_a_comment_with_the_post_it_answers
    entry = Services::RecordSuggestion.new(history: @history).comment(post: captured_post, suggestion:)

    assert_equal "comment", entry.kind
    assert_equal "Which tokens did you start with?", entry.suggested_text
    assert_equal "Ana Recrutadora", entry.post_author
    assert_equal "https://linkedin.com/feed/update/1", entry.post_url
    assert_match(/design system/, entry.post_excerpt)
  end

  def test_long_posts_are_stored_as_an_excerpt
    long = Domain::CapturedPost.new(text: "word " * 200, author: "A")
    entry = Services::RecordSuggestion.new(history: @history).comment(post: long, suggestion:)

    assert_operator entry.post_excerpt.length, :<=, Services::RecordSuggestion::EXCERPT_CHARS
    assert entry.post_excerpt.end_with?("…")
  end

  def test_records_a_post_with_its_idea
    brief = Domain::PostBrief.new(idea: "Why I moved from backend to UX")
    generated = Domain::GeneratedPost.new(body: "Body", hashtags: ["#UX"], provider: "fake")
    entry = Services::RecordSuggestion.new(history: @history).post(brief:, generated:)

    assert_equal "post", entry.kind
    assert_equal "Body\n\n#UX", entry.suggested_text
    assert_equal "Why I moved from backend to UX", entry.idea
  end

  # Storage is a bonus: a broken database must not cost you the suggestion.
  def test_storage_failure_returns_nil_and_logs
    broken = Object.new
    def broken.create(**) = raise(LinkedinPoster::History::Error, "disk full")
    logged = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |msg| logged << msg }

    result = Services::RecordSuggestion.new(history: broken, logger:).comment(post: captured_post, suggestion:)

    assert_nil result
    assert_match(/disk full/, logged.first)
  end

  def test_publish_stores_your_text_and_how_much_you_kept
    entry = Services::RecordSuggestion.new(history: @history).comment(post: captured_post, suggestion:)
    published = Services::PublishSuggestion.new(history: @history, clock: -> { @now })
                                           .call(id: entry.id, text: "Which tokens did you start with, and why?")

    assert published.published?
    assert_equal "Which tokens did you start with, and why?", published.published_text
    assert_in_delta 1.0, published.kept_ratio
    assert_equal @now, published.published_at
  end

  def test_publishing_twice_keeps_the_first_date
    entry = @history.create(kind: "comment", suggested_text: "Hi there")
    service = Services::PublishSuggestion.new(history: @history, clock: -> { @now })
    service.call(id: entry.id, text: "Hi there")
    later = Services::PublishSuggestion.new(history: @history, clock: -> { @now + 3600 })
                                       .call(id: entry.id, text: "Hi there!")

    assert_equal @now, later.published_at
    assert_equal "Hi there!", later.published_text
  end

  def test_publish_needs_text
    entry = @history.create(kind: "comment", suggested_text: "Hi")

    assert_raises(ValidationError) { Services::PublishSuggestion.new(history: @history).call(id: entry.id, text: "  ") }
  end

  def test_publish_unknown_id
    assert_raises(History::NotFound) { Services::PublishSuggestion.new(history: @history).call(id: 42, text: "x") }
  end

  def test_stats_for_the_last_days
    @set_clock.call(@now - (2 * 86_400)) # two days ago
    old = @history.create(kind: "comment", suggested_text: "a b c d", angle: "Question")
    @set_clock.call(@now - (30 * 86_400)) # outside the window
    @history.create(kind: "comment", suggested_text: "ignored")
    @set_clock.call(@now)
    @history.create(kind: "comment", suggested_text: "e f", angle: "experience")
    post = @history.create(kind: "post", suggested_text: "post")

    publish = Services::PublishSuggestion.new(history: @history, clock: -> { @now })
    publish.call(id: old.id, text: "a b")      # kept 0.5
    publish.call(id: post.id, text: "post")    # kept 1.0

    stats = Services::HistoryStats.new(history: @history, clock: -> { @now }).call(days: 7)

    assert_equal({ suggested: 2, published: 1 }, stats[:comments])
    assert_equal({ suggested: 1, published: 1 }, stats[:posts])
    assert_in_delta 0.67, stats[:publish_rate]
    assert_in_delta 0.75, stats[:avg_kept]
    assert_equal [{ angle: "question", suggested: 1, published: 1 }, { angle: "experience", suggested: 1, published: 0 }],
                 stats[:angles]
    assert_equal 7, stats[:daily].size
    assert_equal({ date: "2026-12-22", suggested: 2, published: 1 }, stats[:daily].last)
    assert_equal({ date: "2026-12-20", suggested: 1, published: 1 }, stats[:daily][-3])
  end

  def test_stats_with_no_history
    stats = Services::HistoryStats.new(history: @history, clock: -> { @now }).call

    assert_equal({ suggested: 0, published: 0 }, stats[:comments])
    assert_nil stats[:publish_rate]
    assert_nil stats[:avg_kept]
  end
end
