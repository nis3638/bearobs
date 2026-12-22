import path from "node:path";
import MarkdownIt from "markdown-it";
import sanitizeHtml from "sanitize-html";
import { resolveDemoTarget } from "./demo-resolver.js";
import { escapeHtml } from "./search.js";
import { normalizeVaultRelativePath } from "./vault-path.js";
import { NoteRecord, VaultSnapshot } from "./vault-scanner.js";

const VALID_DUDU_URI_RE = /^dudulist:\/\/task\/[0-9a-f]{32}$/;

export interface RenderContext {
  readonly note: NoteRecord;
  readonly snapshot: VaultSnapshot;
}

function splitHrefAndAnchor(rawHref: string): {
  readonly pathPart: string;
  readonly anchorPart: string;
} {
  const idx = rawHref.search(/[?#]/);
  if (idx < 0) {
    return { pathPart: rawHref.trim(), anchorPart: "" };
  }
  return {
    pathPart: rawHref.slice(0, idx).trim(),
    anchorPart: rawHref.slice(idx).trim()
  };
}

function decodeSafely(input: string): string {
  try {
    return decodeURIComponent(input);
  } catch {
    return input;
  }
}

export function resolveVisibleNoteLink(
  rawTarget: string,
  fromNotePath: string,
  snapshot: VaultSnapshot
): { readonly targetNote: NoteRecord; readonly hash: string } | null {
  const { pathPart, anchorPart } = splitHrefAndAnchor(rawTarget);
  if (!pathPart) return null;

  const decoded = decodeSafely(pathPart).normalize("NFC");
  const hash = anchorPart.startsWith("#") ? anchorPart : "";

  const candidatesToTry: string[] = [];
  const withMd = decoded.endsWith(".md") ? decoded : `${decoded}.md`;

  // 1. Direct vault-relative path
  const directNorm = normalizeVaultRelativePath(withMd);
  if (directNorm) {
    candidatesToTry.push(directNorm);
  }

  // 2. Relative to current note's directory
  const noteDir = path.posix.dirname(fromNotePath);
  const relJoined = path.posix.normalize(path.posix.join(noteDir, withMd));
  if (!relJoined.startsWith("..")) {
    const relNorm = normalizeVaultRelativePath(relJoined);
    if (relNorm) {
      candidatesToTry.push(relNorm);
    }
  }

  for (const candidate of candidatesToTry) {
    const hit = snapshot.byVaultRelPath.get(candidate);
    if (hit) {
      return { targetNote: hit, hash };
    }
  }

  // 3. Unambiguous stem basename match (Obsidian shortest-path wiki link)
  if (!decoded.includes("/")) {
    const stem = decoded.endsWith(".md") ? decoded.slice(0, -3) : decoded;
    const matches = snapshot.byStemBasename.get(stem);
    if (matches && matches.length === 1 && matches[0]) {
      return { targetNote: matches[0], hash };
    }
  }

  return null;
}

function createMarkdownEngine(): MarkdownIt {
  const md = new MarkdownIt({
    html: true,
    linkify: true,
    typographer: false,
    breaks: false
  });

  // Obsidian Wiki Link inline rule: [[target]] / [[target|label]] / ![[target.html]]
  md.inline.ruler.before("link", "obsidian_wikilink", (state, silent) => {
    const src = state.src;
    const pos = state.pos;

    let start = pos;
    let isEmbed = false;
    if (src.charCodeAt(pos) === 0x21 /* ! */ && src.slice(pos + 1, pos + 3) === "[[") {
      isEmbed = true;
      start = pos + 3;
    } else if (src.slice(pos, pos + 2) === "[[") {
      start = pos + 2;
    } else {
      return false;
    }

    const closeIdx = src.indexOf("]]", start);
    if (closeIdx < 0) return false;

    const rawInner = src.slice(start, closeIdx);
    if (!rawInner.trim() || rawInner.includes("\n") || rawInner.includes("\r")) {
      return false;
    }

    if (silent) return true;

    const token = state.push("obsidian_wikilink", "", 0);
    token.meta = { rawInner: rawInner.trim(), isEmbed };
    state.pos = closeIdx + 2;
    return true;
  });

  md.renderer.rules.obsidian_wikilink = (tokens, idx, _options, env: RenderContext) => {
    const meta = tokens[idx]?.meta as { rawInner: string; isEmbed: boolean } | undefined;
    if (!meta) return "";

    const pipeIdx = meta.rawInner.indexOf("|");
    const target = (pipeIdx >= 0 ? meta.rawInner.slice(0, pipeIdx) : meta.rawInner).trim();
    const explicitLabel = pipeIdx >= 0 ? meta.rawInner.slice(pipeIdx + 1).trim() : "";

    const { pathPart } = splitHrefAndAnchor(target);

    // Case 1: Interactive HTML demo link
    if (pathPart.toLowerCase().endsWith(".html")) {
      const resolved = resolveDemoTarget(
        target,
        env.note.vaultRelPath,
        env.snapshot.demoCatalog
      );
      if (resolved.entry) {
        const label =
          explicitLabel ||
          resolved.entry.htmlTitle ||
          path.posix.basename(resolved.entry.demoRelPath);
        const href = `/demos/${resolved.entry.demoRelPath
          .split("/")
          .map(encodeURIComponent)
          .join("/")}${resolved.suffix}`;
        return `<a href="${escapeHtml(href)}" target="_blank" rel="noopener noreferrer" class="inline-demo-pill">${escapeHtml(label)} ↗</a>`;
      }
      const missingLabel = explicitLabel || resolved.fallbackName;
      return `<span class="unresolved-wikilink" title="未找到交互演示文件">${escapeHtml(missingLabel)}</span>`;
    }

    // Case 2: Intra-note heading link [[#Heading]]
    if (target.startsWith("#")) {
      const label = explicitLabel || target.slice(1);
      return `<span class="intra-heading-ref">§ ${escapeHtml(label)}</span>`;
    }

    // Case 3: Note Wiki Link
    const noteResolved = resolveVisibleNoteLink(target, env.note.vaultRelPath, env.snapshot);
    if (noteResolved) {
      const label = explicitLabel || noteResolved.targetNote.title;
      const href = `/note?file=${encodeURIComponent(noteResolved.targetNote.vaultRelPath)}`;
      return `<a href="${escapeHtml(href)}" class="note-wikilink">${escapeHtml(label)}</a>`;
    }

    const fallbackLabel = explicitLabel || target;
    return `<span class="unresolved-wikilink">${escapeHtml(fallbackLabel)}</span>`;
  };

  // Rewrite standard Markdown links for local .html demos, visible .md notes, and external URLs
  const defaultLinkOpen =
    md.renderer.rules.link_open ??
    ((tokens, idx, options, _env, self) => self.renderToken(tokens, idx, options));

  md.renderer.rules.link_open = (tokens, idx, options, env: RenderContext, self) => {
    const token = tokens[idx];
    const rawHref = token?.attrGet("href")?.trim();
    if (token && rawHref && env?.note && env?.snapshot) {
      const isExternal = /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rawHref) || rawHref.startsWith("//");
      if (!isExternal) {
        const { pathPart } = splitHrefAndAnchor(rawHref);
        if (pathPart.toLowerCase().endsWith(".html")) {
          const demoHit = resolveDemoTarget(
            rawHref,
            env.note.vaultRelPath,
            env.snapshot.demoCatalog
          );
          if (demoHit.entry) {
            const demoUrl = `/demos/${demoHit.entry.demoRelPath
              .split("/")
              .map(encodeURIComponent)
              .join("/")}${demoHit.suffix}`;
            token.attrSet("href", demoUrl);
            token.attrSet("target", "_blank");
            token.attrSet("rel", "noopener noreferrer");
            token.attrSet("class", "inline-demo-pill");
          }
        } else if (pathPart.toLowerCase().endsWith(".md")) {
          const noteHit = resolveVisibleNoteLink(rawHref, env.note.vaultRelPath, env.snapshot);
          if (noteHit) {
            token.attrSet(
              "href",
              `/note?file=${encodeURIComponent(noteHit.targetNote.vaultRelPath)}`
            );
            token.attrSet("class", "note-wikilink");
          }
        }
      } else if (/^https?:\/\//i.test(rawHref)) {
        token.attrSet("target", "_blank");
        token.attrSet("rel", "noopener noreferrer");
      }
    }
    return defaultLinkOpen(tokens, idx, options, env, self);
  };

  return md;
}

const sharedMarkdownEngine = createMarkdownEngine();

function transformCalloutsAndTaskLists(rawHtml: string): string {
  // Convert GFM task list items: <li>[ ] text or <li><p>[x] text
  const withTasks = rawHtml.replace(
    /<li>(\s*(?:<p>)?)\[([ xX])\]\s+/g,
    (_m, prefix: string, check: string) => {
      const isChecked = check.toLowerCase() === "x";
      const box = `<input type="checkbox" disabled${isChecked ? " checked" : ""} /> `;
      return `<li class="task-list-item">${prefix}${box}`;
    }
  );

  // Convert Obsidian callout blockquotes: <blockquote>\n<p>[!TYPE] Title\n...
  return withTasks.replace(
    /<blockquote>\s*<p>\[!([a-zA-Z0-9_-]+)\][+-]?[ \t]*([^\n<]*)(?:\n|<br\s*\/?>)?([\s\S]*?)<\/blockquote>/gi,
    (_m, rawType: string, rawTitle: string, restHtml: string) => {
      const calloutType = rawType.toLowerCase();
      const titleText = rawTitle.trim() || rawType.toUpperCase();
      const bodyPart = restHtml.trim();
      const wrappedBody = bodyPart.endsWith("</p>") ? `<p>${bodyPart}` : bodyPart;
      return `<div class="callout callout-${escapeHtml(calloutType)}"><div class="callout-title">${escapeHtml(titleText)}</div><div class="callout-body">${wrappedBody}</div></div>`;
    }
  );
}

export function renderNoteHtml(note: NoteRecord, snapshot: VaultSnapshot): string {
  const context: RenderContext = { note, snapshot };
  const rendered = sharedMarkdownEngine.render(note.markdownBody, context);
  const enhanced = transformCalloutsAndTaskLists(rendered);

  const sanitized = sanitizeHtml(enhanced, {
    allowedTags: [
      "h1",
      "h2",
      "h3",
      "h4",
      "h5",
      "h6",
      "p",
      "br",
      "hr",
      "ul",
      "ol",
      "li",
      "blockquote",
      "pre",
      "code",
      "table",
      "thead",
      "tbody",
      "tr",
      "th",
      "td",
      "strong",
      "em",
      "del",
      "s",
      "u",
      "mark",
      "a",
      "span",
      "div",
      "input",
      "sup",
      "sub",
      "kbd",
      "details",
      "summary"
    ],
    allowedAttributes: {
      a: ["href", "target", "rel", "class", "title"],
      code: ["class"],
      pre: ["class"],
      div: ["class"],
      span: ["class", "title"],
      li: ["class"],
      th: ["align", "colspan", "rowspan"],
      td: ["align", "colspan", "rowspan"],
      input: [
        { name: "type", values: ["checkbox"] },
        "checked",
        "disabled"
      ],
      h1: ["id"],
      h2: ["id"],
      h3: ["id"],
      h4: ["id"]
    },
    allowedSchemes: ["http", "https", "mailto", "dudulist"],
    allowProtocolRelative: false,
    transformTags: {
      a: (tagName, attribs) => {
        const href = attribs.href ?? "";
        if (href.startsWith("dudulist:") && !VALID_DUDU_URI_RE.test(href)) {
          const rest = { ...attribs };
          delete rest.href;
          return { tagName: "span", attribs: rest };
        }
        return { tagName, attribs };
      },
      table: (tagName, attribs) => ({
        tagName,
        attribs
      })
    }
  });

  // Wrap tables in a responsive horizontal scroll container so wide tables never break mobile viewport
  return sanitized
    .replace(/<table>/g, '<div class="table-scroll"><table>')
    .replace(/<\/table>/g, "</table></div>");
}
