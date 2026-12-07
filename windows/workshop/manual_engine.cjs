'use strict';
const fs = require('node:fs');
const {randomUUID} = require('node:crypto');
const {loadLibrary} = require('./idea-library.cjs');

async function manual(root, action, input, oc) {
  const {E, db, pool, related} = loadLibrary(root);
  const categories = Object.fromEntries(db.categories.map(c => [c.id, {
    enabled:c.defaultEnabled !== false && !['clothing','events','format'].includes(c.id),
    weight:1, count:1, required:false, ...db.settings.categories?.[c.id],
    ...(c.randomizable === false && {enabled:false,required:false})
  }]));
  let cfg = {count:1, useOC:true, selected:[], girlsOnly:true, materialScope:'common',
    mode:'mixed', distinctCategories:true, themeCount:4, visualCount:1, batchCount:6,
    materialLanguage:'zh', sceneMemeMode:'rare', families:{}, note:'', ...db.settings, categories};
  if (!db.presets.some(p => p.id === cfg.presetId)) cfg.presetId = db.presets[0]?.id;
  let cards = db.lastResults || [];
  const stamp = ({customBrief, ...idea}) => ({...idea, id:'idea-'+randomUUID(), createdAt:new Date().toISOString()});
  const view = () => {
    const {materialReviews, ...settings} = cfg;
    const stats = {};
    if (['state','settings','rule','recall'].includes(action)) {
      const eligiblePool = pool(cfg);
      stats.eligible = E.eligibleCount(eligiblePool,cfg);
      const idx=E.index(eligiblePool);
      stats.limits = Object.fromEntries(db.categories.filter(c=>cfg.categories[c.id]?.materialIds).map(c=>
        [c.id,cfg.categories[c.id].materialIds.map(id=>idx.byId.get(id)?.label||id)]));
    }
    return {settings, cards, revision:db.revision,...stats};
  };
  if (action === 'state') return {view:view()};
  if (input.revision !== db.revision) throw Error('Idea 库已更新，请重新读取后再操作。');
  const index = cards.findIndex(c => c.id === input.id);
  const card = cards[index];
  const snapshot = () => {
    if (!card) throw Error('这张卡已更新，请重新读取。');
    return card;
  };
  let message = '';
  const fromTemplate = idea => E.exportText(idea, db.presets.find(p=>p.id === cfg.presetId), idea.note||'',
    {materialLanguage:cfg.materialLanguage,catalog:db});
  const output = idea => idea.customBrief ?? fromTemplate(idea);
  const roster = oc?.records || [];
  const drawInfo = () => ({note:cfg.note,ocFingerprint:cfg.useOC ? oc.fingerprint : ''});
  switch (action) {
    case 'settings':
      cfg = {...cfg,...input.settings,materialReviews:db.settings.materialReviews||{}};
      break;
    case 'rule': {
      const p = db.rulePresets.find(p => p.id === input.rule);
      if (!p) throw Error('找不到抽取规则。');
      cfg = {...E.applyRules(cfg,p.settings,db.categories),rulePresetId:p.id};
      break;
    }
    case 'deal':
      cards = E.sampleBatch(pool(cfg),cfg,cards,roster).map(c=>stamp({...c,...drawInfo()}));
      break;
    case 'reroll': {
      snapshot();
      const avoidGroups = [...new Set([...(card.avoidGroups||[]),...(input.avoid ? [input.avoid] : [])])];
      const options = {...cfg,count:card.count,avoidGroups};
      const usage = cfg.varyBatch ? E.materialUsage(cards.filter(c=>c!==card).flatMap(c=>c.tokens)) : null;
      cards[index] = stamp(E.carryRelated({...card,...drawInfo(), note:card.note, avoidGroups,
        tokens:E.sample(pool(cfg),options,card.tokens,Math.random,usage),useOC:cfg.useOC,
        characters:E.ideaCast(roster, options, card),castLocked:cfg.useOC && !!card.castLocked},card));
      break;
    }
    case 'restore-group':
      snapshot().avoidGroups = card.avoidGroups.filter(g=>g!==input.group);
      break;
    case 'lock': {
      const token = snapshot().tokens.find(t=>t.id===input.token);
      token.locked = !token.locked;
      break;
    }
    case 'cast-lock':
      snapshot().castLocked = !card.castLocked;
      break;
    case 'unlock':
      for (const c of cards) {
        c.castLocked = false;
        for (const t of c.tokens) t.locked = false;
        for (const s of c.supplements||[]) s.locked = false;
      }
      break;
    case 'related': {
      const found = await related(snapshot(),cfg);
      const previous = E.relatedSupplements(card);
      return {data:[...found,...previous.filter(t=>!found.some(f=>f.id===t.id))].map(
        ({id,label,tag,categoryName})=>({id,label,tag,categoryName:categoryName||''}))};
    }
    case 'supplements':
      cards[index] = stamp({...snapshot(), related:[], supplements:input.items.map(t=>({...t,locked:true}))});
      break;
    case 'find': {
      const q = E.norm(input.q||'');
      const rows = pool(cfg).materials.filter(m=>E.norm([m.label,...(m.aliases||[])].join(' ')).includes(q));
      return {data:{total:rows.length,rows:rows.slice(input.offset,input.offset+40).map(({id,label,categoryIds})=>({id,label,categoryIds}))}};
    }
    case 'pin':
    case 'spread': {
      const cat = pool(cfg);
      if (action==='spread' || input.target==='all') {
        const incoming = action==='spread' ? snapshot().tokens.filter(t=>t.locked) : [input.material];
        if (!incoming.length) throw Error('请先锁定素材。');
        const changed = E.spreadPins(cat,cards,incoming,action==='spread'?card.id:null,cfg.categories);
        const skipped = changed.reports.flatMap(r=>r.skipped.map(t=>'第 '+(r.index+1)+' 张 · '+t.label+'：'+t.reason));
        message='已更新 '+changed.reports.filter(r=>r.applied).length+' 张'+(skipped.length?'；'+skipped.join('；'):'');
        cards = changed.ideas.map((c,i)=>c===cards[i]?c:stamp(c));
      } else {
        const fresh = input.target==='new';
        if (fresh && cards.length>=50) throw Error('每批最多 50 张。');
        const base = fresh ? {count:cfg.count,useOC:cfg.useOC,tokens:[],characters:E.ideaCast(roster,cfg),...drawInfo()} : snapshot();
        const next=stamp(E.pinMaterial(cat,cfg,base,input.material.id,input.material.categoryId,input.replace||''));
        if (fresh) {cards.push(next);cfg.batchCount=Math.max(cfg.batchCount,cards.length);}
        else cards[index]=next;
      }
      break;
    }
    case 'template-text': return {data:fromTemplate(snapshot())};
    case 'preview':
      return {data:input.id ? output(snapshot()) : cards.map((c,i)=>'【Idea '+(i+1)+'】\n'+output(c)).join('\n\n')};
    default: throw Error('未知手动抽取操作。');
  }
  return {workspace:{settings:cfg,results:cards},view:{...view(),message}};
}
if (require.main === module) {
  const {action,body,oc}=JSON.parse(fs.readFileSync(0,'utf8'));
  manual(process.argv[2],action,body,oc).then(result=>process.stdout.write(JSON.stringify(result)))
    .catch(err=>{process.stderr.write(err.message);process.exitCode=1;});
}

