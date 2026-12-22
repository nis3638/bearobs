import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { loadConfigFromEnv } from "../src/config.js";
import {
  encodePathSegments,
  isAllowedDemoAssetPath,
  isAllowedNotePath,
  normalizeVaultDirPath,
  normalizeVaultRelativePath,
  resolveContainedFileRealPath,
  resolveRealSubdir
} from "../src/vault-path.js";

const tempDirs: string[] = [];

async function makeTempDir(): Promise<string> {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), "bearobs-web-path-"));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    await fs.rm(dir, { recursive: true, force: true });
  }
});

describe("VaultPath normalization and containment (ADR-002 / ADR-011)", () => {
  it("accepts clean NFC Vault-relative paths and rejects traversal, hidden, or malformed segments", () => {
    expect(normalizeVaultRelativePath("02_TopicNotes/充电订单去重.md")).toBe(
      "02_TopicNotes/充电订单去重.md"
    );
    expect(normalizeVaultDirPath(" 01_Project/2508_互联互通/ ")).toBe(
      "01_Project/2508_互联互通"
    );

    expect(normalizeVaultRelativePath("")).toBeNull();
    expect(normalizeVaultRelativePath("/02_TopicNotes/a.md")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes/a.md/")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes/../00_Inbox/a.md")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes/./a.md")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes//a.md")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes\\a.md")).toBeNull();
    expect(normalizeVaultRelativePath("C:/vault/a.md")).toBeNull();
    expect(normalizeVaultRelativePath(".obsidian/workspace.json")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes/.trash/a.md")).toBeNull();
    expect(normalizeVaultRelativePath("_staging/proposals/p1.md")).toBeNull();
    expect(normalizeVaultRelativePath("02_TopicNotes/bad\u0000.md")).toBeNull();
  });

  it("enforces allowed note directories and .md extension", () => {
    const allowed = ["02_TopicNotes", "01_Project/2508_互联互通"];
    expect(isAllowedNotePath("02_TopicNotes/TCU.md", allowed)).toBe("02_TopicNotes/TCU.md");
    expect(isAllowedNotePath("01_Project/2508_互联互通/对账.md", allowed)).toBe(
      "01_Project/2508_互联互通/对账.md"
    );
    expect(isAllowedNotePath("02_TopicNotes/diagram.html", allowed)).toBeNull();
    expect(isAllowedNotePath("00_Inbox/secret.md", allowed)).toBeNull();
    expect(isAllowedNotePath("02_TopicNotes_Extra/evil.md", allowed)).toBeNull();
    expect(isAllowedDemoAssetPath("pages/demo.html")).toBe("pages/demo.html");
  });

  it("blocks symlink escapes via realpath containment", async () => {
    const root = await makeTempDir();
    const outside = await makeTempDir();
    const vaultReal = await fs.realpath(root);

    const topicDir = path.join(vaultReal, "02_TopicNotes");
    await fs.mkdir(topicDir, { recursive: true });
    await fs.writeFile(path.join(topicDir, "ok.md"), "# OK\n", "utf8");

    const outsideSecret = path.join(outside, "secret.md");
    await fs.writeFile(outsideSecret, "# Secret\n", "utf8");
    await fs.symlink(outsideSecret, path.join(topicDir, "escape.md"));

    const outsideDir = path.join(outside, "ext-dir");
    await fs.mkdir(outsideDir, { recursive: true });
    await fs.symlink(outsideDir, path.join(vaultReal, "linked-dir"));

    const realTopicDir = await resolveRealSubdir(vaultReal, "02_TopicNotes");
    expect(realTopicDir).not.toBeNull();
    expect(await resolveRealSubdir(vaultReal, "linked-dir")).toBeNull();

    expect(await resolveContainedFileRealPath(realTopicDir!, "ok.md")).toBe(
      await fs.realpath(path.join(topicDir, "ok.md"))
    );
    expect(await resolveContainedFileRealPath(realTopicDir!, "escape.md")).toBeNull();
    expect(await resolveContainedFileRealPath(realTopicDir!, "../ok.md")).toBeNull();
  });

  it("encodes path segments and validates loadConfigFromEnv", async () => {
    expect(encodePathSegments("pages/光储 结构.html")).toBe(
      "pages/%E5%85%89%E5%82%A8%20%E7%BB%93%E6%9E%84.html"
    );

    const vault = await makeTempDir();
    const cfg = loadConfigFromEnv({
      VAULT_ROOT: vault,
      NOTE_DIRS: "02_TopicNotes, 01_Project/2508_互联互通 ,02_TopicNotes",
      DEMO_DIR: "interactive-site/",
      PORT: "18095",
      ACCESS_PASSWORD: "demo-pass-value",
      DUDU_WEB_BASE_URL: "https://dudu.example.com/"
    });

    expect(cfg.noteDirs).toEqual(["02_TopicNotes", "01_Project/2508_互联互通"]);
    expect(cfg.demoDir).toBe("interactive-site");
    expect(cfg.port).toBe(18095);
    expect(cfg.accessPassword).toBe("demo-pass-value");
    expect(cfg.duduWebBaseUrl).toBe("https://dudu.example.com");

    expect(() => loadConfigFromEnv({})).toThrow(/VAULT_ROOT/);
    expect(() =>
      loadConfigFromEnv({ VAULT_ROOT: vault, NOTE_DIRS: "../escape" })
    ).toThrow(/Invalid NOTE_DIRS/);
    expect(() =>
      loadConfigFromEnv({ VAULT_ROOT: vault, PORT: "99999" })
    ).toThrow(/Invalid PORT/);
    expect(() =>
      loadConfigFromEnv({ VAULT_ROOT: vault, DUDU_WEB_BASE_URL: "javascript:alert(1)" })
    ).toThrow(/http: or https:/);
  });
});
