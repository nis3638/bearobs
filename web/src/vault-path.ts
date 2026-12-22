import fs from "node:fs/promises";
import path from "node:path";

const BLOCKED_SEGMENTS = new Set<string>([
  "_staging",
  "node_modules"
]);

const CONTROL_CHAR_RE = /[\u0000-\u001f\u007f]/;
const DRIVE_PREFIX_RE = /^[A-Za-z]:/;

export function isIgnoredSegment(segment: string): boolean {
  return segment.startsWith(".") || BLOCKED_SEGMENTS.has(segment);
}

/**
 * Normalizes and validates a Vault-relative file path according to ADR-002.
 * Returns null if the path contains traversal, empty segments, hidden segments,
 * backslashes, leading/trailing slashes, or control characters.
 */
export function normalizeVaultRelativePath(input: string): string | null {
  if (typeof input !== "string" || input.length === 0 || input.length > 512) {
    return null;
  }
  const normalized = input.normalize("NFC");
  if (
    normalized.startsWith("/") ||
    normalized.endsWith("/") ||
    normalized.includes("\\") ||
    CONTROL_CHAR_RE.test(normalized) ||
    DRIVE_PREFIX_RE.test(normalized)
  ) {
    return null;
  }

  const segments = normalized.split("/");
  for (const seg of segments) {
    if (seg.length === 0 || seg === "." || seg === ".." || isIgnoredSegment(seg)) {
      return null;
    }
  }
  return segments.join("/");
}

/**
 * Normalizes a configured directory path (allows stripping leading/trailing spaces and trailing slash).
 */
export function normalizeVaultDirPath(input: string): string | null {
  const trimmed = input.trim().replace(/\/+$/, "");
  return normalizeVaultRelativePath(trimmed);
}

export function isPathStrictlyUnderDir(relPath: string, dirRelPath: string): boolean {
  return relPath.startsWith(`${dirRelPath}/`);
}

export function isAllowedNotePath(relPath: string, noteDirs: readonly string[]): string | null {
  const norm = normalizeVaultRelativePath(relPath);
  if (!norm || !norm.endsWith(".md")) {
    return null;
  }
  for (const dir of noteDirs) {
    if (isPathStrictlyUnderDir(norm, dir)) {
      return norm;
    }
  }
  return null;
}

export function isAllowedDemoAssetPath(relInsideDemoDir: string): string | null {
  return normalizeVaultRelativePath(relInsideDemoDir);
}

/**
 * Resolves a relative path under vaultRootReal and verifies via realpath
 * that the target is a regular file strictly inside allowedDirReal.
 */
export async function resolveContainedFileRealPath(
  allowedDirReal: string,
  relInsideAllowedDir: string
): Promise<string | null> {
  const normRel = normalizeVaultRelativePath(relInsideAllowedDir);
  if (!normRel) {
    return null;
  }

  const candidate = path.join(allowedDirReal, ...normRel.split("/"));
  let realCandidate: string;
  try {
    realCandidate = await fs.realpath(candidate);
  } catch {
    return null;
  }

  const prefix = allowedDirReal.endsWith(path.sep)
    ? allowedDirReal
    : `${allowedDirReal}${path.sep}`;

  if (!realCandidate.startsWith(prefix)) {
    return null;
  }

  try {
    const stat = await fs.stat(realCandidate);
    if (!stat.isFile()) {
      return null;
    }
  } catch {
    return null;
  }

  return realCandidate;
}

export async function resolveRealSubdir(
  vaultRootReal: string,
  dirRelPath: string
): Promise<string | null> {
  const normDir = normalizeVaultDirPath(dirRelPath);
  if (!normDir) {
    return null;
  }

  const candidate = path.join(vaultRootReal, ...normDir.split("/"));
  let realDir: string;
  try {
    realDir = await fs.realpath(candidate);
  } catch {
    return null;
  }

  const rootPrefix = vaultRootReal.endsWith(path.sep)
    ? vaultRootReal
    : `${vaultRootReal}${path.sep}`;

  if (!realDir.startsWith(rootPrefix)) {
    return null;
  }

  try {
    const stat = await fs.stat(realDir);
    if (!stat.isDirectory()) {
      return null;
    }
  } catch {
    return null;
  }

  return realDir;
}

export function encodePathSegments(relPath: string): string {
  return relPath
    .split("/")
    .map((segment) => encodeURIComponent(segment))
    .join("/");
}
