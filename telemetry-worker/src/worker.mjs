import { feedback } from './feedback.mjs';

// Keep this contract in sync with lib/core/platform/telemetry.dart.
// No request identifiers, network details, user strings or per-event rows.
const allowed = new Map([
  ['crash', new Set(['access', 'stack', 'memory', 'other', 'flutter', 'unhandled'])],
  ['performance', new Set(['start_lt1s', 'start_lt3s', 'start_lt8s', 'start_slow',
    'frame_ok', 'frame_slow', 'frame_stall'])],
  ['help', new Set([
    'local_hit', 'local_partial', 'local_clarify', 'local_miss', 'local_failed',
    'assist_hit', 'assist_partial', 'assist_clarify', 'assist_miss', 'assist_failed',
    'err_limit', 'err_timeout', 'err_network', 'err_other',
    't_lt1s', 't_lt5s', 't_lt15s', 't_slow'
  ])]
]);

const reply = status => new Response(null, {
  status, headers: { 'Cache-Control': 'no-store' }
});

function valid(body) {
  if (body?.v !== 1 || Object.keys(body).length !== 4 ||
      !Number.isInteger(body.build) || body.build < 1 || body.build > 9999 ||
      !allowed.has(body.kind) || !body.counts || typeof body.counts !== 'object' ||
      Array.isArray(body.counts)) return false;
  const pairs = Object.entries(body.counts);
  if (!pairs.length || !pairs.every(([metric, n]) =>
      allowed.get(body.kind).has(metric) && Number.isSafeInteger(n) && n > 0 &&
      n <= (metric.startsWith('frame_') ? 1000000 : 1000))) return false;
  if (body.kind === 'help') {
    const sum = prefix => pairs.reduce((n, [k, v]) => k.startsWith(prefix) ? n + v : n, 0);
    const questions = sum('local_') + sum('assist_');
    if (questions > 1000 || sum('t_') !== questions || sum('err_') > questions) return false;
  }
  return true;
}

async function ingest(request, env) {
  const url = new URL(request.url);
  if (url.protocol !== 'https:' || url.search) return reply(404);
  // Liveness only. Even frequent public probes must not touch D1 or consume
  // the submission rate limits. No version, account or database details.
  if (url.pathname === '/' || url.pathname === '/health') {
    if (!['GET', 'HEAD'].includes(request.method)) return reply(405);
    const body = JSON.stringify({service:'plana-windows', status:'ok'});
    return new Response(request.method === 'HEAD' ? null : body, {
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'Cache-Control': 'no-store',
        'X-Content-Type-Options': 'nosniff'
      }
    });
  }
  if (url.pathname !== '/v1/telemetry') return feedback(request, env, url.pathname);
  if (request.method !== 'POST') return reply(405);
  const h = request.headers;
  if (h.has('authorization') || h.has('cookie') || h.has('content-encoding') ||
      h.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json') {
    return reply(415);
  }
  // Require a bounded, uncompressed body. The client sets the byte length.
  const length = Number(h.get('content-length'));
  if (!Number.isInteger(length) || length <= 0 || length > 1024) return reply(413);
  const { success } = await env.LIMITER.limit({ key: 'telemetry-v1' });
  if (!success) return reply(429);
  let body;
  try {
    const bytes = await request.arrayBuffer();
    if (bytes.byteLength !== length) return reply(400);
    body = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
  } catch {
    return reply(400);
  }
  if (!valid(body)) return reply(400);

  const { build, kind, counts } = body;
  const values = Object.entries(counts);
  // One atomic UPSERT. Only the number of placeholders changes.
  const sql = 'INSERT INTO plana_counts_v1 (day,build,kind,metric,total) VALUES ' +
    values.map(() => "(date('now'),?,?,?,?)").join(',') +
    ' ON CONFLICT(day,build,kind,metric) DO UPDATE SET total=total+excluded.total';
  await env.DB.prepare(sql).bind(...values.flatMap(([k, n]) => [build, kind, k, n])).run();
  return reply(204);
}

export default {
  async fetch(request, env) {
    try {
      return await ingest(request, env);
    } catch {
      return reply(503);
    }
  },
  async scheduled(_event, env) {
    await env.DB.prepare("DELETE FROM plana_feedback_v1 WHERE day < date('now','-13 days')").run();
    await env.DB.prepare("DELETE FROM plana_counts_v1 WHERE day < date('now','-29 days')").run();
  }
};
