'use strict';

const fs = require('node:fs');
const {loadLibrary} = require('./idea-library.cjs');

const events = [];
async function run(input) {
  const {E, db, pool, related} = loadLibrary(process.argv[2]);
  const presets = new Map(db.rulePresets.map(p => [p.id, p]));
  if (!input.noCast && !input.cast.every(id => input.records.some(c => c.id === id))) {
    throw Error('选定的角色形态已变更。');
  }

  function settings(rule, scope, size) {
    const preset = presets.get(rule);
    if (!preset) throw Error('抽取规则已经变更，请重新选择预设。');
    const cfg = E.applyRules(structuredClone(db.settings), preset.settings, db.categories);
    Object.assign(cfg, {materialScope: scope, batchCount: size, varyBatch: true, selected: [],
      allowPartialBatch: true});
    if (input.noCast) cfg.useOC = false;
    else if (input.cast.length) {
      Object.assign(cfg, {useOC: true, selected: input.cast, count: input.cast.length, girlsOnly: false});
    }
    return cfg;
  }

  if (input.batches) {
    const cards = [], seen = new Set();
    let lastError;
    for (const {rule, scope, size} of input.batches) {
      const cfg = settings(rule, scope, size);
      let batch;
      try {
        batch = E.sampleBatch(pool(cfg), cfg, [], input.records);
      } catch (error) {
        if (input.batches.length === 1) throw error;
        lastError = error;
        events.push({kind: 'unavailable', rule: presets.get(rule).name, message: error.message});
        continue;
      }
      const start = cards.length;
      for (const card of batch) {
        const id = E.signature(card);
        if (seen.has(id)) continue;
        seen.add(id);
        cards.push({card, rule, scope, related: [], signature: id});
      }
      events.push({kind: 'draw', count: batch.length, unique: cards.length - start,
        rule: presets.get(rule).name, scope, locks: []});
    }
    if (cards.length < 3) throw Error(lastError?.message || '当前范围不足三组不同候选，请放宽抽取条件。');
    return {cards};
  }

  const {base, mode, locks, associate} = input;
  const cfg = settings(base.rule, base.scope, 32);
  const keepCast = mode !== 'fresh' && base.card.useOC;
  const held = {...base.card, castLocked: keepCast,
    tokens: base.card.tokens.map(t => ({...t, locked: locks.includes(t.id)}))};
  const variants = [base];
  const excluded = new Set(held.tokens.filter(t => !t.locked).map(t => t.id));
  const catalog = pool(cfg);
  cfg.seenSignatures = input.seen;
  const seen = new Set(input.seen);
  let batch = [];
  if (excluded.size || (!keepCast && !input.cast.length && cfg.useOC)) {
    // Every open slot gets another material; fixed forms still follow settings().
    const remaining = {...catalog, materials: catalog.materials.filter(m => !excluded.has(m.id))};
    try {
      batch = E.sampleBatch(remaining, cfg, Array(cfg.batchCount).fill(held), input.records);
    } catch (error) {
      if (!/^IDEA \d+：/.test(error.message)) throw error;
      events.push({kind:'unavailable', rule:presets.get(base.rule).name, message:error.message});
    }
    for (const card of batch) {
      const signature = E.signature(card);
      if (seen.has(signature)) continue;
      seen.add(signature);
      variants.push({card, signature, rule: base.rule, scope: base.scope, related: []});
    }
    events.push({kind:'draw', mode, count:batch.length, unique:variants.length-1,
      locks:held.tokens.filter(t => t.locked).map(t => t.label),
      cast:keepCast || input.cast.length ? base.card.characters.map(c => c.displayName) : []});
  }
  let suggestions = base.related;
  if (associate) {
    const found = (await related(base.card, cfg)).slice(0, 8);
    events.push({kind:'related', target:1, count:found.length});
    suggestions = [...new Map([...found, ...base.related].map(r => [r.id,r])).values()];
  }
  for (const v of variants) {
    const ids = new Set(v.card.tokens.map(t => t.id));
    v.related = suggestions.filter(r => ids.has(r.sourceId) && !ids.has(r.id));
  }
  return {variants};
}

run(JSON.parse(fs.readFileSync(0, 'utf8'))).then(result => {
  process.stdout.write(JSON.stringify({...result, events}));
}).catch(error => {
  process.stdout.write(JSON.stringify({events, error: error.message}));
});
