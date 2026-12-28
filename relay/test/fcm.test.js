import { beforeEach, test } from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";

const { privateKey, publicKey } = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
const SEND = "https://fcm.googleapis.com/v1/projects/bench-test/messages:send";

let handler;
let sent;
let signIns;
let answers;
let copies = 0;

const good = () => ({ token: "phone-id-123", data: { type: "alert", sealed: "c2VhbGVk", kid: "abcd" } });
const failure = (status, error) => ({ status, error });

beforeEach(async () => {
  process.env.FCM_PROJECT_ID = "bench-test";
  process.env.FCM_CLIENT_EMAIL = "sender@bench-test.iam.gserviceaccount.com";
  // As Vercel may hold it, with its line breaks written out.
  process.env.FCM_PRIVATE_KEY = privateKey.export({ type: "pkcs8", format: "pem" }).replace(/\n/g, "\\n");
  sent = [];
  signIns = [];
  answers = [];
  globalThis.fetch = async (url, options) => {
    if (url === "https://oauth2.googleapis.com/token") {
      signIns.push(new URLSearchParams(options.body));
      return new Response(JSON.stringify({ access_token: `access-${signIns.length}` }));
    }
    assert.equal(url, SEND);
    sent.push({ body: JSON.parse(options.body), authorization: options.headers.authorization });
    const next = answers.shift();
    if (next instanceof Error) throw next;
    return next ? new Response(JSON.stringify({ error: next.error }), { status: next.status }) : new Response("{}");
  };
  // A fresh copy, so no test sees another's access token or count.
  ({ default: handler } = await import(`../api/fcm.js?copy=${copies++}`));
});

async function call(body, method = "POST") {
  const answer = {};
  const res = { status(code) { answer.status = code; return res; }, json(value) { answer.body = value; } };
  await handler({ method, headers: { "x-forwarded-for": "1.2.3.4" }, body }, res);
  return answer;
}

test("says whether it's set up", async () => {
  assert.deepEqual((await call(null, "GET")).body, { ok: true, configured: true });
  delete process.env.FCM_PRIVATE_KEY;
  assert.deepEqual((await call(null, "GET")).body, { ok: true, configured: false });
  assert.equal((await call(good())).status, 503);
  assert.equal((await call(null, "PUT")).status, 405);
});

test("sends exactly the sealed message", async () => {
  assert.deepEqual(await call(good()), { status: 200, body: { ok: true } });
  assert.deepEqual(sent[0], {
    authorization: "Bearer access-1",
    body: { message: { fid: "phone-id-123", data: good().data, android: { priority: "HIGH", ttl: "86400s" } } },
  });
  await call({ ...good(), priority: "normal", collapseKey: "one", ttl: 1200 });
  assert.deepEqual(sent[1].body.message.android, { priority: "NORMAL", ttl: "1200s", collapse_key: "one" });
});

test("signs in with the service account, once for many messages", async () => {
  await call(good());
  await call(good());
  assert.equal(signIns.length, 1);
  const [header, claims, signature] = signIns[0].get("assertion").split(".");
  assert.ok(crypto.verify("sha256", Buffer.from(`${header}.${claims}`), publicKey, Buffer.from(signature, "base64url")));
  const { iss, scope, aud, iat, exp } = JSON.parse(Buffer.from(claims, "base64url"));
  assert.deepEqual({ iss, scope, aud, life: exp - iat }, {
    iss: "sender@bench-test.iam.gserviceaccount.com", scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token", life: 3600,
  });
});

const refused = [
  ["no token", (b) => { delete b.token; }, 400, "BadDeviceToken"],
  ["a short token", (b) => { b.token = "abc"; }, 400, "BadDeviceToken"],
  ["a token with a space", (b) => { b.token = "phone id 123"; }, 400, "BadDeviceToken"],
  ["no data", (b) => { delete b.data; }, 400, "PayloadEmpty"],
  ["a list for data", (b) => { b.data = []; }, 400, "PayloadEmpty"],
  ["nothing sealed", (b) => { delete b.data.sealed; }, 400, "PayloadEmpty"],
  ["no key id", (b) => { delete b.data.kid; }, 400, "PayloadEmpty"],
  ["readable text", (b) => { b.data.title = "Claude needs you"; }, 400, "BadData"],
  ["an unknown type", (b) => { b.data.type = "ad"; }, 400, "BadData"],
  ["a number in the data", (b) => { b.data.thread = 1; }, 400, "BadData"],
  ["too much", (b) => { b.data.sealed = "a".repeat(4096); }, 413, "PayloadTooLarge"],
  ["an unknown priority", (b) => { b.priority = "urgent"; }, 400, "BadPriority"],
  ["a long collapse key", (b) => { b.collapseKey = "a".repeat(65); }, 400, "BadCollapseId"],
  ["too long a life", (b) => { b.ttl = 2419201; }, 400, "BadExpiration"],
  ["part of a second", (b) => { b.ttl = 1.5; }, 400, "BadExpiration"],
];
for (const [name, change, status, reason] of refused) {
  test(`refuses ${name}`, async () => {
    const body = good();
    change(body);
    assert.deepEqual(await call(body), { status, body: { reason } });
    assert.equal(sent.length, 0);
  });
}

const fcmError = (errorCode) => ({ "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", errorCode });
const badField = (field) => ({ "@type": "type.googleapis.com/google.rpc.BadRequest", fieldViolations: [{ field }] });
const passedOn = [
  ["a phone that's gone", failure(404, { status: "NOT_FOUND", details: [fcmError("UNREGISTERED")] }), 410, "Unregistered"],
  ["a bad phone id", failure(400, { status: "INVALID_ARGUMENT", details: [fcmError("INVALID_ARGUMENT"), badField("message.fid")] }), 400, "BadDeviceToken"],
  ["a mistake of ours", failure(400, { status: "INVALID_ARGUMENT", details: [badField("message.android.ttl")] }), 400, "InvalidArgument"],
  ["someone else's build", failure(403, { status: "PERMISSION_DENIED", details: [fcmError("SENDER_ID_MISMATCH")] }), 403, "SenderMismatch"],
  ["too many", failure(429, { status: "RESOURCE_EXHAUSTED", details: [fcmError("QUOTA_EXCEEDED")] }), 429, "TooManyRequests"],
  ["Google having trouble", failure(503, { status: "UNAVAILABLE" }), 502, "Unavailable"],
  ["a project that's missing", failure(404, { status: "NOT_FOUND" }), 502, "Google answered 404."],
  ["no network", new Error("fetch failed"), 502, "Couldn't reach Google."],
];
for (const [name, answer, status, reason] of passedOn) {
  test(`passes on ${name}`, async () => {
    answers = [answer];
    assert.deepEqual(await call(good()), { status, body: { reason } });
  });
}

test("signs in again when Google turns the access token down", async () => {
  answers = [failure(401, {})];
  assert.equal((await call(good())).status, 200);
  assert.deepEqual(sent.map((each) => each.authorization), ["Bearer access-1", "Bearer access-2"]);
  answers = [failure(401, {}), failure(401, {})];
  assert.deepEqual(await call(good()), { status: 502, body: { reason: "Couldn't sign in to Google." } });
});
