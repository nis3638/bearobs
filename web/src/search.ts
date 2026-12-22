import { NoteRecord } from "./vault-scanner.js";

export interface SearchHit {
  readonly note: NoteRecord;
  readonly highlightedTitleHtml: string;
  readonly snippetHtml: string;
  readonly score: number;
}

export function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function escapeRegExp(literal: string): string {
  return literal.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

export function tokenizeQuery(query: string): string[] {
  const raw = query.trim().normalize("NFC");
  if (!raw) return [];
  const seen = new Set<string>();
  const terms: string[] = [];
  for (const part of raw.split(/\s+/)) {
    const lower = part.toLowerCase();
    if (lower && !seen.has(lower)) {
      seen.add(lower);
      terms.push(part);
    }
  }
  return terms;
}

export function highlightTermsHtml(text: string, terms: readonly string[]): string {
  if (!text) return "";
  if (terms.length === 0) return escapeHtml(text);

  const sorted = [...terms].sort((a, b) => b.length - a.length);
  const pattern = new RegExp(`(${sorted.map(escapeRegExp).join("|")})`, "gi");

  let result = "";
  let lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = pattern.exec(text)) !== null) {
    if (match.index > lastIndex) {
      result += escapeHtml(text.slice(lastIndex, match.index));
    }
    result += `<mark>${escapeHtml(match[0])}</mark>`;
    lastIndex = match.index + match[0].length;
    if (match[0].length === 0) {
      pattern.lastIndex++;
    }
  }
  if (lastIndex < text.length) {
    result += escapeHtml(text.slice(lastIndex));
  }
  return result;
}

export function buildSnippetHtml(
  plainText: string,
  terms: readonly string[],
  maxChars = 150
): string {
  if (!plainText) {
    return '<span class="muted-empty">（正文为空）</span>';
  }

  if (terms.length === 0) {
    const slice = plainText.length > maxChars ? `${plainText.slice(0, maxChars)}…` : plainText;
    return escapeHtml(slice);
  }

  const lower = plainText.toLowerCase();
  let firstPos = -1;
  for (const term of terms) {
    const pos = lower.indexOf(term.toLowerCase());
    if (pos >= 0 && (firstPos === -1 || pos < firstPos)) {
      firstPos = pos;
    }
  }

  if (firstPos < 0) {
    const slice = plainText.length > maxChars ? `${plainText.slice(0, maxChars)}…` : plainText;
    return highlightTermsHtml(slice, terms);
  }

  const leadContext = 36;
  const start = Math.max(0, firstPos - leadContext);
  const end = Math.min(plainText.length, start + maxChars);
  const rawWindow = plainText.slice(start, end).trim();
  const prefix = start > 0 ? "…" : "";
  const suffix = end < plainText.length ? "…" : "";

  return `${prefix}${highlightTermsHtml(rawWindow, terms)}${suffix}`;
}

export function searchNotes(
  notes: readonly NoteRecord[],
  query: string,
  dirFilter: string | null = null
): SearchHit[] {
  const terms = tokenizeQuery(query);
  const scoped = dirFilter ? notes.filter((n) => n.noteDir === dirFilter) : notes;

  if (terms.length === 0) {
    return scoped.map((note) => ({
      note,
      highlightedTitleHtml: escapeHtml(note.title),
      snippetHtml: buildSnippetHtml(note.plainText, []),
      score: 0
    }));
  }

  const hits: SearchHit[] = [];

  for (const note of scoped) {
    const titleLower = note.title.toLowerCase();
    const bodyLower = note.plainText.toLowerCase();
    const pathLower = note.vaultRelPath.toLowerCase();

    let allMatched = true;
    let score = 0;

    for (const term of terms) {
      const t = term.toLowerCase();
      const inTitle = titleLower.includes(t);
      const inBody = bodyLower.includes(t);
      const inPath = pathLower.includes(t);

      if (!inTitle && !inBody && !inPath) {
        allMatched = false;
        break;
      }

      if (inTitle) {
        score += 100;
        if (titleLower.startsWith(t)) {
          score += 40;
        }
      }
      if (inPath) {
        score += 25;
      }
      if (inBody) {
        score += 15;
        // Count up to 5 occurrences for gentle density boost
        let idx = 0;
        let count = 0;
        while (count < 5) {
          const next = bodyLower.indexOf(t, idx);
          if (next < 0) break;
          count++;
          idx = next + t.length;
        }
        score += count * 3;
      }
    }

    if (!allMatched) continue;

    hits.push({
      note,
      highlightedTitleHtml: highlightTermsHtml(note.title, terms),
      snippetHtml: buildSnippetHtml(note.plainText, terms),
      score
    });
  }

  hits.sort(
    (a, b) =>
      b.score - a.score ||
      b.note.mtimeMs - a.note.mtimeMs ||
      a.note.vaultRelPath.localeCompare(b.note.vaultRelPath)
  );

  return hits;
}
