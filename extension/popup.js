// Post Creator popup: collects the brief, asks background.js to call the API,
// shows an editable result with alternative hooks and an engagement checklist.
// It never publishes — you copy and paste it yourself.

const form = document.getElementById("brief-form");
const button = document.getElementById("generate");
const status = document.getElementById("status");
const result = document.getElementById("result");
const bodyField = document.getElementById("body");
const hashtagsField = document.getElementById("hashtags");
const hooksBlock = document.getElementById("hooks-block");
const hooksList = document.getElementById("hooks");
const checksList = document.getElementById("checks");
const copyButton = document.getElementById("copy");
const postedButton = document.getElementById("posted");
const historyLine = document.getElementById("history-line");

const FIELDS = ["idea", "goal", "topics", "audience", "tone"];

// Popups close as soon as you click away, so NOTHING important lives only in this page:
// - the brief is saved while you type;
// - generation runs in background.js (a "job" in chrome.storage), not here;
// - the last draft is saved on every edit.
const JOB_KEY = "postJob";
const STALE_AFTER_MS = 15 * 60 * 1000; // a job "running" longer than this was interrupted (streamed answers on a slow CPU can take 10 min)

chrome.storage.local.get(["lastBrief", "lastDraft", JOB_KEY]).then(({ lastBrief, lastDraft, [JOB_KEY]: job }) => {
  FIELDS.forEach((name) => {
    if (lastBrief?.[name]) form.elements[name].value = lastBrief[name];
  });
  if (job && !job.seen) {
    applyJob(job); // a job finished (or is still running) since the popup was last open
  } else if (lastDraft) {
    draftJobId = lastDraft.jobId;
    showResult(lastDraft, "Your last draft. Edit it or write a new one.");
    recheck();
  }
});

// Live updates while the popup stays open.
chrome.storage.onChanged.addListener((changes, area) => {
  const job = changes[JOB_KEY]?.newValue;
  if (area === "local" && job && !job.seen) applyJob(job);
});

function applyJob(job) {
  if (job.status === "running") {
    if (Date.now() - job.startedAt > STALE_AFTER_MS) {
      chrome.storage.local.remove(JOB_KEY);
      setBusy(false, "⚠️ The last generation was interrupted. Try again.");
      return;
    }
    const seconds = Math.round((Date.now() - job.startedAt) / 1000);
    setBusy(true, `Writing your post… ${seconds}s so far. You can close this popup — it keeps going (watch the badge).`);
    return;
  }

  // Shown once: mark it as seen so reopening the popup shows your (possibly edited) draft instead.
  chrome.action.setBadgeText({ text: "" });
  chrome.storage.local.set({ [JOB_KEY]: { ...job, seen: true } });
  if (job.status === "done") {
    const d = job.data;
    showResult({ body: d.body, hashtags: d.hashtags, hooks: d.hooks ?? [], checks: d.checks ?? [], historyId: d.id },
               "Done. Edit anything before copying.");
    saveDraft(job.id);
    button.disabled = false;
  } else {
    setBusy(false, `⚠️ ${job.error ?? "unknown error"}`);
  }
}

// Save the brief while typing (debounced), not only on submit.
let briefTimer;
form.addEventListener("input", () => {
  clearTimeout(briefTimer);
  briefTimer = setTimeout(() => chrome.storage.local.set({ lastBrief: formValues() }), 300);
});

function formValues() {
  return Object.fromEntries(FIELDS.map((name) => [name, form.elements[name].value.trim()]));
}

form.addEventListener("submit", (event) => {
  event.preventDefault();

  const values = formValues();
  chrome.storage.local.set({ lastBrief: values });

  const brief = {
    idea: values.idea,
    ...(values.goal && { goal: values.goal }),
    topics: values.topics.split(",").map((t) => t.trim()).filter(Boolean),
    ...(values.audience && { audience: values.audience }),
    ...(values.tone && { tone: values.tone }),
  };

  setBusy(true, "Writing your post… You can close this popup — it keeps going (watch the badge).");
  chrome.runtime.sendMessage({ type: "start-post-job", brief }, (response) => {
    if (response?.alreadyRunning) status.textContent = "Still writing the previous post — the result will show up here.";
    else if (!response?.ok) setBusy(false, "⚠️ Couldn't start. Reload the extension and try again.");
  });
});

function showResult(draft, message) {
  historyId = draft.historyId ?? null;
  published = Boolean(draft.published);
  renderPosted();
  bodyField.value = draft.body;
  hashtagsField.value = (draft.hashtags ?? []).join(" ");
  renderHooks(draft.hooks ?? []);
  renderChecks(draft.checks ?? []);
  result.hidden = false;
  status.textContent = message;
}

// Alternative first lines: "Use" swaps the post's first line for the chosen hook.
function renderHooks(hooks) {
  hooksList.replaceChildren();
  hooksBlock.hidden = hooks.length === 0;
  hooks.forEach((hook) => {
    const item = document.createElement("li");
    const text = document.createElement("span");
    text.textContent = hook;
    const use = document.createElement("button");
    use.type = "button";
    use.className = "small";
    use.textContent = "Use";
    use.setAttribute("aria-label", `Use this opening: ${hook}`);
    use.addEventListener("click", () => {
      const [, ...rest] = bodyField.value.split("\n");
      bodyField.value = [hook, ...rest].join("\n");
      recheck();
      bodyField.focus();
    });
    item.append(text, use);
    hooksList.append(item);
  });
}

function renderChecks(checks) {
  checksList.replaceChildren();
  checks.forEach((check) => {
    const item = document.createElement("li");
    item.className = check.passed ? "pass" : "fail";
    const mark = document.createElement("span");
    mark.className = "mark";
    mark.textContent = check.passed ? "✓" : "✗";
    mark.setAttribute("aria-label", check.passed ? "passed" : "needs work");
    const label = document.createElement("span");
    label.textContent = check.label;
    item.append(mark, label);
    if (check.tip) {
      const tip = document.createElement("small");
      tip.textContent = check.tip;
      item.append(tip);
    }
    checksList.append(item);
  });
}

// Re-run the checklist as you edit. The API applies rules only (no AI), so it is instant.
let recheckTimer;
function recheck() {
  saveDraft();
  clearTimeout(recheckTimer);
  recheckTimer = setTimeout(() => {
    chrome.runtime.sendMessage(
      { type: "check-post", body: bodyField.value, hashtags: currentHashtags(), idea: form.elements.idea.value },
      (response) => { if (response?.ok) renderChecks(response.data); }
    );
  }, 600);
}

bodyField.addEventListener("input", recheck);
hashtagsField.addEventListener("input", recheck);

function currentHashtags() {
  return hashtagsField.value.split(/\s+/).filter(Boolean);
}

// jobId marks which generation this draft came from, so reopening the popup doesn't
// overwrite your edits with the same result again.
let draftJobId;
function saveDraft(jobId = draftJobId) {
  draftJobId = jobId;
  const hooks = [...hooksList.querySelectorAll("li > span")].map((s) => s.textContent);
  chrome.storage.local.set({
    lastDraft: { body: bodyField.value, hashtags: currentHashtags(), hooks, checks: [], jobId, historyId, published },
  });
}

function fullText() {
  return [bodyField.value.trim(), hashtagsField.value.trim()].filter(Boolean).join("\n\n");
}

copyButton.addEventListener("click", async () => {
  await navigator.clipboard.writeText(fullText());
  status.textContent = "Copied to clipboard.";
});

// ---- Phase 5: history ----
// historyId comes from the API with each generated post (null if the server couldn't save it).
let historyId = null;
let published = false;

function renderPosted() {
  postedButton.hidden = !historyId;
  postedButton.disabled = published;
  postedButton.textContent = published ? "Saved to history ✓" : "I posted it";
}

// After pasting on LinkedIn: store the final text (your edits included).
postedButton.addEventListener("click", () => {
  postedButton.disabled = true;
  chrome.runtime.sendMessage({ type: "publish-suggestion", id: historyId, text: fullText() }, (response) => {
    if (response?.ok) {
      published = true;
      saveDraft();
      loadStats();
    } else {
      status.textContent = `⚠️ ${response?.error ?? "Couldn't save to history"}`;
    }
    renderPosted();
  });
});

// One line at the top: what you published this week. Quiet if the API is offline.
function loadStats() {
  chrome.runtime.sendMessage({ type: "history-stats", days: 7 }, (response) => {
    if (!response?.ok) return;
    const { comments, posts } = response.data;
    const plural = (n, word) => `${n} ${word}${n === 1 ? "" : "s"}`;
    historyLine.textContent =
      `This week: ${plural(comments.published, "comment")} and ${plural(posts.published, "post")} published ` +
      `(${comments.suggested + posts.suggested} suggested).`;
    historyLine.hidden = false;
  });
}
loadStats();

function setBusy(busy, message) {
  button.disabled = busy;
  status.textContent = message;
}
