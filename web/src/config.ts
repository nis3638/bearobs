import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { normalizeVaultDirPath } from "./vault-path.js";

export interface AppConfig {
  readonly vaultRoot: string;
  readonly vaultRootReal: string;
  readonly noteDirs: readonly string[];
  readonly demoDir: string;
  readonly bindHost: string;
  readonly port: number;
  readonly siteTitle: string;
  readonly accessPassword: string | null;
  readonly cookieSecret: string;
  readonly duduWebBaseUrl: string | null;
}

export function loadConfigFromEnv(env: NodeJS.ProcessEnv = process.env): AppConfig {
  const rawVaultRoot = env.VAULT_ROOT?.trim();
  if (!rawVaultRoot) {
    throw new Error("VAULT_ROOT is required.");
  }

  const vaultRoot = path.resolve(rawVaultRoot);
  let vaultRootReal: string;
  try {
    const stat = fs.statSync(vaultRoot);
    if (!stat.isDirectory()) {
      throw new Error(`VAULT_ROOT is not a directory: ${vaultRoot}`);
    }
    vaultRootReal = fs.realpathSync(vaultRoot);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    throw new Error(`Cannot access VAULT_ROOT (${vaultRoot}): ${msg}`);
  }

  const rawNoteDirs = env.NOTE_DIRS?.trim() || "02_TopicNotes";
  const parsedDirs: string[] = [];
  const seenDirs = new Set<string>();
  for (const part of rawNoteDirs.split(",")) {
    const trimmed = part.trim();
    if (!trimmed) continue;
    const norm = normalizeVaultDirPath(trimmed);
    if (!norm) {
      throw new Error(`Invalid NOTE_DIRS entry: "${trimmed}"`);
    }
    if (!seenDirs.has(norm)) {
      seenDirs.add(norm);
      parsedDirs.push(norm);
    }
  }
  if (parsedDirs.length === 0) {
    throw new Error("NOTE_DIRS must specify at least one valid Vault subdirectory.");
  }

  const rawDemoDir = env.DEMO_DIR?.trim() || "interactive-site";
  const demoDir = normalizeVaultDirPath(rawDemoDir);
  if (!demoDir) {
    throw new Error(`Invalid DEMO_DIR: "${rawDemoDir}"`);
  }

  const bindHost = env.BIND_HOST?.trim() || "0.0.0.0";
  const rawPort = env.PORT?.trim() || "18090";
  const port = Number.parseInt(rawPort, 10);
  if (!Number.isInteger(port) || port < 0 || port > 65535) {
    throw new Error(`Invalid PORT: "${rawPort}"`);
  }

  const siteTitle = env.SITE_TITLE?.trim() || "BearObs";
  const accessPassword = env.ACCESS_PASSWORD?.trim() ? env.ACCESS_PASSWORD.trim() : null;
  const cookieSecret = env.COOKIE_SECRET?.trim() || crypto.randomBytes(32).toString("hex");

  let duduWebBaseUrl: string | null = null;
  const rawDudu = env.DUDU_WEB_BASE_URL?.trim();
  if (rawDudu) {
    let parsedUrl: URL;
    try {
      parsedUrl = new URL(rawDudu);
    } catch {
      throw new Error(`Invalid DUDU_WEB_BASE_URL: "${rawDudu}"`);
    }
    if (parsedUrl.protocol !== "http:" && parsedUrl.protocol !== "https:") {
      throw new Error("DUDU_WEB_BASE_URL must use http: or https:.");
    }
    duduWebBaseUrl = parsedUrl.toString().replace(/\/+$/, "");
  }

  return {
    vaultRoot,
    vaultRootReal,
    noteDirs: parsedDirs,
    demoDir,
    bindHost,
    port,
    siteTitle,
    accessPassword,
    cookieSecret,
    duduWebBaseUrl
  };
}
