// Content script: runs inside LinkedIn. Its only jobs:
//   1. find posts on screen         -> collectPost()
//   2. add a button to each one     -> attachButton()
//   3. show the suggestion          -> renderPanel()
//   4. badge the posts that help you get seen by people who hire -> queueRank() / renderBadge()
//
// Key decision: the extension NEVER publishes the comment by itself.
// It suggests, you edit and paste. Full automation violates LinkedIn's Terms
// and can restrict your account — exactly when you are job hunting.
//
// The same file runs in the local dev feed (http://localhost:9292/dev/feed),
// where a small shim replaces chrome.runtime. See extension/dev/feed.html.

function collectPost(postEl) {
  const text = postEl.querySelector(LP_SELECTORS.text)?.innerText?.trim() ?? "";
  const url = postEl.querySelector(LP_SELECTORS.permalink)?.href ?? location.href;
  const author = findAuthor(postEl);
  return {
    text, author, author_headline: findAuthorHeadline(postEl, author), url,
    ...findEngagement(postEl),
  };
}

// ---- Engagement: only what is visible on screen (Phase 4b) ----

// "3.664" (pt) / "3,664" (en) -> 3664 · "1,2 mil" / "1.2K" -> 1200
function parseCount(raw) {
  const m = String(raw ?? "").trim().toLowerCase().match(/^([\d.,]+)\s*(mil|k|m)?$/);
  if (!m) return null;
  const n = m[2]
    ? parseFloat(m[1].replace(",", ".")) * (m[2] === "m" ? 1e6 : 1e3)
    : parseInt(m[1].replace(/[.,]/g, ""), 10);
  return Number.isFinite(n) ? Math.round(n) : null;
}

// "há 2 d" / "2d" -> 48 · "há 3 h" -> 3 · "há 10 min" -> 0 · "1 sem" / "1w" -> 168
function parseAgeHours(line) {
  const m = String(line ?? "").replace(/^há\s+/i, "").match(/^(\d+)\s*(min|mo|sem|seg|yr|s|h|d|w|m|a|y)\b/i);
  if (!m) return null;
  const n = parseInt(m[1], 10);
  const hours = { min: 0, seg: 0, s: 0, h: 1, d: 24, sem: 168, w: 168, mo: 720, m: 720, a: 8760, y: 8760, yr: 8760 };
  const unit = m[2].toLowerCase();
  return unit === "min" ? Math.floor(n / 60) : n * (hours[unit] ?? 0);
}

// Header lines = everything before the post text (author, headline, time…).
function headerLines(postEl) {
  const all = postLines(postEl.innerText);
  const box = postEl.querySelector(LP_SELECTORS.text);
  const stop = box ? all.indexOf(postLines(box.innerText)[0]) : -1;
  return stop > 0 ? all.slice(0, stop) : all;
}

// The number inside an action button that belongs to the POST (not to a comment).
function buttonCount(postEl, selector) {
  const button = [...postEl.querySelectorAll(selector)].find((b) => !b.closest(LP_SELECTORS.comment));
  if (!button) return null;
  const leaf = [...button.querySelectorAll("*")].find((e) => e.children.length === 0 && parseCount(e.innerText) !== null);
  return leaf ? parseCount(leaf.innerText) : 0; // a button without a number means 0
}

function textCount(postEl, pattern) {
  const line = postLines(postEl.innerText).find((l) => pattern.test(l));
  return line ? parseCount(line.match(pattern)[1]) : null;
}

function findEngagement(postEl) {
  const reactions = buttonCount(postEl, LP_SELECTORS.reactionButton) ?? textCount(postEl, LP_SELECTORS.reactionsText);
  const comments = buttonCount(postEl, LP_SELECTORS.commentButton) ?? textCount(postEl, LP_SELECTORS.commentsText);
  const timeLine = headerLines(postEl).find((l) => LP_SELECTORS.headerTime.test(l));

  // Only present when you opened the comments. Top 3 by LinkedIn's "Most relevant" order.
  const top_comments = [...postEl.querySelectorAll(LP_SELECTORS.comment)]
    .map((c) => c.querySelector(LP_SELECTORS.text)?.innerText?.trim() ?? "")
    .filter((t) => t.length >= 15)
    .slice(0, 3);

  return { reactions, comments, age_hours: parseAgeHours(timeLine), top_comments };
}

// Lines as LinkedIn renders them; "• 3rd+" style suffixes are cut off.
function postLines(text) {
  return text.split("\n").map((l) => l.replace(/^•\s*/, "").split(/\s+•\s+/)[0].trim()).filter(Boolean);
}

// The line under the author's name ("Design Manager at Acme"). It tells recruiters and
// hiring managers apart from peers. null for company pages or when it can't be found.
function findAuthorHeadline(postEl, author) {
  const old = postEl.querySelector(LP_SELECTORS.authorHeadline)?.innerText?.trim();
  if (old) return old;
  if (!author) return null;

  const header = headerLines(postEl);
  const at = header.lastIndexOf(author);
  if (at < 0) return null;

  const after = header.slice(at + 1);
  if (after.some((l) => LP_SELECTORS.headerFollowers.test(l))) return null; // a company page
  return after.find((l) => l !== author && !LP_SELECTORS.headerNoise.test(l) && !LP_SELECTORS.headerTime.test(l)) ?? null;
}

// Current feed: the author's name only appears reliably in the "…" menu's aria-label.
// Old feed: it has its own element.
function findAuthor(postEl) {
  const label = postEl.querySelector(LP_SELECTORS.authorMenu)?.getAttribute("aria-label");
  if (label) return label.replace(LP_SELECTORS.authorMenuPrefix, "").trim() || null;
  return postEl.querySelector(LP_SELECTORS.author)?.innerText?.trim() || null;
}

function renderPanel(postEl, { loading, text, angle, error, onRetry, note, id }) {
  let panel = postEl.querySelector(".lp-panel");
  if (!panel) {
    panel = document.createElement("div");
    panel.className = "lp-panel";
    panel.setAttribute("role", "region");
    panel.setAttribute("aria-label", "Comment suggestion");
    postEl.appendChild(panel);
  }
  panel.replaceChildren();

  if (loading) {
    const status = document.createElement("p");
    status.setAttribute("role", "status");
    status.textContent = "Writing a comment… (a local model on CPU can take 1–2 minutes)";
    panel.append(status);
    return;
  }

  if (error) {
    const message = document.createElement("p");
    message.setAttribute("role", "alert");
    message.textContent = `⚠️ ${error}`;
    const retry = document.createElement("button");
    retry.type = "button";
    retry.textContent = "Try again";
    retry.addEventListener("click", onRetry);
    panel.append(message, retry);
    return;
  }

  const area = document.createElement("textarea");
  area.value = text;
  area.rows = 4;
  area.setAttribute("aria-label", "Suggested comment (editable)");

  const meta = document.createElement("p");
  meta.className = "lp-meta";
  meta.textContent = [angle && `Angle: ${angle}`, note, "review before posting"].filter(Boolean).join(" · ");

  const actions = document.createElement("div");
  actions.className = "lp-actions";

  const another = document.createElement("button");
  another.type = "button";
  another.textContent = "Another one";
  another.addEventListener("click", onRetry);

  const copy = document.createElement("button");
  copy.type = "button";
  copy.textContent = "Copy";
  copy.addEventListener("click", async () => {
    await navigator.clipboard.writeText(area.value);
    copy.textContent = "Copied ✓";
  });

  actions.append(another, copy);

  // Phase 5: after pasting it on LinkedIn, tell the tool. It stores your final text (edits included)
  // so the history shows what you published and how much of the AI's text you kept.
  // No id = history couldn't be saved on the server; the suggestion still works without it.
  if (id) {
    const posted = document.createElement("button");
    posted.type = "button";
    posted.textContent = "I posted it";
    posted.addEventListener("click", () => {
      posted.disabled = true;
      chrome.runtime.sendMessage({ type: "publish-suggestion", id, text: area.value }, (response) => {
        posted.textContent = response?.ok ? "Saved to history ✓" : "Couldn't save — try again";
        posted.disabled = Boolean(response?.ok);
      });
    });
    actions.prepend(posted);
  }

  panel.append(area, meta, actions);
}

function suggest(postEl, button) {
  const post = collectPost(postEl);
  if (!post.text) {
    renderPanel(postEl, {
      error: "Couldn't find this post's text (LinkedIn may have changed its HTML — check selectors.js).",
      onRetry: () => suggest(postEl, button),
    });
    return;
  }

  button.disabled = true;
  renderPanel(postEl, { loading: true });

  chrome.runtime.sendMessage({ type: "suggest-comment", post }, (response) => {
    button.disabled = false;
    if (response?.ok) {
      renderPanel(postEl, {
        text: response.data.text,
        angle: response.data.angle,
        id: response.data.id,
        note: post.top_comments.length
          ? `avoided repeating ${post.top_comments.length} visible comments`
          : "tip: open the comments first to avoid repeating them",
        onRetry: () => suggest(postEl, button),
      });
    } else {
      renderPanel(postEl, {
        error: response?.error ?? "unknown error",
        onRetry: () => suggest(postEl, button),
      });
    }
  });
}

function attachButton(postEl) {
  if (postEl.dataset.lpReady) return;
  // Only real posts with text: skips cards like "Who viewed your profile" or job anniversaries.
  // Not marked as ready, so a post whose text loads later is picked up by the next scan.
  if (!postEl.querySelector(LP_SELECTORS.text)) return;
  postEl.dataset.lpReady = "1";

  const button = document.createElement("button");
  button.type = "button";
  button.className = "lp-button";
  button.textContent = "💡 Suggest comment";
  button.addEventListener("click", () => suggest(postEl, button));

  postEl.prepend(button);
  queueRank(postEl);
}

// ---- Ranking badges (rules only, no AI: instant and free) ----
// New posts are sent in small batches to /posts/rank; the ones that score get a badge
// explaining why ("Hiring manager · Vancouver · UI/UX Design").
const rankQueue = [];
let rankTimer;

function queueRank(postEl) {
  const post = collectPost(postEl);
  if (!post.text) return;
  rankQueue.push({ el: postEl, post });
  clearTimeout(rankTimer);
  rankTimer = setTimeout(flushRank, 800);
}

function flushRank() {
  const batch = rankQueue.splice(0, 20);
  if (batch.length === 0) return;

  chrome.runtime.sendMessage({ type: "rank-posts", posts: batch.map((b) => b.post), limit: batch.length }, (response) => {
    // Badges are a bonus: if the API is offline we stay quiet (the 💡 button shows the error).
    if (response?.ok) {
      const byText = new Map(batch.map((b) => [b.post.text, b.el]));
      response.data.forEach((ranked) => {
        const el = byText.get(ranked.post.text);
        if (el) renderBadge(el, ranked);
      });
    }
    if (rankQueue.length) flushRank();
  });
}

function renderBadge(postEl, ranked) {
  postEl.querySelector(".lp-badge")?.remove();
  const hirer = ["recruiter", "hiring_manager"].includes(ranked.author_type);
  const icon = hirer ? "🎯" : ranked.job_opening ? "💼" : ranked.momentum_label === "Trending" ? "🔥" : "✨";

  const badge = document.createElement("p");
  badge.className = `lp-badge${hirer || ranked.job_opening ? " lp-badge--high" : ""}`;
  badge.textContent = `${icon} ${ranked.reason}`;
  badge.title = `Why this post: score ${ranked.score}${ranked.momentum ? ` (+${ranked.momentum} momentum)` : ""} — rules in RankPosts, no AI`;
  postEl.querySelector(".lp-button")?.after(badge);
}

// The feed loads posts as you scroll, so we watch the DOM for new ones.
// Debounced: LinkedIn fires hundreds of mutations per second; scan at most every 500ms.
const scan = () => document.querySelectorAll(LP_SELECTORS.post).forEach(attachButton);
let scanTimer;
new MutationObserver(() => {
  clearTimeout(scanTimer);
  scanTimer = setTimeout(scan, 500);
}).observe(document.body, { childList: true, subtree: true });
scan();
