# BearObs Web（REQ-006：专题搜索、阅读与交互演示入口）

BearObs 多端体系中的只读 Web 消费端：直接读取 Obsidian Vault（或 Mac mini 上的 Syncthing 同步副本），把**搜索笔记、跨端舒适阅读、同页打开 Codex 生成的 HTML 交互演示**聚合到一处。

设计契约与验收标准见：
- [`../docs/adr/ADR-011-web-readonly-portal-and-demo-links.md`](../docs/adr/ADR-011-web-readonly-portal-and-demo-links.md)
- [`../docs/requirements/REQ-006-web-topic-and-demo-reader.md`](../docs/requirements/REQ-006-web-topic-and-demo-reader.md)

## 在 Obsidian 笔记中关联 HTML 演示

把 Codex / AI 生成的 `.html` 放入 Vault 的 `interactive-site/pages/`（或由 `DEMO_DIR` 指定的目录），在笔记中任选一种顺手的方式即可自动识别：

1. **正文 Obsidian 双链（推荐，直接享受 Obsidian 自动补全）**：
   ```markdown
   [[ev-charger-protocol-guide.html|车桩协议可视化速通图谱]]
   ```
2. **正文 Markdown 相对链接**：
   ```markdown
   [车桩协议速通图谱](../interactive-site/pages/ev-charger-protocol-guide.html)
   ```
3. **Frontmatter 声明（不在正文露出链接时）**：
   ```yaml
   ---
   demos:
     - pages/ev-charger-protocol-guide.html
   ---
   ```

若未写自定义标题，服务会自动提取目标 HTML 的 `<title>` 作为卡片标题。

## 本地验证与运行

要求 Node.js 24+：

```bash
cd web
npm install
npm run typecheck
npm run test:coverage
npm run build
```

指向本地主库直接预览：

```bash
VAULT_ROOT="/Users/ivows/Documents/write/obsidian_write/obs-ivows-bj/obs-ivows-bj" \
NOTE_DIRS="02_TopicNotes,01_Project/2508_互联互通" \
DEMO_DIR="interactive-site" \
PORT=18090 \
node dist/main.js
```

## Mac mini Docker 部署（只读挂载 + 域名反代）

```bash
cd web
cp .env.example .env
chmod 600 .env
# 编辑 .env：填入 ACCESS_PASSWORD、COOKIE_SECRET，按需调整 NOTE_DIRS 与 HOST_VAULT_DIR
docker compose up -d --build
curl -fsS http://127.0.0.1:18090/healthz
```

- 容器以 `read_only: true` 且 `:ro` 只读卷挂载宿主机 Vault（默认 `/srv/kb-vaults/main`），物理上零写入权限。
- Nginx / Cloudflare Tunnel 反代指向 `http://127.0.0.1:18090`（若开启 HTTPS，转发 `X-Forwarded-Proto: https` 即可自动启用 `Secure` Cookie）。
