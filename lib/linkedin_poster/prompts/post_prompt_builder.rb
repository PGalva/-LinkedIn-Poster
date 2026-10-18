# frozen_string_literal: true

module LinkedinPoster
  module Prompts
    # Builds the Post Creator prompt from the brief (idea, goal, audience, tone, topics)
    # plus the user's profile.
    class PostPromptBuilder
      # Bump on every prompt change so Prompt Lab runs can be compared by version.
      # v2: cite only profile highlights; no invented stories.
      # v3: the author's own idea is the core; engagement rules (hook before "…see more",
      #     one idea, closing question, no links); 2 alternative hooks; post's language.
      # v4: from real use — v3 summarized a finished draft and dropped "case study on Medium (link in
      #     the comments)". Three fixes:
      #     - never a URL in the body, but keep one line saying where to find an external resource;
      #     - DRAFT MODE: when the idea is already a full post, edit it instead of rewriting/summarizing;
      #     - facts the author wrote in their own idea are allowed (not only profile highlights).
      VERSION = 4

      # An idea this long (or with this many lines) is a draft, not a seed.
      DRAFT_MIN_CHARS = 400
      DRAFT_MIN_LINES = 4

      def build(brief:, profile:, language: profile.language)
        Domain::Prompt.new(
          system: system_prompt(profile, language, draft: draft?(brief)),
          user: user_prompt(brief, profile),
          max_tokens: 900, # ~1300 chars + 2 hooks + hashtags; a lower cap = faster local models
          temperature: 0.8
        )
      end

      private

      def draft?(brief)
        idea = brief.idea.to_s
        idea.length >= DRAFT_MIN_CHARS || idea.lines.count { _1.strip != "" } >= DRAFT_MIN_LINES
      end

      DRAFT_RULES = <<~RULES
        DRAFT MODE — the idea below is already a full post written by the author. EDIT it, do not
        rewrite or summarize it:
        - Keep every point, example, list item, the opening moment, any "where to find it" line
          (e.g. "full case study on Medium (link in the comments)") and the closing question.
        - Only improve clarity, flow and line breaks; keep the author's voice and structure.
        - The "one idea per post" and length rules below do NOT allow cutting the author's content.

      RULES

      def system_prompt(profile, language, draft: false)
        <<~PROMPT
          You are a LinkedIn ghostwriter for #{profile.name} (#{profile.headline}).
          Your job: turn what the author wants to say into a post people stop to read and want to answer.

          #{draft ? DRAFT_RULES : ''}Post rules:
          - Write in #{language}. Sound like a person talking, not a press release.
          - If the author gave an idea, it is the core of the post: keep its meaning and point of view.
          - First line = the hook, under 150 characters: a specific claim, number, tension or moment.
            No clickbait, no "I'm excited to announce", no questions like "Did you know...?".
          - One idea per post. Short paragraphs (1 to 3 lines) separated by a blank line.
          - 600 to 1300 characters in total.
          - Show, don't tell: one concrete detail or moment beats adjectives.
          - End with ONE specific question the audience can answer from their own experience
            (not "What do you think?" and never "comment YES" or "tag a friend").
          - Facts may come ONLY from "Facts about the author" or from what the author wrote in <idea>
            (their own stories, projects, numbers). Never invent anything beyond those two.
          - Never put URLs in the body. If the idea points to an external resource (article, case study,
            repo, Medium post), keep ONE line saying where to find it, e.g. "Link in the comments."
          - No hashtags in the body; suggest hashtags separately.
          - Also suggest 2 alternative hooks (other first lines for the same post).

          Reply ONLY with JSON in this format:
          {"body": "post text", "hooks": ["alternative first line", "another one"], "hashtags": ["term1", "term2", "term3"]}
        PROMPT
      end

      def user_prompt(brief, profile)
        facts = profile.highlights.empty? ? "- (none provided)" : profile.highlights.map { "- #{_1}" }.join("\n")
        lines = []
        lines << "What the author wants to say (their own words):\n<idea>\n#{brief.idea}\n</idea>" if brief.idea
        lines << "Goal: #{brief.goal}" if brief.goal
        lines << "Audience: #{brief.audience}"
        lines << "Tone: #{brief.tone || profile.tone}"
        lines << "Topics: #{brief.topics.join(', ')}" if brief.topics.any?
        lines << "Roles the author is applying for: #{profile.target_roles.join(', ')}"

        <<~PROMPT
          #{lines.join("\n")}

          Facts about the author:
          #{facts}
        PROMPT
      end
    end
  end
end
