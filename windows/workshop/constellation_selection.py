"""Rank real draws, review the finalists independently and repair only weak directions."""
from random import shuffle

from constellation_clients import INTEGER, TEXT, array, object_type

KEYS = ('A', 'B', 'C')
BOOL = {'type': 'boolean'}
CAST_GUIDANCE = ('按角色顺序查形态原词，身体特征、饰物和衣着以原词为准，头饰不是真耳。'
                 '用户指定的变化优先，换装预设可换衣。用景别和动作交代每位角色，不用额外人物替代。')
LAYOUT = ('逐组按配置编号读题，只用本组的预设名、画面要求、人数、素材和角色。用户要求可调整构思，不能偷换抽中项或增减人物。'
          '题目指定的动作、变化或空间关系必须落在抽到的对应素材上。不能另造替身，把该素材降成背景或点缀。'
          '先想清观众必须看见什么才能认出题意。按需核对谁对谁做什么、物体的内外与遮挡、前后时刻什么变了、什么保持不变。'
          '实物、倒影、图案不能互相冒充。默认单幅同一瞬间，只有题意需要对照或多视图时才可分格，同一人多次出现仍算一人。未限定的细节可补足。'
          '可抽范围是摘要，未列出不等于抽不到。固定项和必抽类别不能换。')
SCOUT = (LAYOUT + '从实际候选中选值得画的组合。先排除不合题的，再看视觉焦点、光色和构图，素材能否自然地连成一个画面。安静的日常也能精彩。'
         '每个方向最多一组 candidate 和一个有竞争力的 rival，填本栏组号。没有对手填 0，alternative 留空。'
         'scene 和 alternative 各用一句话试排，写出点题的动作或空间关系、机位和全部抽中项。'
         '同题不同方向要改变机位、构图或叙事，勿只换配色或道具。需要表现多个时刻时可尝试画中画、叠影等不同方式。'
         '没好组合的方向从 picks 省略。可全部不选。reason 用一两句说清题眼和取舍。'
         '仅当本批无合适组合，但相同范围换一批能改善时才 retry。若全部配置都与用户硬条件冲突，如只能室内却必抽户外，直接返回 picks=[]、retry=false。')
EDITOR = (LAYOUT + '独立复审，不默认初选通过。先判断画面本身能否说明题意，人物、物件放在一起却没发生要求的动作或关系，也算跑题。'
          '再看缩成小图后第一眼看到什么、构图光色是否好看。跨方向比较，画法雷同优先留表现力强的，可换构图或淘汰。'
          '候选顺序不代表优劣。accept 只给满意方案，candidate 填本方向组号。proof 用一句话写清能看出题意的关键画面，含必要修正，不照抄要求。'
          '无法在保留素材的前提下做到就不入选。focus 简述取舍，rejected 简述落选素材的具体问题，不提组号。'
          '部分重抽用 redraw，填想保留的组号和 locks 素材序号（从1起），需要联想才设 associate。'
          'fresh 表示按原配置整组补抽，skip 表示放弃，两者 candidate 填 0。换掉必抽类别或固定素材才成立时直接 skip。'
          '不入选时 proof 留空。未用的列表填空数组，允许全部放弃。')


def picked(items, positions):
    return [items[n - 1] for n in dict.fromkeys(positions)]


def selection_view(groups, options, presets, *, ranges=None):
    profiles, roster, directions, settings = {}, {}, {}, {}
    suggestions, limits = {}, {}
    has_related = any(v['related'] for group in groups.values() for v in group)
    has_cast = any(v['card']['characters'] for group in groups.values() for v in group)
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
                    # Full forms are checked separately for the winners.
                    profiles[ref] = [c['displayName'], prompt[:160]]
                cast.append(roster[ident])
            name, scope = presets[v['rule']], v['scope']
            setup = (name, scope, card['count'])
            number = settings.setdefault(setup, len(settings)+1)
            if card.get('direction'):
                suggestions[number] = card['direction']
            boundary = (ranges or {}).get(v['rule'] + ':' + scope)
            if boundary:
                limits[name + '/' + scope] = boundary
            row = [group_no, number, [t['label'] for t in card['tokens']]]
            if has_related:
                row.append([t['label'] for t in v['related']])
            if has_cast:
                row.append(cast)
            rows.append(row)
        directions[key] = rows
    return {'用户要求':options['note'], **({'角色资料':profiles} if profiles else {}),
            '抽取配置（预设、范围、人数）':{n:setup for setup,n in settings.items()},
            **({'各配置的画面要求（用户要求优先）':suggestions} if suggestions else {}),
            **({'可抽范围':limits} if limits else {}),
            '每组各栏':['组号','配置编号','抽取素材'] + (['可选联想'] if has_related else []) +
                       (['角色编号'] if has_cast else []), '候选':directions}


def shortlist(groups, slots, data, decide):
    schema = object_type(reason=TEXT, retry=BOOL, picks=array(object_type(
        slot={'type':'string','enum':slots}, candidate=INTEGER, scene=TEXT, rival=INTEGER, alternative=TEXT)))
    data['待选方向'] = list(slots)
    instruction = SCOUT + 'slot 填待选方向字母。共用候选时不同方向主候选不能重复。分栏补抽时只能选本方向的组号。'
    if '角色资料' in data:
        instruction += CAST_GUIDANCE

    def validate(answer):
        nominations = {}
        seen = set()
        for p in answer['picks']:
            k = p['slot']
            if k not in slots or k in nominations:
                raise ValueError('只能填待选方向，每个字母最多一次。')
            table = groups.get(k, groups.get('共用', []))
            n, rival = p['candidate'], p['rival']
            if not 1 <= n <= len(table) or not 0 <= rival <= len(table) or n == rival:
                raise ValueError(f'{k} 请选择本栏实际组号，没有对手填 0。')
            if not p['scene'].strip() or (rival and not p['alternative'].strip()):
                raise ValueError(f'{k} 入围组都需要画面构思。')
            if table[n-1]['signature'] in seen:
                raise ValueError('不同方向不能重复提名同一主候选。')
            seen.add(table[n-1]['signature'])
            nominations[k] = [(n, table[n-1], p['scene'])]
            if rival:
                nominations[k].append((rival, table[rival-1], p['alternative']))
        if not nominations and not answer['reason'].strip():
            raise ValueError('本批落选请说明原因。')
        return nominations, answer['reason'].strip(), answer['retry']
    return decide('初选与试排', instruction, data, schema, validate, max_output=4600)


def review(nominations, data, decide):
    fields = dict(action={'type':'string','enum':['accept','redraw','fresh','skip']},
                  proof=TEXT, focus=TEXT, rejected=TEXT, locks=array(INTEGER), associate=BOOL)
    instruction = EDITOR + f'顶层字段为 {", ".join(nominations)}。每个方向比较后只给一个决定，不能按组分别回答。'
    instruction += ('只有一组时选用填 1。accept 时把所选组的素材逐项填进同名的 rendering 字段，每项用二十字以内描述。'
                    '例如素材1是看书，素材2是侧光，就分别写“双手捧书低头读”和“侧窗光落在书页上”。未选用任何一组时各项留空。')
    if '角色资料' in data:
        instruction += CAST_GUIDANCE + ('staging 按角色编号填位置与动作。一个人对应一格，同一人的多个视图合写在这一格。'
                                         '未选用的角色填空字符串。')
    if '可选联想' in data['每组各栏']:
        instruction += 'related 只填确实采用的可选联想序号，从1起。'
    data['试排'] = {k: [v[2] for v in group] for k,group in nominations.items()}
    schemas = {}
    for key, rows in data['候选'].items():
        variants = [v for _,v,_ in nominations[key]]
        for row, variant in zip(rows, variants):
            row[2] = {f'素材{i}':f"{t['categoryName']}·{t['label']}" if t.get('categoryName') else t['label']
                      for i,t in enumerate(variant['card']['tokens'], 1)}
        longest = max((row[2] for row in rows), key=len)
        extra = {}
        if '角色资料' in data:
            cast = {f'角色{ref}':TEXT for row in rows for ref in row[-1]}
            if cast:
                extra['staging'] = object_type(**cast)
        if any(v['related'] for v in variants):
            extra['related'] = array(INTEGER)
        schemas[key] = object_type(candidate={'type':'integer','enum':list(range(len(rows)+1))},
                                   **fields, rendering=object_type(**dict.fromkeys(longest, TEXT)), **extra)

    def validate(choices):
        for k,a in choices.items():
            n = a['candidate']
            if not a['focus'].strip():
                raise ValueError(f'{k} 请简述取舍。')
            if a['action'] in ('skip','fresh'):
                continue
            if not 1 <= n <= len(nominations[k]):
                raise ValueError(f'{k} 请填写试排表中的组号，放弃可选 skip。')
            v = nominations[k][n-1][1]
            card = v['card']
            if a['action']=='redraw':
                if any(not 1 <= i <= len(card['tokens']) for i in a['locks']):
                    raise ValueError(f'{k} 锁定序号必须来自本组素材。')
                continue
            if not a['proof'].strip():
                raise ValueError(f'{k} 入选请在 proof 写出如何从画面看出题意，做不到就放弃。')
            if any(not 1 <= i <= len(v['related']) for i in a.get('related', [])):
                raise ValueError(f'{k} 联想序号超出范围。')
            a['rendering'] = [a['rendering'][key] for key in data['候选'][k][n-1][2]]
            if 'staging' in a:
                a['staging'] = [a['staging'][f'角色{ref}'] for ref in data['候选'][k][n-1][-1]]
            for field,items in [('rendering',card['tokens']), ('staging',card['characters'])]:
                details = a.get(field, [])
                if len(details)!=len(items) or any(not d.strip() for d in details):
                    raise ValueError(f'{k} 的 {field} 要逐项填写 {len(items)} 条画面证据，缺项请退回重抽。')
        return choices
    return decide('独立评审', instruction, data, object_type(**schemas), validate, max_output=4600)


def review_cast(choices, nominations, presets, note, decide):
    """Distinguish a fixable depiction from a material that changes a selected OC."""
    cards, schemas, profiles = {}, {}, {}
    for key, choice in choices.items():
        index = choice['candidate']
        if choice['action'] != 'accept':
            continue
        _, variant, scene = nominations[key][index - 1]
        card = variant['card']
        if not card['characters']:
            continue
        profiles.update({c['id']:[c['displayName'], c['prompt']] for c in card['characters']})
        cards[key] = {
            '预设': presets[variant['rule']], '画面要求': card.get('direction', ''),
            '人数': card['count'],
            '角色': [c['id'] for c in card['characters']],
            '素材': [token['label'] for token in card['tokens']],
            '画面表现': choice['rendering'], '试排画面': scene, '关键画面': choice['proof'], '角色位置': choice['staging'],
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
        '拿新道具、接触环境、做新动作都可以，不需要角色库预先写过。用户明确要求的改变也可以。换装预设可换衣。'
        '逐项独立填写 materials。how 交代素材原样由谁或什么体现，fits 判断在指定人物与人数内是否成立。'
        '若需要器官或物种，how 要指出哪位指定人物的哪条设定能支持；若没人具备就填 fits=false。'
        '普通场景、机位和道具不涉及身体设定，正常使用即 fits=true。'
        '修正必须保住素材要求的动作、对象和关系。若只保住动词，却换掉对象、身体部位或物种，该项填 false。'
        '不能用小动物、装饰品或额外主演充当某个人的身体。'
        '所有素材能保住，只需修正试排细节时，在 note 用一句话写出修正。没有需要修正的细节就留空。不要评价艺术趣味。',
        {'用户要求': note, '角色原词':profiles, '待核角色': cards}, object_type(**schemas), lambda answer: answer, max_output=4600)
    result = {}
    for key, review in reviews.items():
        materials = cards[key]['素材']
        conflicts = {i: review['materials'][f'{i} {label}']['how']
                     for i, label in enumerate(materials, 1)
                     if not review['materials'][f'{i} {label}']['fits']}
        result[key] = {'replace': list(conflicts), 'note': '、'.join(conflicts.values()) or review['note']}
    return result


class NoSelection(ValueError):
    pass


def select_combinations(pool, options, presets, execute, decide, record, status, ranges, batches, approved, can_refill):
    seen = {v['signature'] for v in pool}
    groups, slots = {'共用':pool}, list(KEYS)
    seeds, wishes = {}, {}
    last_reason = ''
    for round_no in (1, 2):
        def context(table):
            data = selection_view(table, options, presets, ranges=ranges)
            if approved:
                data['避开已定画面'] = [a['proof'] for a in approved.values()]
            if wishes:
                data['需要改善'] = wishes
            if round_no == 2:
                data['最后一次补抽'] = '不够好就放弃，不再重抽。'
            return data

        def log(key, action, reason, number=0, rejected=''):
            record([dict(kind='decision', round=round_no, branch=KEYS.index(key)+1 if key else 0, candidate=number,
                         action=action, focus=reason, rejected=rejected)])

        nominations, reason, retry = shortlist(groups, slots, context(groups), decide)
        if reason:
            log(None, 'shortlist' if nominations else 'reject', reason)
        if not nominations:
            last_reason = reason
        actions = {}
        if nominations:
            # The independent reviewer should not know which entry was preferred.
            primaries = {k:pairs[0] for k,pairs in nominations.items()}
            for pairs in nominations.values():
                shuffle(pairs)
            finals = {k:[v for _,v,_ in pairs] for k,pairs in nominations.items()}
            choices = review(nominations, context(finals), decide)
            cast_reviews = review_cast(choices, nominations, presets, options['note'], decide)
            signatures = {a['variant']['signature'] for a in approved.values()}
            for k, a in choices.items():
                n, v, scene = (nominations[k][a['candidate']-1] if a['action'] in ('accept','redraw')
                               else primaries[k])
                seeds.setdefault(k, primaries[k][0])
                card = v['card']
                cast_review = cast_reviews.get(k, {})
                conflicts = cast_review.get('replace', [])
                if conflicts:
                    locks = [i for i in range(1,len(card['tokens'])+1) if i not in conflicts]
                    a = dict(a, action='redraw' if locks else 'fresh', locks=locks, associate=False,
                             focus=cast_review['note'])
                if a['action']=='accept' and v['signature'] in signatures:
                    a = dict(a, action='fresh', associate=False, focus='与已入选的组合重复。')
                focus = a['focus'].strip()
                action = a['action']
                if action=='accept':
                    signatures.add(v['signature'])
                    approved[k] = dict(
                        variant=dict(v,related=picked(v['related'],a.get('related',[]))),
                        number=n, initial=seeds[k], round=round_no, reason=focus, scene=scene, proof=a['proof'].strip(),
                        rendering={t['label']:detail for t,detail in zip(card['tokens'],a['rendering'])},
                        staging={f"{i} {c['displayName']}":detail for i,(c,detail) in
                                 enumerate(zip(card['characters'],a.get('staging',[])),1)},
                        castNote=cast_review.get('note','').strip())
                else:
                    last_reason = focus
                    if action in ('redraw','fresh'):
                        if round_no==1:
                            actions[k] = (a, v, action=='redraw' and not conflicts)
                        else:
                            action = 'exhausted'
                log(k, action, focus, n if action in ('redraw','accept') else 0, a['rejected'])
        retry_batch = not nominations and retry
        if round_no==2 or not (actions or retry_batch) or not can_refill():
            break
        groups = {}
        for k,(a,v,compare_original) in actions.items():
            locks = [t['id'] for t in picked(v['card']['tokens'],a['locks'])] if a['action']=='redraw' else []
            status(f'正在为方向 {k} 补抽')
            variants = execute(2,KEYS.index(k)+1,base=v,mode=a['action'],locks=locks,
                               associate=a['associate'],seen=sorted(seen))['variants']
            if not compare_original or v['signature'] in signatures:
                variants = variants[1:]
            if not variants or (len(variants)==1 and variants[0]==v):
                log(k, 'exhausted', '没有新的可用组合。')
                continue
            # Sample locally in a larger pool, send only a small comparison set.
            groups[k] = variants[:9]
            seen.update(x['signature'] for x in groups[k])
            wishes[k] = a['focus']
        if groups:
            slots = list(groups)
        elif retry_batch:
            status('正在补抽新组合')
            new = execute(2,0,batches=batches,seen=sorted(seen))['cards']
            if not new:
                log(None, 'exhausted', '当前范围没有新组合。')
                break
            groups = {'共用':new}
            wishes = {k:reason for k in slots}
        else:
            break
    if not approved:
        raise NoSelection('当前范围没有选出满意组合。' + last_reason)
