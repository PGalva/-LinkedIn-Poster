# frozen_string_literal: true

# Extension -> "suggest a comment for this post"
class CommentsController < ApplicationController
  def suggest
    post = LinkedinPoster::Domain::CapturedPost.new(**post_params.to_h.symbolize_keys)
    suggestion = LinkedinPoster::Services::SuggestComment.new(llm:).call(post:, profile:)
    entry = recorder.comment(post:, suggestion:) # nil if history couldn't be saved

    render json: suggestion.to_h.merge(id: entry&.id)
  end

  private

  def post_params
    params.require(:post).permit(:text, :author, :author_headline, :url, :reactions, :comments, :age_hours, top_comments: [])
  end
end
