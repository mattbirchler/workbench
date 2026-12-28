// Forwards Workbench's notifications to Android phones, through Firebase
// Cloud Messaging.
//
// Google only accepts messages from the project the app was built with, so
// that project's key lives here instead of on every Mac. Workbench sends the
// phone's id and a sealed message only that phone can open. The fields it
// may send are listed below and none of them can hold readable text, so
// neither this relay nor Google learns more than that something happened.
// Nothing is stored or logged.
//
// Environment, from a service account's JSON key: FCM_PROJECT_ID,
// FCM_CLIENT_EMAIL, FCM_PRIVATE_KEY.

import crypto from "node:crypto";
import { limiter } from "./_limit.js";

const TOKEN_URL = "https://oauth2.googleapis.com/token";
const SCOPE = "https://www.googleapis.com/auth/firebase.messaging";
const FIELDS = new Set(["type", "sealed", "kid", "thread", "collapse"]);
const TYPES = new Set(["alert", "status", "clear"]);
const PRIORITIES = new Set(["high", "normal"]);
// Firebase's limits for a message's data, and for how long it's kept.
const MAX_DATA = 4096;
const MAX_TTL = 28 * 24 * 60 * 60;
const TIMEOUT = 10_000;

// Per caller, as for Apple's.
const tooMany = limiter({ windowMs: 60 * 60 * 1000, perWindow: 3000 });

const isSetUp = () => Boolean(process.env.FCM_PROJECT_ID && process.env.FCM_CLIENT_EMAIL && process.env.FCM_PRIVATE_KEY);

class SignInError extends Error {}

// Google's access tokens last an hour.
let cached = null;
async function accessToken() {
  const now = Math.floor(Date.now() / 1000);
  if (cached && now - cached.issued < 50 * 60) return cached.token;
  const part = (object) => Buffer.from(JSON.stringify(object)).toString("base64url");
  const claims = { iss: process.env.FCM_CLIENT_EMAIL, scope: SCOPE, aud: TOKEN_URL, iat: now, exp: now + 3600 };
  const input = `${part({ alg: "RS256", typ: "JWT" })}.${part(claims)}`;
  const key = process.env.FCM_PRIVATE_KEY.replace(/\\n/g, "\n");
  const signature = crypto.sign("sha256", Buffer.from(input), key).toString("base64url");
  const answer = await fetch(TOKEN_URL, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: `${input}.${signature}` }).toString(),
    signal: AbortSignal.timeout(TIMEOUT),
  });
  const token = answer.ok ? (await answer.json()).access_token : null;
  if (!token) throw new SignInError("Couldn't sign in to Google.");
  cached = { token, issued: now };
  return token;
}

async function toGoogle(message) {
  const answer = await fetch(`https://fcm.googleapis.com/v1/projects/${process.env.FCM_PROJECT_ID}/messages:send`, {
    method: "POST",
    headers: { authorization: `Bearer ${await accessToken()}`, "content-type": "application/json" },
    body: JSON.stringify({ message }),
    signal: AbortSignal.timeout(TIMEOUT),
  });
  return { status: answer.status, error: answer.ok ? null : (await answer.json().catch(() => null))?.error ?? {} };
}

/** Google's answer in the words the Mac already knows from Apple. */
function reasonFor(status, error) {
  const details = Array.isArray(error.details) ? error.details : [];
  const code = details.find((detail) => detail.errorCode)?.errorCode ?? error.status;
  if (code === "UNREGISTERED") return [410, "Unregistered"];
  if (code === "SENDER_ID_MISMATCH") return [403, "SenderMismatch"];
  if (code === "INVALID_ARGUMENT") {
    // Only when Google says it's the phone's id. Anything else is a mistake
    // of ours, and forgetting the phone for it would be wrong.
    const fields = details.flatMap((detail) => detail.fieldViolations ?? []).map((violation) => violation.field);
    return fields.some((field) => /^message\.(fid|token)$/.test(field)) ? [400, "BadDeviceToken"] : [400, "InvalidArgument"];
  }
  if (status === 429) return [429, "TooManyRequests"];
  if (status >= 500) return [502, "Unavailable"];
  return [502, `Google answered ${status}.`];
}

function refuse(res, status, reason) {
  res.status(status).json({ reason });
}

export default async function handler(req, res) {
  if (req.method === "GET") return res.status(200).json({ ok: true, configured: isSetUp() });
  if (req.method !== "POST") return refuse(res, 405, "Use POST.");
  if (!isSetUp()) return refuse(res, 503, "The push service isn't set up.");
  if (tooMany(req)) return refuse(res, 429, "TooManyRequests");

  const { token, data, priority = "high", collapseKey, ttl = 24 * 60 * 60 } = req.body ?? {};
  if (typeof token !== "string" || !/^[\x21-\x7e]{8,512}$/.test(token)) return refuse(res, 400, "BadDeviceToken");
  if (data == null || typeof data !== "object" || Array.isArray(data) || !data.sealed || !data.kid) return refuse(res, 400, "PayloadEmpty");
  const isKnown = Object.entries(data).every(([field, value]) => FIELDS.has(field) && typeof value === "string");
  if (!isKnown || !TYPES.has(data.type)) return refuse(res, 400, "BadData");
  if (Buffer.byteLength(JSON.stringify(data)) > MAX_DATA) return refuse(res, 413, "PayloadTooLarge");
  if (!PRIORITIES.has(priority)) return refuse(res, 400, "BadPriority");
  if (collapseKey != null && (typeof collapseKey !== "string" || Buffer.byteLength(collapseKey) > 64)) return refuse(res, 400, "BadCollapseId");
  if (!Number.isInteger(ttl) || ttl < 0 || ttl > MAX_TTL) return refuse(res, 400, "BadExpiration");

  const android = { priority: priority.toUpperCase(), ttl: `${ttl}s` };
  if (collapseKey) android.collapse_key = collapseKey;
  const message = { fid: token, data, android };

  try {
    let answer = await toGoogle(message);
    if (answer.status === 401) {
      // The access token was turned down early. A new one, once.
      cached = null;
      answer = await toGoogle(message);
      if (answer.status === 401) throw new SignInError("Couldn't sign in to Google.");
    }
    if (!answer.error) return res.status(200).json({ ok: true });
    return refuse(res, ...reasonFor(answer.status, answer.error));
  } catch (error) {
    if (error instanceof SignInError) cached = null;
    return refuse(res, 502, error instanceof SignInError ? error.message : "Couldn't reach Google.");
  }
}
