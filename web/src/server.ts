import { createReadStream } from "node:fs";
import fs from "node:fs/promises";
import http from "node:http";
import path from "node:path";
import {
  AUTH_COOKIE_NAME,
  buildSetSessionCookieHeader,
  createSessionCookieValue,
  isRequestSecure,
  parseCookies,
  sanitizeRedirectTarget,
  verifyPasswordTimingSafe,
  verifySessionCookieValue
} from "./auth.js";
import { AppConfig } from "./config.js";
import { renderNoteHtml } from "./markdown-renderer.js";
import { searchNotes } from "./search.js";
import {
  renderErrorPage,
  renderLoginPage,
  renderNoteReaderPage,
  renderSearchPage
} from "./ui.js";
import {
  isAllowedDemoAssetPath,
  isAllowedNotePath,
  resolveContainedFileRealPath,
  resolveRealSubdir
} from "./vault-path.js";
import { VaultScanner } from "./vault-scanner.js";

const DEMO_MIME_TYPES: Readonly<Record<string, string>> = {
  ".html": "text/html; charset=utf-8",
  ".htm": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".gif": "image/gif",
  ".webp": "image/webp",
  ".ico": "image/x-icon",
  ".woff": "font/woff",
  ".woff2": "font/woff2",
  ".ttf": "font/ttf",
  ".txt": "text/plain; charset=utf-8",
  ".map": "application/json; charset=utf-8"
};

const MAX_FORM_BODY_BYTES = 8192;

function sendHtml(res: http.ServerResponse, statusCode: number, html: string): void {
  res.writeHead(statusCode, {
    "Content-Type": "text/html; charset=utf-8",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "SAMEORIGIN",
    "Referrer-Policy": "same-origin"
  });
  res.end(html);
}

function sendJson(res: http.ServerResponse, statusCode: number, payload: unknown): void {
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff"
  });
  res.end(JSON.stringify(payload));
}

async function readFormBody(req: http.IncomingMessage): Promise<URLSearchParams | null> {
  const chunks: Buffer[] = [];
  let total = 0;
  for await (const chunk of req) {
    const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
    total += buf.length;
    if (total > MAX_FORM_BODY_BYTES) {
      return null;
    }
    chunks.push(buf);
  }
  const bodyStr = Buffer.concat(chunks).toString("utf8");
  return new URLSearchParams(bodyStr);
}

function decodeDemoSubpath(pathnameAfterDemos: string): string | null {
  const rawSegments = pathnameAfterDemos.split("/");
  const decodedSegments: string[] = [];
  for (const seg of rawSegments) {
    if (!seg) return null;
    try {
      const dec = decodeURIComponent(seg);
      if (dec.includes("/") || dec.includes("\\")) {
        return null;
      }
      decodedSegments.push(dec);
    } catch {
      return null;
    }
  }
  return isAllowedDemoAssetPath(decodedSegments.join("/"));
}

export function createAppServer(config: AppConfig): http.Server {
  const scanner = new VaultScanner(config.vaultRootReal, config.noteDirs, config.demoDir);

  return http.createServer(async (req, res) => {
    try {
      const method = req.method ?? "GET";
      const parsedUrl = new URL(req.url ?? "/", "http://localhost");
      const pathname = parsedUrl.pathname;

      if (pathname === "/healthz" && (method === "GET" || method === "HEAD")) {
        sendJson(res, 200, { status: "ok" });
        return;
      }

      const authEnabled = config.accessPassword !== null;

      if (pathname === "/login") {
        if (!authEnabled) {
          res.writeHead(302, { Location: "/" });
          res.end();
          return;
        }
        if (method === "GET") {
          const nextPath = sanitizeRedirectTarget(parsedUrl.searchParams.get("next"));
          const hasError = parsedUrl.searchParams.get("err") === "1";
          sendHtml(
            res,
            200,
            renderLoginPage({
              siteTitle: config.siteTitle,
              nextPath,
              hasError
            })
          );
          return;
        }
        if (method === "POST") {
          const form = await readFormBody(req);
          if (!form) {
            res.writeHead(413, { "Content-Type": "text/plain; charset=utf-8" });
            res.end("Payload Too Large");
            return;
          }
          const candidatePw = form.get("password") ?? "";
          const nextPath = sanitizeRedirectTarget(form.get("next"));
          if (verifyPasswordTimingSafe(candidatePw, config.accessPassword!)) {
            const token = createSessionCookieValue(config.accessPassword!, config.cookieSecret);
            res.writeHead(303, {
              "Set-Cookie": buildSetSessionCookieHeader(token, isRequestSecure(req)),
              Location: nextPath
            });
            res.end();
            return;
          }
          const retryParams = new URLSearchParams({ next: nextPath, err: "1" });
          res.writeHead(303, { Location: `/login?${retryParams.toString()}` });
          res.end();
          return;
        }
      }

      if (pathname === "/logout" && method === "POST") {
        res.writeHead(303, {
          "Set-Cookie": `${AUTH_COOKIE_NAME}=; Max-Age=0; Path=/; HttpOnly; SameSite=Lax`,
          Location: authEnabled ? "/login" : "/"
        });
        res.end();
        return;
      }

      // Enforce optional password gate
      if (authEnabled) {
        const cookies = parseCookies(req.headers.cookie);
        const authed = verifySessionCookieValue(
          cookies[AUTH_COOKIE_NAME],
          config.accessPassword!,
          config.cookieSecret
        );
        if (!authed) {
          const isHtmlNav =
            method === "GET" &&
            (pathname === "/" || pathname === "/note" || pathname.toLowerCase().endsWith(".html"));
          if (isHtmlNav) {
            const target = sanitizeRedirectTarget(`${pathname}${parsedUrl.search}`);
            res.writeHead(302, {
              Location: `/login?next=${encodeURIComponent(target)}`
            });
            res.end();
            return;
          }
          res.writeHead(401, { "Content-Type": "text/plain; charset=utf-8" });
          res.end("Unauthorized");
          return;
        }
      }

      if (method !== "GET" && method !== "HEAD") {
        res.writeHead(405, { "Content-Type": "text/plain; charset=utf-8" });
        res.end("Method Not Allowed");
        return;
      }

      // Route 1: Search & index page
      if (pathname === "/") {
        const query = parsedUrl.searchParams.get("q") ?? "";
        const rawDir = parsedUrl.searchParams.get("dir");
        const selectedDir =
          rawDir && config.noteDirs.includes(rawDir) ? rawDir : null;

        const snapshot = await scanner.scan();
        const totalByDir = new Map<string, number>();
        for (const note of snapshot.notes) {
          totalByDir.set(note.noteDir, (totalByDir.get(note.noteDir) ?? 0) + 1);
        }

        const hits = searchNotes(snapshot.notes, query, selectedDir);
        const html = renderSearchPage({
          siteTitle: config.siteTitle,
          query,
          selectedDir,
          noteDirs: config.noteDirs,
          totalByDir,
          totalNotesCount: snapshot.notes.length,
          hits,
          showLogout: authEnabled
        });
        sendHtml(res, 200, html);
        return;
      }

      // Route 2: Note reader page
      if (pathname === "/note") {
        const rawFile = parsedUrl.searchParams.get("file") ?? "";
        const allowedRelPath = isAllowedNotePath(rawFile, config.noteDirs);
        if (!allowedRelPath) {
          sendHtml(
            res,
            400,
            renderErrorPage({
              siteTitle: config.siteTitle,
              statusCode: 400,
              title: "无效的笔记路径",
              message: "请求的路径不在允许只读访问的目录范围内。"
            })
          );
          return;
        }

        const snapshot = await scanner.scan();
        const note = snapshot.byVaultRelPath.get(allowedRelPath);
        if (!note) {
          sendHtml(
            res,
            404,
            renderErrorPage({
              siteTitle: config.siteTitle,
              statusCode: 404,
              title: "未找到该笔记",
              message: "目标 Markdown 文件不存在或已被移动。"
            })
          );
          return;
        }

        const articleHtml = renderNoteHtml(note, snapshot);
        const fromQuery = parsedUrl.searchParams.get("q")?.trim() ?? "";
        const fromDir = parsedUrl.searchParams.get("dir")?.trim() ?? "";
        const backParams = new URLSearchParams();
        if (fromQuery) backParams.set("q", fromQuery);
        if (fromDir && config.noteDirs.includes(fromDir)) backParams.set("dir", fromDir);
        const backQs = backParams.toString();
        const backHref = backQs ? `/?${backQs}` : "/";
        const backLabel = fromQuery ? `返回「${fromQuery}」搜索结果` : "返回笔记列表";

        const html = renderNoteReaderPage({
          siteTitle: config.siteTitle,
          note,
          articleHtml,
          backHref,
          backLabel,
          duduWebBaseUrl: config.duduWebBaseUrl,
          showLogout: authEnabled
        });
        sendHtml(res, 200, html);
        return;
      }

      // Route 3: Interactive HTML demos & their relative assets (/demos/*)
      if (pathname.startsWith("/demos/")) {
        const sub = pathname.slice("/demos/".length);
        const safeRel = decodeDemoSubpath(sub);
        if (!safeRel) {
          res.writeHead(400, { "Content-Type": "text/plain; charset=utf-8" });
          res.end("Bad Request");
          return;
        }

        const ext = path.posix.extname(safeRel).toLowerCase();
        const mimeType = DEMO_MIME_TYPES[ext];
        if (!mimeType) {
          res.writeHead(403, { "Content-Type": "text/plain; charset=utf-8" });
          res.end("Unsupported Demo Asset Type");
          return;
        }

        const realDemoDir = await resolveRealSubdir(config.vaultRootReal, config.demoDir);
        if (!realDemoDir) {
          res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
          res.end("Demo Directory Not Found");
          return;
        }

        const realFile = await resolveContainedFileRealPath(realDemoDir, safeRel);
        if (!realFile) {
          res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
          res.end("Not Found");
          return;
        }

        const stat = await fs.stat(realFile);
        res.writeHead(200, {
          "Content-Type": mimeType,
          "Content-Length": stat.size,
          "Cache-Control": "no-cache",
          "X-Content-Type-Options": "nosniff",
          "X-Frame-Options": "SAMEORIGIN"
        });

        if (method === "HEAD") {
          res.end();
          return;
        }

        const stream = createReadStream(realFile);
        stream.on("error", () => {
          if (!res.headersSent) {
            res.writeHead(500);
          }
          res.end();
        });
        stream.pipe(res);
        return;
      }

      sendHtml(
        res,
        404,
        renderErrorPage({
          siteTitle: config.siteTitle,
          statusCode: 404,
          title: "页面不存在",
          message: "请检查访问链接是否正确。"
        })
      );
    } catch (err) {
      console.error("[bearobs-web] Unhandled request error:", err);
      if (!res.headersSent) {
        sendHtml(
          res,
          500,
          renderErrorPage({
            siteTitle: config.siteTitle,
            statusCode: 500,
            title: "服务内部错误",
            message: "读取笔记或渲染页面时发生异常。"
          })
        );
      } else {
        res.end();
      }
    }
  });
}
