import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { renderNoteHtml } from "../src/markdown-renderer.js";
import { searchNotes } from "../src/search.js";
import { VaultScanner } from "../src/vault-scanner.js";

const tempDirs: string[] = [];

async function makeTempVault(): Promise<string> {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), "bearobs-web-render-"));
  tempDirs.push(dir);
  return fs.realpath(dir);
}

afterEach(async () => {
  while (tempDirs.length > 0) {
    await fs.rm(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe("VaultScanner, searchNotes, and renderNoteHtml", () => {
  it("ranks title hits above body hits, highlights snippets, renders GFM + WikiLinks + DuduList links, and strips XSS", async () => {
    const vault = await makeTempVault();
    const topicDir = path.join(vault, "02_TopicNotes");
    const demoPages = path.join(vault, "interactive-site", "pages");
    await fs.mkdir(topicDir, { recursive: true });
    await fs.mkdir(demoPages, { recursive: true });

    await fs.writeFile(
      path.join(demoPages, "dedup.html"),
      "<!doctype html><title>订单去重交互演示</title><body>ok</body>",
      "utf8"
    );

    const duduId = "0123456789abcdef0123456789abcdef";

    await fs.writeFile(
      path.join(topicDir, "charging-order-dedup.md"),
      [
        "---",
        "title: 充电订单去重与清结算边界",
        "tags: [充电, 清结算]",
        `dudu_task_id: "${duduId}"`,
        "---",
        "",
        "> [!important] 核心结论",
        "> 桩端**重复上报**在物联接入层按交易流水号幂等吸收；支付侧**重复扣款**由清结算支付单号唯一约束拦截。",
        "",
        "| 异常类型 | 发生层级 | 处置策略 |",
        "| --- | --- | --- |",
        "| 重复上报 | 桩端通信 | 幂等丢弃并返回 ACK |",
        "| 重复扣款 | 支付网关 | 唯一支付单拦截或自动冲正 |",
        "",
        "- [x] 核对互操作协议字段",
        "- [ ] 补充异常超时测试",
        "",
        "关联笔记：[[peer-note|对账流程说明]]，未公开笔记：[[secret-inbox-note]]。",
        "关联演示：[[dedup.html|点此查看去重状态机]]。",
        `回跳任务：[在嘟嘟清单打开](dudulist://task/${duduId}) 与非法链接 [伪造](dudulist://task/not-hex)。`,
        "",
        "<script>window.__xss = 1;</script>",
        '<a href="javascript:alert(1)" onclick="evil()">恶意点击</a>',
        "",
        "```ts",
        "const key = `${gunNo}:${startTime}`;",
        "```"
      ].join("\n"),
      "utf8"
    );

    await fs.writeFile(
      path.join(topicDir, "peer-note.md"),
      "# 对账流程总览\n\n在日终对账中也会核查充电订单去重后的流水表。\n",
      "utf8"
    );

    const scanner = new VaultScanner(vault, ["02_TopicNotes"], "interactive-site");
    const snapshot = await scanner.scan();
    expect(snapshot.notes).toHaveLength(2);

    const hits = searchNotes(snapshot.notes, "充电订单去重");
    expect(hits).toHaveLength(2);
    // Title hit ranks first
    expect(hits[0]?.note.vaultRelPath).toBe("02_TopicNotes/charging-order-dedup.md");
    expect(hits[0]?.highlightedTitleHtml).toContain("<mark>充电订单去重</mark>");
    expect(hits[1]?.snippetHtml).toContain("<mark>充电订单去重</mark>");

    // Multi-keyword AND query
    const multiHits = searchNotes(snapshot.notes, "重复上报 重复扣款");
    expect(multiHits).toHaveLength(1);
    expect(multiHits[0]?.snippetHtml).toContain("<mark>重复上报</mark>");

    const targetNote = snapshot.byVaultRelPath.get("02_TopicNotes/charging-order-dedup.md")!;
    expect(targetNote.duduTaskId).toBe(duduId);

    const html = renderNoteHtml(targetNote, snapshot);
    // Callout, table scroll wrapper, code block, task checkbox
    expect(html).toContain("callout-important");
    expect(html).toContain('<div class="table-scroll"><table>');
    expect(html).toContain("重复扣款");
    expect(html).toContain('<input type="checkbox" disabled checked');
    expect(html).toContain("const key =");

    // WikiLink to visible note & WikiLink to HTML demo & fallback for unresolved note
    expect(html).toContain('/note?file=02_TopicNotes%2Fpeer-note.md');
    expect(html).toContain('href="/demos/pages/dedup.html"');
    expect(html).toContain('<span class="unresolved-wikilink">secret-inbox-note</span>');

    // Valid dudulist:// link kept, malformed dudulist:// neutralized
    expect(html).toContain(`href="dudulist://task/${duduId}"`);
    expect(html).not.toContain("dudulist://task/not-hex");

    // XSS stripped
    expect(html).not.toContain("<script");
    expect(html).not.toContain("javascript:");
    expect(html).not.toContain("onclick=");
  });

  it("handles BOM, malformed YAML, filename fallback, empty body, standard md/html links, intra-note links, and deleted file cache pruning", async () => {
    const vault = await makeTempVault();
    const topicDir = path.join(vault, "02_TopicNotes");
    const demoPages = path.join(vault, "interactive-site", "pages");
    await fs.mkdir(topicDir, { recursive: true });
    await fs.mkdir(demoPages, { recursive: true });

    await fs.writeFile(
      path.join(demoPages, "cc.html"),
      "<title>CC 演示</title>",
      "utf8"
    );

    const duduId = "abcdef0123456789abcdef0123456789";

    // File 1: BOM + invalid YAML -> falls back gracefully
    await fs.writeFile(
      path.join(topicDir, "bad-yaml.md"),
      "\uFEFF---\ntitle: [unclosed\n---\n[[#本节锚点]] 与 [[missing-demo.html]] 以及 [标准演示](../interactive-site/pages/cc.html) 和 [同目录笔记](./empty-note.md) 及 [官网](https://example.com)\n",
      "utf8"
    );

    // File 2: String tags + dudu_link in frontmatter + empty body
    await fs.writeFile(
      path.join(topicDir, "empty-note.md"),
      `---\ntags: "#协议, 充电"\ndudu_link: "dudulist://task/${duduId}"\n---\n`,
      "utf8"
    );

    const scanner = new VaultScanner(vault, ["02_TopicNotes", "99_NonExistentDir"], "interactive-site");
    const snap1 = await scanner.scan();
    expect(snap1.notes).toHaveLength(2);
    // Second scan hits unchanged mtime cache
    const snap2 = await scanner.scan();
    expect(snap2.notes).toHaveLength(2);

    const emptyNote = snap2.byVaultRelPath.get("02_TopicNotes/empty-note.md")!;
    expect(emptyNote.title).toBe("empty-note");
    expect(emptyNote.tags).toEqual(["协议", "充电"]);
    expect(emptyNote.duduTaskId).toBe(duduId);

    // Empty query search includes empty body placeholder
    const allHits = searchNotes(snap2.notes, "");
    const emptyHit = allHits.find((h) => h.note.vaultRelPath === "02_TopicNotes/empty-note.md");
    expect(emptyHit?.snippetHtml).toContain("正文为空");

    // Path match when keyword is only in filename
    const pathHits = searchNotes(snap2.notes, "empty-note");
    expect(pathHits).toHaveLength(1);

    const badYamlNote = snap2.byVaultRelPath.get("02_TopicNotes/bad-yaml.md")!;
    const rendered = renderNoteHtml(badYamlNote, snap2);
    expect(rendered).toContain("intra-heading-ref");
    expect(rendered).toContain("未找到交互演示文件");
    expect(rendered).toContain('href="/demos/pages/cc.html"');
    expect(rendered).toContain('/note?file=02_TopicNotes%2Fempty-note.md');
    expect(rendered).toContain('target="_blank" rel="noopener noreferrer"');

    // Delete file and verify cache pruning
    await fs.unlink(path.join(topicDir, "empty-note.md"));
    const snap3 = await scanner.scan();
    expect(snap3.notes).toHaveLength(1);
  });
});
