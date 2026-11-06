// Service worker: the ONLY part of the extension that talks to the API.
// The content script (feed) and the popup (Post Creator) send it messages;
// it maps each message type to an endpoint. Same idea as the LLM adapters:
// one place that knows the outside world.
//
// The AI key NEVER lives in the extension — it stays on the Rails server.
const API_URL = "http://localhost:9292";

const ROUTES = {
  "suggest-comment": (msg) => ["/comments/suggest", { post: msg.post }],
  "generate-post": (msg) => ["/posts/generate", { brief: msg.brief }],
  "check-post": (msg) => ["/posts/check", { body: msg.body, hashtags: msg.hashtags, idea: msg.idea }],
  "rank-posts": (msg) => ["/posts/rank", { posts: msg.posts, limit: msg.limit }],
};

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (message.type === "start-post-job") {
    startPostJob(message.brief).then(sendResponse);
    return true;
  }

  const route = ROUTES[message.type];
  if (!route) return false;

  const [path, body] = route(message);
  callApi(path, body).then(sendResponse);
  return true; // keep the channel open for the async response
});

async function callApi(path, body) {
  try {
    const res = await fetch(`${API_URL}${path}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
    const data = await res.json();
    return res.ok ? { ok: true, data } : { ok: false, error: data.error ?? `HTTP ${res.status}` };
  } catch {
    return { ok: false, error: "API is offline. Start it with `docker compose up`." };
  }
}

// ---- Post Creator jobs ----
// The popup is destroyed as soon as it loses focus, so it can't wait 1–3 minutes for a local
// model. The service worker owns the request instead and writes progress to chrome.storage;
// the popup only reads it (now or the next time you open it). The toolbar badge tells you
// when it's done even with the popup closed.

const JOB_KEY = "postJob";

async function startPostJob(brief) {
  const { [JOB_KEY]: current } = await chrome.storage.local.get(JOB_KEY);
  if (current?.status === "running") return { ok: true, alreadyRunning: true };

  const job = { id: crypto.randomUUID(), status: "running", startedAt: Date.now(), brief };
  await chrome.storage.local.set({ [JOB_KEY]: job });
  setBadge("…", "#5e6670");

  runJob(job); // not awaited: answer the popup right away
  return { ok: true, id: job.id };
}

async function runJob(job) {
  // MV3 service workers sleep after ~30s without events; a cheap extension API call every
  // 20s keeps this one awake while the AI is still writing.
  const keepAlive = setInterval(() => chrome.runtime.getPlatformInfo(), 20_000);
  try {
    const response = await callApi("/posts/generate", { brief: job.brief });
    const finished = response.ok
      ? { ...job, status: "done", data: response.data, finishedAt: Date.now() }
      : { ...job, status: "error", error: response.error, finishedAt: Date.now() };
    await chrome.storage.local.set({ [JOB_KEY]: finished });
    setBadge(response.ok ? "✓" : "!", response.ok ? "#057642" : "#b24020");
  } finally {
    clearInterval(keepAlive);
  }
}

function setBadge(text, color) {
  chrome.action.setBadgeText({ text });
  chrome.action.setBadgeBackgroundColor({ color });
}
