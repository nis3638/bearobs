import fs from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import {
  DemoIndex,
  extractHtmlTitleFromChunk,
  extractLinkedDemos
} from "../src/demo-resolver.js";

const tempDirs: string[] = [];

async function makeTempVault(): Promise<string> {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), "bearobs-web-demo-"));
  tempDirs.push(dir);
  return fs.realpath(dir);
}

afterEach(async () => {
  while (tempDirs.length > 0) {
    await fs.rm(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe("DemoIndex and extractLinkedDemos", () => {
  it("extracts HTML <title> and resolves Wiki Links, Markdown links, and Frontmatter demos without matching code blocks", async () => {
    const vault = await makeTempVault();
    const pagesDir = path.join(vault, "interactive-site", "pages");
    await fs.mkdir(pagesDir, { recursive: true });

    await fs.writeFile(
      path.join(pagesDir, "order-dedup.html"),
      "<!doctype html><html><head><title>充电订单去重 &middot; 交互沙盘</title></head><body></body></html>",
      "utf8"
    );
    await fs.writeFile(
      path.join(pagesDir, "v2g-flow.html"),
      "<!doctype html><html><head><title>直流 V2G 时序演示</title></head><body></body></html>",
      "utf8"
    );

    const index = new DemoIndex(vault, "interactive-site");
    const catalog = await index.scan();
    expect(catalog.byDemoRelPath.size).toBe(2);

    const body = [
      "正文中引用双链：[[order-dedup.html]]，后面又用自定义名引用一次 [[pages/order-dedup.html|订单幂等与防重扣演示]]。",
      "标准相对链接：[V2G 功率流](../interactive-site/pages/v2g-flow.html#phase2)。",
      "缺失演示引用：[[not-built-yet.html|待制作的演示]]。",
      "",
      "```markdown",
      "代码块里的示例 [[fake-in-fence.html]] 不应被提取",
      "```",
      "行内代码 `[[fake-inline.html]]` 也不应被提取。"
    ].join("\n");

    const frontmatter = {
      demos: [
        "pages/order-dedup.html",
        { path: "pages/v2g-flow.html", title: "Frontmatter V2G" }
      ]
    };

    const demos = extractLinkedDemos(
      "02_TopicNotes/充电订单去重.md",
      frontmatter,
      body,
      catalog
    );

    // Expect:
    // 1. pages/order-dedup.html (upgraded to explicit title "订单幂等与防重扣演示")
    // 2. pages/v2g-flow.html (no hash, from frontmatter)
    // 3. pages/v2g-flow.html#phase2 (with hash from markdown link)
    // 4. not-built-yet.html (exists: false)
    expect(demos).toHaveLength(4);

    expect(demos[0]).toMatchObject({
      demoRelPath: "pages/order-dedup.html",
      title: "订单幂等与防重扣演示",
      url: "/demos/pages/order-dedup.html",
      exists: true
    });

    expect(demos[1]).toMatchObject({
      demoRelPath: "pages/v2g-flow.html",
      title: "Frontmatter V2G",
      url: "/demos/pages/v2g-flow.html",
      exists: true
    });

    expect(demos[2]).toMatchObject({
      demoRelPath: "pages/v2g-flow.html",
      title: "V2G 功率流",
      url: "/demos/pages/v2g-flow.html#phase2",
      exists: true
    });

    expect(demos[3]).toMatchObject({
      demoRelPath: null,
      title: "待制作的演示",
      url: null,
      exists: false
    });
  });

  it("handles missing <title> gracefully and supports single-string/file frontmatter & prefix variants", async () => {
    expect(extractHtmlTitleFromChunk("<html><head></head></html>")).toBeNull();
    expect(extractHtmlTitleFromChunk("<title>   </title>")).toBeNull();
    expect(extractHtmlTitleFromChunk("<title>A &amp; B</title>")).toBe("A & B");

    const vault = await makeTempVault();
    const pagesDir = path.join(vault, "interactive-site", "pages");
    await fs.mkdir(pagesDir, { recursive: true });
    await fs.writeFile(path.join(pagesDir, "plain.html"), "<html><body>No title</body></html>", "utf8");

    const index = new DemoIndex(vault, "interactive-site");
    const catalog1 = await index.scan();
    // Second scan exercises mtime/size title cache hit
    const catalog2 = await index.scan();
    expect(catalog2.byDemoRelPath.get("pages/plain.html")?.htmlTitle).toBeNull();

    const body = [
      '嵌入语法 ![[plain.html]] 与带引号标题的链接 [演示](/demos/pages/plain.html "提示")',
      "以及带库前缀链接 [库内路径](interactive-site/pages/plain.html) 和外链 [外部](https://example.com/a.html)。"
    ].join("\n");

    const demos = extractLinkedDemos(
      "02_TopicNotes/n.md",
      { demo: { file: "pages/plain.html" } },
      body,
      catalog1
    );
    expect(demos).toHaveLength(1);
    expect(demos[0]).toMatchObject({
      demoRelPath: "pages/plain.html",
      title: "演示",
      exists: true
    });

    // Missing demo directory returns empty catalog cleanly
    const missingIndex = new DemoIndex(vault, "nonexistent-demos");
    const emptyCatalog = await missingIndex.scan();
    expect(emptyCatalog.byDemoRelPath.size).toBe(0);
  });
});
