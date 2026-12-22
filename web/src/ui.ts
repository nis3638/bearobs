import { LinkedDemo } from "./demo-resolver.js";
import { escapeHtml, SearchHit } from "./search.js";
import { NoteRecord } from "./vault-scanner.js";

const SHANGHAI_DTF = new Intl.DateTimeFormat("sv-SE", {
  timeZone: "Asia/Shanghai",
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
  hour12: false
});

export function formatTimestampShanghai(mtimeMs: number): string {
  return SHANGHAI_DTF.format(new Date(mtimeMs));
}

const BASE_STYLES = `
:root {
  color-scheme: light dark;
  --bg: #f5f6f2;
  --surface: #ffffff;
  --surface-subtle: #eef1ec;
  --ink: #17211e;
  --ink-secondary: #52615b;
  --ink-muted: #76857f;
  --border: #dce2dc;
  --accent: #0b6b5a;
  --accent-hover: #085446;
  --accent-soft: #e3f2ee;
  --accent-border: #b6dcd3;
  --mark-bg: #fde68a;
  --mark-ink: #1f2937;
  --code-bg: #f1f4f1;
  --warn-bg: #fef3c7;
  --warn-ink: #92400e;
  --shadow-sm: 0 1px 2px rgba(16, 28, 24, 0.05);
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #111615;
    --surface: #18201e;
    --surface-subtle: #202a27;
    --ink: #e8eeec;
    --ink-secondary: #a4b3ad;
    --ink-muted: #788882;
    --border: #2b3834;
    --accent: #38b29a;
    --accent-hover: #52c7b0;
    --accent-soft: #16332d;
    --accent-border: #24574c;
    --mark-bg: #785c12;
    --mark-ink: #fef9c3;
    --code-bg: #131a18;
    --warn-bg: #3b2a10;
    --warn-ink: #fcd34d;
    --shadow-sm: 0 1px 3px rgba(0, 0, 0, 0.3);
  }
}
*, *::before, *::after { box-sizing: border-box; }
body {
  margin: 0;
  background: var(--bg);
  color: var(--ink);
  font: 16px/1.65 -apple-system, BlinkMacSystemFont, "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", system-ui, sans-serif;
  -webkit-font-smoothing: antialiased;
}
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
.topbar {
  position: sticky;
  top: 0;
  z-index: 20;
  background: color-mix(in srgb, var(--surface) 90%, transparent);
  backdrop-filter: blur(10px);
  border-bottom: 1px solid var(--border);
}
.topbar-inner {
  max-width: 1160px;
  margin: 0 auto;
  padding: 10px 18px;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
}
.brand {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-weight: 700;
  font-size: 17px;
  color: var(--ink);
  text-decoration: none !important;
}
.brand-dot {
  width: 10px;
  height: 10px;
  border-radius: 3px;
  background: var(--accent);
}
.nav-tabs {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.nav-tab {
  padding: 5px 11px;
  border-radius: 8px;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink-secondary);
}
.nav-tab.active {
  background: var(--accent-soft);
  color: var(--accent);
}
.nav-tab.upcoming {
  opacity: 0.58;
  cursor: default;
  font-weight: 500;
}
.container {
  max-width: 1160px;
  margin: 0 auto;
  padding: 20px 18px 56px;
}
.search-shell {
  max-width: 820px;
  margin: 0 auto;
}
.search-form {
  display: flex;
  gap: 8px;
  margin-bottom: 12px;
}
.search-input-wrap {
  position: relative;
  flex: 1;
}
.search-input {
  width: 100%;
  padding: 11px 14px;
  font: inherit;
  font-size: 15.5px;
  color: var(--ink);
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 10px;
  box-shadow: var(--shadow-sm);
  outline: none;
}
.search-input:focus {
  border-color: var(--accent);
  box-shadow: 0 0 0 3px var(--accent-soft);
}
.btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  padding: 10px 16px;
  border-radius: 10px;
  border: 1px solid transparent;
  font: inherit;
  font-size: 14.5px;
  font-weight: 600;
  cursor: pointer;
  text-decoration: none !important;
  white-space: nowrap;
}
.btn-primary {
  background: var(--accent);
  color: #ffffff;
}
.btn-primary:hover {
  background: var(--accent-hover);
}
.btn-ghost {
  background: var(--surface);
  color: var(--ink-secondary);
  border-color: var(--border);
}
.filter-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  margin-bottom: 16px;
}
.dir-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.dir-pill {
  padding: 4px 10px;
  border-radius: 999px;
  font-size: 12.5px;
  border: 1px solid var(--border);
  background: var(--surface);
  color: var(--ink-secondary);
  text-decoration: none !important;
}
.dir-pill.active {
  background: var(--accent-soft);
  border-color: var(--accent-border);
  color: var(--accent);
  font-weight: 600;
}
.result-summary {
  font-size: 13px;
  color: var(--ink-muted);
}
.note-list {
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.note-card {
  display: block;
  padding: 15px 18px;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 12px;
  box-shadow: var(--shadow-sm);
  color: inherit;
  text-decoration: none !important;
  transition: border-color 0.14s ease;
}
.note-card:hover {
  border-color: var(--accent);
}
.note-card-head {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  justify-content: space-between;
  gap: 8px;
  margin-bottom: 6px;
}
.note-card-title {
  margin: 0;
  font-size: 17px;
  font-weight: 650;
  line-height: 1.4;
  color: var(--ink);
}
.demo-badge {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 2px 9px;
  border-radius: 999px;
  font-size: 12px;
  font-weight: 600;
  background: var(--accent-soft);
  color: var(--accent);
  border: 1px solid var(--accent-border);
}
.note-snippet {
  margin: 0 0 10px;
  font-size: 14.5px;
  line-height: 1.6;
  color: var(--ink-secondary);
  word-break: break-word;
}
mark {
  background: var(--mark-bg);
  color: var(--mark-ink);
  padding: 0 2px;
  border-radius: 3px;
}
.note-meta {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  font-size: 12.5px;
  color: var(--ink-muted);
}
.tag-chip {
  padding: 1px 7px;
  border-radius: 5px;
  background: var(--surface-subtle);
  color: var(--ink-secondary);
}
.empty-box {
  padding: 36px 20px;
  text-align: center;
  background: var(--surface);
  border: 1px dashed var(--border);
  border-radius: 12px;
  color: var(--ink-secondary);
}

/* Reader layout: stacked on mobile (demos on top!), 2-column on desktop */
.back-row {
  margin-bottom: 14px;
}
.back-link {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 14px;
  font-weight: 500;
  color: var(--ink-secondary);
}
.reader-grid {
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  grid-template-areas:
    "header"
    "aside"
    "article";
  gap: 16px;
}
@media (min-width: 960px) {
  .reader-grid {
    grid-template-columns: minmax(0, 1fr) 310px;
    grid-template-areas:
      "header aside"
      "article aside";
    align-items: start;
    gap: 24px;
  }
  .reader-aside {
    position: sticky;
    top: 72px;
  }
}
.reader-header {
  grid-area: header;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 14px 14px 4px 4px;
  padding: 22px 24px 16px;
}
.reader-title {
  margin: 0 0 10px;
  font-size: clamp(22px, 3vw, 28px);
  line-height: 1.32;
  letter-spacing: -0.01em;
}
.reader-article {
  grid-area: article;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 4px 4px 14px 14px;
  padding: 20px 24px 36px;
  min-width: 0;
}
@media (max-width: 600px) {
  .container { padding: 14px 12px 44px; }
  .reader-header { padding: 16px 16px 12px; }
  .reader-article { padding: 16px 16px 28px; }
}
.reader-aside {
  grid-area: aside;
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.panel-card {
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 12px;
  padding: 15px 16px;
  box-shadow: var(--shadow-sm);
}
.panel-card.demo-highlight {
  border-color: var(--accent-border);
}
.panel-heading {
  margin: 0 0 10px;
  font-size: 13.5px;
  font-weight: 700;
  color: var(--ink);
  display: flex;
  align-items: center;
  justify-content: space-between;
}
.demo-items {
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.demo-item {
  padding: 11px 12px;
  border-radius: 10px;
  background: var(--surface-subtle);
  border: 1px solid var(--border);
}
.demo-item-title {
  font-size: 14.5px;
  font-weight: 650;
  line-height: 1.38;
  margin-bottom: 4px;
  color: var(--ink);
}
.demo-item-path {
  font-size: 12px;
  color: var(--ink-muted);
  margin-bottom: 9px;
  word-break: break-all;
  font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
}
.demo-open-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 100%;
  padding: 7px 12px;
  border-radius: 8px;
  background: var(--accent);
  color: #ffffff !important;
  font-size: 13.5px;
  font-weight: 600;
  text-decoration: none !important;
}
.demo-open-btn:hover {
  background: var(--accent-hover);
}
.demo-missing-tag {
  display: inline-block;
  padding: 3px 8px;
  border-radius: 6px;
  font-size: 12px;
  background: var(--warn-bg);
  color: var(--warn-ink);
}

/* Markdown Prose Typography */
.prose {
  max-width: 74ch;
  font-size: 16px;
  line-height: 1.76;
  color: var(--ink);
  overflow-wrap: break-word;
}
.prose > :first-child { margin-top: 0; }
.prose > :last-child { margin-bottom: 0; }
.prose h1, .prose h2, .prose h3, .prose h4 {
  margin: 1.55em 0 0.55em;
  line-height: 1.35;
  font-weight: 700;
}
.prose h1 { font-size: 1.45em; }
.prose h2 {
  font-size: 1.26em;
  padding-bottom: 0.25em;
  border-bottom: 1px solid var(--border);
}
.prose h3 { font-size: 1.12em; }
.prose p, .prose ul, .prose ol, .prose blockquote, .prose pre, .prose .table-scroll, .prose .callout {
  margin: 0 0 1.05em;
}
.prose ul, .prose ol { padding-left: 1.45em; }
.prose li + li { margin-top: 0.28em; }
.prose li.task-list-item { list-style: none; margin-left: -1.2em; }
.prose code {
  font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
  font-size: 0.88em;
  background: var(--code-bg);
  padding: 0.16em 0.4em;
  border-radius: 5px;
}
.prose pre {
  background: var(--code-bg);
  border: 1px solid var(--border);
  border-radius: 10px;
  padding: 13px 15px;
  overflow-x: auto;
  -webkit-overflow-scrolling: touch;
  line-height: 1.52;
}
.prose pre code {
  background: transparent;
  padding: 0;
  font-size: 13.5px;
}
.prose blockquote {
  border-left: 3px solid var(--accent);
  margin-left: 0;
  padding: 4px 0 4px 14px;
  color: var(--ink-secondary);
}
.prose .table-scroll {
  width: 100%;
  overflow-x: auto;
  -webkit-overflow-scrolling: touch;
  border: 1px solid var(--border);
  border-radius: 9px;
}
.prose table {
  width: 100%;
  border-collapse: collapse;
  font-size: 14.5px;
}
.prose th, .prose td {
  padding: 9px 12px;
  border-bottom: 1px solid var(--border);
  text-align: left;
  vertical-align: top;
}
.prose th {
  background: var(--surface-subtle);
  font-weight: 650;
  white-space: nowrap;
}
.prose tr:last-child td { border-bottom: none; }
.prose hr {
  border: 0;
  border-top: 1px solid var(--border);
  margin: 1.8em 0;
}
.inline-demo-pill {
  display: inline-flex;
  align-items: center;
  padding: 1px 8px;
  border-radius: 6px;
  background: var(--accent-soft);
  border: 1px solid var(--accent-border);
  color: var(--accent) !important;
  font-weight: 600;
  font-size: 0.92em;
}
.note-wikilink {
  border-bottom: 1px dashed var(--accent);
}
.unresolved-wikilink, .intra-heading-ref {
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--surface-subtle);
  color: var(--ink-secondary);
  font-size: 0.93em;
}
.callout {
  border: 1px solid var(--accent-border);
  background: var(--accent-soft);
  border-radius: 10px;
  padding: 11px 14px;
}
.callout-title {
  font-weight: 700;
  font-size: 14px;
  color: var(--accent);
  margin-bottom: 4px;
}
.callout-body > :last-child { margin-bottom: 0; }
.login-card {
  max-width: 380px;
  margin: 64px auto;
  padding: 26px 24px;
  background: var(--surface);
  border: 1px solid var(--border);
  border-radius: 14px;
  box-shadow: var(--shadow-sm);
}
.error-banner {
  padding: 9px 12px;
  margin-bottom: 14px;
  border-radius: 8px;
  background: var(--warn-bg);
  color: var(--warn-ink);
  font-size: 13.5px;
}
`;

function renderDocumentShell(options: {
  readonly pageTitle: string;
  readonly siteTitle: string;
  readonly bodyHtml: string;
  readonly showLogout?: boolean;
}): string {
  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>${escapeHtml(options.pageTitle)} · ${escapeHtml(options.siteTitle)}</title>
  <style>${BASE_STYLES}</style>
</head>
<body>
  <header class="topbar">
    <div class="topbar-inner">
      <a href="/" class="brand">
        <span class="brand-dot" aria-hidden="true"></span>
        <span>${escapeHtml(options.siteTitle)}</span>
      </a>
      <nav class="nav-tabs" aria-label="主导航">
        <a href="/" class="nav-tab active">专题与笔记</a>
        <span class="nav-tab upcoming" title="二期接入 Anki 与卡片回顾">复习 · 待接入</span>
        ${
          options.showLogout
            ? `<form method="post" action="/logout" style="margin:0;display:inline;"><button type="submit" class="nav-tab" style="background:none;border:0;cursor:pointer;">退出</button></form>`
            : ""
        }
      </nav>
    </div>
  </header>
  <main class="container">
    ${options.bodyHtml}
  </main>
</body>
</html>`;
}

export function renderLoginPage(options: {
  readonly siteTitle: string;
  readonly nextPath: string;
  readonly hasError: boolean;
}): string {
  const bodyHtml = `
    <section class="login-card">
      <h1 style="margin:0 0 6px;font-size:20px;">访问验证</h1>
      <p style="margin:0 0 16px;font-size:14px;color:var(--ink-secondary);">
        输入访问口令以查看专题笔记与交互演示（本设备 30 天内免重复输入）。
      </p>
      ${options.hasError ? `<div class="error-banner" role="alert">口令不正确，请重试。</div>` : ""}
      <form method="post" action="/login">
        <input type="hidden" name="next" value="${escapeHtml(options.nextPath)}" />
        <input
          type="password"
          name="password"
          class="search-input"
          placeholder="访问口令"
          autofocus
          required
          style="margin-bottom:12px;"
        />
        <button type="submit" class="btn btn-primary" style="width:100%;">进入 ${escapeHtml(options.siteTitle)}</button>
      </form>
    </section>
  `;
  return renderDocumentShell({
    pageTitle: "访问验证",
    siteTitle: options.siteTitle,
    bodyHtml
  });
}

export function renderSearchPage(options: {
  readonly siteTitle: string;
  readonly query: string;
  readonly selectedDir: string | null;
  readonly noteDirs: readonly string[];
  readonly totalByDir: ReadonlyMap<string, number>;
  readonly totalNotesCount: number;
  readonly hits: readonly SearchHit[];
  readonly showLogout: boolean;
}): string {
  const buildFilterHref = (dir: string | null): string => {
    const params = new URLSearchParams();
    if (options.query.trim()) params.set("q", options.query.trim());
    if (dir) params.set("dir", dir);
    const qs = params.toString();
    return qs ? `/?${qs}` : "/";
  };

  const dirPillsHtml =
    options.noteDirs.length > 1
      ? `<div class="dir-pills" role="navigation" aria-label="目录筛选">
          <a href="${escapeHtml(buildFilterHref(null))}" class="dir-pill${options.selectedDir === null ? " active" : ""}">
            全部 (${options.totalNotesCount})
          </a>
          ${options.noteDirs
            .map((dir) => {
              const count = options.totalByDir.get(dir) ?? 0;
              const isActive = options.selectedDir === dir;
              return `<a href="${escapeHtml(buildFilterHref(dir))}" class="dir-pill${isActive ? " active" : ""}">${escapeHtml(dir)} (${count})</a>`;
            })
            .join("")}
        </div>`
      : `<div class="dir-pills"><span class="dir-pill active">目录：${escapeHtml(options.noteDirs[0] ?? "")} (${options.totalNotesCount})</span></div>`;

  const cardsHtml =
    options.hits.length === 0
      ? `<div class="empty-box">
          ${
            options.query.trim()
              ? `未找到匹配「<strong>${escapeHtml(options.query)}</strong>」的笔记。`
              : "当前选定目录下暂无 Markdown 笔记。"
          }
        </div>`
      : `<div class="note-list">
          ${options.hits
            .map((hit) => {
              const params = new URLSearchParams({ file: hit.note.vaultRelPath });
              if (options.query.trim()) params.set("q", options.query.trim());
              if (options.selectedDir) params.set("dir", options.selectedDir);
              const href = `/note?${params.toString()}`;

              const liveDemoCount = hit.note.demos.filter((d) => d.exists).length;
              const demoBadge =
                liveDemoCount > 0
                  ? `<span class="demo-badge">⚡ ${liveDemoCount} 个交互演示</span>`
                  : hit.note.demos.length > 0
                    ? `<span class="demo-missing-tag">演示待补齐</span>`
                    : "";

              const tagChips = hit.note.tags
                .slice(0, 3)
                .map((t) => `<span class="tag-chip">#${escapeHtml(t)}</span>`)
                .join("");

              return `<a href="${escapeHtml(href)}" class="note-card">
                <div class="note-card-head">
                  <h2 class="note-card-title">${hit.highlightedTitleHtml}</h2>
                  ${demoBadge}
                </div>
                <p class="note-snippet">${hit.snippetHtml}</p>
                <div class="note-meta">
                  <span>${escapeHtml(hit.note.vaultRelPath)}</span>
                  <span>更新于 ${escapeHtml(formatTimestampShanghai(hit.note.mtimeMs))}</span>
                  ${tagChips}
                </div>
              </a>`;
            })
            .join("")}
        </div>`;

  const summaryText = options.query.trim()
    ? `搜索「${escapeHtml(options.query.trim())}」命中 ${options.hits.length} 篇`
    : `共 ${options.hits.length} 篇笔记（按最近修改排序）`;

  const bodyHtml = `
    <div class="search-shell">
      <form method="get" action="/" class="search-form" role="search">
        ${options.selectedDir ? `<input type="hidden" name="dir" value="${escapeHtml(options.selectedDir)}" />` : ""}
        <div class="search-input-wrap">
          <input
            id="q-input"
            type="search"
            name="q"
            value="${escapeHtml(options.query)}"
            class="search-input"
            placeholder="按标题或正文搜索笔记（按 / 快速聚焦）…"
            autocomplete="off"
          />
        </div>
        <button type="submit" class="btn btn-primary">搜索</button>
        ${options.query.trim() ? `<a href="${escapeHtml(options.selectedDir ? `/?dir=${encodeURIComponent(options.selectedDir)}` : "/")}" class="btn btn-ghost">清除</a>` : ""}
      </form>
      <div class="filter-bar">
        ${dirPillsHtml}
        <div class="result-summary">${summaryText}</div>
      </div>
      ${cardsHtml}
    </div>
    <script>
      document.addEventListener("keydown", function (e) {
        var input = document.getElementById("q-input");
        if (!input || document.activeElement === input) return;
        if (e.key === "/" || ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k")) {
          e.preventDefault();
          input.focus();
          input.select();
        }
      });
    </script>
  `;

  return renderDocumentShell({
    pageTitle: options.query.trim() ? `搜索：${options.query.trim()}` : "专题与笔记",
    siteTitle: options.siteTitle,
    bodyHtml,
    showLogout: options.showLogout
  });
}

function renderDemoPanelHtml(demos: readonly LinkedDemo[]): string {
  if (demos.length === 0) {
    return `
      <div class="panel-card">
        <h2 class="panel-heading"><span>关联交互演示</span></h2>
        <p style="margin:0;font-size:13px;color:var(--ink-muted);">
          本篇笔记暂未关联 HTML 演示。可在 Obsidian 正文使用 <code>[[文件名.html]]</code> 或 Frontmatter <code>demos:</code> 关联。
        </p>
      </div>
    `;
  }

  const itemsHtml = demos
    .map((demo) => {
      if (demo.exists && demo.url) {
        return `<div class="demo-item">
          <div class="demo-item-title">${escapeHtml(demo.title)}</div>
          <div class="demo-item-path">${escapeHtml(demo.demoRelPath ?? demo.rawTarget)}</div>
          <a href="${escapeHtml(demo.url)}" target="_blank" rel="noopener noreferrer" class="demo-open-btn">
            打开交互演示 ↗
          </a>
        </div>`;
      }
      return `<div class="demo-item">
        <div class="demo-item-title">${escapeHtml(demo.title)}</div>
        <div class="demo-item-path">${escapeHtml(demo.rawTarget)}</div>
        <span class="demo-missing-tag">未在演示目录找到该 HTML 文件</span>
      </div>`;
    })
    .join("");

  return `
    <div class="panel-card demo-highlight">
      <h2 class="panel-heading">
        <span>⚡ 关联交互演示</span>
        <span style="font-size:12px;color:var(--accent);">${demos.filter((d) => d.exists).length}/${demos.length}</span>
      </h2>
      <div class="demo-items">
        ${itemsHtml}
      </div>
    </div>
  `;
}

export function renderNoteReaderPage(options: {
  readonly siteTitle: string;
  readonly note: NoteRecord;
  readonly articleHtml: string;
  readonly backHref: string;
  readonly backLabel: string;
  readonly duduWebBaseUrl: string | null;
  readonly showLogout: boolean;
}): string {
  const tagChips = options.note.tags
    .map((t) => `<span class="tag-chip">#${escapeHtml(t)}</span>`)
    .join("");

  let duduPanelHtml = "";
  if (options.note.duduTaskId) {
    const appUri = `dudulist://task/${options.note.duduTaskId}`;
    const webUri = options.duduWebBaseUrl
      ? `${options.duduWebBaseUrl}/?task=${options.note.duduTaskId}`
      : null;
    duduPanelHtml = `
      <div class="panel-card">
        <h2 class="panel-heading"><span>关联行动任务</span></h2>
        <div style="display:flex;flex-direction:column;gap:8px;">
          <a href="${escapeHtml(appUri)}" class="btn btn-ghost" style="font-size:13px;padding:7px 10px;">
            在嘟嘟清单 App 打开
          </a>
          ${
            webUri
              ? `<a href="${escapeHtml(webUri)}" target="_blank" rel="noopener noreferrer" class="btn btn-ghost" style="font-size:13px;padding:7px 10px;">在嘟嘟清单 Web 打开 ↗</a>`
              : ""
          }
        </div>
      </div>
    `;
  }

  const bodyHtml = `
    <div class="back-row">
      <a href="${escapeHtml(options.backHref)}" class="back-link">← ${escapeHtml(options.backLabel)}</a>
    </div>
    <div class="reader-grid">
      <header class="reader-header">
        <h1 class="reader-title">${escapeHtml(options.note.title)}</h1>
        <div class="note-meta">
          <span>路径：<code>${escapeHtml(options.note.vaultRelPath)}</code></span>
          <span>最后修改：${escapeHtml(formatTimestampShanghai(options.note.mtimeMs))}</span>
          ${tagChips}
        </div>
      </header>
      <aside class="reader-aside" aria-label="关联演示与信息">
        ${renderDemoPanelHtml(options.note.demos)}
        ${duduPanelHtml}
      </aside>
      <article class="reader-article">
        <div class="prose">
          ${options.articleHtml}
        </div>
      </article>
    </div>
  `;

  return renderDocumentShell({
    pageTitle: options.note.title,
    siteTitle: options.siteTitle,
    bodyHtml,
    showLogout: options.showLogout
  });
}

export function renderErrorPage(options: {
  readonly siteTitle: string;
  readonly statusCode: number;
  readonly title: string;
  readonly message: string;
}): string {
  const bodyHtml = `
    <div class="empty-box" style="max-width:540px;margin:40px auto;">
      <h1 style="margin:0 0 8px;font-size:20px;">${options.statusCode} · ${escapeHtml(options.title)}</h1>
      <p style="margin:0 0 18px;">${escapeHtml(options.message)}</p>
      <a href="/" class="btn btn-primary">返回笔记列表</a>
    </div>
  `;
  return renderDocumentShell({
    pageTitle: options.title,
    siteTitle: options.siteTitle,
    bodyHtml
  });
}
