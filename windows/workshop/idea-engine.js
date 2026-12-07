/* Pure offline sampling / export functions. Shared by the browser and Node tests. */
(function (root) {
  'use strict';
  const norm = s => String(s).normalize('NFKC').replace(/[\s_]+/g, '').toLocaleLowerCase();
  const choose = (items, random) => items[Math.min(items.length - 1, Math.floor(random() * items.length))];
  const weighted = (items, random) => {
    const total = items.reduce((n, x) => n + x.weight, 0);
    if (!(total > 0)) throw Error('没有可抽取的分类：请开启分类并设置大于 0 的权重。');
    let value = random() * total;
    for (const item of items) { value -= item.weight; if (value < 0) return item; }
    return items[items.length - 1];
  };
  const integer = (value, min, max, label) => {
    const n = Number(value);
    if (!Number.isInteger(n) || n < min || n > max) throw Error(`${label}应为 ${min}–${max} 的整数。`);
    return n;
  };
  const indexes = new WeakMap();
  const reviewIndexes = new WeakMap();
  const emptyApprovals = {};
  const LEGACY_VISUAL_FAMILY = '构图与表现';
  function familyMatches(category, name) {
    const actual=category.family||'其他';
    return actual===name || (name===LEGACY_VISUAL_FAMILY && category.group==='visual' && ['构图','表现'].includes(actual));
  }
  const familyRequired = (category, options) => !!(options.families?.[category.family||'其他']?.required ||
    (options.families?.[LEGACY_VISUAL_FAMILY]?.required && familyMatches(category,LEGACY_VISUAL_FAMILY)));
  function categoryWeight(category, options) {
    const setting=options.categories[category.id];
    const preferred=setting.preferred || options.families?.[category.family||'其他']?.preferred;
    return Number(setting.weight) * (preferred && options.mode!=='category' ? 3 : 1);
  }
  function reviewSignature(m) {
    return JSON.stringify([m.label,[...m.categoryIds].sort(),m.minPeople||1,[...(m.aliases||[])].sort()]);
  }
  function fitsPeople(m, count) {
    if((m.minPeople||1)>count)return false;
    if(!m.categoryIds.includes('quantities'))return true;
    const names=[m.label,...(m.aliases||[])];
    if(names.includes('solo')&&count!==1)return false;
    for(const name of names){
      const exact=name.match(/^([1-6])(\+)?(?:girls?|boys?|others?)$/);
      if(exact&&(exact[2]?count<Number(exact[1]):count!==Number(exact[1])))return false;
    }
    return true;
  }
  function reviewStatus(m, manifest, approvals=emptyApprovals) {
    const entry=approvals[m.id]||manifest.items[m.id];
    return entry&&entry[0]===reviewSignature(m)&&['reviewed','common','archived'].includes(entry[1])?entry[1]:'pending';
  }
  function reviewedCatalog(catalog, manifest, scope='common', approvals=emptyApprovals) {
    let cached=reviewIndexes.get(catalog.materials);
    if(!cached||cached.manifest!==manifest||cached.approvals!==approvals){
      const common=[],reviewed=[],pending=[],archived=[];
      for(const m of catalog.materials){
        const status=reviewStatus(m,manifest,approvals);
        if(status==='pending') pending.push(m);
        else if(status==='archived') archived.push(m);
        else {
          reviewed.push(m);
          if(status==='common') common.push(m);
        }
      }
      cached={manifest,approvals,common,reviewed,pending,archived};reviewIndexes.set(catalog.materials,cached);
    }
    return {...catalog,materials:cached[scope]||cached.common};
  }
  const hasChinese = s => /[\u3400-\u9fff]/u.test(s);
  const isEnglish = s => /[a-zA-Z]/.test(s) && !/[\u3400-\u9fff\u3040-\u30ff\uac00-\ud7af]/u.test(s);
  function materialNames(material) {
    const label=String(material.label||'').trim(), aliases=material.aliases||[];
    const suffix=label.match(/^(.*?)\s*[（(]([^\u3400-\u9fff\u3040-\u30ff\uac00-\ud7af]+)[)）]$/u);
    const bilingual=suffix&&hasChinese(suffix[1])&&isEnglish(suffix[2]);
    const en=isEnglish(label)?label:aliases.find(isEnglish)||(bilingual?suffix[2].trim():'');
    let zh=hasChinese(label)?label:aliases.find(hasChinese)||'';
    // Only strip a matching English tag; keep meaningful Chinese qualifiers.
    if(bilingual&&norm(suffix[2])===norm(en))zh=suffix[1].trim();
    return {zh,en};
  }
  function nameSnapshot(material) {
    const names=materialNames(material);
    return names.en?{names}:{};
  }
  function materialText(token, language='zh', catalog=null) {
    const original=materialNames(token), current=catalog?materialNames(index(catalog).byId.get(token.id)||token):original;
    const names=token.names||{zh:original.zh||current.zh,en:original.en||current.en};
    const zh=names.zh||'',en=names.en||'',fallback=token.label||'';
    if(language==='en')return en||zh||fallback;
    if(language==='zh-en'&&zh&&en&&norm(zh)!==norm(en))return `${zh}（${en}）`;
    return zh||en||fallback;
  }
  function index(catalog) {
    let idx = indexes.get(catalog.materials);
    if (idx) return idx;
    idx = {byId:new Map(), byCategory:new Map(), eligible:new Map(), search:new Map()};
    for (const m of catalog.materials) {
      idx.byId.set(m.id,m);
      idx.search.set(m.id,norm(m.label+' '+(m.aliases||[]).join(' ')));
      for (const cid of m.categoryIds) {
        if (!idx.byCategory.has(cid)) idx.byCategory.set(cid,[]);
        idx.byCategory.get(cid).push(m);
      }
    }
    indexes.set(catalog.materials,idx); return idx;
  }
  const drawGroupNames = {bubble:'漫画气泡', sceneMeme:'整场景梗'};
  const lookupTag = s => s.trim().toLowerCase().replace(/\s+/g,'_');
  function relationTags(material, bindings) {
    if(bindings && Object.hasOwn(bindings,material.id))return bindings[material.id]?[bindings[material.id]]:[];
    return [...new Set([materialNames(material).en,...(material.aliases||[])]
      .filter(isEnglish).map(lookupTag))];
  }
  function relatedSupplements(idea) {
    // Old cards store choices under their source token. New choices belong to the whole card.
    const rows=idea.supplements??idea.related??[];
    return [...new Map(rows.map(row=>[row.id,row])).values()];
  }
  function carryRelated(idea, previous=idea) {
    if(previous?.supplements){
      return {...idea,supplements:previous.supplements.filter(row=>row.locked!==false)};
    }
    if(!previous?.related?.length)return idea;
    const tokens=new Set(idea.tokens.map(t=>t.id));
    return {...idea,related:relatedSupplements(previous).filter(row=>tokens.has(row.sourceId))};
  }
  function relatedMaterials(catalog, options, idea, matches, explore=false, lookupCategories=null, bindings=null, sourceTag='', limit=6) {
    const idx=index(catalog);
    if(!idx.byTag||idx.bindingMap!==bindings){
      idx.byTag=new Map();
      idx.bindingMap=bindings;
      for(const m of catalog.materials)for(const tag of relationTags(m,bindings)){
        if(!idx.byTag.has(tag)||m.aliases?.[0]===tag)idx.byTag.set(tag,m);
      }
    }
    const seen=new Set(idea.tokens.map(t=>t.id)),categories=new Map(catalog.categories.map(c=>[c.id,c]));
    const choices=[];
    const ranked=matches.filter(m=>explore||m.kind!==0).sort((a,b)=>(b.kind??1)-(a.kind??1));
    for(const match of ranked){
      const m=idx.byTag.get(lookupTag(match.tag));
      if(!m||match.tag===sourceTag||seen.has(m.id)||!fitsPeople(m,idea.count))continue;
      if(idea.avoidGroups?.includes(m.drawGroup)||(m.drawGroup==='sceneMeme'&&options.sceneMemeMode==='off'))continue;
      const c=m.categoryIds.map(id=>categories.get(id)).find(c=>{
        const cfg=options.categories?.[c?.id];
        if(!cfg?.enabled||c.randomizable===false||!allowedMaterial(cfg,m.id))return false;
        if(lookupCategories&&!lookupCategories.includes(c.id))return false;
        if(idea.useOC!==false&&['quantities','appearance','identity'].includes(c.id))return false;
        return options.mode==='category'?cfg.count>0:options[c.group+'Count']>0&&(cfg.weight>0||cfg.required||familyRequired(c,options));
      });
      if(!c)continue;
      choices.push({id:m.id,label:m.label,tag:match.tag,count:match.count,kind:match.kind??1,categoryId:c.id,categoryName:c.name});
      seen.add(m.id);
    }
    const result=[];
    for(const kind of [2,1,0]){
      const seenCategories=new Set(),rest=[];
      for(const row of choices.filter(r=>r.kind===kind)){
        (seenCategories.has(row.categoryId)?rest:result).push(row);
        seenCategories.add(row.categoryId);
      }
      result.push(...rest);
    }
    return result.slice(0,limit);
  }
  async function cardRelatedMaterials(catalog, options, idea, lookup, sourceCatalog=catalog) {
    const sources=index(sourceCatalog).byId, candidates=index(catalog).byId;
    const groups=await Promise.all(idea.tokens.map(async token=>{
      const m=sources.get(token.id);
      if(!m)return [];
      const relations=await lookup(m);
      return relations.flatMap(({source,matches,categories,bindings})=>
        relatedMaterials(catalog,options,idea,matches,true,categories,bindings,source,Infinity)
      );
    }));
    const rows=new Map();
    const rounds=Math.max(0,...groups.map(g=>g.length));
    for(let i=0;i<rounds;i++)for(const [sourceIndex,group] of groups.entries()){
      const row=group[i];
      if(!row||rows.has(row.id))continue;
      const names=materialNames(candidates.get(row.id));
      rows.set(row.id,{id:row.id,sourceId:idea.tokens[sourceIndex].id,label:names.zh||row.label,tag:names.en||row.tag,categoryName:row.categoryName});
    }
    return [...rows.values()];
  }
  function markRequirements(tokens, categories, leafIds, familyNames) {
    for (const token of tokens) delete token.requiredBy;
    const mark = (token, name) => { if (token) (token.requiredBy ||= []).push(name); };
    for (const id of leafIds) {
      const token = tokens.find(t => t.categoryId === id);
      if (token) mark(token, token.categoryName);
    }
    for (const name of familyNames) {
      const matches = tokens.filter(t => familyMatches(categories.find(c => c.id === t.categoryId) || {}, name));
      mark(matches.find(t => t.requiredBy) || matches[0], name);
    }
    return tokens;
  }
  const allowedMaterial=(rule,id)=>!rule?.materialIds||rule.materialIds.includes(id);
  function sample(catalog, options, locked = [], random = Math.random, usage = null) {
    const count = integer(options.count, 1, 6, '人数');
    const taken = new Set(), result = [];
    const categories = catalog.categories, idx=index(catalog);
    const config = id => options.categories?.[id] || {enabled:false, weight:1, count:1};
    const held = c => result.filter(t=>t.categoryId===c.id).length;
    const groupHeld = group => result.filter(t=>t.group===group).length;
    for (const token of locked) {
      if (!token.locked) continue;
      const material = idx.byId.get(token.id);
      if (!material) throw Error(`锁定素材「${token.label}」已被删除或不在当前素材范围中，请解除锁定或切换素材范围。`);
      if ((material.minPeople || 1) > count) throw Error(`锁定素材「${material.label}」至少需要 ${material.minPeople} 人。`);
      if (!fitsPeople(material,count)) throw Error(`锁定素材「${material.label}」与当前人数不一致，请解锁或调整人数。`);
      if (taken.has(norm(material.label))) throw Error('锁定内容有重复素材。');
      const category = categories.find(c => c.id === token.categoryId);
      if (!category || !material.categoryIds.includes(category.id)) throw Error('锁定素材的分类已变化，请解除锁定后重抽。');
      if (category.randomizable === false) throw Error(`「${category.name}」仅供查阅，请先解除该素材的锁定。`);
      if(!allowedMaterial(config(category.id),material.id))throw Error('锁定的「'+material.label+'」不在本次风格候选中，请解锁该素材或解除风格限定。');
      const next={...token, label:material.label, group:category.group, categoryName:category.name};
      delete next.names;
      delete next.drawGroup;
      if (material.drawGroup) next.drawGroup = material.drawGroup;
      result.push({...next,...nameSnapshot(material)});
      taken.add(norm(material.label));
    }
    const slotsByCategory = new Map();
    const remaining = c => {
      if (c.randomizable === false) return [];
      if (slotsByCategory.has(c.id)) return slotsByCategory.get(c.id);
      const ids=config(c.id).materialIds;
      const key=JSON.stringify([c.id,count,ids]);
      if (!idx.eligible.has(key)) {
        const groups = new Map();
        const candidates=ids?ids.map(id=>idx.byId.get(id)).filter(m=>m?.categoryIds.includes(c.id)):idx.byCategory.get(c.id)||[];
        for (const m of candidates) {
          if (!fitsPeople(m,count)) continue;
          const group = m.drawGroup || '';
          if (!groups.has(group)) groups.set(group, {members:[], labels:new Set()});
          const bucket=groups.get(group);
          bucket.members.push(m);
          bucket.labels.add(norm(m.label));
        }
        idx.eligible.set(key, groups);
      }
      const slots = [];
      for (const [group, {members,labels}] of idx.eligible.get(key)) {
        if (options.avoidGroups?.includes(group) || (group === 'sceneMeme' && options.sceneMemeMode === 'off')) continue;
        const intersects = [...taken].some(label=>labels.has(label));
        const pool = intersects ? members.filter(m => !taken.has(norm(m.label))) : members;
        if (!pool.length) continue;
        let weight = pool.length;
        if (group === 'bubble') weight = 1;
        if (group === 'sceneMeme' && options.sceneMemeMode !== 'normal') weight = 0.5;
        slots.push({pool, weight});
      }
      slotsByCategory.set(c.id,slots);
      return slots;
    };
    const free = c => remaining(c).length > 0;
    const take = c => {
      const slots = remaining(c);
      if (!slots.length) throw Error(`「${c.name}」没有足够的不重复素材，请检查人数、整场景梗频率或本卡暂避。`);
      const slot = slots.length === 1 ? slots[0] : weighted(slots,random);
      let candidates=slot.pool;
      if(usage?.size){
        let min=Infinity;
        const leastUsed=[];
        for(const item of candidates){
          const times=usage.get(item.id)||0;
          if(times<min){min=times;leastUsed.length=0;}
          if(times===min)leastUsed.push(item);
        }
        candidates=leastUsed;
      }
      const m = choose(candidates,random);
      taken.add(norm(m.label));
      slotsByCategory.clear();
      result.push({id:m.id, label:m.label, ...nameSnapshot(m), ...(m.drawGroup && {drawGroup:m.drawGroup}), categoryId:c.id, categoryName:c.name, group:c.group, locked:false});
    };
    const targets={theme:integer(options.themeCount??0,0,30,'主题总数'),visual:integer(options.visualCount??0,0,30,'表现总数')};
    const categoryTarget=c=>config(c.id).enabled?integer(config(c.id).count??1,0,20,'分类抽取数量'):held(c);
    const room=c=>options.mode==='category'?held(c)<categoryTarget(c):groupHeld(c.group)<targets[c.group]&&(!options.distinctCategories||held(c)===0);
    const drawRequired=c=>{if(!room(c))throw Error(`「${c.name}」至少一项与抽取数量冲突，请增加数量或减少必选分类。`);take(c);};
    for(const group of ['theme','visual'])if(options.mode!=='category'&&groupHeld(group)>targets[group])throw Error('锁定素材数量超过总数，请增加抽取数量或解锁。');
    if(options.mode==='category')for(const c of categories)if(held(c)>categoryTarget(c))throw Error(`「${c.name}」的锁定数超过抽取数量，请调高数量或解锁。`);
    // Leaf requirements are satisfied first; a leaf also satisfies its parent.
    const poolSize = c => remaining(c).reduce((n,slot) => n + slot.pool.length, 0);
    const required=categories.filter(c=>config(c.id).required&&!held(c)).sort((a,b)=>poolSize(a)-poolSize(b));
    for(const c of required){if(!config(c.id).enabled)throw Error(`「${c.name}」要求至少一项，但分类已关闭。`);drawRequired(c);}
    // Specific parents precede the old union so one token may satisfy both.
    const requirements=Object.entries(options.families||{}).sort((a,b)=>Number(a[0]===LEGACY_VISUAL_FAMILY)-Number(b[0]===LEGACY_VISUAL_FAMILY));
    for(const [name,setting] of requirements){
      if(!setting.required||result.some(t=>familyMatches(categories.find(c=>c.id===t.categoryId)||{},name)))continue;
      const pool=categories.filter(c=>familyMatches(c,name)&&config(c.id).enabled&&room(c)&&free(c)).map(c=>({c,weight:Math.max(0,categoryWeight(c,options)||0)}));
      if(!pool.length)throw Error(`大类「${name}」要求至少一项，但没有可用名额或素材；请开启其小类、增加数量或调整人数。`);
      if(!pool.some(x=>x.weight>0))pool.forEach(x=>x.weight=1);
      drawRequired(weighted(pool,random).c);
    }
    for (const group of ['theme','visual']) {
      const active = categories.filter(c => c.randomizable !== false && c.group === group && config(c.id).enabled);
      if (options.mode === 'category') {
        for (const c of active) {
          const target = integer(config(c.id).count ?? 1, 0, 20, '分类抽取数量');
          if (held(c) > target) throw Error(`「${c.name}」的锁定数超过抽取数量，请调高数量或解锁。`);
          while(held(c)<target)take(c);
        }
      } else {
        const target = integer(options[group+'Count'] ?? 0, 0, 30, group === 'theme' ? '主题总数' : '表现总数');
        for (let i = groupHeld(group); i < target; i++) {
          const pools = active.filter(c => (!options.distinctCategories || !held(c))&&free(c)).map(c => ({c, weight:categoryWeight(c,options)})).filter(x => Number.isFinite(x.weight) && x.weight > 0);
          if (!pools.length) throw Error(`${group === 'theme' ? '主题' : '表现'}素材不足，请开启更多分类、增加人数或减少抽取数量${options.distinctCategories?'，也可关闭“同分类最多 1 项”':''}。`);
          const selected = weighted(pools,random); take(selected.c);
        }
      }
    }
    if (!result.length) throw Error('至少抽取一个主题或表现素材。');
    if (result.length > 100) throw Error('单条创意最多 100 个素材，请减少分类抽取数量。');
    return markRequirements(result, categories, categories.filter(c=>config(c.id).required).map(c=>c.id), requirements.filter(([,s])=>s.required).map(([name])=>name));
  }
  function materialUsage(tokens) {
    const usage=new Map();
    for(const t of tokens)usage.set(t.id,(usage.get(t.id)||0)+1);
    return usage;
  }
  // Each batch slot keeps its own locks, including fully constrained cards.
  function sampleBatch(catalog, options, previous, records, random = Math.random) {
    const size=integer(options.batchCount,1,50,'批量数量');
    const hasLocks=idea=>idea.supplements?.some(r=>r.locked!==false)||idea.tokens.some(t=>t.locked)||(idea.useOC!==false&&idea.castLocked);
    const lost=previous.findIndex((idea,i)=>i>=size&&hasLocks(idea));
    if(lost!==-1)throw Error(`IDEA ${String(lost+1).padStart(2,'0')} 有锁定内容，请保留至少 ${lost+1} 张卡片或先解锁。`);
    const seen=new Set([...(options.seenSignatures || []), ...previous.map(signature)]), batch=[];
    const usage=options.varyBatch ? materialUsage(previous.flatMap(card=>card.tokens.filter(t=>t.locked))) : null;
    for(let slot=0;slot<size;slot++){
      const old=previous[slot];let next=null,fallback=null;
      try{
        if(options.useOC!==false&&old?.useOC!==false&&old?.castLocked&&old.characters.length!==options.count)
          throw Error('锁定角色数量与当前人数不同，请解锁角色或调整人数。');
        for(let attempt=0;attempt<30;attempt++){
          // If the least-used pool keeps reproducing old cards, allow ordinary draws.
          const preferUnused=attempt<20 ? usage : null;
          const candidate={count:options.count,useOC:options.useOC!==false,
            ...(old?.avoidGroups?.length && {avoidGroups:old.avoidGroups}),
            tokens:sample(catalog,{...options,avoidGroups:old?.avoidGroups},old?.tokens||[],random,preferUnused),
            characters:ideaCast(records,options,old,random),
            castLocked:options.useOC!==false&&old?.useOC!==false&&!!old?.castLocked};
          fallback=candidate;
          if(!seen.has(signature(candidate))){next=candidate;break;}
        }
        if(!next&&!options.allowPartialBatch&&old&&hasLocks(old))next=fallback;
        if(!next && options.allowPartialBatch) return batch;
        if(!next)throw Error('没有新的组合，请增加分类、调整数量或减少批量数。');
        seen.add(signature(next));batch.push(carryRelated(next,old));
        if(usage)for(const t of next.tokens)if(!t.locked)usage.set(t.id,(usage.get(t.id)||0)+1);
      }catch(e){
        if(options.allowPartialBatch && batch.length) return batch;
        throw Error(`IDEA ${String(slot+1).padStart(2,'0')}：${e.message}`);
      }
    }
    return batch;
  }
  function pinMaterial(catalog, options, idea, materialId, categoryId, replaceId='') {
    const m=index(catalog).byId.get(materialId), c=catalog.categories.find(c=>c.id===categoryId);
    if(!m)throw Error('该素材不在当前审核范围，请切换素材范围或先完成审核。');
    if(!c||!m.categoryIds.includes(c.id)||c.randomizable===false)throw Error('请选择允许参与抽取的所属分类。');
    if(!fitsPeople(m,idea.count))throw Error(`「${m.label}」与这张创意的 ${idea.count} 人设置不符。`);
    if(!allowedMaterial(options.categories?.[c.id],m.id))throw Error('该素材不在本次风格候选中，请先解除风格限定。');
    const existing=idea.tokens.find(t=>t.id===m.id);
    const tokens=idea.tokens.map(t=>({...t}));
    if(existing){tokens.find(t=>t.id===m.id).locked=true;return {...idea,tokens};}
    if(tokens.some(t=>norm(t.label)===norm(m.label)))throw Error('创意中已有同名素材，不能重复添加。');
    const token={id:m.id,label:m.label,...nameSnapshot(m),...(m.drawGroup && {drawGroup:m.drawGroup}),categoryId:c.id,categoryName:c.name,group:c.group,locked:true};
    if(!tokens.length)return {...idea,tokens:sample(catalog,{...options,count:idea.count},[token])};
    if(replaceId){
      const at=tokens.findIndex(t=>t.id===replaceId), old=tokens[at];
      if(!old||old.locked)throw Error('只能替换未锁定素材，请重新选择位置。');
      if(old.group!==c.group||(options.mode==='category'&&old.categoryId!==c.id))throw Error('替换位置与素材的抽取名额不一致。');
      tokens[at]=token;
    }else tokens.push(token);
    if(options.mode!=='category'&&options.distinctCategories&&tokens.filter(t=>t.categoryId===c.id).length>1)
      throw Error('已开启“同分类最多 1 项”，请替换该分类的未锁定素材，或调整规则。');
    const checked=sample(catalog,{...options,count:idea.count},tokens.map(t=>({...t,locked:true})),()=>0);
    if(checked.length!==tokens.length)throw Error('此操作未满足当前抽取数量或必选分类，请调整替换位置或先重抽该卡片。');
    return carryRelated({...idea,tokens:checked.map((t,i)=>({...t,locked:tokens[i].locked}))});
  }
  function applyPinnedMaterials(catalog, idea, incoming, rules={}) {
    const tokens=idea.tokens.map(t=>({...t})), pending=[], skipped=[];
    let applied=0,already=0;
    const seen=new Set(), idx=index(catalog);
    // Reserve every incoming item already present before consuming any free slot.
    for(const source of incoming){
      if(seen.has(source.id))continue;seen.add(source.id);
      const m=idx.byId.get(source.id);
      const existing=tokens.find(t=>t.id===source.id||(m&&norm(t.label)===norm(m.label)));
      if(existing?.locked){already++;continue;}
      const c=catalog.categories.find(c=>c.id===source.categoryId);
      const reason=!m?'不在当前审核范围':!c||!m.categoryIds.includes(c.id)||c.randomizable===false?'分类不可用':!fitsPeople(m,idea.count)?`不符合 ${idea.count} 人设置`:'';
      if(reason){skipped.push({id:source.id,label:source.label||m?.label||source.id,reason});continue;}
      if(!allowedMaterial(rules[c.id],m.id)){skipped.push({id:m.id,label:m.label,reason:'不在风格候选中'});continue;}
      if(existing){existing.locked=true;applied++;continue;}
      pending.push({id:m.id,label:m.label,...nameSnapshot(m),...(m.drawGroup && {drawGroup:m.drawGroup}),categoryId:c.id,categoryName:c.name,group:c.group,locked:true});
    }
    // Match the card's visible order (themes, then visuals), not internal draw order.
    const positions=['theme','visual'].flatMap(group=>tokens.map((t,i)=>({t,i})).filter(({t})=>t.group===group&&!t.locked).map(({i})=>i));
    for(const token of pending){
      const slot=positions.findIndex(i=>!rules[tokens[i].categoryId]?.materialIds||tokens[i].categoryId===token.categoryId);
      if(slot<0){skipped.push({id:token.id,label:token.label,reason:'未锁定素材不足，保留已有锁定项和风格限定'});continue;}
      const [at]=positions.splice(slot,1);
      tokens[at]=token;applied++;
    }
    if (applied) {
      const leaves=new Set(), families=new Set();
      for (const old of idea.tokens) for (const name of old.requiredBy || []) {
        if (name===old.categoryName) leaves.add(old.categoryId);
        else families.add(name);
      }
      markRequirements(tokens,catalog.categories,leaves,families);
    }
    return {idea:applied?carryRelated({...idea,tokens}):idea,applied,already,skipped};
  }
  function spreadPins(catalog, ideas, incoming, excludeId=null, rules={}) {
    const reports=[];
    const next=ideas.map((idea,i)=>{
      if(idea.id===excludeId)return idea;
      const report=applyPinnedMaterials(catalog,idea,incoming,rules);
      reports.push({index:i,...report});return report.idea;
    });
    return {ideas:next,reports};
  }
  function cast(records, count, selection = [], girlsOnly = false, random = Math.random) {
    count = integer(count,1,6,'人数');
    const result = [], used = new Set();
    // Reserve all explicitly chosen characters before filling random slots.
    const fixed = selection.slice(0,count).map(id => id ? records.find(c => c.id === id) : null);
    selection.slice(0,count).forEach((id,i) => { if (id && !fixed[i]) throw Error(`角色 ${i+1} 的形态已不存在，请重新选择。`); });
    for (const c of fixed.filter(Boolean)) {
      if (used.has(norm(c.name))) throw Error('同一个 OC 的不同形态不能重复占用人数。');
      used.add(norm(c.name));
    }
    for (let i=0; i<count; i++) {
      let c = fixed[i];
      if (!c) {
        const pool = records.filter(x => !used.has(norm(x.name)) && (!girlsOnly || x.genderHint === 'girl'));
        if (!pool.length) throw Error('符合筛选条件的 OC 不足，请调整人数或女孩筛选。');
        // Draw identities first so characters with many forms have no extra probability.
        const name = choose([...new Set(pool.map(x => x.name))],random);
        c = choose(pool.filter(x => x.name === name),random); used.add(norm(c.name));
      }
      result.push({...c});
    }
    return result;
  }
  function exportText(idea, preset, note = '', options = {}) {
    const useOC=idea.useOC!==false;
    const characters = useOC ? idea.characters || [] : [];
    const promptText = characters.map((c,i) => {
      // Match only a standalone headcount tag, preserving the rest of the OC source.
      const prompt = idea.count > 1 ? c.prompt.replace(/(^|[,，\n])[^\S\n]*solo[^\S\n]*([,，][^\S\n]*|(?=\n|$))/gi, (_,left,right)=>left && right ? left + right.slice(1) : '') : c.prompt;
      return `角色 ${i+1}：${c.displayName}\n${prompt}`;
    }).join('\n\n');
    const castNames = characters.map(c => c.displayName).join('、');
    const framing = ({1:'单人',2:'双人'})[idea.count] || `${idea.count} 人`;
    const values = {
      scene:(castNames ? castNames+'的' : '')+framing+'插画',
      themes:idea.tokens.filter(t => t.group==='theme').map(t=>materialText(t,options.materialLanguage,options.catalog)).join('、') || '自由发挥',
      visuals:idea.tokens.filter(t => t.group==='visual').map(t=>materialText(t,options.materialLanguage,options.catalog)).join('、') || '由 AI 选择',
      count:String(idea.count), characters:castNames,
      character_prompts:promptText, note:note.trim() || '无'
    };
    // A note on its own line is optional in conversational briefs.
    const template = note.trim() ? preset.template : preset.template.replace(/^\{note\}(?:\r?\n|$)/gm, '');
    let result = template.replace(/\{(themes|visuals|count|characters|character_prompts|note|scene)\}/g, (_,k) => values[k]);
    if (!preset.template.includes('{character_prompts}')) result += '\n\n'+promptText;
    if (idea.tokens.some(t=>t.categoryId==='cosplay')) result += useOC ? '\n\n服装参考仅借用服饰与道具，保留所选 OC 的固定外貌与身份。' : '\n\n服装参考仅借用服饰与道具，角色身份自由设定。';
    if (idea.tokens.some(t=>t.categoryId==='styles')) result += '\n\n风格参考请转化为具体视觉特征，不把未核实的专名直接当作画师标签。';
    if (idea.tokens.some(t=>t.categoryId==='culture')) result += `\n\n文化、作品或团体名称仅作主题联想，保持上述人数${useOC?'和 OC':''}，不必搬入原作人物。`;
    if (useOC&&idea.tokens.some(t=>['appearance','quantities','identity'].includes(t.categoryId))) result += '\n\n外貌、性别与身份素材仅作可选创意参考；与所选 OC 固定设定冲突时，以 OC 资料及上述人数为准。';
    const supplements=relatedSupplements(idea);
    if(supplements.length){
      const lines=supplements.map(r=>{
        const source=idea.tokens.find(t=>t.id===r.sourceId);
        const supplement=materialText({label:r.label,names:{zh:r.label,en:r.tag}},options.materialLanguage);
        if(!r.sourceId)return supplement;
        return source?materialText(source,options.materialLanguage,options.catalog)+' → '+supplement:'';
      }).filter(Boolean);
      if(lines.length)result+='\n\n素材联想（补充参考）\n'+lines.join('\n');
    }
    return result.trim();
  }
  function eligibleCount(catalog, options) {
    const active = new Set(catalog.categories.filter(c=>c.randomizable!==false && options.categories?.[c.id]?.enabled && (options.mode==='category' ? options.categories[c.id].count>0 : options[c.group+'Count']>0 && (options.categories[c.id].weight>0 || options.categories[c.id].required || familyRequired(c,options)))).map(c=>c.id));
    return catalog.materials.filter(m=>fitsPeople(m,options.count) && !(options.sceneMemeMode==='off' && m.drawGroup==='sceneMeme') && m.categoryIds.some(id=>active.has(id)&&allowedMaterial(options.categories[id],m.id))).length;
  }
  const ruleFields=['count','useOC','girlsOnly','selected','mode','themeCount','visualCount','batchCount','distinctCategories','categories','families','sceneMemeMode'];
  function ruleSettings(options) {
    return JSON.parse(JSON.stringify(Object.fromEntries(ruleFields.filter(k=>k in options).map(k=>[k,options[k]]))));
  }
  function applyRules(current, saved, categories) {
    const next={...current,sceneMemeMode:'rare',...ruleSettings(saved)}, families=new Set(categories.map(c=>c.family||'其他'));
    next.categories=Object.fromEntries(categories.map(c=>{
      const value={enabled:false,weight:1,count:1,required:false,...saved.categories?.[c.id]};
      if(c.randomizable===false){value.enabled=false;value.required=false;}
      return [c.id,value];
    }));
    next.families=Object.fromEntries(Object.entries(saved.families||{}).filter(([name])=>families.has(name)||(name===LEGACY_VISUAL_FAMILY&&categories.some(c=>familyMatches(c,name)))));
    return next;
  }
  function ideaCast(records, options, previous=null, random=Math.random) {
    if(options.useOC===false)return [];
    const selected = previous?.useOC!==false && previous?.castLocked
      ? previous.characters.map(c => c.id) : options.selected;
    return cast(records,options.count,selected,options.girlsOnly,random);
  }
  const signature = idea => JSON.stringify([idea.count,idea.useOC!==false,idea.tokens.map(t=>t.id).sort(), (idea.characters||[]).map(c=>c.id).sort()]);
  const api = {sample, sampleBatch, pinMaterial, applyPinnedMaterials, spreadPins, cast, exportText, signature, norm, integer, index, eligibleCount,ruleSettings,applyRules,ideaCast,materialNames,materialText,reviewSignature,reviewStatus,reviewedCatalog,familyMatches,legacyVisualFamily:LEGACY_VISUAL_FAMILY};
  Object.assign(api,{drawGroupNames,markRequirements,relationTags,relatedMaterials,cardRelatedMaterials,relatedSupplements,carryRelated,categoryWeight,materialUsage});
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.IdeaEngine = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
