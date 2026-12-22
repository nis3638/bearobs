import fs from "node:fs/promises";
import path from "node:path";
import YAML from "yaml";
import { DemoCatalog, DemoIndex, extractLinkedDemos, LinkedDemo, maskMarkdownCodeRegions } from "./demo-resolver.js";
import { isIgnoredSegment, resolveRealSubdir } from "./vault-path.js";

const DUDU_TASK_URI_RE = /dudulist:\/\/task\/([0-9a-f]{32})\b/;
const DUDU_TASK_ID_RE = /^[0-9a-f]{32}$/;

export interface ParsedNoteBase {
  readonly vaultRelPath: string;
  readonly noteDir: string;
  readonly mtimeMs: number;
  readonly size: number;
  readonly title: string;
  readonly tags: readonly string[];
  readonly frontmatter: Record<string, unknown> | null;
  readonly markdownBody: string;
  readonly plainText: string;
  readonly duduTaskId: string | null;
}

export interface NoteRecord extends ParsedNoteBase {
  readonly demos: readonly LinkedDemo[];
}

export interface VaultSnapshot {
  readonly notes: readonly NoteRecord[];
  readonly byVaultRelPath: ReadonlyMap<string, NoteRecord>;
  readonly byStemBasename: ReadonlyMap<string, readonly NoteRecord[]>;
  readonly demoCatalog: DemoCatalog;
}

export function splitFrontmatter(rawContent: string): {
  readonly frontmatter: Record<string, unknown> | null;
  readonly body: string;
} {
  const withoutBom = rawContent.startsWith("\uFEFF") ? rawContent.slice(1) : rawContent;
  const match = /^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/.exec(withoutBom);
  if (!match) {
    return { frontmatter: null, body: withoutBom };
  }

  const yamlText = match[1] ?? "";
  const body = withoutBom.slice(match[0].length);
  try {
    const parsed: unknown = YAML.parse(yamlText);
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return { frontmatter: parsed as Record<string, unknown>, body };
    }
  } catch {
    // Invalid frontmatter safely degrades without failing note readability (aligns with M0-08 / REQ-005)
  }
  return { frontmatter: null, body };
}

function extractFirstH1(markdownBody: string): string | null {
  const masked = maskMarkdownCodeRegions(markdownBody);
  const lines = masked.split(/\r?\n/);
  const origLines = markdownBody.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i] ?? "";
    if (/^[ \t]{0,3}#[ \t]+\S/.test(line)) {
      const rawLine = origLines[i] ?? line;
      const cleaned = rawLine
        .replace(/^[ \t]{0,3}#[ \t]+/, "")
        .replace(/[ \t]+#+[ \t]*$/, "")
        .trim();
      if (cleaned.length > 0) {
        return cleaned;
      }
    }
  }
  return null;
}

function extractTagsFromFrontmatter(frontmatter: Record<string, unknown> | null): string[] {
  if (!frontmatter) return [];
  const raw = frontmatter.tags ?? frontmatter.tag;
  if (!raw) return [];
  const items = Array.isArray(raw)
    ? raw
    : typeof raw === "string"
      ? raw.split(/[,\s]+/)
      : [];

  const seen = new Set<string>();
  const tags: string[] = [];
  for (const item of items) {
    if (typeof item !== "string") continue;
    const cleaned = item.trim().replace(/^#+/, "");
    if (cleaned && !seen.has(cleaned)) {
      seen.add(cleaned);
      tags.push(cleaned);
    }
  }
  return tags;
}

function extractDuduTaskId(
  frontmatter: Record<string, unknown> | null,
  markdownBody: string
): string | null {
  if (frontmatter) {
    const directId = frontmatter.dudu_task_id;
    if (typeof directId === "string" && DUDU_TASK_ID_RE.test(directId.trim())) {
      return directId.trim();
    }
    const linkVal = frontmatter.dudu_link;
    if (typeof linkVal === "string") {
      const m = DUDU_TASK_URI_RE.exec(linkVal);
      if (m?.[1]) return m[1];
    }
  }
  const bodyMatch = DUDU_TASK_URI_RE.exec(markdownBody);
  return bodyMatch?.[1] ?? null;
}

export function markdownToSearchableText(markdownBody: string): string {
  return markdownBody
    // Replace wiki links [[target|label]] -> label, [[target]] -> target
    .replace(/!?\[\[([^\[\]\r\n]+?)\]\]/g, (_m, inner: string) => {
      const pipeIdx = inner.indexOf("|");
      return pipeIdx >= 0 ? inner.slice(pipeIdx + 1) : inner;
    })
    // Replace standard markdown links [label](url) -> label
    .replace(/!?\[([^\[\]\r\n]*)\]\([^()\r\n]+\)/g, "$1")
    // Strip code fence markers and callout markers
    .replace(/^[ \t]*(`{3,}|~{3,})[^\r\n]*$/gm, " ")
    .replace(/^[ \t]*>[ \t]*\[![a-zA-Z0-9_-]+\][+-]?[ \t]*/gm, " ")
    // Strip headings, blockquotes, list markers, table pipes, inline formatting
    .replace(/^[ \t]*#{1,6}[ \t]+/gm, "")
    .replace(/[`*_~=|]/g, " ")
    .replace(/<[^>]+>/g, " ")
    .replace(/\s+/g, " ")
    .trim();
}

export class VaultScanner {
  private readonly noteCache = new Map<string, ParsedNoteBase>();
  private readonly demoIndex: DemoIndex;

  constructor(
    private readonly vaultRootReal: string,
    private readonly noteDirs: readonly string[],
    demoDir: string
  ) {
    this.demoIndex = new DemoIndex(vaultRootReal, demoDir);
  }

  async scan(): Promise<VaultSnapshot> {
    const demoCatalog = await this.demoIndex.scan();
    const seenPaths = new Set<string>();
    const bases: ParsedNoteBase[] = [];

    for (const noteDir of this.noteDirs) {
      const realSubdir = await resolveRealSubdir(this.vaultRootReal, noteDir);
      if (!realSubdir) continue;

      const dirPrefix = realSubdir.endsWith(path.sep)
        ? realSubdir
        : `${realSubdir}${path.sep}`;

      const walk = async (currentRealDir: string, relFromVault: string): Promise<void> => {
        let entries;
        try {
          entries = await fs.readdir(currentRealDir, { withFileTypes: true });
        } catch {
          return;
        }

        entries.sort((a, b) => a.name.localeCompare(b.name));
        for (const entry of entries) {
          const name = entry.name.normalize("NFC");
          if (isIgnoredSegment(name)) continue;

          const childVaultRel = `${relFromVault}/${name}`;
          const candidate = path.join(currentRealDir, entry.name);
          let childReal: string;
          try {
            childReal = await fs.realpath(candidate);
          } catch {
            continue;
          }
          if (!childReal.startsWith(dirPrefix)) {
            continue;
          }

          let stat;
          try {
            stat = await fs.stat(childReal);
          } catch {
            continue;
          }

          if (stat.isDirectory()) {
            await walk(childReal, childVaultRel);
          } else if (stat.isFile() && name.endsWith(".md")) {
            if (seenPaths.has(childVaultRel)) continue;
            seenPaths.add(childVaultRel);

            const parsed = await this.loadNoteBase(
              childVaultRel,
              noteDir,
              childReal,
              stat.mtimeMs,
              stat.size
            );
            if (parsed) {
              bases.push(parsed);
            }
          }
        }
      };

      await walk(realSubdir, noteDir);
    }

    // Prune deleted files from cache
    for (const cachedPath of this.noteCache.keys()) {
      if (!seenPaths.has(cachedPath)) {
        this.noteCache.delete(cachedPath);
      }
    }

    const byVaultRelPath = new Map<string, NoteRecord>();
    const byStemMutable = new Map<string, NoteRecord[]>();
    const notes: NoteRecord[] = [];

    for (const base of bases) {
      const demos = extractLinkedDemos(
        base.vaultRelPath,
        base.frontmatter,
        base.markdownBody,
        demoCatalog
      );
      const record: NoteRecord = {
        ...base,
        demos
      };
      notes.push(record);
      byVaultRelPath.set(record.vaultRelPath, record);

      const stem = path.posix.basename(record.vaultRelPath, ".md");
      const stemList = byStemMutable.get(stem) ?? [];
      stemList.push(record);
      byStemMutable.set(stem, stemList);
    }

    notes.sort((a, b) => b.mtimeMs - a.mtimeMs || a.vaultRelPath.localeCompare(b.vaultRelPath));

    return {
      notes,
      byVaultRelPath,
      byStemBasename: byStemMutable,
      demoCatalog
    };
  }

  private async loadNoteBase(
    vaultRelPath: string,
    noteDir: string,
    realFilePath: string,
    mtimeMs: number,
    size: number
  ): Promise<ParsedNoteBase | null> {
    const cached = this.noteCache.get(vaultRelPath);
    if (cached && cached.mtimeMs === mtimeMs && cached.size === size) {
      return cached;
    }

    let rawContent: string;
    try {
      rawContent = await fs.readFile(realFilePath, "utf8");
    } catch {
      return null;
    }

    const { frontmatter, body } = splitFrontmatter(rawContent);
    const fmTitle =
      frontmatter && typeof frontmatter.title === "string" && frontmatter.title.trim()
        ? frontmatter.title.trim()
        : null;
    const h1Title = extractFirstH1(body);
    const fallbackTitle = path.posix.basename(vaultRelPath, ".md");

    const parsed: ParsedNoteBase = {
      vaultRelPath,
      noteDir,
      mtimeMs,
      size,
      title: fmTitle || h1Title || fallbackTitle,
      tags: extractTagsFromFrontmatter(frontmatter),
      frontmatter,
      markdownBody: body,
      plainText: markdownToSearchableText(body),
      duduTaskId: extractDuduTaskId(frontmatter, body)
    };

    this.noteCache.set(vaultRelPath, parsed);
    return parsed;
  }
}
