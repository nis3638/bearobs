import crypto from "node:crypto";
import http from "node:http";

export const AUTH_COOKIE_NAME = "bearobs_session";
const THIRTY_DAYS_SECONDS = 30 * 24 * 60 * 60;

function sha256Hex(input: string): string {
  return crypto.createHash("sha256").update(input, "utf8").digest("hex");
}

export function verifyPasswordTimingSafe(candidate: string, expectedPassword: string): boolean {
  const candidateDigest = crypto.createHash("sha256").update(candidate, "utf8").digest();
  const expectedDigest = crypto.createHash("sha256").update(expectedPassword, "utf8").digest();
  return crypto.timingSafeEqual(candidateDigest, expectedDigest);
}

function computeSessionHmac(
  expiresEpochSec: number,
  expectedPassword: string,
  cookieSecret: string
): string {
  const pwFingerprint = sha256Hex(`bearobs-pw:${expectedPassword}`).slice(0, 16);
  return crypto
    .createHmac("sha256", cookieSecret)
    .update(`v1:${expiresEpochSec}:${pwFingerprint}`, "utf8")
    .digest("hex");
}

export function createSessionCookieValue(
  expectedPassword: string,
  cookieSecret: string,
  nowMs = Date.now()
): string {
  const expiresEpochSec = Math.floor(nowMs / 1000) + THIRTY_DAYS_SECONDS;
  const sig = computeSessionHmac(expiresEpochSec, expectedPassword, cookieSecret);
  return `${expiresEpochSec}.${sig}`;
}

export function verifySessionCookieValue(
  cookieValue: string | undefined,
  expectedPassword: string,
  cookieSecret: string,
  nowMs = Date.now()
): boolean {
  if (!cookieValue) return false;
  const dotIdx = cookieValue.indexOf(".");
  if (dotIdx <= 0) return false;

  const rawExp = cookieValue.slice(0, dotIdx);
  const rawSig = cookieValue.slice(dotIdx + 1);
  if (!/^\d+$/.test(rawExp) || !/^[0-9a-f]{64}$/.test(rawSig)) {
    return false;
  }

  const expiresEpochSec = Number.parseInt(rawExp, 10);
  if (expiresEpochSec <= Math.floor(nowMs / 1000)) {
    return false;
  }

  const expectedSig = computeSessionHmac(expiresEpochSec, expectedPassword, cookieSecret);
  return crypto.timingSafeEqual(
    Buffer.from(rawSig, "hex"),
    Buffer.from(expectedSig, "hex")
  );
}

export function parseCookies(cookieHeader: string | undefined): Record<string, string> {
  if (!cookieHeader) return {};
  const out: Record<string, string> = {};
  for (const part of cookieHeader.split(";")) {
    const eqIdx = part.indexOf("=");
    if (eqIdx <= 0) continue;
    const key = part.slice(0, eqIdx).trim();
    const val = part.slice(eqIdx + 1).trim();
    if (key) {
      out[key] = val;
    }
  }
  return out;
}

export function isRequestSecure(req: http.IncomingMessage): boolean {
  const proto = req.headers["x-forwarded-proto"];
  if (typeof proto === "string") {
    return proto.split(",")[0]?.trim().toLowerCase() === "https";
  }
  return "encrypted" in req.socket && Boolean((req.socket as { encrypted?: boolean }).encrypted);
}

export function buildSetSessionCookieHeader(
  cookieValue: string,
  isSecure: boolean
): string {
  const parts = [
    `${AUTH_COOKIE_NAME}=${cookieValue}`,
    `Max-Age=${THIRTY_DAYS_SECONDS}`,
    "Path=/",
    "HttpOnly",
    "SameSite=Lax"
  ];
  if (isSecure) {
    parts.push("Secure");
  }
  return parts.join("; ");
}

export function sanitizeRedirectTarget(rawNext: string | null | undefined): string {
  if (!rawNext || typeof rawNext !== "string") return "/";
  const trimmed = rawNext.trim();
  if (!trimmed.startsWith("/") || trimmed.startsWith("//") || /[\r\n\\]/.test(trimmed)) {
    return "/";
  }
  return trimmed;
}
