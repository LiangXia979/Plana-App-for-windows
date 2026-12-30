import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import worker from '../src/worker.mjs';

const url = 'https://test.invalid/v1/telemetry';
const example = { v: 1, build: 92, kind: 'help', counts: { local_hit: 2, assist_failed: 1, t_lt5s: 3, err_timeout: 1 } };
function fixture(t) {
  const db = new DatabaseSync(':memory:');
  t.after(() => db.close());
  db.exec(readFileSync(new URL('../schema.sql', import.meta.url), 'utf8'));
  const env = {
    DB: { prepare(sql) {
      const stmt = db.prepare(sql);
      return { bind: (...args) => ({run: () => stmt.run(...args)}), run: () => stmt.run() };
    } },
    LIMITER: { limit({key}) { return { success: key === 'telemetry-v1' }; } }
  };
  async function send(payload, headers = {}, target = url) {
    const body = typeof payload === 'string' ? payload : JSON.stringify(payload);
    const request = new Request(target, {method: 'POST', headers: {
      'Content-Type':'application/json', 'Content-Length': String(Buffer.byteLength(body)), ...headers
    }, body});
    const response = await worker.fetch(request, env);
    assert.equal(await response.text(), '');
    return response.status;
  }
  return { db, env, send };
}

test('only daily integer totals, atomic merge and 30 UTC days', async t => {
  const { db, env, send } = fixture(t);
  assert.equal(await send(example), 204);
  assert.equal(await send(example), 204);
  assert.equal(await send({ ...example, kind:'performance', counts:{frame_stall:1,frame_ok:200000} }),204);
  assert.equal(await send({ ...example, kind:'crash', counts:{access:1} }),204);
  assert.equal(db.prepare('SELECT count(*) n FROM plana_counts_v1').get().n, 7);
  assert.equal(db.prepare("SELECT total FROM plana_counts_v1 WHERE metric='local_hit'").get().total, 4);
  db.exec("INSERT INTO plana_counts_v1 VALUES(date('now','-30 days'),1,'crash','stack',1),(date('now','-29 days'),1,'crash','stack',1)");
  await worker.scheduled({}, env);
  assert.equal(db.prepare('SELECT count(*) n FROM plana_counts_v1').get().n, 8);
});

test('strict schema rejects user fields, credentials, cross-category metrics and invalid totals', async t => {
  const { db, send } = fixture(t);
  for (const extra of [
    { prompt:'hello' }, { model:'custom' }, { id:9 }, { page:2 }, { build:'private' }, { build:1.2 },
    { v:2 }, { kind:'__proto__' }, { counts:[] }, { counts:{} }, { counts:null }, { counts:{flutter:1} },
    { counts:{local_hit:1} }, {counts:{t_lt5s:1,local_partial:1,err_limit:2}},
    { counts:{...example.counts,question:'what'}}, ...[0,-1,1.5,1001,'3',true,{}].map(n=>({kind:'crash',counts:{stack:n}}))
  ]) assert.equal(await send({...example,...extra}), 400);
  assert.equal(await send('invalid'), 400);
  assert.equal(await send('x'.repeat(1025)), 413);
  for (const h of [{cookie:'test'}, {authorization:'test'}, {'content-type':'text/html'}, {'content-encoding':'gzip'}])
    assert.equal(await send(example,h),415);
  assert.equal(await send(example, {}, url + '?a=1'),404);
  assert.equal(await send(example, {}, url.replace('https:', 'http:')),404);
  assert.equal(db.prepare('SELECT count(*) n FROM plana_counts_v1').get().n, 0);
});

test('public health is constant and needs neither database nor credentials', async () => {
  for (const path of ['/', '/health']) {
    const probe = (method, suffix='') =>
      worker.fetch(new Request(new URL(path+suffix,url),{method}),{});
    const response = await probe('GET');
    assert.equal(response.status,200);
    assert.equal(response.headers.get('Cache-Control'),'no-store');
    assert.deepEqual(await response.json(),{service:'plana-windows',status:'ok'});
    const head = await probe('HEAD');
    assert.equal(head.status,200);
    assert.equal(await head.text(),'');
    assert.equal((await probe('POST')).status,405);
    assert.equal((await probe('GET','?detail=1')).status,404);
    assert.equal((await probe('GET','unknown')).status,404);
  }
});

test('no public reads, rejects bursts and never echoes errors', async t => {
  const { env, send } = fixture(t);
  assert.equal((await worker.fetch(new Request(url), env)).status,405);
  env.LIMITER.limit = () => ({success:false});
  assert.equal(await send(example),429);
  env.LIMITER.limit = () => ({success:true});
  env.DB.prepare = () => { throw new Error('private'); };
  assert.equal(await send(example),503);
});

test('report excludes clarifications and counts fallback errors separately', async t => {
  const { db, send } = fixture(t);
  assert.equal(await send({ ...example, counts: { local_clarify:2, t_lt1s:2 } }),204);
  const report = () => db.prepare('SELECT * FROM plana_help_daily_v1').get();
  assert.equal(report().hit_percent, null);
  assert.equal(await send({ ...example, counts:{
    local_hit:2, assist_hit:1, assist_partial:2, assist_miss:1, local_failed:1,
    err_network:1, err_limit:1, t_lt5s:7
  }}),204);
  const row = report();
  assert.equal(row.queries,7);
  assert.equal(row.hit_percent,42.9);
  assert.equal(row.network_errors,1);
  assert.equal(row.limited,1);
  assert.equal(row.clarifications,2);
  db.exec(readFileSync(new URL('../queries.sql', import.meta.url), 'utf8'));
});
