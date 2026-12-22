# frozen_string_literal: true

# Phase 5: every suggestion the tool makes (comment or post) and, if you posted it,
# what you actually published. One table is enough for now: kind tells them apart.
class CreateSuggestions < ActiveRecord::Migration[8.0]
  def change
    create_table :suggestions do |t|
      t.string :kind, null: false                       # "comment" | "post"
      t.string :status, null: false, default: "suggested" # "suggested" | "published"
      t.text :suggested_text, null: false
      t.string :angle
      t.string :provider

      # The feed post you commented on (comments only)
      t.string :post_url
      t.string :post_author
      t.string :post_author_headline
      t.text :post_excerpt

      # What you typed in the Post Creator (posts only)
      t.text :idea

      t.text :published_text
      t.float :kept_ratio
      t.datetime :published_at

      t.timestamps
    end

    add_index :suggestions, :created_at
    add_index :suggestions, %i[kind status]
  end
end
