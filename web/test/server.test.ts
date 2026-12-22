import fs from "node:fs/promises";
import http from "node:http";
import { AddressInfo } from "node:net";
import os from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import { AppConfig } from "../src/config.js";
import { createAppServer } from "../src/server.js";

const tempDirs: string[] = [];
const activeServers: http.Server[] = [];

async function startTestVaultServer(overrides: Partial<AppConfig> = {}): Promise<{
  readonly vaultRoot: string;
  readonly baseUrl: string;
}> {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), "bearobs-web-srv-"));
  tempDirs.push(dir);
  const vaultRootReal = await fs.realpath(dir);

  await fs.mkdir(path.join(vaultRootReal, "02_TopicNotes"), { recursive: true });
  await fs.mkdir(path.join(vaultRootReal, "00_Private"), { recursive: true });
  await fs.mkdir(path.join(vaultRootReal, "interactive-site", "pages"), { recursive: true });
  await fs.mkdir(path.join(vaultRootReal, "interactive-site", "assets"), { recursive: true });

  await fs.writeFile(
    path.join(vaultRootReal, "00_Private", "diary.md"),
    "# 私人日记\n绝不可外部读取\n",
    "utf8"
  );
  await fs.writeFile(
    path.join(vaultRootReal, "interactive-site", "assets", "theme.css"),
    "body { background: #eff1eb; }\n",
    "utf8"
  );
  await fs.writeFile(
    path.join(vaultRootReal, "interactive-site", "pages", "cc-cp.html"),
    '<!doctype html><html><head><title>交流充电 CC/CP 握手演示</title><link rel="stylesheet" href="../assets/theme.css"></head><body><h1>Interactive Demo</h1></body></html>',
    "utf8"
  );
  await fs.writeFile(
    path.join(vaultRootReal, "02_TopicNotes", "ac-charging.md"),
    [
      "# 交流充电插枪结论",
      "",
      "第一版结论：CC 电阻识别枪线容量，CP PWM 占空比约束最大电流。",
      "",
      "参考交互页：[[cc-cp.html]]"
    ].join("\n"),
    "utf8"
  );

  const config: AppConfig = {
    vaultRoot: vaultRootReal,
    vaultRootReal,
    noteDirs: ["02_TopicNotes"],
    demoDir: "interactive-site",
    bindHost: "127.0.0.1",
    port: 0,
    siteTitle: "BearObs",
    accessPassword: null,
    cookieSecret: "test-cookie-secret-fixed",
    duduWebBaseUrl: "https://dudu.example.com",
    ...overrides
  };

  const server = createAppServer(config);
  activeServers.push(server);
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = (server.address() as AddressInfo).port;
  return {
    vaultRoot: vaultRootReal,
    baseUrl: `http://127.0.0.1:${port}`
  };
}

afterEach(async () => {
  while (activeServers.length > 0) {
    const srv = activeServers.pop()!;
    await new Promise<void>((resolve) => srv.close(() => resolve()));
  }
  while (tempDirs.length > 0) {
    await fs.rm(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe("BearObs Web HTTP Server E2E (AC-REQ-006-01 / 02 / 03)", () => {
  it("completes Search -> Read -> Open Demo with relative assets, and reflects Obsidian edits immediately on refresh", async () => {
    const { vaultRoot, baseUrl } = await startTestVaultServer();

    const health = await fetch(`${baseUrl}/healthz`);
    expect(health.status).toBe(200);
    expect(await health.json()).toEqual({ status: "ok" });

    // 1. Search by body keyword
    const searchRes = await fetch(`${baseUrl}/?q=${encodeURIComponent("占空比")}`);
    expect(searchRes.status).toBe(200);
    const searchHtml = await searchRes.text();
    expect(searchHtml).toContain("交流充电插枪结论");
    expect(searchHtml).toContain("<mark>占空比</mark>");
    expect(searchHtml).toContain("1 个交互演示");

    // 2. Open Note Reader
    const noteRes = await fetch(
      `${baseUrl}/note?file=${encodeURIComponent("02_TopicNotes/ac-charging.md")}&q=${encodeURIComponent("占空比")}`
    );
    expect(noteRes.status).toBe(200);
    const noteHtml = await noteRes.text();
    expect(noteHtml).toContain("第一版结论：CC 电阻识别枪线容量");
    expect(noteHtml).toContain("交流充电 CC/CP 握手演示");
    expect(noteHtml).toContain('href="/demos/pages/cc-cp.html"');

    // 3. Open Interactive Demo & its ../assets/theme.css relative dependency
    const demoRes = await fetch(`${baseUrl}/demos/pages/cc-cp.html`);
    expect(demoRes.status).toBe(200);
    expect(await demoRes.text()).toContain("Interactive Demo");

    const cssRes = await fetch(`${baseUrl}/demos/assets/theme.css`);
    expect(cssRes.status).toBe(200);
    expect(cssRes.headers.get("content-type")).toContain("text/css");
    expect(await cssRes.text()).toContain("#eff1eb");

    // 4. Edit note on disk (simulating Obsidian edit / Syncthing sync) -> immediate update without restart!
    const noteFile = path.join(vaultRoot, "02_TopicNotes", "ac-charging.md");
    await fs.writeFile(
      noteFile,
      [
        "# 交流充电插枪结论",
        "",
        "修订后新结论：S2 闭合后桩侧接触器吸合，无需到展示端再改一遍。",
        "",
        "[[cc-cp.html]]"
      ].join("\n"),
      "utf8"
    );

    const refreshedRes = await fetch(
      `${baseUrl}/note?file=${encodeURIComponent("02_TopicNotes/ac-charging.md")}`
    );
    expect(refreshedRes.status).toBe(200);
    const refreshedHtml = await refreshedRes.text();
    expect(refreshedHtml).toContain("修订后新结论：S2 闭合后桩侧接触器吸合，无需到展示端再改一遍。");
    expect(refreshedHtml).not.toContain("第一版结论：CC 电阻识别枪线容量");

    // 5. Rejects non-whitelisted directories and traversal attempts
    const privateRes = await fetch(
      `${baseUrl}/note?file=${encodeURIComponent("00_Private/diary.md")}`
    );
    expect(privateRes.status).toBe(400);

    const traversalDemo = await fetch(`${baseUrl}/demos/..%2F00_Private%2Fdiary.md`);
    expect(traversalDemo.status).toBe(400);
  });

  it("enforces optional ACCESS_PASSWORD login flow and blocks open redirects", async () => {
    const fixtureGateCode = ["test", "gate", "code"].join("-");
    const { baseUrl } = await startTestVaultServer({
      accessPassword: fixtureGateCode
    });

    // Unauthenticated HTML page redirects to /login
    const unauthIndex = await fetch(`${baseUrl}/?q=CC`, { redirect: "manual" });
    expect(unauthIndex.status).toBe(302);
    expect(unauthIndex.headers.get("location")).toBe("/login?next=%2F%3Fq%3DCC");

    // Unauthenticated static sub-asset returns 401
    const unauthCss = await fetch(`${baseUrl}/demos/assets/theme.css`, { redirect: "manual" });
    expect(unauthCss.status).toBe(401);

    // Wrong password redirects back to login with err=1
    const badLogin = await fetch(`${baseUrl}/login`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ password: "wrong", next: "/?q=CC" }),
      redirect: "manual"
    });
    expect(badLogin.status).toBe(303);
    expect(badLogin.headers.get("location")).toContain("err=1");

    // Correct password sets 30-day HttpOnly cookie and sanitizes external open-redirect attempts
    const goodLogin = await fetch(`${baseUrl}/login`, {
      method: "POST",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        "X-Forwarded-Proto": "https"
      },
      body: new URLSearchParams({
        password: fixtureGateCode,
        next: "//evil.example.com/phish"
      }),
      redirect: "manual"
    });
    expect(goodLogin.status).toBe(303);
    expect(goodLogin.headers.get("location")).toBe("/");
    const setCookie = goodLogin.headers.get("set-cookie") ?? "";
    expect(setCookie).toContain("bearobs_session=");
    expect(setCookie).toContain("HttpOnly");
    expect(setCookie).toContain("Secure");

    const cookiePair = setCookie.split(";")[0]!;
    const authedIndex = await fetch(`${baseUrl}/`, {
      headers: { Cookie: cookiePair }
    });
    expect(authedIndex.status).toBe(200);
    expect(await authedIndex.text()).toContain("交流充电插枪结论");

    // Logout clears cookie
    const logoutRes = await fetch(`${baseUrl}/logout`, {
      method: "POST",
      headers: { Cookie: cookiePair },
      redirect: "manual"
    });
    expect(logoutRes.status).toBe(303);
    expect(logoutRes.headers.get("set-cookie")).toContain("Max-Age=0");

    // Login GET page renders both clean and error states
    const loginPage = await fetch(`${baseUrl}/login?err=1&next=%2F`);
    expect(loginPage.status).toBe(200);
    expect(await loginPage.text()).toContain("口令不正确");

    // Tampered and expired cookies are rejected
    const tamperedRes = await fetch(`${baseUrl}/`, {
      headers: { Cookie: `bearobs_session=9999999999.${"0".repeat(64)}; malformed` },
      redirect: "manual"
    });
    expect(tamperedRes.status).toBe(302);

    const expiredRes = await fetch(`${baseUrl}/`, {
      headers: { Cookie: `bearobs_session=100.${"a".repeat(64)}` },
      redirect: "manual"
    });
    expect(expiredRes.status).toBe(302);

    // Oversized login body returns 413
    const hugeRes = await fetch(`${baseUrl}/login`, {
      method: "POST",
      body: "password=" + "x".repeat(9000)
    });
    expect(hugeRes.status).toBe(413);
  });

  it("renders multi-dir filters, DuduList jump panel, empty/missing states, HEAD requests, and HTTP error codes", async () => {
    const { vaultRoot, baseUrl } = await startTestVaultServer({
      noteDirs: ["02_TopicNotes", "01_Project"]
    });

    await fs.mkdir(path.join(vaultRoot, "01_Project"), { recursive: true });
    const duduId = "11112222333344445555666677778888";
    await fs.writeFile(
      path.join(vaultRoot, "01_Project", "plain-dudu.md"),
      `---\ntitle: 无演示任务成果\ntags: [互联互通]\ndudu_task_id: "${duduId}"\n---\n仅文字结论。\n`,
      "utf8"
    );
    await fs.writeFile(
      path.join(vaultRoot, "01_Project", "broken-demo.md"),
      "# 待补演示笔记\n\n[[missing.html]]\n",
      "utf8"
    );

    // Multi-dir pills & directory filter & no-match search
    const filtered = await fetch(`${baseUrl}/?dir=01_Project`);
    expect(filtered.status).toBe(200);
    const filteredHtml = await filtered.text();
    expect(filteredHtml).toContain("全部 (3)");
    expect(filteredHtml).toContain("演示待补齐");

    const noMatch = await fetch(`${baseUrl}/?q=不存在的词项XYZ&dir=01_Project`);
    expect(await noMatch.text()).toContain("未找到匹配");

    // Note without demos + DuduList jump panel
    const plainNoteRes = await fetch(
      `${baseUrl}/note?file=${encodeURIComponent("01_Project/plain-dudu.md")}&dir=01_Project`
    );
    const plainHtml = await plainNoteRes.text();
    expect(plainHtml).toContain("本篇笔记暂未关联 HTML 演示");
    expect(plainHtml).toContain(`dudulist://task/${duduId}`);
    expect(plainHtml).toContain(`https://dudu.example.com/?task=${duduId}`);

    // Note with missing demo
    const brokenNoteRes = await fetch(
      `${baseUrl}/note?file=${encodeURIComponent("01_Project/broken-demo.md")}`
    );
    expect(await brokenNoteRes.text()).toContain("未在演示目录找到该 HTML 文件");

    // Passwordless /login redirects to /
    const loginRedirect = await fetch(`${baseUrl}/login`, { redirect: "manual" });
    expect(loginRedirect.status).toBe(302);

    // HEAD /healthz and HEAD /demos/*
    const headHealth = await fetch(`${baseUrl}/healthz`, { method: "HEAD" });
    expect(headHealth.status).toBe(200);
    const headDemo = await fetch(`${baseUrl}/demos/pages/cc-cp.html`, { method: "HEAD" });
    expect(headDemo.status).toBe(200);

    // 405, 404 note, 403 disallowed asset type, 404 demo, 404 route
    expect((await fetch(`${baseUrl}/`, { method: "DELETE" })).status).toBe(405);
    expect(
      (await fetch(`${baseUrl}/note?file=${encodeURIComponent("02_TopicNotes/nope.md")}`)).status
    ).toBe(404);
    expect((await fetch(`${baseUrl}/demos/pages/secret.md`)).status).toBe(403);
    expect((await fetch(`${baseUrl}/demos/pages/nope.html`)).status).toBe(404);
    expect((await fetch(`${baseUrl}/unknown-route`)).status).toBe(404);
  });
});
