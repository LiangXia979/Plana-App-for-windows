import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { createHash, timingSafeEqual } from 'node:crypto';
import worker from '../src/worker.mjs';

if (!crypto.subtle.timingSafeEqual) {
  Object.defineProperty(crypto.subtle,'timingSafeEqual',{value:timingSafeEqual});
}
const auth = 'a'.repeat(43);
const sample = {v:1, build:92, reason:'intent', source:'help'};
function fixture(t) {
  const db = new DatabaseSync(':memory:');
  t.after(()=>db.close());
  db.exec(readFileSync(new URL('../schema.sql',import.meta.url),'utf8'));
  const env = {
    DB: {prepare(sql) {
      const stmt = db.prepare(sql);
      const bound = (...args) => ({
        run:()=>({meta:stmt.run(...args)}),
        first:()=>stmt.get(...args),
        all:()=>({results:stmt.all(...args)})
      });
      return {...bound(),bind:bound};
    }},
    LIMITER:{limit:()=>({success:true})},
    ADMIN_HASH:createHash('sha256').update(auth).digest('hex')
  };
  async function call(path, data={}, key) {
    const body=JSON.stringify(data);
    const headers={'Content-Type':'application/json','Content-Length':String(Buffer.byteLength(body))};
    if(key) headers.Authorization='Bearer '+key;
    return worker.fetch(new Request('https://test.invalid/v1/'+path,{method:'POST',headers,body}),env);
  }
  return {call,db,env};
}

test('feedback is independent, only a selected text pair is stored and read separately',async t=>{
  const {call,db}=fixture(t);
  assert.equal((await call('feedback', sample)).status,204);
  const row=db.prepare('SELECT * FROM plana_feedback_v1').get();
  for(const k of ['note','question','answer']) assert.equal(row[k],null);
  assert.equal((await call('feedback',{...sample,note:'补充',question:'问句',answer:'<script>untrusted</script>'})).status,204);
  const overview=await call('admin/overview',{},auth);
  assert.equal(overview.status,200);
  assert.match(overview.headers.get('Cache-Control'),/no-store/);
  const data=await overview.json();
  assert.equal(data.items.length,2);
  assert.equal(data.items[0].has_pair,1);
  assert.doesNotMatch(JSON.stringify(data),/问句|script|补充/);
  assert.deepEqual(data.totals,[]);
  assert.equal((await (await call('admin/detail',{id:2},auth)).json()).question,'问句');
  assert.equal((await call('admin/detail',{id:2,sql:'x'},auth)).status,400);
  assert.equal((await call('admin/detail',{id:20},auth)).status,404);
});
test('both admin routes fail closed for anonymous, incorrect or missing credentials',async t=>{
  const {call,env}=fixture(t);
  for (const k of [undefined,'b'.repeat(43),'short']) {
    for(const p of ['admin/overview','admin/detail']) assert.equal((await call(p,{},k)).status,401);
  }
  assert.equal((await call('feedback',sample,auth)).status,415);
  delete env.ADMIN_HASH;
  assert.equal((await call('admin/overview',{},auth)).status,401);
});
test('reject unknown fields, credentials, attachments, oversized and incomplete pairs', async t=>{
  const {call,db}=fixture(t);
  for(const extra of [
    {question:'x'}, {answer:'y'}, {image:'abc'}, {reason:'other2'}, {source:'test'}, {userId:'x'},
    {note:'x'.repeat(601)}, {note:'a@b.com'}, {note:'D:\\users\\x'}, {note:'api_key: private'},
    {question:'q',answer:'Bearer hidden'}, {question:'q',answer:' '},{note:'data:image/png;base64,aaa'},
    {note:'\u0000'}, {note:null},
    {note:'user@\u200bexample.net'}, {question:'q',answer:'C:\u200b\\private\\photo.png'}
  ]) assert.equal((await call('feedback',{...sample,...extra})).status,400);
  assert.equal((await call('feedback',{...sample,note:'中'.repeat(12000)})).status,413);
  assert.equal(db.prepare('SELECT count(*) n FROM plana_feedback_v1').get().n,0);
});
test('pasted key in note, question or reply is never stored, normal key questions pass',async t=>{
  const cases=JSON.parse(readFileSync(new URL('../../test/fixtures/assistant_credential_samples.json',import.meta.url),'utf8'));
  const {call,db}=fixture(t);
  for(const input of cases.block) {
    for(const extra of [{note:input},{question:input,answer:'示例'},{question:'示例',answer:input}]) {
      assert.equal((await call('feedback',{...sample,...extra})).status,400);
    }
  }
  assert.equal(db.prepare('SELECT count(*) n FROM plana_feedback_v1').get().n,0);
  for(const input of cases.allow) {
    assert.equal((await call('feedback',{...sample,note:input})).status,204,input);
  }
});

test('daily bound, UTC retention and expiry of private text',async t=>{
  const {call,db,env}=fixture(t);
  for(let i=0;i<200;i++) assert.equal((await call('feedback',sample)).status,204);
  assert.equal((await call('feedback',sample)).status,429);
  db.exec("UPDATE plana_feedback_v1 SET day=date('now','-14 days') WHERE id=1");
  assert.equal((await call('admin/detail',{id:1},auth)).status,404);
  await worker.scheduled({},env);
  assert.equal(db.prepare('SELECT count(*) n FROM plana_feedback_v1').get().n,199);
});

test('the dashboard caps large summaries, excludes expired data and never preloads text',async t=>{
  const {call,db}=fixture(t);
  // Exercise both boundaries before the scheduled purge has had a chance to run.
  db.exec(`
    WITH RECURSIVE n(i) AS (VALUES(0) UNION ALL SELECT i+1 FROM n WHERE i<12000)
    INSERT INTO plana_counts_v1(day,build,kind,metric,total)
      SELECT date('now',printf('-%d days',i/500)),1+i%500,'crash','access',1 FROM n;
    INSERT INTO plana_counts_v1 VALUES(date('now','-30 days'),801,'crash','stack',1);
    WITH RECURSIVE n(i) AS (VALUES(0) UNION ALL SELECT i+1 FROM n WHERE i<2799)
    INSERT INTO plana_feedback_v1(day,build,reason,source,note,question,answer)
      SELECT date('now',printf('-%d days',i/200)),92,'steps','help',
        'private-note','private-question','private-answer' FROM n;
    INSERT INTO plana_feedback_v1(day,build,reason,source)
      VALUES(date('now','-14 days'),800,'other','chat');
  `);
  const overview = await call('admin/overview',{},auth);
  assert.equal(overview.status,200);
  const body = await overview.text();
  assert.doesNotMatch(body,/private-(note|question|answer)/);
  assert.ok(Buffer.byteLength(body) < 3 * 1024 * 1024);
  const report = JSON.parse(body);
  assert.equal(report.truncated,true);
  assert.equal(report.totals.length,12000);
  assert.equal(report.items.length,2800);
  assert.equal(report.items[0].id,2800);
  assert.ok(report.items.every(t=>t.has_pair===1 && t.has_note===1));
  assert.equal((await call('admin/detail',{id:2800},auth)).status,200);
  assert.equal((await call('admin/detail',{id:2801},auth)).status,404);
  db.exec('DELETE FROM plana_counts_v1 WHERE build<500');
  const smaller = await (await call('admin/overview',{},auth)).json();
  assert.equal(smaller.truncated,false);
  assert.equal(smaller.totals.length,24);
  assert.ok(smaller.totals.every(t=>t.build===500));
});

test('feedback failures are not echoed and submission limits are separate from owner reads',async t=>{
  const {call,db,env}=fixture(t);
  env.LIMITER.limit=({key})=>({success:key==='owner-v1'});
  assert.equal((await call('feedback',{...sample,note:'private note'})).status,429);
  assert.equal((await call('admin/overview',{},auth)).status,200);
  assert.equal(db.prepare('SELECT count(*) n FROM plana_feedback_v1').get().n,0);
  env.LIMITER.limit=()=>({success:true});
  env.DB.prepare=()=>{ throw new Error('synthetic diagnostic failure'); };
  for (const result of [
    await call('feedback',{...sample,note:'private note'}),
    await call('admin/overview',{},auth),
    await call('admin/detail',{id:1},auth)
  ]) {
    assert.equal(result.status,503);
    assert.equal(await result.text(),'');
    assert.match(result.headers.get('Cache-Control'),/no-store/);
  }
});
