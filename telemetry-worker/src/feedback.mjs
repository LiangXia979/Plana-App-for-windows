// This is deliberately separate from automatic telemetry. Never log request
// bodies, credentials or errors. No query language is exposed to the desktop.
const response = (status, data) => new Response(
  data == null ? null : JSON.stringify(data),
  {status, headers: {
    'Cache-Control': 'private, no-store',
    'Content-Type': 'application/json; charset=utf-8',
    'X-Content-Type-Options': 'nosniff',
    'Cross-Origin-Resource-Policy': 'same-origin'
  }}
);

const reasons = new Set(['wrong', 'missing', 'intent', 'steps', 'other']);
const fields = new Set(['v', 'build', 'reason', 'source', 'note', 'question', 'answer']);
const sensitive = /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]|[a-z]:[\\/]|\\\\[^\\\s]+\\|\/(?:home|Users)\/|data:[^,\s]+;base64,|[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}|(?:bearer\s+|(?:api[_ -]?key|access[_ -]?token|refresh[_ -]?token|secret|password|密码|密钥|令牌)\s*[:=：]\s*)\S+|[a-z0-9+/=_-]{100,}/i;
// An older app or another client might not run the text guard. Validate
// every free-text field here as well, without logging any offending value.
const credential = [
  /(?:^|[^a-z0-9])(?:sk[-_]|xai-|pst-|gsk_|gh[pousr]_|github_pat_|hf_|nvapi-|AIza|AKIA|t(?:xx)?api[-_:]|tx[-_]|nai-(?!diffusion-))[a-z0-9_-]{8,}/i,
  /(?:^|[^a-z0-9])eyJ[\w-]{4,}\.[\w-]{4,}\.[\w-]{4,}/i,
  /(?:^|[^a-z0-9])(?:bearer|authorization\s*[:=：]\s*basic)\s+[a-z0-9._~+\/=-]{4,}/i,
  /(?:api[_ -]?key|(?:access|refresh)[_ -]?token|authorization|password|secret|token|密钥|秘钥|令牌|密码|(?:^|[^a-z0-9])key)["'\x60]?\s*[:=：]\s*["'\x60]?[a-z0-9._~+\/%=-]{3,}/i,
  /(?:api(?:[_ -]?key)?|token|密钥|秘钥|令牌|密码|(?:^|[^a-z0-9])key)(?:\s{1,8}|\s{0,8}(?:是|为|is\b|[:=：])\s{0,8})["'\x60]?[a-z0-9_-]{12,}/i,
  /(?:[?&](?:key|api[_-]?key|token|access[_-]?token|auth|signature|secret)=|https?:\/\/[^\s\/@:]+:[^\s\/@]+@)[^\s&]+/i,
  /(?:^|[^a-z0-9_-])(?:[a-f0-9]{32,}|(?=[a-z0-9]{0,127}[0-9])[a-z0-9]{24,})/i,
  /(?:^|[^a-z0-9_-])[a-z0-9_-]{16,}\s{0,6}(?:这(?:个|串)?|的)?(?:api|key|密钥|秘钥|令牌|填哪|在哪.{0,3}填|怎么填|往哪填)/i,
];
const text = (s, max) => {
  if (typeof s !== 'string' || !s.trim() || s.length > max) return false;
  const normalized = s.replace(/[\u200b-\u200f\u2060\ufeff]/g, '');
  return !sensitive.test(normalized) && !credential.some(re => re.test(normalized));
};

function valid(b) {
  return b?.v === 1 && Object.keys(b).every(k => fields.has(k)) &&
    Number.isInteger(b.build) && b.build > 0 && b.build <= 9999 &&
    (b.source === 'help' || b.source === 'chat') && reasons.has(b.reason) &&
    (!Object.hasOwn(b, 'note') || text(b.note, 600)) &&
    ((!Object.hasOwn(b, 'question') && !Object.hasOwn(b, 'answer')) ||
     (text(b.question, 2000) && text(b.answer, 4000)));
}

async function authorized(request, env) {
  if (!/^[a-f0-9]{64}$/.test(env.ADMIN_HASH ?? '')) return false;
  const header = request.headers.get('authorization') || '';
  if (!/^Bearer [A-Za-z0-9_-]{43}$/.test(header)) return false;
  const expected = Uint8Array.from(env.ADMIN_HASH.match(/../g), s => parseInt(s, 16));
  const actual = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(header.slice(7)));
  return crypto.subtle.timingSafeEqual(expected, new Uint8Array(actual));
}

export async function feedback(request, env, path) {
  const admin = path === '/v1/admin/overview' || path === '/v1/admin/detail';
  if (!admin && path !== '/v1/feedback') return response(404);
  if (request.method !== 'POST') return response(405);
  const h = request.headers;
  if (admin && !await authorized(request, env)) return response(401);
  if (h.has('cookie') || h.has('content-encoding') || (!admin && h.has('authorization')) ||
      h.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json') {
    return response(415);
  }
  const length = Number(h.get('content-length'));
  if (!Number.isInteger(length) || length <= 0 || length > (admin ? 100 : 32768)) {
    return response(413);
  }
  const { success } = await env.LIMITER.limit({key: admin ? 'owner-v1' : 'feedback-v1'});
  if (!success) return response(429);

  let b;
  try {
    const bytes = await request.arrayBuffer();
    if (bytes.byteLength !== length) return response(400);
    b = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
    if (!b || typeof b !== 'object' || Array.isArray(b)) return response(400);
  } catch {
    return response(400);
  }
  const db = env.DB;
  if (path === '/v1/admin/overview') {
    if (Object.keys(b).length) return response(400);
    const day = await db.prepare("SELECT date('now') AS today").first();
    const { results: totals } = await db.prepare(
      "SELECT day,build,kind,metric,total FROM plana_counts_v1 " +
      "WHERE day >= date('now','-29 days') ORDER BY day DESC,build DESC LIMIT 12001").all();
    const { results: items } = await db.prepare(
      "SELECT id,day,build,reason,source,note IS NOT NULL AS has_note, " +
      "question IS NOT NULL AS has_pair FROM plana_feedback_v1 " +
      "WHERE day >= date('now','-13 days') ORDER BY id DESC LIMIT 2800").all();
    return response(200, { today: day.today, totals: totals.slice(0,12000),
      truncated: totals.length > 12000, items });
  }
  if (path === '/v1/admin/detail') {
    if (Object.keys(b).length !== 1 || !Number.isSafeInteger(b.id) || b.id < 1) return response(400);
    const row = await db.prepare(
      "SELECT note,question,answer FROM plana_feedback_v1 " +
      "WHERE id=? AND day >= date('now','-13 days')").bind(b.id).first();
    return row ? response(200,row) : response(404);
  }
  if (!valid(b)) return response(400);
  // Limit storage even if a public write client is misused. No per-user key.
  const result = await db.prepare(
    "INSERT INTO plana_feedback_v1(day,build,reason,source,note,question,answer) " +
    "SELECT date('now'),?,?,?,?,?,? WHERE " +
    "(SELECT count(*) FROM plana_feedback_v1 WHERE day=date('now')) < 200")
    .bind(b.build,b.reason,b.source,b.note ?? null,b.question ?? null,b.answer ?? null).run();
  return response(result.meta.changes === 1 ? 204 : 429);
}
