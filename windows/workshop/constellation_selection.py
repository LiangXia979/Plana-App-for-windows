"""Select and freeze real material combinations before asking for any writing."""
from constellation_clients import INTEGER, TEXT, ModelReplyError, array, object_type

KEYS = ('A', 'B', 'C')
BOOL = {'type':'boolean'}
CAST_GUIDANCE = ('按候选中的角色顺序到「角色资料」查对应形态的设定原词。形态名只用来识别条目；'
    '外貌、衣着与饰物以该形态原词为准，区分身体特征和佩戴的配饰。资料没有交代的外貌可以略去。'
    '临场拿的道具和动作可以安排；不能为了容纳素材给既定形态换物种、另长身体部位，或把头饰画成真耳。'
    '结合景别、裁切、遮挡和动作，选镜头里看得见的细节表现角色。用户明确指定的造型变化按本次要求处理。')


def picked(items, positions):
    return [items[n - 1] for n in dict.fromkeys(positions)]


def selection_view(groups, options, presets, *, full_profiles=False):
    # Use short roster references; send each character description only once per request.
    profiles, roster, directions, settings = {}, {}, {}, {}
    for key, variants in groups.items():
        rows = []
        for group_no, v in enumerate(variants, 1):
            card = v['card']
            cast = []
            for c in card['characters']:
                ident = c['id']
                if ident not in roster:
                    ref = len(roster)+1
                    roster[ident] = ref
                    prompt = c['prompt']
                    profiles[ref] = [c['displayName'], prompt if full_profiles or ident in options['cast'] else prompt[:240]]
                cast.append(roster[ident])
            setup = (presets[v['rule']], v['scope'], card['count'], tuple(cast))
            number = settings.setdefault(setup, len(settings)+1)
            rows.append([group_no, number, [t['label'] for t in card['tokens']], [t['label'] for t in v['related']]])
        directions[key] = rows
    return {'用户要求':options['note'], '角色资料':profiles,
            '抽取配置（预设、范围、人数、角色编号）':{n:setup for setup,n in settings.items()},
            '每组各栏':['组号','配置编号','抽取素材','可选联想'], '候选':directions}


SCOUT = ('从实际候选中挑出值得近看、能画在一个瞬间的组合。考虑全部素材、用户要求、角色设定、'
         '画面焦点及三个方向之间的区别。组号对应本方向表格第一栏。此步只提名，不写创作要求。')
EDITOR = ('逐一核对每个候选自己的抽取素材、用户要求、所选形态和属于它的试排画面，'
          '尤其看最难安排的那项是否真的可见或能通过姿态、构图和气氛读到。先看每幅能否单独成立，再决定谁更好。'
          '道具或背景可以是陪衬，简单的画面也值得定稿。不要把另一个候选或上轮设想里的元素当作要求。'
          'rendering 中每个键都是实际抽中的必选项，联想另列。对照 scene、staging 和 rendering 本身的描述，'
          '不要照抄 shown 的结论。观察者靠画面中的哪个线索就能认出最难的那一项？姿势或机位若换个名字同样说得通，就还没交代。'
          '按 rendering 核对原词本意。若画面只剩道具、痕迹或空位置，却舍掉素材明写的人或动作，不能通过。'
          '判断它是否值得画：焦点是什么，其他素材怎样帮助看清动作、情绪或构图？单纯同时出现还不够。'
          '若最别扭的素材只是硬塞在远处、换什么都一样，保留亮点继续找。如果画面有吸引点且各项放得自然，就 accept。'
          '局部线索可以交代处境，多人可以分工；可以认可自然补出的环境或动作。'
          '明确漏掉、改义、互相排斥、硬凑或违背用户要求，都是具体缺口。仅仅还能更有趣不算缺口。'
          'candidate 填审稿表内的组号，同等成立时优先候选1。focus 用一句话说明选中画面里素材如何配合，或哪项放不进去。'
          '审稿先核对每位指定角色的参与方式。缺一位、仅列姓名、单纯说人在镜头外，都不足以交代双人画。'
          '如果仅需挪动道具、调整人物朝向或明确光落在哪里就能成立，可以 accept 并在 focus 写明小改。'
          '不要因为还能更完美就更换素材，也不要靠把它改成另一幅来定稿。两组都不合适时，可选更有希望的一组 redraw，'
          'locks 列出抽取素材中想保留的位置（从1起，可为空）。若中心想法本身卡住了就解开它，或 fresh 另起方向。'
          '想查询库内联想可设 associate=true。')


def group_number(size):
    return {'type': 'integer', 'enum': list(range(1, size + 1))}


def shortlist(groups, initial, options, presets, approved, wishes, decide):
    """Keep the incumbent for a direct comparison after every actual redraw."""
    if initial:
        pool = groups['首批']
        field = group_number(len(pool))
        def independent(answer):
            if len({a['candidate'] for a in answer.values()}) < len(KEYS):
                raise ValueError('三个方向请分别选择不同的主候选。')
            if any(a['candidate']==a['rival'] for a in answer.values()):
                raise ValueError('请为每个主候选选一个不同组号的对手。')
            return answer
        choices = decide('从首批为三个方向提名', SCOUT+' 从这一批选出三个不同方向，每个方向选主候选 candidate 与另一个真正有竞争力的 rival。',
                         selection_view(groups,options,presets),
                         object_type(**dict.fromkeys(KEYS,object_type(candidate=field,rival=field))),independent)
        return {k: [a['candidate'], a['rival']] for k, a in choices.items()}

    pairs = {k:list(range(1,min(2,len(g))+1)) for k,g in groups.items()}
    large = {k:g for k,g in groups.items() if len(g)>2}
    if large:
        data = selection_view(large,options,presets)
        data.update({'要改善的地方':wishes, '其他已定方向':approved})
        choices = decide('从本轮补抽中挑选对手', SCOUT+' 每个方向第1组是原组。从第2组起挑最值得与原组单独比较的一组，填 candidate。',
                         data, object_type(**{k:object_type(candidate={'type':'integer','enum':list(range(2,len(g)+1))})
                                             for k,g in large.items()}),lambda answer:answer)
        for k,a in choices.items():
            pairs[k] = [1,a['candidate']]
    return pairs


def sketch_finalists(finals, options, presets, round_no, decide):
    """Try drawing each shortlisted combination before deciding what really needs replacing."""
    sheet = {f'{k}{i}': [v] for k,group in finals.items() for i,v in enumerate(group,1)}
    schemas = {}
    depiction = object_type(shown=BOOL, detail=TEXT)
    for ident, (variant,) in sheet.items():
        fields = dict(scene=TEXT, rendering=object_type(**{
            f"{n} {token['label']}": depiction
            for n, token in enumerate(variant['card']['tokens'], 1)
        }))
        if variant['related']:
            fields['related'] = array(group_number(len(variant['related'])))
        cast = variant['card']['characters']
        if cast:
            fields['staging'] = object_type(**{
                f"{n} {c['displayName']}": depiction
                for n, c in enumerate(cast, 1)
            })
        schemas[ident] = object_type(**fields)
    def check(answer):
        for ident,draft in answer.items():
            depictions = [*draft['rendering'].values(), *draft.get('staging', {}).values()]
            if not draft['scene'].strip() or any(item['shown'] and not item['detail'].strip() for item in depictions):
                raise ValueError(f'{ident} 请写一帧能画的内容和指定角色的位置，或指出具体冲突。')
        return answer
    stage = f'第 {round_no} 轮 · 试排入围画面'
    instruction = (
        '为每个编号写一段文字分镜。每个编号都是一套独立素材，只用该编号的素材和对应形态，描述同一瞬间。'
        'scene 写看得到的一帧，能分辨谁做什么、东西在哪里、从哪里看。点名每位指定角色在本张的作用，'
        '每位指定角色都要参与同一刻。staging 中 shown 表示画面确实交代了这位角色；detail 简述其可辨认的表现。'
        '若这人实际缺席就填 false 并说明原因，不能拿角色名代替参与。第一人称视点、画内的手或影子可以交代人物，不必露脸。'
        '严格区分镜头位置和谁的视点，不要擅改形态和配饰。'
        '摄影、颜色、情绪可以只负责构图和气氛；道具可以自然地摆着。普通支撑、手怎么拿、光从哪来可以直接安排，'
        '不用等库里抽到。试一个局部构图、视角或自然动作再判断冲突。单项或静物只需一个干净的画面。'
        '逐个填写 rendering。shown 只表示原意在这一帧得到体现，detail 用短语写画面证据；须删掉、改义或分成两幕时，shown 填 false。'
        '例如物品不能替代实际拿着它的人，回忆不能替代当场动作。不可悄悄丢掉素材的一半来迎合要求。'
        '不要编造原词没有的要求，不要借用另一组道具。只有提供 related 字段时才填画中确实用到的可选联想位置，可空。'
        'scene 控制在两句内，无需评价。')

    def request(ids, label, **kwargs):
        data = selection_view({i:sheet[i] for i in ids}, options, presets, full_profiles=True)
        return decide(label, instruction + (CAST_GUIDANCE if data['角色资料'] else ''),
                      data, object_type(**{i:schemas[i] for i in ids}), check, **kwargs)

    def finish_separately(complete):
        drafts = {}
        for ident, draft in complete.items():
            try:
                drafts.update(check({ident: draft}))
            except ValueError:
                continue  # A complete JSON member can still lack a usable scene.
        for direction, variants in finals.items():
            ids = [f'{direction}{i}' for i in range(1, len(variants) + 1)]
            missing = [ident for ident in ids if ident not in drafts]
            batches = [[i] for i in missing] if len(finals) == 1 else [missing]
            for batch in filter(None, batches):
                try:
                    drafts.update(request(batch, f'{stage} · 补写 {"/".join(batch)}'))
                except ModelReplyError:
                    if len(ids) != 2 or batch != ids[1:] or ids[0] not in drafts:
                        raise
        return drafts

    if len(sheet) > 1:
        return request(sheet, stage, recover_format=finish_separately)
    return request(sheet, stage)


def review_cast(choices, finals, sketches, note, decide):
    """Distinguish a fixable depiction from a material that changes a selected OC."""
    cards, schemas = {}, {}
    for key, choice in choices.items():
        index = choice['candidate']
        card = finals[key][index - 1]['card']
        if choice['action'] != 'accept' or not card['characters']:
            continue
        draft = sketches[f'{key}{index}']
        if any(not item['shown'] for item in (*draft['rendering'].values(), *draft['staging'].values())):
            continue
        cards[key] = {
            '人数': card['count'],
            '选定角色与原词': [[c['displayName'], c['prompt']] for c in card['characters']],
            '素材': [token['label'] for token in card['tokens']],
            '试排画面': draft['scene'], '角色位置': draft['staging'],
        }
        schemas[key] = object_type(
            materials=object_type(**{f"{i} {t['label']}": object_type(how=TEXT, fits=BOOL)
                                     for i, t in enumerate(card['tokens'], 1)}),
            note=TEXT,
        )
    if not cards:
        return {}
    reviews = decide('核对入选画面的角色形态',
        '只校对指定角色与抽取素材能否相容。先逐一按原词核实草图中实际归给具名角色的物种、身体部位与配饰。'
        '设定没有的翼、角或尾巴不能当作角色本体，衣装或饰物也不能替代要求的真实器官。不能靠额外增加主演凑出素材。'
        '拿新道具、接触环境、做新动作都可以，不需要角色库预先写过。用户明确要求的改变也可以。'
        '逐项独立填写 materials。how 交代素材原样由谁或什么体现，fits 判断在指定人物与人数内是否成立。'
        '若需要器官或物种，how 要指出哪位指定人物的哪条设定能支持；若没人具备就填 fits=false。'
        '普通场景、机位和道具不涉及身体设定，正常使用即 fits=true。'
        '修正必须保住素材要求的动作、对象和关系。若只保住动词，却换掉对象、身体部位或物种，该项填 false。'
        '不能用小动物、装饰品或额外主演充当某个人的身体。'
        '所有素材能保住，只需修正试排细节时，在 note 用一句话写出修正。没有需要修正的细节就留空。不要评价艺术趣味。',
        {'用户要求': note, '待核角色': cards}, object_type(**schemas), lambda answer: answer)
    result = {}
    for key, review in reviews.items():
        materials = cards[key]['素材']
        conflicts = {i: review['materials'][f'{i} {label}']['how']
                     for i, label in enumerate(materials, 1)
                     if not review['materials'][f'{i} {label}']['fits']}
        result[key] = {'replace': list(conflicts), 'note': '、'.join(conflicts.values()) or review['note']}
    return result


def select_combinations(pool, options, presets, execute, decide, record, status):
    approved, current, actions, seeds = {}, {}, {}, {}
    seen = {k:{v['signature'] for v in pool} for k in KEYS}
    empty_searches = {k:set() for k in KEYS}
    round_no = 1
    groups = {'首批':pool}
    while groups:
        initial = round_no == 1
        settled = {k:a['reason'] for k,a in approved.items()}
        wishes = {k:a['focus'] for k,a in actions.items()}
        pairs = shortlist(groups,initial,options,presets,settled,wishes,decide)
        tables = {k:pool if initial else groups[k] for k in pairs}
        finals = {k:[tables[k][n-1] for n in numbers] for k,numbers in pairs.items()}
        sketches = sketch_finalists(finals,options,presets,round_no,decide)
        for key, variants in finals.items():
            if len(variants) == 2 and key+'2' not in sketches:
                record([dict(kind='unavailable', round=round_no, branch=KEYS.index(key)+1,
                             rule=f'方向 {key}', message='对照候选没有可用的文字试排，仅评审已有候选。')])
                variants.pop()
                pairs[key] = pairs[key][:1]
        data = selection_view(finals,options,presets,full_profiles=True)
        data['逐组试排'] = {k:[sketches[f'{k}{i}'] for i in range(1,len(g)+1)] for k,g in finals.items()}
        data['其他已定方向'] = settled

        def check(answer):
            for k,a in answer.items():
                v = finals[k][a['candidate']-1]
                if not a['focus'].strip():
                    raise ValueError(f'{k} 请说明选择的理由或仍需改善的地方。')
                if a['action'] == 'redraw' and any(
                    not 1 <= n <= len(v['card']['tokens']) for n in a['locks']
                ):
                    raise ValueError(f'{k} 的锁定位必须来自所选组合，从 1 起。')
            return answer

        schema = object_type(**{k:object_type(candidate=group_number(len(g)),
            action={'type':'string','enum':['accept','redraw','fresh']}, locks=array(INTEGER),
            associate=BOOL, focus=TEXT) for k,g in finals.items()})
        choices = decide(f'第 {round_no} 轮 · 比较入围组合', EDITOR + (CAST_GUIDANCE if data['角色资料'] else '') +
            ('首批即可定稿。三个方向请看不同的画面。' if initial else
             '候选1是上轮保留的原组。比较新组是否解决了具体缺口；新组不合适时可以选回原组或继续抽。'),
             data,schema,check)
        cast_reviews = review_cast(choices, finals, sketches, options['note'], decide)
        actions = {}
        signatures = {a['variant']['signature'] for a in approved.values()}
        for key,a in choices.items():
            n = pairs[key][a['candidate']-1]
            v = finals[key][a['candidate'] - 1]
            draft = sketches[f"{key}{a['candidate']}"]
            cast_review = cast_reviews.get(key, {})
            if a['action']=='accept':
                absent = [name for name, role in draft.get('staging', {}).items() if not role['shown']]
                tokens = v['card']['tokens']
                missing = {n for n, token in enumerate(tokens, 1)
                           if not draft['rendering'][f"{n} {token['label']}"]['shown']}
                missing.update(cast_review.get('replace', []))
                if absent:
                    a = dict(a, action='redraw', locks=[], associate=False,
                             focus='试排中未参与画面的角色：' + '、'.join(absent))
                elif missing:
                    locks=[i for i in range(1,len(v['card']['tokens'])+1) if i not in missing]
                    a=dict(a,action='redraw' if locks else 'fresh',locks=locks,associate=False,
                           focus=cast_review.get('note') or '试排时无法同时呈现：'+'、'.join(tokens[i-1]['label'] for i in sorted(missing)))
            if initial:
                seeds[key] = n
            if a['action']=='accept' and v['signature'] in signatures:
                a = dict(a,action='fresh',locks=[],associate=False,focus='这个组合已入选另一张牌，另找不同的画面。')
            reason = a['focus'].strip()
            record([dict(kind='decision',round=round_no,branch=KEYS.index(key)+1,candidate=n,
                         action=a['action'],focus=reason)])
            if a['action']=='accept':
                signatures.add(v['signature'])
                v = dict(v, related=picked(v['related'], draft.get('related', [])))
                rendering = {
                    token['label']: draft['rendering'][f"{i} {token['label']}"]['detail']
                    for i, token in enumerate(v['card']['tokens'], 1)
                }
                approved[key] = dict(
                    variant=v, number=n, round=round_no, initial=seeds[key], reason=reason,
                    scene=draft['scene'].strip(), rendering=rendering, castNote=cast_review.get('note', '').strip(),
                    staging={name: role['detail'] for name, role in draft.get('staging', {}).items()},
                )
            else:
                actions[key],current[key]=a,v

        round_no += 1
        groups = {}
        for key,a in actions.items():
            v = current[key]
            locks = [t['id'] for t in picked(v['card']['tokens'], a['locks'])] if a['action']=='redraw' else []
            search=(v['signature'],a['action'],tuple(sorted(locks)),a['associate'])
            branch=KEYS.index(key)+1
            if search in empty_searches[key]:
                record([dict(kind='decision',round=round_no,branch=branch,candidate=1,action='exhausted',
                             focus='相同条件下未抽到新组合，结束此方向。')])
                continue
            status(f'第 {round_no} 轮 · 正在为方向 {key} 搜集新组合')
            variants=execute(round_no,branch,base=v,mode=a['action'],locks=locks,associate=a['associate'],
                             seen=sorted(seen[key]))['variants']
            if len(variants)==1:
                empty_searches[key].add(search)
            seen[key].update(q['signature'] for q in variants)
            groups[key]=variants
    if not approved:
        raise ValueError('当前抽取条件下没有选出满意组合，请放宽素材范围再抽。')
    return approved
