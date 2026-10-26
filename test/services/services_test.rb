# frozen_string_literal: true

require_relative "../test_helper"

# Os serviços são testados com o adapter Fake: rápidos, sem rede, sem custo.
class SuggestCommentTest < Minitest::Test
  include TestSupport

  def test_returns_sanitized_suggestion
    llm = LLM::Adapters::Fake.new(responses: [
      %(```json\n{"comment": "Concordo! Em design system, tokens salvam tempo. #UX #Design", "angle": "insight"}\n```)
    ])

    result = Services::SuggestComment.new(llm:).call(post: captured_post, profile:)

    assert_equal "Concordo! Em design system, tokens salvam tempo.", result.text
    assert_equal "insight", result.angle
    assert_equal "fake", result.provider
  end

  def test_prompt_contains_post_and_profile
    llm = LLM::Adapters::Fake.new
    Services::SuggestComment.new(llm:).call(post: captured_post, profile:)

    prompt = llm.prompts.last
    assert_includes prompt.user, "<post>"
    assert_includes prompt.user, "design system em React"
    assert_includes prompt.system, "Pedro"
  end

  def test_prompt_adapts_to_a_recruiter_author
    llm = LLM::Adapters::Fake.new
    post = Domain::CapturedPost.new(text: "Three things I look for in a junior designer portfolio.",
                                    author: "Ana", author_headline: "Tech Recruiter | Design & Engineering")
    Services::SuggestComment.new(llm:).call(post:, profile:)

    prompt = llm.prompts.last
    assert_includes prompt.user, "Approach: The author is a RECRUITER"
    assert_includes prompt.user, "<author>\nAna — Tech Recruiter | Design & Engineering\n</author>"
  end

  def test_top_comments_go_in_as_already_said
    llm = LLM::Adapters::Fake.new
    post = Domain::CapturedPost.new(text: "Design systems fail without owners.",
                                    top_comments: ["Totally agree, ownership is key", "Docs matter"])
    Services::SuggestComment.new(llm:).call(post:, profile:)

    prompt = llm.prompts.last
    assert_includes prompt.user, "<comments>\nAlready said by others (do not repeat):\n- Totally agree, ownership is key"
    assert_includes prompt.system, "do NOT repeat those points"
  end

  def test_no_comments_block_when_none_were_visible
    llm = LLM::Adapters::Fake.new
    Services::SuggestComment.new(llm:).call(post: captured_post, profile:)

    refute_includes llm.prompts.last.user, "<comments>"
  end

  def test_unknown_author_gets_the_peer_approach
    llm = LLM::Adapters::Fake.new
    Services::SuggestComment.new(llm:).call(post: captured_post, profile:)

    assert_includes llm.prompts.last.user, "Approach: The author is a PEER"
  end

  def test_llm_errors_bubble_up_as_llm_errors
    llm = LLM::Adapters::Fake.new(error: LLM::RateLimitedError.new("calma"))
    assert_raises(LLM::RateLimitedError) { Services::SuggestComment.new(llm:).call(post: captured_post, profile:) }
  end

  def test_empty_post_is_rejected_by_domain
    assert_raises(ValidationError) { Domain::CapturedPost.new(text: "   ") }
  end
end

class GeneratePostTest < Minitest::Test
  include TestSupport

  def brief
    Domain::PostBrief.new(goal: "mostrar que busco vaga de UX Engineer", topics: ["design system", "acessibilidade"])
  end

  def test_builds_body_and_prioritized_hashtags
    llm = LLM::Adapters::Fake.new(responses: [
      %({"body": "Gancho forte.\\n\\nConteúdo.\\n\\n#spam #extra", "hashtags": ["UX", "Frontend", "design system"]})
    ])

    post = Services::GeneratePost.new(llm:).call(brief:, profile:)

    assert_equal "Gancho forte.\n\nConteúdo.", post.body
    assert_equal ["#DesignSystem", "#Acessibilidade", "#UX", "#Frontend", "#React"], post.hashtags
    assert_includes post.to_text, "#DesignSystem #Acessibilidade"
  end

  def test_brief_needs_an_idea_or_a_goal
    assert_raises(ValidationError) { Domain::PostBrief.new(idea: "  ", goal: "", topics: ["ux"]) }
    assert Domain::PostBrief.new(idea: "I moved from backend to UX")
    assert Domain::PostBrief.new(goal: "find a co-op")
  end

  def test_idea_goes_into_the_prompt_and_sets_the_language
    llm = LLM::Adapters::Fake.new
    brief = Domain::PostBrief.new(idea: "Depois de cinco anos no backend, percebi que o que eu mais gostava era entender as pessoas que usam o sistema.")
    Services::GeneratePost.new(llm:).call(brief:, profile:)

    prompt = llm.prompts.last
    assert_includes prompt.user, "<idea>"
    assert_includes prompt.user, "cinco anos no backend"
    assert_includes prompt.system, "Write in Portuguese"
    refute_includes prompt.user, "Topics:" # no topics given -> no empty line for the AI
  end

  def test_prompt_v4_keeps_where_to_find_external_resources
    llm = LLM::Adapters::Fake.new
    Services::GeneratePost.new(llm:).call(brief: Domain::PostBrief.new(idea: "Case study on Medium, link in the comments"), profile:)

    system = llm.prompts.last.system
    assert_includes system, "Never put URLs in the body"
    assert_includes system, "Link in the comments."
  end

  DRAFT = <<~IDEA
    I grew up watching Grey’s Anatomy with my mom. Now I live 10,000 km away.
    In a six-day sprint we designed a native watch party for Netflix.
    → Check that your idea doesn’t already exist.
    → Design the unhappy path.
    I wrote the full case study on Medium (link in the comments).
    What’s a show you’d still watch with someone back home?
    #UXDesign #CaseStudy
  IDEA

  def test_a_full_draft_switches_to_edit_mode_and_allows_the_authors_own_facts
    llm = LLM::Adapters::Fake.new
    Services::GeneratePost.new(llm:).call(brief: Domain::PostBrief.new(idea: DRAFT), profile:)

    system = llm.prompts.last.system
    assert_includes system, "DRAFT MODE"
    assert_includes system, "or from what the author wrote in <idea>"
  end

  def test_a_short_idea_is_not_a_draft
    llm = LLM::Adapters::Fake.new
    Services::GeneratePost.new(llm:).call(brief: Domain::PostBrief.new(idea: "Why I moved to UX"), profile:)

    refute_includes llm.prompts.last.system, "DRAFT MODE"
  end

  def test_hashtags_typed_in_the_idea_come_first
    llm = LLM::Adapters::Fake.new(responses: [%({"body": "Body.\\n\\nQuestion?", "hashtags": ["Figma"]})])
    post = Services::GeneratePost.new(llm:).call(brief: Domain::PostBrief.new(idea: DRAFT), profile:)

    assert_equal ["#UXDesign", "#CaseStudy", "#Figma"], post.hashtags.first(3)
  end

  def test_checks_include_cta_when_the_idea_points_to_a_resource
    llm = LLM::Adapters::Fake.new(responses: [%({"body": "A post that forgot where the article lives.\\n\\nWhat do you think?", "hashtags": ["UX"]})])
    post = Services::GeneratePost.new(llm:).call(brief: Domain::PostBrief.new(idea: "My Medium article about UX"), profile:)

    cta = post.checks.find { _1.id == "cta_preserved" }
    refute cta.passed
  end

  def test_returns_hooks_and_engagement_checks
    llm = LLM::Adapters::Fake.new(responses: [
      %({"body": "Five years of backend taught me one UX lesson.\\n\\nWhat taught you yours?", "hooks": ["  Alt one\\nextra  ", "", "Alt two", "Alt three"], "hashtags": ["UX"]})
    ])

    post = Services::GeneratePost.new(llm:).call(brief:, profile:)

    assert_equal ["Alt one", "Alt two"], post.hooks
    assert(post.checks.find { _1.id == "question" }.passed)
    assert_kind_of Hash, post.to_h[:checks].first
  end
end
