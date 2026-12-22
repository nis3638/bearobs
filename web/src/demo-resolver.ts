import fs from "node:fs/promises";
import path from "node:path";
import {
  encodePathSegments,
  isIgnoredSegment,
  normalizeVaultRelativePath,
  resolveRealSubdir
} from "./vault-path.js";

export interface DemoFileEntry {
  readonly demoRelPath: string;
  readonly vaultRelPath: string;
  readonly htmlTitle: string | null;
  readonly mtimeMs: number;
  readonly size: number;
}

export interface LinkedDemo {
  readonly rawTarget: string;
  readonly demoRelPath: string | null;
  readonly title: string;
  readonly url: string | null;
  readonly exists: boolean;
}

interface CachedHtmlTitle {
  readonly mtimeMs: number;
  readonly size: number;
  readonly htmlTitle: string | null;
}

export interface DemoCatalog {
  readonly demoDir: string;
  readonly byDemoRelPath: ReadonlyMap<string, DemoFileEntry>;
  readonly byBasename: ReadonlyMap<string, readonly DemoFileEntry[]>;
}

const TITLE_TAG_RE = /<title[^>]*>([\s\S]*?)<\/title>/i;

function decodeBasicHtmlEntities(text: string): string {
  return text
    .replace(/&amp;/gi, "&")
    .replace(/&lt;/gi, "<")
    .replace(/&gt;/gi, ">")
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/&middot;/gi, "·")
    .replace(/&nbsp;/gi, " ")
    .replace(/\s+/g, " ")
    .trim();
}

export function extractHtmlTitleFromChunk(htmlHeadChunk: string): string | null {
  const match = TITLE_TAG_RE.exec(htmlHeadChunk);
  if (!match || !match[1]) return null;
  const cleaned = decodeBasicHtmlEntities(match[1]);
  return cleaned.length > 0 ? cleaned : null;
}

export class DemoIndex {
  private readonly titleCache = new Map<string, CachedHtmlTitle>();

  constructor(
    private readonly vaultRootReal: string,
    private readonly demoDir: string
  ) {}

  async scan(): Promise<DemoCatalog> {
    const byDemoRelPath = new Map<string, DemoFileEntry>();
    const byBasenameMutable = new Map<string, DemoFileEntry[]>();

    const realDemoRoot = await resolveRealSubdir(this.vaultRootReal, this.demoDir);
    if (!realDemoRoot) {
      return {
        demoDir: this.demoDir,
        byDemoRelPath,
        byBasename: byBasenameMutable
      };
    }

    const rootPrefix = realDemoRoot.endsWith(path.sep)
      ? realDemoRoot
      : `${realDemoRoot}${path.sep}`;

    const walk = async (currentRealDir: string, relPrefix: string): Promise<void> => {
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

        const childRel = relPrefix ? `${relPrefix}/${name}` : name;
        const candidatePath = path.join(currentRealDir, entry.name);
        let childReal: string;
        try {
          childReal = await fs.realpath(candidatePath);
        } catch {
          continue;
        }
        if (!childReal.startsWith(rootPrefix)) {
          continue;
        }

        let stat;
        try {
          stat = await fs.stat(childReal);
        } catch {
          continue;
        }

        if (stat.isDirectory()) {
          await walk(childReal, childRel);
        } else if (stat.isFile() && name.toLowerCase().endsWith(".html")) {
          const htmlTitle = await this.readHtmlTitle(childRel, childReal, stat.mtimeMs, stat.size);
          const demoEntry: DemoFileEntry = {
            demoRelPath: childRel,
            vaultRelPath: `${this.demoDir}/${childRel}`,
            htmlTitle,
            mtimeMs: stat.mtimeMs,
            size: stat.size
          };
          byDemoRelPath.set(childRel, demoEntry);
          const baseList = byBasenameMutable.get(name) ?? [];
          baseList.push(demoEntry);
          byBasenameMutable.set(name, baseList);
        }
      }
    };

    await walk(realDemoRoot, "");

    return {
      demoDir: this.demoDir,
      byDemoRelPath,
      byBasename: byBasenameMutable
    };
  }

  private async readHtmlTitle(
    cacheKey: string,
    realFilePath: string,
    mtimeMs: number,
    size: number
  ): Promise<string | null> {
    const cached = this.titleCache.get(cacheKey);
    if (cached && cached.mtimeMs === mtimeMs && cached.size === size) {
      return cached.htmlTitle;
    }

    let htmlTitle: string | null = null;
    let handle: fs.FileHandle | null = null;
    try {
      handle = await fs.open(realFilePath, "r");
      const maxBytes = Math.min(size, 16384);
      const buffer = Buffer.alloc(maxBytes);
      const { bytesRead } = await handle.read(buffer, 0, maxBytes, 0);
      htmlTitle = extractHtmlTitleFromChunk(buffer.subarray(0, bytesRead).toString("utf8"));
    } catch {
      htmlTitle = null;
    } finally {
      await handle?.close();
    }

    this.titleCache.set(cacheKey, { mtimeMs, size, htmlTitle });
    return htmlTitle;
  }
}

/**
 * Replaces fenced code blocks and inline code spans with spaces of equal length
 * so Wiki Link and Markdown link scanners never extract code examples.
 */
export function maskMarkdownCodeRegions(markdown: string): string {
  // Mask fenced code blocks (``` or ~~~)
  const withoutFences = markdown.replace(
    /(^|\r?\n)([ \t]*)(`{3,}|~{3,})[^\r\n]*\r?\n[\s\S]*?(?:\r?\n[ \t]*\3[ \t]*(?=\r?\n|$)|$)/g,
    (full) => full.replace(/[^\r\n]/g, " ")
  );
  // Mask inline code spans (`...`)
  return withoutFences.replace(/(`+)([^`\r\n]+?)\1/g, (full) => " ".repeat(full.length));
}

interface RawDemoMention {
  readonly target: string;
  readonly explicitTitle: string | null;
}

function splitTargetAndSuffix(rawTarget: string): {
  readonly pathPart: string;
  readonly suffix: string;
} {
  const trimmed = rawTarget.trim();
  const match = /^([^?#]*)([?#][\s\S]*)?$/.exec(trimmed);
  const pathPart = (match?.[1] ?? trimmed).trim();
  const suffix = (match?.[2] ?? "").trim();
  return { pathPart, suffix };
}

function isExternalUrl(target: string): boolean {
  return /^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(target) || target.startsWith("//");
}

function decodeLinkPathSafely(rawPath: string): string {
  try {
    return decodeURIComponent(rawPath);
  } catch {
    return rawPath;
  }
}

export function resolveDemoTarget(
  rawTarget: string,
  noteVaultRelPath: string,
  catalog: DemoCatalog
): { readonly entry: DemoFileEntry | null; readonly suffix: string; readonly fallbackName: string } {
  const { pathPart, suffix } = splitTargetAndSuffix(rawTarget);
  const decoded = decodeLinkPathSafely(pathPart).normalize("NFC").replace(/^\/+/, "");
  const fallbackName = path.posix.basename(decoded) || rawTarget.trim();

  if (!decoded.toLowerCase().endsWith(".html")) {
    return { entry: null, suffix, fallbackName };
  }

  // 1. Direct match relative to DEMO_DIR (e.g., "pages/foo.html" or "index.html")
  const directNorm = normalizeVaultRelativePath(decoded);
  if (directNorm) {
    const directHit = catalog.byDemoRelPath.get(directNorm);
    if (directHit) {
      return { entry: directHit, suffix, fallbackName };
    }
  }

  // 2. Prefix with "/demos/" or "demos/" or "<DEMO_DIR>/"
  for (const prefix of [`demos/`, `${catalog.demoDir}/`]) {
    if (decoded.startsWith(prefix)) {
      const stripped = normalizeVaultRelativePath(decoded.slice(prefix.length));
      if (stripped) {
        const hit = catalog.byDemoRelPath.get(stripped);
        if (hit) {
          return { entry: hit, suffix, fallbackName };
        }
      }
    }
  }

  // 3. Relative path from note directory inside Vault (e.g., "../interactive-site/pages/foo.html")
  const noteDir = path.posix.dirname(noteVaultRelPath);
  const joinedFromNote = path.posix.normalize(path.posix.join(noteDir, decoded));
  if (!joinedFromNote.startsWith("..")) {
    const demoPrefix = `${catalog.demoDir}/`;
    if (joinedFromNote.startsWith(demoPrefix)) {
      const insideDemo = normalizeVaultRelativePath(joinedFromNote.slice(demoPrefix.length));
      if (insideDemo) {
        const hit = catalog.byDemoRelPath.get(insideDemo);
        if (hit) {
          return { entry: hit, suffix, fallbackName };
        }
      }
    }
  }

  // 4. Bare filename match (e.g., "[[ev-charger-protocol-guide.html]]") when unambiguous
  if (!decoded.includes("/")) {
    const matches = catalog.byBasename.get(decoded);
    if (matches && matches.length === 1 && matches[0]) {
      return { entry: matches[0], suffix, fallbackName };
    }
  }

  return { entry: null, suffix, fallbackName };
}

function collectFrontmatterDemos(frontmatter: Record<string, unknown> | null): RawDemoMention[] {
  if (!frontmatter) return [];
  const rawDemos = frontmatter.demos ?? frontmatter.demo;
  if (!rawDemos) return [];

  const list = Array.isArray(rawDemos) ? rawDemos : [rawDemos];
  const mentions: RawDemoMention[] = [];

  for (const item of list) {
    if (typeof item === "string" && item.trim()) {
      mentions.push({ target: item.trim(), explicitTitle: null });
    } else if (item && typeof item === "object") {
      const rec = item as Record<string, unknown>;
      const target = typeof rec.path === "string" ? rec.path.trim() : typeof rec.file === "string" ? rec.file.trim() : "";
      const title = typeof rec.title === "string" && rec.title.trim() ? rec.title.trim() : null;
      if (target) {
        mentions.push({ target, explicitTitle: title });
      }
    }
  }
  return mentions;
}

function collectBodyHtmlMentions(markdownBody: string): RawDemoMention[] {
  const masked = maskMarkdownCodeRegions(markdownBody);
  const mentions: Array<{ index: number; mention: RawDemoMention }> = [];

  // Obsidian Wiki Links: [[target.html]] or [[target.html#hash|Label]]
  const wikiRe = /!?\[\[([^\[\]\r\n]+?)\]\]/g;
  let match: RegExpExecArray | null;
  while ((match = wikiRe.exec(masked)) !== null) {
    const inner = match[1]?.trim();
    if (!inner) continue;
    const pipeIdx = inner.indexOf("|");
    const target = (pipeIdx >= 0 ? inner.slice(0, pipeIdx) : inner).trim();
    const label = pipeIdx >= 0 ? inner.slice(pipeIdx + 1).trim() : "";
    const { pathPart } = splitTargetAndSuffix(target);
    if (pathPart.toLowerCase().endsWith(".html")) {
      mentions.push({
        index: match.index,
        mention: {
          target,
          explicitTitle: label.length > 0 ? label : null
        }
      });
    }
  }

  // Standard Markdown links: [Label](path/to/demo.html)
  const mdLinkRe = /!?\[([^\[\]\r\n]*)\]\(([^()\r\n]+)\)/g;
  while ((match = mdLinkRe.exec(masked)) !== null) {
    const label = (match[1] ?? "").trim();
    let rawHref = (match[2] ?? "").trim();
    // Handle optional Markdown link title: (path.html "Title")
    const spaceQuoteIdx = rawHref.search(/\s+["']/);
    if (spaceQuoteIdx > 0) {
      rawHref = rawHref.slice(0, spaceQuoteIdx).trim();
    }
    if (!rawHref || isExternalUrl(rawHref)) continue;
    const { pathPart } = splitTargetAndSuffix(rawHref);
    if (pathPart.toLowerCase().endsWith(".html")) {
      mentions.push({
        index: match.index,
        mention: {
          target: rawHref,
          explicitTitle: label.length > 0 ? label : null
        }
      });
    }
  }

  mentions.sort((a, b) => a.index - b.index);
  return mentions.map((m) => m.mention);
}

export function extractLinkedDemos(
  noteVaultRelPath: string,
  frontmatter: Record<string, unknown> | null,
  markdownBody: string,
  catalog: DemoCatalog
): LinkedDemo[] {
  const allMentions = [
    ...collectFrontmatterDemos(frontmatter),
    ...collectBodyHtmlMentions(markdownBody)
  ];

  const results: LinkedDemo[] = [];
  const seenResolvedKey = new Map<string, number>();

  for (const mention of allMentions) {
    const { entry, suffix, fallbackName } = resolveDemoTarget(
      mention.target,
      noteVaultRelPath,
      catalog
    );

    if (entry) {
      const dedupeKey = `found:${entry.demoRelPath}${suffix}`;
      const existingIdx = seenResolvedKey.get(dedupeKey);
      const computedTitle =
        mention.explicitTitle ||
        entry.htmlTitle ||
        path.posix.basename(entry.demoRelPath, ".html");

      if (existingIdx !== undefined) {
        // Upgrade title if previous mention had no explicit title and current one does
        const prev = results[existingIdx];
        if (prev && mention.explicitTitle && prev.title !== mention.explicitTitle) {
          const prevWasFallback =
            prev.title === entry.htmlTitle ||
            prev.title === path.posix.basename(entry.demoRelPath, ".html");
          if (prevWasFallback) {
            results[existingIdx] = {
              ...prev,
              title: mention.explicitTitle
            };
          }
        }
        continue;
      }

      seenResolvedKey.set(dedupeKey, results.length);
      results.push({
        rawTarget: mention.target,
        demoRelPath: entry.demoRelPath,
        title: computedTitle,
        url: `/demos/${encodePathSegments(entry.demoRelPath)}${suffix}`,
        exists: true
      });
    } else {
      const dedupeKey = `missing:${mention.target}`;
      if (seenResolvedKey.has(dedupeKey)) continue;
      seenResolvedKey.set(dedupeKey, results.length);
      results.push({
        rawTarget: mention.target,
        demoRelPath: null,
        title: mention.explicitTitle || fallbackName,
        url: null,
        exists: false
      });
    }
  }

  return results;
}
