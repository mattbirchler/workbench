import { beforeEach, test } from "node:test";
import assert from "node:assert/strict";

const PROVIDER = "projects/123/locations/global/workloadIdentityPools/vercel/providers/vercel";
const EXCHANGE = "https://sts.googleapis.com/v1/token";
const ACCOUNT = "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/sender@bench-test.iam.gserviceaccount.com:generateAccessToken";
const SEND = "https://fcm.googleapis.com/v1/projects/bench-test/messages:send";

let handler;
let sent;
let signIns;
let exchanges;
let turnsDown;
let answers;
let copies = 0;

const good = () => ({ token: "phone-id-123", data: { type: "alert", sealed: "c2VhbGVk", kid: "abcd" } });
const failure = (status, error) => ({ status, error });

beforeEach(async () => {
  process.env.FCM_PROJECT_ID = "bench-test";
  process.env.FCM_CLIENT_EMAIL = "sender@bench-test.iam.gserviceaccount.com";
  process.env.FCM_IDENTITY_PROVIDER = PROVIDER;
  sent = [];
  signIns = [];
  exchanges = [];
  turnsDown = null;
  answers = [];
  globalThis.fetch = async (url, options) => {
    if (url === turnsDown) return new Response("{}", { status: 403 });
    if (url === EXCHANGE) {
      exchanges.push(Object.fromEntries(new URLSearchParams(options.body)));
      return new Response(JSON.stringify({ access_token: "exchanged" }));
    }
    if (url === ACCOUNT) {
      signIns.push({ authorization: options.headers.authorization, body: JSON.parse(options.body) });
      return new Response(JSON.stringify({ accessToken: `access-${signIns.length}` }));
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

async function call(body, method = "POST", identity = "vercel-token") {
  const answer = {};
  const res = { status(code) { answer.status = code; return res; }, json(value) { answer.body = value; } };
  await handler({ method, headers: { "x-forwarded-for": "1.2.3.4", "x-vercel-oidc-token": identity }, body }, res);
  return answer;
}

test("says whether it's set up", async () => {
  assert.deepEqual((await call(null, "GET")).body, { ok: true, configured: true });
  delete process.env.FCM_IDENTITY_PROVIDER;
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

test("signs in as the deployment, once for many messages", async () => {
  await call(good());
  await call(good());
  assert.deepEqual(exchanges, [{
    grant_type: "urn:ietf:params:oauth:grant-type:token-exchange", audience: `//iam.googleapis.com/${PROVIDER}`,
    scope: "https://www.googleapis.com/auth/cloud-platform", requested_token_type: "urn:ietf:params:oauth:token-type:access_token",
    subject_token_type: "urn:ietf:params:oauth:token-type:jwt", subject_token: "vercel-token",
  }]);
  assert.deepEqual(signIns, [{
    authorization: "Bearer exchanged", body: { scope: ["https://www.googleapis.com/auth/firebase.messaging"], lifetime: "3600s" },
  }]);
});

test("sends nothing when it can't sign in", async () => {
  const failed = { status: 502, body: { reason: "Couldn't sign in to Google." } };
  assert.deepEqual(await call(good(), "POST", null), failed);
  for (const step of [EXCHANGE, ACCOUNT]) {
    turnsDown = step;
    assert.deepEqual(await call(good()), failed);
  }
  assert.equal(sent.length, 0);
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
