# Changelog

Where the code changed, and why — one section per step, newest first.
Paths are relative to the repository root. See [ROADMAP](ROADMAP.md) for what comes next.

## 0.10.0 — Phase 5 (slice 1): history of suggestions and publications

**Why:** the north star is being seen by people who can hire you, but nothing was remembered: no way
to know which suggestions you used, how much you rewrote them, or what you published this week.
Calibrating the badges (4b, 4c) and Phases 6–7 all need stored data. Decision in
[ADR-0004](adr/0004-history-in-sqlite-behind-a-port.md).

| Area | File | Change |
| --- | --- | --- |
| Domain | `lib/linkedin_poster/domain/history_entry.rb` | `HistoryEntry`: kind (comment/post), status (suggested/published), suggested vs published text, `kept_ratio`, post snapshot or idea, dates |
| Core | `lib/linkedin_poster/history/memory.rb` | The **history port** (contract documented here) and an in-memory store |
| Text rules | `lib/linkedin_poster/text/kept_ratio.rb` | Share of the AI's words still in what you posted (order-insensitive) |
| Services | `services/record_suggestion.rb`, `publish_suggestion.rb`, `history_stats.rb` | Record every suggestion (never fails the request), "I posted it", weekly counts / publish rate / avg kept / angles / daily |
| Storage | `config/database.yml`, `db/migrate/…_create_suggestions.rb`, `db/schema.rb`, `app/models/suggestion.rb` | SQLite in `storage/`; `suggestions` table with indexes on date and kind+status |
| Storage | `app/repositories/active_record_history.rb` | The port backed by ActiveRecord; maps rows ↔ `HistoryEntry`, AR errors → `History::Error` |
| HTTP | `comments_controller.rb`, `posts_controller.rb` | Responses include the history `id` (null if saving failed) |
| HTTP | `history_controller.rb`, `config/routes.rb`, `application_controller.rb` | `GET /history`, `GET /history/stats`, `POST /history/:id/publish`; unknown id → 404 |
| Infra | `config/application.rb`, `Gemfile`, `compose.yaml`, `.gitignore`, `.dockerignore`, `storage/.keep` | ActiveRecord + `sqlite3` gem; `db:prepare` on start; database files kept out of git and the image |
| Extension | `content.js`, `background.js`, `dev/feed.html` | "I posted it" in the comment panel sends your edited text; GET support in `callApi` |
| Extension | `popup.js`, `popup.html`, `popup.css`, `manifest.json` | "I posted it" for posts (survives reopening the popup); "This week: …" line; version 0.5.0 |
| Tests | `test/history/*`, `test/integration/active_record_history_test.rb`, `test/integration/api_test.rb` | One contract for both stores; kept ratio; recording, publishing, stats; API flow end to end |
| Tooling | `bin/smoke` | History list, stats and 404 |

Lesson: storage is just another port. The services don't know there is a database, so they test in
milliseconds, and the SQLite store proves itself against the same contract as the in-memory one.

## 0.9.2 — Local AI that works on a slow laptop: streaming + tuning

**Why:** on a 2-core 2011 CPU (no AVX2) a post took longer than `OLLAMA_TIMEOUT` (300s) and failed,
even though the model was still writing; meanwhile Ollama took every core and the machine froze.
The timeout measured the *whole* answer, so a slow-but-working model looked broken.

| Area | File | Change |
| --- | --- | --- |
| LLM | `lib/linkedin_poster/llm/http_transport.rb` | New `post_json_stream`: yields one JSON line at a time as the AI writes (handles lines split across chunks); `read_timeout` now means the longest **silence**, with its own error message |
| LLM | `lib/linkedin_poster/llm/adapters/ollama.rb` | Streams by default (`OLLAMA_STREAM=false` to turn off); mid-stream `{"error"}` → `UnavailableError`; usage with tokens/s; missing model → `ConfigurationError` "run `ollama pull <model>`"; optional `OLLAMA_NUM_THREAD` and `OLLAMA_NUM_CTX`; default model `llama3.2` (was `llama3.1`, out of step with `.env`) |
| Infra | `compose.yaml` | Ollama service: `OLLAMA_NUM_PARALLEL=1`, `OLLAMA_MAX_LOADED_MODELS=1` — one request and one model in RAM |
| Config | `.env.example` | Documents the tuning variables and the faster `llama3.2:1b` |
| Extension | `extension/popup.js` | A job is reported as interrupted after 15 min (was 6): streamed answers on CPU can be long but are alive |
| Tests | `test/llm/adapters_test.rb` | Streaming join + usage, stream off, mid-stream error, model not found, CPU/RAM options, invalid thread count, silence timeout, and a real local socket proving partial chunks become whole lines |

Lesson: a timeout should measure what you actually fear. "The model is stuck" is silence, not
duration — the same reason every hosted AI API streams.

## 0.9.1 — Post Creator survives closing the popup

**Why:** Chrome destroys an extension popup as soon as it loses focus. Switching tabs while the AI
was writing (1–3 minutes on a local model) threw the result away, and a half-typed idea was lost too.

| Area | File | Change |
| --- | --- | --- |
| Extension | `extension/background.js` | **Post jobs:** `start-post-job` returns at once; the service worker calls `/posts/generate`, writes `postJob` (running → done/error) to `chrome.storage`, keeps itself awake every 20s while waiting, and shows a toolbar badge (… / ✓ / !) |
| Extension | `extension/popup.js` | Reads the job on open and live via `storage.onChanged`; a finished job is shown once and marked as seen, so reopening keeps your edits; brief saved while typing; jobs stuck "running" for 6+ min are reported as interrupted |
| Extension | `extension/manifest.json` | Version 0.4.0 |

Lesson: UI pages are disposable; long work belongs to something that outlives them, and state lives
in storage — the same reason the API is stateless and the domain objects are immutable.

## 0.9.0 — Phase 4b: engagement signals (momentum + "already said")

**Why:** being seen by hirers also depends on *when* and *where* you comment: early comments on posts
that are moving get seen, and a comment that repeats the top ones disappears. Only what is visible on
screen is used — no crawling.

| Area | File | Change |
| --- | --- | --- |
| Extension | `extension/selectors.js` | Engagement selectors: counts now live **inside** the Like/Comment buttons (Oct 2026 feed); old "533 reactions" text kept as fallback; visible comments |
| Extension | `extension/content.js` | `findEngagement()`: reactions, comments, post age (`há 3 d` → 72h) and up to 3 visible comments (LinkedIn's "Most relevant" order); `parseCount` ("3.664", "1,2 mil", "1.2K"); 🔥 badge; panel says how many comments were avoided or suggests opening them |
| Extension | `extension/dev/feed.html` | Recruiter card gains counts in buttons and two open comments |
| Domain | `lib/linkedin_poster/domain/captured_post.rb` | Optional `reactions`, `comments`, `age_hours` (non-negative integers, validated), `top_comments` (max 3 × 300 chars) |
| Domain | `lib/linkedin_poster/domain/ranked_post.rb` | `momentum` (0–3) and `momentum_label` ("Trending", "Fresh (5h)") in the reason |
| Services | `lib/linkedin_poster/services/rank_posts.rb` | Momentum: +1 fresh (≤ 24h), +1/+2 fast (engagement per hour, comments weigh 3×), capped at +3 and **only for posts already relevant** |
| Prompts | `lib/linkedin_poster/prompts/comment_prompt_builder.rb` | v4: visible comments go in `<comments>` as "already said — do not repeat"; treated as third-party data |
| HTTP | `app/controllers/comments_controller.rb`, `posts_controller.rb` | Accept the engagement fields |
| Prompt Lab | `bin/prompt-lab`, `prompt_lab/comments.yml` | Cases accept `top_comments`; new check "different from top comments" (no shared 5-word sequence); new case `already-said-design-systems` |
| Tests | `test/services/rank_posts_test.rb`, `services_test.rb`, `test/integration/api_test.rb` | Momentum tiers and cap, irrelevant viral posts stay out, validation, "already said" block, API |

## 0.8.0 — Post prompt v4: keep "where to find it"

**Why:** in real use, a finished draft (Grey's Anatomy → a Netflix watch-party sprint, three learnings,
"full case study on Medium (link in the comments)") came back summarized and without the Medium line.
Three causes: "no links" was too blunt; "one idea / 600–1300 chars" made the AI treat a full draft as
a seed to rewrite; and "use ONLY profile highlights" told it to drop the author's own stories.
Rule in the prompt, guaranteed in code.

| Area | File | Change |
| --- | --- | --- |
| Prompts | `lib/linkedin_poster/prompts/post_prompt_builder.rb` | v4: "Never put URLs in the body… keep ONE line saying where to find it"; **draft mode** (idea ≥ 400 chars or ≥ 4 lines → edit, don't summarize; keep every point, the where-to-find line and the question); facts may come from the profile **or the author's own idea** |
| Services | `lib/linkedin_poster/services/generate_post.rb` | Hashtags you type in the idea come first |
| Text rules | `lib/linkedin_poster/text/engagement_check.rb` | New check **Call to action preserved**: only when the idea mentions Medium, GitHub, a case study, an article, a repo or a URL; passes with "link in the comments" (EN/PT) or the platform by name — not just "my article" |
| Services | `lib/linkedin_poster/services/generate_post.rb` | Passes the idea to the checklist |
| HTTP | `app/controllers/posts_controller.rb` | `/posts/check` accepts an optional `idea` |
| Extension | `extension/popup.js`, `background.js`, `dev/feed.html` | Live re-check sends the idea, so the new check keeps updating as you edit |
| Prompt Lab | `bin/prompt-lab`, `prompt_lab/posts.yml` | Engagement checks receive the idea; new check "draft not summarized" (≥ 70% of a long idea survives); cases `external-resource-medium` and the real regression `real-greys-anatomy-medium` |
| Tests | `test/text/engagement_check_test.rb`, `test/services/services_test.rb`, `test/integration/api_test.rb` | CTA check only when needed; Medium/URL cases; draft mode on/off; typed hashtags first; `idea` through the API |

## 0.7.1 — API refuses to start after an abrupt stop

**Why:** after Docker Desktop was closed with the API running, `docker compose up` failed with
"A server is already running (pid: 1, file: /tmp/server.pid)". A stopped container keeps its own
`/tmp`, so the old pid file was still there — and Puma is pid 1 again, so Rails thought it was running.

| Area | File | Change |
| --- | --- | --- |
| Docker | `compose.yaml` | `command:` deletes `/tmp/server.pid` before starting Rails (`exec` keeps Puma as pid 1) |
| Docker | `Dockerfile` | Comment corrected |

## 0.7.0 — Phase 4c: who wrote the post (audience targeting)

**Why:** the north star is to be seen by people who can hire you. Until now the ranking only
looked at *what* a post says; now it also knows *who* wrote it (recruiter, hiring manager,
reference in your field, peer) and *where* (your locations and target companies).

| Area | File | Change |
| --- | --- | --- |
| Domain | `lib/linkedin_poster/domain/audience.rb` | **New.** A kind of author + the words their headlines use; built-in defaults (EN/PT) |
| Domain | `lib/linkedin_poster/domain/user_profile.rb` | `audiences` (defaults if absent), `locations`, `target_companies` |
| Domain | `lib/linkedin_poster/domain/captured_post.rb` | Optional `author_headline` |
| Domain | `lib/linkedin_poster/domain/ranked_post.rb` | `author_type`, `author_label`, `matched_locations`, `matched_companies`; `reason` starts with who |
| Text rules | `lib/linkedin_poster/text/author_classifier.rb` | **New.** Headline → first matching audience (profile order = priority), no AI |
| Services | `lib/linkedin_poster/services/rank_posts.rb` | +4 recruiter, +4 hiring manager, +2 field reference, +3 per target company, +2 per location |
| Prompts | `lib/linkedin_poster/prompts/comment_prompt_builder.rb` | v3: an "Approach" line per author type; author name/headline go inside `<author>` and are treated as data |
| Services | `lib/linkedin_poster/services/suggest_comment.rb` | Classifies the author and passes it to the prompt |
| HTTP | `app/controllers/comments_controller.rb`, `posts_controller.rb` | Accept `author_headline` |
| Extension | `extension/selectors.js`, `content.js` | Reads the author's headline (lines between the name and the post text, skipping known noise); buttons only on cards with post text; **ranking badges** via `/posts/rank` |
| Extension | `extension/content.css`, `dev/feed.html` | Badge style; dev feed gains a hiring manager, a recruiter and a non-post card |
| Config | `config/profile.example.yml` | `locations`, `target_companies`, optional `audiences` |
| Prompt Lab | `prompt_lab/comments.yml`, `bin/prompt-lab` | Cases carry the author's headline; new recruiter case |
| Tests | `test/text/author_classifier_test.rb` | **New.** Real headline shapes, priority, peers |
| Tests | `test/services/rank_posts_test.rb`, `services_test.rb`, `test/integration/api_test.rb` | Audience/location/company scoring, prompt approach, `author_headline` through the API |

Private, not in git: `config/profile.yml` gains `locations` (Vancouver, Burnaby, British Columbia) and an empty `target_companies`.

## 0.6.1 — Slow local models: clear timeout and faster posts

**Why:** on CPU, Ollama took longer than 180 s to write a post and the popup only said
`network error calling ollama: Net::ReadTimeout`.

| Area | File | Change |
| --- | --- | --- |
| LLM | `lib/linkedin_poster/llm/http_transport.rb` | A read timeout now says how long we waited and what to do |
| Adapters | `lib/linkedin_poster/llm/adapters/ollama.rb` | `OLLAMA_TIMEOUT` (default 300 s); `keep_alive` (`OLLAMA_KEEP_ALIVE`, default 30m) keeps the model loaded between requests |
| Prompts | `lib/linkedin_poster/prompts/post_prompt_builder.rb` | `max_tokens` 1400 → 900: enough for the post, less waiting |
| Extension | `extension/popup.js`, `extension/content.js` | Honest waiting messages (1–3 minutes on CPU) |
| Config | `.env.example` | Documents the two new variables |
| Tests | `test/llm/adapters_test.rb` | Timeout produces the explained error |

## 0.6.0 — New LinkedIn feed selectors and Post Creator v2 (engagement)

**Why:** the "Suggest comment" button never showed up on the real feed. LinkedIn moved to new
markup with random CSS classes, so `div.feed-shared-update-v2` matched **0** posts. The Post Creator
needed to start from what *you* want to say and to aim for posts people answer.

| Area | File | Change |
| --- | --- | --- |
| Extension | `extension/selectors.js` | Current feed first (`[role="listitem"][componentkey^="update-card"]`, `[data-testid="expandable-text-box"]`), old feed as fallback; author read from the "…" menu's `aria-label` |
| Extension | `extension/content.js` | `findAuthor()` handles both markups |
| Extension | `extension/content.css` | Button no longer stretches full width; translucent colors work in LinkedIn's dark theme |
| Extension | `extension/popup.html`, `popup.js`, `popup.css` | **"What do you want to say?"** is the main field; Goal is a short list; topics/audience/tone under "More options"; alternative hooks with "Use"; live engagement checklist; last draft is remembered |
| Extension | `extension/background.js`, `dev/feed.html` | New `check-post` route; dev feed gains a post with the new LinkedIn markup |
| Extension | `extension/manifest.json` | Version 0.3.0 |
| Domain | `lib/linkedin_poster/domain/post_brief.rb` | New `idea`; needs an idea **or** a goal; topics are optional |
| Domain | `lib/linkedin_poster/domain/generated_post.rb` | New `hooks` and `checks`; `to_h` serializes the checks |
| Text rules | `lib/linkedin_poster/text/engagement_check.rb` | **New.** Checklist without AI: hook ≤ 150 chars, closing question, short paragraphs, 600–1300 chars, no links, 3–5 hashtags, no engagement bait |
| Prompts | `lib/linkedin_poster/prompts/post_prompt_builder.rb` | v3: the idea is the core; engagement rules; 2 alternative hooks; writes in the idea's language |
| Services | `lib/linkedin_poster/services/generate_post.rb` | Detects the idea's language, cleans hooks, runs the checklist |
| LLM | `lib/linkedin_poster/llm/adapters/fake.rb` | Offline answer includes hooks and a closing question |
| HTTP | `app/controllers/posts_controller.rb`, `config/routes.rb` | Accepts `idea`; **new** `POST /posts/check` (rules only, instant) |
| Prompt Lab | `bin/prompt-lab`, `prompt_lab/posts.yml` | Post cases start from an idea (one in Portuguese, one goal-only); every case is scored by the engagement checklist |
| Tests | `test/text/engagement_check_test.rb` | **New.** One test per rule |
| Tests | `test/services/services_test.rb`, `test/integration/api_test.rb` | Idea-or-goal rule, idea in the prompt + language, hooks/checks, `/posts/check` |

## 0.5.0 — Prompt v2 and Phase 2 dev feed

**Why:** the first real-AI run (Ollama) passed every automatic check but replied in the wrong
language, invented experience and opened with "Interesting!". Phase 2 needed a way to test the
extension without depending on LinkedIn's HTML.

| Area | File | Change |
| --- | --- | --- |
| Text rules | `lib/linkedin_poster/text/language_detector.rb` | **New.** Detects the post's language (en/pt) by counting common words; returns `nil` when unsure |
| Domain | `lib/linkedin_poster/domain/user_profile.rb` | New `highlights` field: true facts from the resume, the only experience the AI may cite. Default language `en-US` |
| Prompts | `lib/linkedin_poster/prompts/comment_prompt_builder.rb` | v2: write in the post's language, cite only highlights, no opening interjection, `angle` always in English |
| Prompts | `lib/linkedin_poster/prompts/post_prompt_builder.rb` | v2: use only highlights for experience and stories |
| Services | `lib/linkedin_poster/services/suggest_comment.rb` | Asks the detector for the post's language and passes it to the prompt (falls back to the profile's) |
| Loader | `lib/linkedin_poster.rb` | Requires the language detector |
| Config | `config/profile.example.yml` | Explains that the profile is written from the resume; example `highlights` |
| Prompt Lab | `bin/prompt-lab` | New checks: "no opening interjection" and "same language as post"; checks now receive the test case |
| Prompt Lab | `prompt_lab/comments.yml` | Expectations rewritten around language and real facts |
| HTTP | `app/controllers/dev_controller.rb` | **New.** Development-only: serves the dev feed and a whitelist of extension files |
| HTTP | `config/routes.rb` | `/dev/feed` and `/dev/extension/:file`, development only |
| Extension | `extension/dev/feed.html` | **New.** Fake posts with LinkedIn's markup + a `chrome.runtime` shim, so the real `content.js` runs locally |
| Extension | `extension/content.js` | English UI; button disabled while writing; "Try again" on errors; "Another one" to regenerate; ARIA labels |
| Extension | `extension/content.css` | Styles for the new panel states and focus rings |
| Tests | `test/text/language_detector_test.rb` | **New.** Detector + "English post gets English prompt" + "highlights are the only citable facts" |
| Tests | `test/test_helper.rb` | Test profile gains `highlights` |
| Docs | `README.md`, `docs/ROADMAP.md` | Dev feed instructions; Phase 0.5 and 1 done, Phase 2 in progress |

Private, not in git: `config/profile.yml` rewritten from the resume (11 highlights, `job_targets`, headline).

## 0.4.0 — Prompt Lab and Ollama

**Why:** tune prompts with evidence instead of guesswork, and run a real AI locally for free.

| Area | File | Change |
| --- | --- | --- |
| Tooling | `bin/prompt-lab` | **New.** Runs an evaluation set against the configured AI, checks rules, saves a report per version |
| Tooling | `prompt_lab/comments.yml`, `prompt_lab/posts.yml` | **New.** Realistic cases with "what good looks like" |
| Adapters | `lib/linkedin_poster/llm/adapters/ollama.rb` | Forces JSON output (`format: "json"`); documents which `OLLAMA_URL` to use |
| Prompts | `lib/linkedin_poster/prompts/*_prompt_builder.rb` | `VERSION` constant so reports can be compared |
| Docker | `compose.yaml` | `extra_hosts: host.docker.internal` so the container can reach services on your machine |
| Tests | `test/llm/adapters_test.rb` | Adapter tests no longer depend on `.env` (explicit URLs) |
| Config | `.env.example`, `.gitignore` | Which `OLLAMA_URL` to pick; ignore `prompt_lab/runs/` |

## 0.3.0 — Job-focused ranking, Post Creator popup, English messages

**Why:** "best posts" means posts about the jobs you want to apply for; the Post Creator lives in the extension.

| Area | File | Change |
| --- | --- | --- |
| Domain | `lib/linkedin_poster/domain/job_target.rb` | **New.** A target job plus the words recruiters use for it |
| Domain | `lib/linkedin_poster/domain/user_profile.rb` | `job_targets` (still accepts the old `target_roles`) |
| Domain | `lib/linkedin_poster/domain/ranked_post.rb` | `job_opening`, `matched_targets`, human-readable `reason` |
| Services | `lib/linkedin_poster/services/rank_posts.rb` | +3 per target, +5 if it is a hiring post for a target, +1 per keyword |
| Core | domain, adapters, parser, transport | Error messages translated to English |
| Extension | `extension/popup.html`, `popup.js`, `popup.css` | **New.** Post Creator popup |
| Extension | `extension/background.js` | Single message router for all API calls |
| Extension | `extension/manifest.json` | Registers the popup |
| Tests | `test/services/rank_posts_test.rb` | **New.** Ranking rules |

## 0.2.0 — Sinatra → Rails 8 API

**Why:** familiar framework, ActiveRecord ready for Phase 5. Only the HTTP layer changed ([ADR-0002](adr/0002-rails-as-the-http-layer.md)).

| Area | File | Change |
| --- | --- | --- |
| HTTP | `app/api.rb` | **Removed** (Sinatra) |
| HTTP | `app/controllers/*.rb` | **New.** `ApplicationController` (error → HTTP status), `Health`, `Comments`, `Posts` |
| Rails | `config/application.rb`, `boot.rb`, `environment.rb`, `environments/*`, `routes.rb`, `config.ru`, `bin/rails` | **New.** Minimal API-only Rails app |
| Rails | `config/initializers/linkedin_poster.rb` | **New.** Composition root: picks the AI and loads the profile |
| Build | `Gemfile`, `Dockerfile` | Rails instead of Sinatra; server started with `bin/rails server` |
| Tests | `test/integration/api_test.rb` | **New.** Endpoint tests with the Fake AI |

## 0.1.0 — Initial architecture

**Why:** a plain-Ruby core with the AI behind a port, so the provider can change without touching
business rules ([ADR-0001](adr/0001-ruby-core-with-ports-and-adapters.md)).

| Area | Files | What |
| --- | --- | --- |
| Domain | `lib/linkedin_poster/domain/*` | Immutable value objects with validation |
| LLM | `lib/linkedin_poster/llm/*` | Port, Anthropic/OpenAI/Ollama/Fake adapters, registry, HTTP transport, errors |
| Text | `lib/linkedin_poster/text/*` | Keywords, hashtags, JSON response parser |
| Prompts / Services | `lib/linkedin_poster/prompts/*`, `services/*` | Prompt builders; SuggestComment, GeneratePost, RankPosts |
| Extension | `extension/*` | Content script, selectors, background worker |
| Environment | `Dockerfile`, `compose.yaml`, `bin/smoke`, `.env.example` | Docker, offline mode, smoke test |
| Docs | `README.md`, `docs/ROADMAP.md`, `docs/adr/0001-*` | Architecture, roadmap, first ADR |
