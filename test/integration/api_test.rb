# frozen_string_literal: true

# End-to-end tests of the Rails API, offline: the Fake adapter answers.
ENV["RAILS_ENV"] = "test"
ENV["LLM_PROVIDER"] = "fake"
ENV["PROFILE_PATH"] = File.expand_path("../../config/profile.example.yml", __dir__)

require_relative "../../config/environment"
require "rails/test_help"

class ApiTest < ActionDispatch::IntegrationTest
  test "health reports the configured provider" do
    get "/health"

    assert_response :success
    assert_equal "fake", response.parsed_body["provider"]
  end

  test "suggests a comment" do
    post "/comments/suggest", params: { post: { text: "We're hiring a UX Designer", author: "Ana" } }, as: :json

    assert_response :success
    assert_match "[offline]", response.parsed_body["text"]
  end

  test "empty post is rejected with 422" do
    post "/comments/suggest", params: { post: { text: "" } }, as: :json

    assert_response 422
    assert_match "empty", response.parsed_body["error"]
  end

  test "generates a post with hashtags" do
    post "/posts/generate", params: { brief: { goal: "find a UX co-op", topics: ["design system"] } }, as: :json

    assert_response :success
    assert_equal "#DesignSystem", response.parsed_body["hashtags"].first
    assert_includes response.parsed_body["full_text"], "#DesignSystem"
  end

  test "re-check keeps the call to action when the idea is sent" do
    post "/posts/check", params: { body: "Hook\n\nWhat would you do?", hashtags: ["#UX"], idea: "my case study on Medium" }, as: :json

    assert_response :success
    cta = response.parsed_body.find { _1["id"] == "cta_preserved" }
    assert_equal false, cta["passed"]
  end

  test "ranks job openings for the target roles first" do
    post "/posts/rank", params: { posts: [
      { text: "Carrot cake recipe" },
      { text: "Tips for React developers" },
      { text: "We're hiring a UX Designer co-op. Apply now!" }
    ] }, as: :json

    assert_response :success
    first = response.parsed_body.first
    assert first["job_opening"]
    assert_match(/UX Designer co-op/, first["post"]["text"])
  end

  test "ranking uses the author's headline" do
    post "/posts/rank", params: { posts: [
      { text: "What I look for in a junior portfolio", author: "Sam", author_headline: "Senior Technical Recruiter" }
    ] }, as: :json

    assert_response :success
    first = response.parsed_body.first
    assert_equal "recruiter", first["author_type"]
    assert_equal "Recruiter", first["reason"]
  end

  test "ranking accepts engagement seen on screen" do
    post "/posts/rank", params: { posts: [
      { text: "Hiring a UX designer co-op", author_headline: "Recruiter", reactions: 120, comments: 15, age_hours: 3,
        top_comments: ["Interested!"] }
    ] }, as: :json

    assert_response :success
    assert_equal "Trending", response.parsed_body.first["momentum_label"]
  end

  test "missing brief is rejected with 422" do
    post "/posts/generate", params: {}, as: :json

    assert_response 422
  end

  # ---- Phase 5: history ----

  test "a suggestion comes back with a history id" do
    post "/comments/suggest", params: { post: { text: "We're hiring a UX Designer", author: "Ana", url: "https://linkedin.com/feed/update/9" } }, as: :json

    id = response.parsed_body["id"]
    assert_kind_of Integer, id
    assert_equal "Ana", Suggestion.find(id).post_author
  end

  test "a generated post is recorded too" do
    post "/posts/generate", params: { brief: { idea: "Why I moved to UX" } }, as: :json

    entry = Suggestion.find(response.parsed_body["id"])
    assert_equal "post", entry.kind
    assert_equal "Why I moved to UX", entry.idea
  end

  test "I posted it: stores the edited text and how much was kept" do
    post "/comments/suggest", params: { post: { text: "We're hiring a UX Designer", author: "Ana" } }, as: :json
    id = response.parsed_body["id"]
    suggested = response.parsed_body["text"]

    post "/history/#{id}/publish", params: { text: suggested }, as: :json

    assert_response :success
    assert_equal "published", response.parsed_body["status"]
    assert_in_delta 1.0, response.parsed_body["kept_ratio"]
    assert response.parsed_body["published_at"].present?
  end

  test "publishing needs the text" do
    post "/comments/suggest", params: { post: { text: "We're hiring a UX Designer" } }, as: :json

    post "/history/#{response.parsed_body['id']}/publish", params: { text: " " }, as: :json
    assert_response 422
  end

  test "publishing an unknown id is a 404" do
    post "/history/999999/publish", params: { text: "hi" }, as: :json

    assert_response 404
  end

  test "history lists newest first and filters by kind" do
    post "/comments/suggest", params: { post: { text: "We're hiring a UX Designer" } }, as: :json
    post "/posts/generate", params: { brief: { idea: "A lesson from my sprint" } }, as: :json

    get "/history"
    assert_response :success
    assert_equal %w[post comment], response.parsed_body.map { _1["kind"] }

    get "/history", params: { kind: "comment" }
    assert_equal %w[comment], response.parsed_body.map { _1["kind"] }

    get "/history", params: { kind: "tweet" }
    assert_response 422
  end

  test "stats count suggestions and publications this week" do
    post "/comments/suggest", params: { post: { text: "We're hiring a UX Designer" } }, as: :json
    post "/history/#{response.parsed_body['id']}/publish", params: { text: "My own comment" }, as: :json
    post "/posts/generate", params: { brief: { idea: "A lesson" } }, as: :json

    get "/history/stats"

    assert_response :success
    body = response.parsed_body
    assert_equal({ "suggested" => 1, "published" => 1 }, body["comments"])
    assert_equal({ "suggested" => 1, "published" => 0 }, body["posts"])
    assert_equal 7, body["daily"].size
  end
end
