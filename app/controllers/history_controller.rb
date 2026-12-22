# frozen_string_literal: true

# Phase 5: what the tool suggested, what you published, and how it is going.
class HistoryController < ApplicationController
  MAX_LIMIT = 100

  # GET /history?kind=comment&limit=20 -> newest first
  def index
    kind = params[:kind].presence
    if kind && !LinkedinPoster::Domain::HistoryEntry::KINDS.include?(kind)
      raise LinkedinPoster::ValidationError, "kind must be comment or post"
    end

    limit = params.fetch(:limit, 20).to_i.clamp(1, MAX_LIMIT)
    render json: history.recent(limit:, kind:).map(&:to_h)
  end

  # GET /history/stats?days=7
  def stats
    render json: LinkedinPoster::Services::HistoryStats.new(history:).call(days: params.fetch(:days, 7))
  end

  # POST /history/:id/publish { text: "what you actually posted" }
  def publish
    entry = LinkedinPoster::Services::PublishSuggestion.new(history:).call(id: params[:id], text: params.require(:text))
    render json: entry.to_h
  end
end
