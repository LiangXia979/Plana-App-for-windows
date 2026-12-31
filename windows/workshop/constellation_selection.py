"""Rank real draws, review the finalists independently and repair only weak directions."""
from itertools import product
from random import shuffle

from constellation_clients import INTEGER, TEXT, array, object_type
from constellation_scenes import OPEN_SCENES

KEYS = ('A', 'B', 'C')
BOOL = {'type': 'boolean'}
ACCEPTED = ('prefer', 'strong', 'accept')
CAMERA_AND_EFFECTS = {'viewpoint', 'perspective', 'lighting', 'light_effects', 'technique'}
CAST_GUIDANCE = ('按顺序分清角色。造型看整体能否认出本人，不必逐项还原原词。'
                 '服装、发型、妆饰或局部幻想特征可为本次表达变化。变化要有意思，保留这个人物最有辨识度的地方。'
                 '分清原有特征和临时造型，别换人或加替身，不必每次都变装。括号内的代词不属于姓名。')
LAYOUT = ('候选每行一组，首栏是原组号，配置编号用来查预设、范围和人数。只从用户要求读取指定条件，空白即无附加要求。'
          '用户的每项要求和指定变化逐幅照办，优先于预设。分清人物归属、人数与各自的动作。不同视图仍可为同一人。'
          '按本组构思，不串组。素材名前是用途，★为必抽或指定保留项。其余可取舍，允许补充必要细节。')
USER_NOTE = '用户指定的日常条件可以自然满足，不用每项都拿来推动剧情。逐人核对各自的衣着、动作和视线，别把各自拥有的合并或另作他用。'
SCENE_SEED = ('★构思原案是灵感起点，保住可辨认的核心情境和主要动作，另找有意味的瞬间。'
              '妨碍表达的附带动作、装饰或特效可以去掉。别照抄原句或换成无关题材。')
QUALITY = ('先问为什么值得画。让人凭画面感到具体的心情、关系、奇想的妙处或形色质感的美，'
           '按这次想画的东西来判断。人像或日常看神态和姿态，互动看彼此的回应，幻想看什么地方让人好奇，'
           '换装和设计看轮廓、材质与搭配，风景看空间光色，版式看图形组织。安静或单纯的美也成立，不必编故事。')
ACTION_SCOUT = ('去现场找一个值得画的瞬间。人真的在做这件事，除了摆出动作，还会不自觉地怎么做？'
                '先越过最容易想到的摆法。可以从声音、触感、距离或光色里找线索，挑贴切的一点，让它改变姿势和取景。'
                'aim 用一句人话说出哪一点打动你。sketch 只写画面，复审看不到 aim。'
                '一两句画清人在哪儿，正在怎样做这件事。周围的东西和人的反应要接得上。'
                '大形能传情，局部再有惊喜。别靠巧合或非得画准的小机关。')
SCOUT = (QUALITY +
         '先写 aim，一句朴素的人话，说出想让观众感到什么、这件事哪里打动你。别把普通动作换成漂亮比喻。'
         '再写 sketch，挑一个观众看得见的发现来传达它，用一两句写清这幅静画。复审看不到 aim。'
         '先想这组里哪一点值得多看一眼，它能怎样改变整幅画？可以是人物自然的反应、彼此的距离，也可以是轮廓和留白。'
         '按用途取舍。图案不必再变成道具，少一项更清楚就舍掉可选项。'
         '画面可以让人慢慢发现。动作要能同时做到，别靠指尖对位、前后剧情或硬凑物件。')
PAIR_SCOUT = ('aim 用一句家常话说清这组两人之间哪一点最值得画，别停在动作的名字上。'
              '换作没有对方在场，哪儿会不一样？找个看得见的变化，把它放到最有意思的角度。'
              'sketch 写一两句画面，写出谁对谁做什么和这点不同。安静、没回应也成立。复审看不到 aim。'
              '本组★要看得出。表情给合适的人，闭眼不写视线。让两人的位置与姿势自然带出动作，别靠指尖对准。')
OUTFIT_SCOUT = ('把它想成一幅自己舍不得放下的画。先想想，这组里有什么让你动心？哪一处换成最常见的画法，味道就没了？'
                'aim 用一句家常话说清那一点。可以是心情、关系、奇想，也可以只是形色本身的美。'
                'sketch 用一两句只写眼前所见。试着站到最能感到它的位置，从那里看，什么占满画面，什么刚好露出来？'
                '让人物、物件和环境自然地相互影响。留下最贴切的关系，舍掉多余的可选项。复审看不到 aim。')
NOMINATE = ('picks 按方向字母分栏，每栏独立列出 0 到 {limit} 份提案，最想画的排前面，candidate 填原组号。'
            '各栏没有固定分工。把首选想成并排的小图，若只是换了道具地点，试从素材里找另一种值得画的理由。'
            '保留题目要求的共同点。首选不重复。{alternatives}'
            '没有合意的填空数组，不必凑数。全空时 reason 简述原因，值得换批就 retry=true。')
ACTION_EDITOR = ('先问这件事为什么值得画。遮掉标题和说明，靠姿态、动作和取景能感到什么？日常小事也值得认真画。'
                 'proof 留住画面里最传神的发现。少了哪一点就会退回普通摆拍？写成一句能照着画的话，具体到人、环境和物件的关系。'
                 '先把繁琐的动作改自然，多出来的人留在画外，离不开对方才填人数不符。按最后留下的画面核实。')
EDITOR = ('先把草案想成一幅画。没有人解释，你还愿意多看一眼吗？整体的感觉也算，没讲清来龙去脉也可以。'
          '别因题材普通就轻看，也别给离奇、情节复杂或容易画的稿子加分。'
          '只修画不通的地方，不另编一幅替它加分。'
          '保住最动人的关系和取景。绘图时，少见的穿套、勾挂或夹持很容易画成两样分开的东西。'
          '遇到这种附加的小机关，直接换成自然的支撑和人的反应，让原来的趣味还在。普通接触和指定动作照常画。'
          '按出镜人数让多出的人退到画外，离不开对方才判为人数不符。'
          'proof 写眼前这一幅，保住让你停下来的地方。手在做什么写到整个动作即可，略去精确指法和用力过程。'
          '用户点名的效果保留。按简化后真正要画的内容评判，rendering 和 staging 与它一致。')
CRITERIA = ('join 看物件是否从画或屏幕内部伸到外部，或让分处两层空间的东西跨过边界接成一体。有就填 true，无论多美。'
            '普通遮挡、平面版式、自然经过门窗或用户点名要的效果不算。'
            'dependency 仍靠精准对齐、定格变形过程才能读懂，填「精确机关」。'
            '同一只手同时干两件事、把不能抓握的部位当手指用等，填「动作勉强」。'
            '若非得补一段前情或解说才有意思，填「画外解释」。看得见的情绪可以有多种理解。'
            '直接看得出情绪、关系或形色的妙处，细节画偏一点也成立，才填「画面本身」。普通接触不必分毫不差。'
            'impression 写观众能感到的意味，别替人物编心思或加动作。读不出就留空。'
            'focus 点出草案里舍不得改的地方或放弃理由，不写赞语。action 仅 join=false 且「画面本身」才可 accept，特别想留下的再 prefer。不必留足数量。'
            'rendering 照抄本组「素材1」「素材2」等键，每项只写该素材怎么画，舍弃的留空。★项不能空。'
            '★必须保留，有内容素材至少留一项内容。staging 才按本组名单逐人写位置、朝向和动作对象，一人一个短语。'
            '各栏只画 proof 这一刻。画法落实素材本身，别另编动作或抄外貌。仅 redraw 才填 locks 或设 associate=true。'
            '落选也要逐项保留字段，未用的文字填空字符串，列表填空数组。')


def essential(token):
    return token.get('requiredBy') or token.get('pinned') or token.get('categoryId') in (
        'scene_ideas', 'outfit_ideas', 'cosplay', 'restricted')


def all_require(rows, category):
    return all(any(t.get('categoryId') == category and essential(t) for t in tokens) for tokens in rows)


# Short definitions stay with the candidate. They do not edit the library or the card.
CLARIFICATIONS = {
    ('composition', '正背面展示'): '画出正面和背面。用户要求三视图时，两者之间还要画出侧面',
    ('interactions', '间接接吻'): '两人先后用到物品的同一处，一人刚松开，另一人正要接',
    ('viewpoint', '垂直俯拍'): '镜头竖直朝下，天空和地平线都在画外',
}


def caption(token, purposes):
    label = token['label']
    if token.get('sceneSeed'):
        return '★构思原案·' + OPEN_SCENES.get(label, label)
    category = token.get('categoryId')
    if not token.get('pinned'):
        meaning = CLARIFICATIONS.get((category, label))
        if meaning:
            label += '（' + meaning + '）'
        elif category == 'outfit_ideas':
            label = label.replace('滚边', '缝边饰条')
    role = purposes.get(category) or token.get('categoryName')
    return ('★' if essential(token) else '') + (f'{role}·' if role else '') + label


def picked(items, positions):
    return [items[n - 1] for n in dict.fromkeys(positions)]


def role_label(character):
    pronouns = {'girl': '（她）', 'boy': '（他）'}
    return character['displayName'] + pronouns.get(character.get('genderHint'), '')


def selection_view(groups, options, presets, *, ranges=None):
    profiles, roster, directions, settings = {}, {}, {}, {}
    # Random groups can feature many OCs. Name them in each row so similar
    # appearances are not confused when the model looks up a profile.
    forms = {c['id'] for group in groups.values() for v in group for c in v['card']['characters']}
    # In the first pass a large group can bring 144 different profiles.
    # A fixed cast can share the full profile budget, including props near the end of a prompt.
    # Random draws still use short profiles or names until the finalists are known.
    profile_limit = 3840 // max(1, len(forms))
    if not options.get('cast'):
        profile_limit = min(160, profile_limit)
    names_only = len(forms) > (48 if ranges is not None else 18)
    suggestions, limits = {}, {}
    has_related = any(v['related'] for group in groups.values() for v in group)
    has_cast = bool(forms)
    for key, variants in groups.items():
        rows = []
        for group_no, v in enumerate(variants, 1):
            card = v['card']
            cast = []
            for c in card['characters']:
                if names_only:
                    cast.append(role_label(c))
                    continue
                ident = c['id']
                if ident not in roster:
                    ref = len(roster) + 1
                    # One fixed cast never needs to repeat the names on every row.
                    if len(forms) > len(card['characters']):
                        ref = f"{ref}·{c['displayName']}"
                    roster[ident] = ref
                    profiles[ref] = [role_label(c), c['prompt'][:profile_limit]]
                cast.append(roster[ident])
            name, scope = presets[v['rule']], v['scope']
            setup = (name, scope, card['count'])
            number = settings.setdefault(setup, len(settings)+1)
            if card.get('direction'):
                suggestions[number] = card['direction']
            boundary = (ranges or {}).get(v['rule'] + ':' + scope)
            if boundary:
                limits[name + '/' + scope] = boundary
            purposes = options.get('purposes', {}).get(v['rule'], {})
            row = [group_no, number, [caption(t, purposes) for t in card['tokens']]]
            if has_related:
                row.append([t['label'] for t in v['related']])
            if has_cast:
                row.append(cast)
            rows.append(row)
        directions[key] = rows
    adaptable = any(t.get('sceneSeed') for group in groups.values() for v in group for t in v['card']['tokens'])
    return {'用户要求':options['note'], **({'任务':options['task']} if options.get('task') else {}),
            **({'原案可调整':True} if adaptable else {}), **({'这次探索': options['explore']} if options.get('explore') else {}),
            **({'角色资料':profiles} if profiles else {}),
            '抽取配置':{n:{'预设':name, '范围':scope, '出镜人数':count}
                        for (name,scope,count),n in settings.items()},
            **({'各配置的预设参考':suggestions} if suggestions else {}),
            **({'可抽范围':limits} if limits else {}),
            '每组各栏':['组号','配置编号','抽取素材'] + (['可选联想'] if has_related else []) +
                       (['角色姓名' if names_only else '角色编号'] if has_cast else []), '候选':directions}


def guidance(data):
    counts = {cfg['出镜人数'] for cfg in data['抽取配置'].values()}
    group = ''
    if counts == {1}:
        group = '单人只画本人。若有互动，把对方完整留在画外，画面里不要添旁人的脸或手。'
    elif len(counts) == 1 and min(counts) >= 3:
        group = (f'每幅都是{min(counts)}人群像。让人看出他们为什么在同一幅画里。各自对同一件事的反应、彼此的距离或形色呼应都可以。'
                 '各做各的也可以。想想一处位置换了，别人或整幅画哪里会跟着变。画面要容得下全组。')
    if len(data.get('角色资料', {})) > max(counts):
        group += '各组可能换人。先看这一行末尾的名单，按行内顺序分配动作，姓名和外貌逐一对回本行，别沿用上一组的角色。'
    return (group + (USER_NOTE if data['用户要求'] else '') +
            ('先设计人物。让轮廓、配色、穿戴细节显出这个人平时怎样生活。'
             '各方案换人，画面里只出现这一个人，不靠他人互动或复杂情节。' if '任务' in data else '') +
            (SCENE_SEED if data.get('原案可调整') else '') +
            ('按本组名单分配动作，括号内的代词不属于姓名。外貌另行核对，别凭名字猜。'
             if '角色姓名' in data['每组各栏'] else '') +
            (CAST_GUIDANCE if '角色资料' in data else ''))


def shortlist(groups, slots, data, decide, *, bold):
    proposal = object_type(candidate=INTEGER, aim=TEXT, sketch=TEXT)
    schema = object_type(picks=object_type(**dict.fromkeys(slots, array(proposal))), reason=TEXT, retry=BOOL)
    data['待选方向'] = list(slots)
    # Reviewing six large groups can consume the budget before their full OC check.
    large_cast = '角色姓名' in data['每组各栏'] and max(r['出镜人数'] for r in data['抽取配置'].values()) >= 5
    limit = 1 if large_cast else 2
    tokens = [v['card']['tokens'] for group in groups.values() for v in group]
    pair = all(r['出镜人数'] == 2 for r in data['抽取配置'].values())
    if all_require(tokens, 'actions'):
        scout = ACTION_SCOUT
    elif pair and all_require(tokens, 'interactions'):
        scout = (SCOUT + '合影可以摆拍。各自怎样入镜，手势从这个角度看得清吗？自拍想好镜头在哪一边。'
                 if all_require(tokens, 'gestures') else PAIR_SCOUT)
    elif all_require(tokens, 'clothing'):
        scout = OUTFIT_SCOUT
        if pair and all_require(tokens, 'patterns') and all_require(tokens, 'palette'):
            scout += ('每组都是独立的双人穿搭。aim 先说本行的同款主衣叫什么，再点出这两个人各自穿它的趣味。'
                      'sketch 让人认得出这件衣服。动作、距离或衣料的变化可以带出两人的关系，自然才用。')
    else:
        scout = SCOUT
    alternatives = '' if large_cast else '同组还有另一幅也想画，可用同一组号在本栏另写一稿。'
    if not large_cast and len(tokens) == 1:
        alternatives = ('先把第一幅放一放，重新看这组素材。还有另一种画面也打动你，才用同一组号再写一稿。'
                        '两稿各画各的，不必凑一对。')
    instruction = LAYOUT + scout + NOMINATE.format(limit=limit, alternatives=alternatives)
    draw_ids = []
    if len(slots) > 1 and '共用' in groups and '最后一次补抽' not in data:
        # The scout may answer with a row position. Number the shuffled view
        # consecutively, then restore the original draw IDs before review.
        rows = data['候选']['共用']
        shuffle(rows)
        for position, row in enumerate(rows, 1):
            draw_ids.append(row[0])
            row[0] = position
        instruction += '全池任选，行序随机，按首栏组号作答。有想再试的点子，可把第一眼略过的组合放进备选，没必要就不选。'
    if any(t.get('categoryId') == 'patterns' for row in tokens for t in row):
        instruction += '纹样随衣料或物体表面展开，不必另摆同款道具。'
    instruction += guidance(data)
    if bold:
        instruction += ('只保留「想传达的主题」，用新抽的内容另画一件事。除用户明确要求外，请绕开「旧办法」及其同类，连配景也不照搬。'
                        '如果两个点子只是换了物件、表情或场地，继续换一种表达。先从一个可见的发现入手。'
                        '若主题里有人在意另一个对象，画出他为对方做的一件事。画面里留一个有说服力的动作或痕迹，遮住表情也能读出心意。'
                        '设计题可以另想一套轮廓与用途。若有两份提案，让两件不同的事各自传达这个主题。')
    if data['用户要求']:
        instruction += ('用户点明的题材要直接画进每个 sketch，写出认得出它的细节，不能只在 aim 里提到。'
                        '别让抽到的其他题材盖过它。与指定内容冲突的组不选。')
    if '角色资料' in data:
        instruction += '换成这个人，画面会有什么不同？自然才用，不必罗列造型。'
    if len(slots) > 1 and ('角色姓名' in data['每组各栏'] or
                           len(data.get('角色资料', {})) > max(row['出镜人数'] for row in data['抽取配置'].values())):
        instruction += '随机出场的人物有多种合适选择时，优先让不同的人物出场。不要为换人勉强选画面。'
    if '共用' not in groups:
        instruction += '分栏补抽时每个方向只能选本栏组号。'

    def validate(answer):
        nominations, ideas = {}, []
        first_slot = {}
        for k in slots:
            proposals = answer['picks'][k]
            if len(proposals) > 2:
                raise ValueError(f'{k} 最多提名两份草案，也可以不选。')
            table = groups[k] if k in groups else groups['共用']
            for p in proposals[:limit]:
                n = p['candidate']
                if not 1 <= n <= len(table):
                    raise ValueError(f'{k} 栏没有组号 {n}。candidate 只能填本栏 1 到 {len(table)} 的实际组号。'
                                     f'picks 只填 {", ".join(slots)}，不选的栏填 []，说明写在 reason。')
                if draw_ids:
                    n = draw_ids[n-1]
                aim, sketch = p['aim'].strip(), p['sketch'].strip()
                if not aim or not sketch:
                    raise ValueError(f'{k} 每份提名都要有创作意图和具体画面草案。')
                v = table[n-1]
                # A narrow brief may fit just one draw. Review different takes on it together.
                target = first_slot.setdefault(n, k) if '共用' in groups and k not in nominations else k
                # The draw log may show intent, the independent reviewer only gets sketches.
                ideas.append(f'{k}组{n} · {aim}')
                variants = nominations.setdefault(target, {})
                variants.setdefault(n, dict(v, sketch=[]))['sketch'].append(sketch)
        if not nominations and not answer['reason'].strip():
            raise ValueError('本批落选请说明原因。')
        return nominations, ' '.join(ideas) or answer['reason'].strip(), answer['retry']
    return decide('初选素材组合', instruction, data, schema, validate, max_output=4600)


def staging_keys(card):
    label = '角色' if card['characters'] else '人物'
    return [f'{label}{i+1}' for i in range(card['count'])]


def material_caption(token):
    if token.get('categoryName'):
        if token.get('sceneSeed'):
            return token['categoryName']
        label = token['label']
        names = token.get('names', {})
        english = names.get('en', '')
        # A short gloss helps the planner disambiguate a term without replaying a source prompt.
        if label == names.get('zh') and english and len(english) <= 48 and ',' not in english:
            label += f'（{english.replace("_", " ")}）'
        return f"{token['categoryName']}·{label}"
    return token['label']


def optional_topics(tokens):
    # Once a core subject is fixed, check that the sketch actually uses its optional companions.
    themes = [(i, t) for i, t in enumerate(tokens) if t.get('group') == 'theme']
    if not any(essential(t) for _, t in themes):
        return {}
    return {t['label']: i for i, t in themes if not essential(t)}


def vary_batch(winners, nominations, answers, batch, repeats):
    """Resolve a clear overlap first, or consider one recommendation over a plain winner."""
    overlaps = [(set(row['groups']), row['why'].strip()) for row in batch['overlaps'] if row['why'].strip()]
    chosen = {f'组{n}' for n in winners if answers[f'组{n}']['action'] in ACCEPTED}
    keep = set(batch['keep'])
    leaving, entering = chosen - keep, keep - chosen
    suggestion = (leaving.pop(), entering.pop()) if len(leaving) == len(entering) == 1 else None
    # Draft columns have no assigned roles in the shared draw.
    pool = {n for variants in nominations.values() for n in variants}
    original_repeats = repeats(winners)[0]
    swaps = []
    for i, (key, n) in enumerate(zip(nominations, winners)):
        ref = f'组{n}'
        if ref not in chosen or ref == batch['best']:
            continue
        others = chosen - {ref}
        why = next((why for group, why in overlaps if ref in group and group & others), '')
        for j in pool:
            alt = f'组{j}'
            if alt in chosen or any(alt in group and group & others for group, _ in overlaps):
                continue
            old, new = answers[ref], answers[alt]
            suggested = suggestion == (ref, alt)
            if not why and not (suggested and old['action'] == 'accept'):
                continue
            if new['action'] not in ('prefer', 'strong') or (old['requested'] and not new['requested']):
                continue
            trial = winners[:i] + (j,) + winners[i+1:]
            if repeats(trial)[0] > original_repeats:
                continue
            # Minimize the quality loss and keep the stronger winner on ties.
            old_rank, new_rank = ACCEPTED.index(old['action']), ACCEPTED.index(new['action'])
            score = (not why, new_rank - old_rank, -old_rank, not suggested, j not in nominations[key])
            swaps.append((score, trial, key, n, why))
    if not swaps:
        return winners, {}
    _, selected, key, n, why = min(swaps)
    reason = '与本批另一张相近，' + why if why else '整批复审更想留下另一张'
    return selected, {(key, n): reason}


def review(nominations, data, decide, *, shared, approved, bold):
    last_round = '最后一次补抽' in data
    instruction = guidance(data)
    if bold:
        instruction += ('「旧办法」只用来查重，不能往新稿里补。focus 简述原来和现在分别靠什么传情。'
                        'repeats 判断去掉表情、机位和光色修饰后，是不是还在做原来那件事。换场地、同类物件或再叠一个动作仍算重复。'
                        '造型或形式为主时比较核心设计。忽略用户明确指定不变的部分。'
                        'onTheme 判断只看新画面，是否读得出同样的心意、关系或设计趣味。仅有宽泛情绪相似、需要额外解释都填 false。'
                        '确认动作对象和用途合情理，位置远近允许接触。仅 repeats=false 且 onTheme=true 才可入选。')
    if any(c['出镜人数'] >= 3 for c in data['抽取配置'].values()):
        instruction += '群像入选时 staging 每人都要写，哪怕只在旁观看也交代站位和反应，每人约十字。容不下全组的请放弃。'
    if last_round:
        instruction += '补抽已用完，任何不值得保留的组都用 skip。'
    else:
        instruction += ('核心本身成立但搭配勉强，用 redraw，locks 填保留的素材序号（从 1 起），需要联想才设 associate。'
                        '点子本身依赖精确机关或画外解释，换一组更有希望时用 fresh。明确不合题且不值得继续尝试用 skip。')
    has_related = '可选联想' in data['每组各栏']
    if has_related:
        instruction += 'related 只填本组确实采用的联想序号，从 1 起。'

    def reference(key, number):
        return f'组{number}' if shared else f'{key}组{number}'

    # Hide both the pairings and the scout's preference. Shared runners-up are assessed once.
    entries, sketches = {}, {}
    for key, variants in nominations.items():
        for row, (number, variant) in zip(data['候选'][key], variants.items()):
            row[0] = reference(key, number)
            entries.setdefault(row[0], (row, variant))
            sketches.setdefault(row[0], []).extend(variant['sketch'])
    rows = [row for row, _ in entries.values()]
    shuffle(rows)
    data['候选'] = rows
    data['画面草案'] = {row[0]: list(dict.fromkeys(sketches[row[0]])) for row in rows}
    if data.get('原案可调整'):
        instruction += '原案的 rendering 只写这次实际采用的动作和对象，写成一句短句。'
    note = data['用户要求']
    if note:
        instruction += ('先核对每组是否回应了用户的题目。与用户指定主题无关、无法兼顾的组用 skip，不要换题。'
                        '先填 namedEffect。若用户明确要求本组的跨界或精确衔接效果，在此逐字摘录那句用户原话。'
                        '这时按指定效果画清楚，可以入选，不能仅因衔接难而淘汰。没有指定这种效果的填空字符串。'
                        'join 按画面事实填。只要画中物的一部分越过画面边框，或把内外物件拼接成一个形体，就填 true。')
    token_rows = [v['card']['tokens'] for _, v in entries.values()]
    editor = ACTION_EDITOR if all_require(token_rows, 'actions') else EDITOR
    if any(cfg['出镜人数'] > 1 for cfg in data['抽取配置'].values()):
        editor += ('把画面在脑海里摆一遍。按人的高低、距离和朝向，谁能看到谁，手够得着吗？'
                   '表情和视线分给合适的人，闭眼不写视线。别扭就换个站法或角度，保住彼此间最有趣的那一点。'
                   '动作对象或物品归属有歧义时，按素材分清。')
    if any(t.get('categoryId') in ('actions', 'interactions', 'object_relations', 'gestures')
           for row in token_rows for t in row):
        editor += ('先遮住动作名。按这个取景，动作会被看成反过来吗？真有歧义才微调姿态或物件的状态。'
                   '遮挡有意思就留着，别靠被遮住的细节传情。')
    editor += '对照★核实动作和神情。可以简化画法，别改掉原意。'
    categories = ({t.get('categoryId') for t in tokens} for tokens in token_rows)
    # A shared pose or turnaround is often the point of a design sheet.
    design = '任务' in data or all({'format', 'clothing'} <= ids for ids in categories)
    compare = shared and not last_round and not design and 1 < len(nominations) < len(entries)
    priority = list(ACCEPTED) if compare else ['prefer', 'accept']
    priority += ['skip'] if last_round else ['redraw', 'fresh', 'skip']
    schemas = {}
    extras = {}
    for row in rows:
        ref = row[0]
        card = entries[ref][1]['card']
        # Give each material the same short key in the input and in rendering.
        row[2] = {f'素材{i}': label for i, label in enumerate(row[2], 1)}
        optional = optional_topics(card['tokens'])
        extras[ref] = optional
        takes = data['画面草案'][ref]
        comparison = {}
        if len(takes) > 1:
            numbers = [str(i + 1) for i in range(len(takes))]
            comparison = dict(glimpses=object_type(**dict.fromkeys(numbers, TEXT)),
                              take={'type': 'string', 'enum': numbers})
        schemas[ref] = object_type(
            **comparison,
            **({'inSketch':object_type(**dict.fromkeys(optional, BOOL))} if optional else {}),
            **({'namedEffect':TEXT} if note else {}), proof=TEXT, join=BOOL,
            dependency={'type':'string','enum':['精确机关','动作勉强','画外解释','人数不符','画面本身']},
            impression=TEXT, focus=TEXT,
            **(dict(repeats=BOOL, onTheme=BOOL) if bold else {}),
            action={'type':'string','enum':priority},
            rendering=object_type(**dict.fromkeys(row[2], TEXT)),
            staging=object_type(**dict.fromkeys(staging_keys(card), TEXT)),
            **({} if last_round else dict(locks=array(INTEGER), associate=BOOL)),
            **({'related':array(INTEGER)} if has_related else {}))

    if compare:
        schemas['整批'] = object_type(
            best=TEXT, overlaps=array(object_type(groups=array(TEXT), why=TEXT)), keep=array(TEXT))
        instruction += ('多组复审只记要点。proof 约六十字，保住打动你的画面。rendering 每项、staging 每人只写一个短语，不重复整幅画。'
                        '先独立评完每稿。prefer 留给最出彩的，strong 表示单看也很想画，accept 表示能画但普通。'
                        '最后填整批。best 写最想保留的组号，如「组8」，没有就留空。'
                        '并排看好稿的 proof，只列看点相同、能互相替代的画面到 overlaps，别猜没写的事。'
                        'groups 写组号，why 说清哪里相同。用户指定的共同点不算。题材或动作相同，趣味不同就别列。'
                        'keep 写最想一起翻到的组号，最多三组，宁缺毋滥。想想少了哪一张会失去一种值得画的选择。'
                        '同一种看点已有更好的一张时，看看别的画。无需凑齐类型。没有合适的就填空数组。')
    if any(extras.values()):
        data['核对内容'] = {ref: list(items) for ref, items in extras.items() if items}
        instruction = ('填 inSketch 时，键名严格照抄「核对内容」里本组列出的项，不添其他素材。'
                       '只读本组采用的那一稿，逐件判断是否实际出现。明确画到或用户点名才填 true。'
                       '自然同义和能看出来的表情也算。没有就填 false，别临时补进 proof 或 staging。'
                       'rendering 保持全部素材键，只把舍弃的那一项写成空字符串。★项和画法照常写。' + instruction)

    if any(len(takes) > 1 for takes in data['画面草案'].values()):
        instruction = ('同组有多稿才填 glimpses 和 take，按本组草案顺序从 1 编号。'
                       '先在 glimpses 为每稿各记一处让你停留的地方或没打动你的原因，各用一个短语。'
                       'take 填最想保留的稿号。后面只看这一稿，保住它独有的取景和关系，不拼稿。都不合适也能放弃。'
                       + instruction)

    def validate(answers):
        batch = answers.pop('整批', None)
        incomplete = set()
        for ref, a in answers.items():
            _, variant = entries[ref]
            if not a['focus'].strip():
                raise ValueError(f'{ref} 请说明该组具体的优势或局限。')
            # Do not lock an unreadable premise into a reroll that only swaps accents.
            requested = a.get('namedEffect', '').strip()
            exact_scene = any(t.get('categoryId')=='scene_ideas' and not t.get('sceneSeed')
                              for t in variant['card']['tokens'])
            a['requested'] = bool(requested and requested in note)
            if exact_scene or a['requested']:
                if a['dependency']=='精确机关':
                    a['dependency'] = '画面本身'
            elif a['join']:
                a['dependency'] = '画内外穿越'
            problem = a['dependency'] if a['dependency'] != '画面本身' else ''
            if bold and not problem:
                if a['repeats']:
                    problem = '表面变化'
                elif not a['onTheme']:
                    problem = '偏题'
            if problem:
                a['focus'] = problem + ' · ' + a['focus']
                if a['action'] != 'skip':
                    a['action'] = 'skip' if last_round else 'fresh'
            if a['action'] == 'redraw':
                size = len(variant['card']['tokens'])
                if any(not 1 <= i <= size for i in a['locks']):
                    raise ValueError(f'{ref} 锁定序号必须来自本组素材。')
                # Locking every material without associations would only return the original.
                if not a['associate'] and len(set(a['locks'])) == size:
                    a['action'] = 'fresh'
                    a['focus'] += '（全部素材被锁定，改为按原预设整组补抽。）'
            if a['action'] not in ACCEPTED:
                continue
            if not a['impression'].strip() or not a['proof'].strip():
                raise ValueError(f'{ref} 入选组须填写 impression 和对应的可见画面 proof，做不到就放弃。')
            if any(not 1 <= i <= len(variant['related']) for i in a.get('related', [])):
                raise ValueError(f'{ref} 联想序号超出范围。')
            for field in ('rendering','staging'):
                keys = schemas[ref]['properties'][field]['required']
                details = [a[field][name].strip() for name in keys]
                if field == 'staging' and not all(details):
                    raise ValueError(f'{ref} 的 staging 要逐人填写，缺项请改选或放弃。')
                a[field] = details
            # Some models answer the instruction to leave a field blank literally.
            a['rendering'] = ['' if detail == '留空' else detail for detail in a['rendering']]
            for label, index in extras[ref].items():
                if not a['inSketch'][label]:
                    a['rendering'][index] = ''
            tokens = variant['card']['tokens']
            pairs = list(zip(tokens, a['rendering']))
            if any(essential(t) and not detail for t, detail in pairs):
                incomplete.add(ref)
                a.update(action='skip', focus='遗漏必选素材，放弃这份草案。')
                continue
            themes = [detail for t, detail in pairs if t.get('group') == 'theme']
            if not any(themes or a['rendering']):
                raise ValueError(f'{ref} 的 rendering 至少保留一项内容，无内容类才可只留画面表现。')
            kept = {t['id'] for t, detail in pairs if detail}
            if any(r.get('sourceId') and r['sourceId'] not in kept for r in picked(variant['related'], a.get('related', []))):
                raise ValueError(f'{ref} 请取消已舍弃素材的联想。')

        def rank(decision):
            accepted = decision['action'] in ACCEPTED
            return (not (accepted and decision['requested']), priority.index(decision['action']))

        # At most two sketches per direction. Prefer distinct OCs only among
        # equally rated winners, keeping as many first choices as possible.
        finalists = {}
        for key, variants in nominations.items():
            scores = {n: rank(answers[reference(key, n)]) for n in variants}
            # Retry a missing requirement only if this column has no complete fallback.
            if incomplete:
                refs = [reference(key, n) for n in variants]
                if incomplete.intersection(refs) and not any(answers[r]['action'] in ACCEPTED for r in refs):
                    raise ValueError(f'{key} 栏的 rendering 须保留标★素材，无法采用请放弃。')
            top = min(scores.values())
            finalists[key] = [n for n, score in scores.items() if score == top]

        def identities(variant):
            return [c.get('name', c['displayName']).strip().lower() for c in variant['card']['characters']]

        def repeats(numbers):
            cast = [name for a in approved.values() for name in identities(a['variant'])]
            changes = 0
            for key, n in zip(finalists, numbers):
                changes += n != finalists[key][0]
                if answers[reference(key, n)]['action'] in ACCEPTED:
                    cast.extend(identities(entries[reference(key, n)][1]))
            misses_best = bool(batch and batch['best'] and batch['best'] not in {f'组{n}' for n in numbers})
            return len(cast) - len(set(cast)), misses_best, changes

        winners = min(product(*finalists.values()), key=repeats)
        replaced = {}
        if batch and (batch['overlaps'] or batch['keep']):
            winners, replaced = vary_batch(winners, nominations, answers, batch, repeats)
        choices = {}
        for (key, variants), number in zip(nominations.items(), winners):
            best = answers[reference(key, number)]
            rejected = []
            for n in variants:
                if n == number or (shared and n in winners):
                    continue
                other = answers[reference(key, n)]
                tie = ''
                if (key, n) in replaced:
                    tie = replaced[key, n].rstrip('。') + '。'
                elif number in finalists[key] and rank(best) == rank(other):
                    if batch and batch['best'] == reference(key, number):
                        tie = '同档，整批复审最想保留。'
                    else:
                        tie = '同档，沿用初选。' if number == finalists[key][0] else '同档，优先让不同的 OC 出场。'
                rejected.append(f"第 {n} 组 · {tie}{other['focus'].strip()}")
            choice = choices[key] = dict(best, candidate=number, rejected=' '.join(rejected),
                                         action='accept' if best['action'] in ACCEPTED else best['action'])
            if choice['action'] == 'accept':
                variant = entries[reference(key, number)][1]
                card = variant['card']
                tokens = [dict(t, sourceLabel=t['label'], label=detail) if t.get('sceneSeed') else t
                          for t, detail in zip(card['tokens'], choice['rendering']) if detail]
                choice['rendering'] = list(filter(None, choice['rendering']))
                variants[number] = dict(variant, card=dict(card, tokens=tokens))
        return choices
    return decide('试排与独立复审', LAYOUT + editor + CRITERIA + instruction,
                  data, object_type(**schemas), validate, max_output=4600)


def review_cast(choices, nominations, presets, note, decide):
    """Distinguish a fixable depiction from a material that changes a selected OC."""
    cards, schemas, profiles, roster = {}, {}, {}, {}
    shot_keys = []
    assessment = object_type(**({'conflict': TEXT} if note else {}), how=TEXT, fits=BOOL)
    for key, choice in choices.items():
        index = choice['candidate']
        if choice['action'] != 'accept':
            continue
        variant = nominations[key][index]
        card = variant['card']
        if not card['characters']:
            continue
        for c in card['characters']:
            ref = roster.setdefault(c['id'], f"{len(roster)+1}·{c['displayName']}")
            profiles[ref] = c['prompt']
        materials = {f'素材{i}': [token['label'], rendering]
                     for i, (token, rendering) in enumerate(zip(card['tokens'], choice['rendering']), 1)}
        cards[key] = {
            '预设': presets[variant['rule']], '预设参考': card.get('direction', ''),
            '人数': card['count'],
            '角色': [roster[c['id']] for c in card['characters']],
            '关键画面': choice['proof'], '角色位置': choice['staging'], '素材': materials,
        }
        # Resolve the pose once, while the selected OC and the scene are both in view.
        fields = dict(materials=object_type(**dict.fromkeys(materials, assessment)), edit=BOOL, note=TEXT)
        if card['count'] > 1 or any(t.get('categoryId') in ('object_relations', 'expressions')
                                    for t in card['tokens']):
            cards[key]['想传达的感受'] = choice['impression']
            fields['shot'] = TEXT
            shot_keys.append(key)
        schemas[key] = object_type(**fields)
    if not cards:
        return {}
    criterion = (
        '先逐项检查实际画法。conflict 只摘录这项画法直接违反的用户原话，没有就留空。'
        '哪怕只是叠穿、改色或临时变化，也检查用户是否要求这里维持原样。'
        '用户明确指定原样的部分有改动，一律 fits=false。仅在用户没有限定的部分，根据是否认得出本人判断。'
        if note else '涉及造型的项在 how 简述哪些辨识点还在。认得出就填 true，不能仅因原词没有或不同就否决。')
    if len(profiles) > max(c['人数'] for c in cards.values()):
        criterion += ('每组按自己的角色名单核对，不能把其他组的人换进来。错名或外貌串组可以按本组名单纠正，'
                      '保留动作，edit=true，note 写纠正结果。素材没有造成冲突就填 fits=true。')
    holding = [ref for ref, prompt in profiles.items() if 'holding' in prompt.lower() or '手持' in prompt]
    if holding:
        criterion += (f'留意{"、".join(holding)}原词中手里拿着的东西。确实占了这次要用的手，'
                      'edit=true，note 写清谁把什么放到了哪里。穿戴的东西不算手持。')
    if shot_keys:
        if len(shot_keys) < len(cards):
            criterion += f'只有{"、".join(shot_keys)}要写 shot，其余组只填 materials、edit、note，省去 shot 键。'
        criterion += ('shot 沿用关键画面，用一两句写完整。保住原来的取景、正在做的事和最传神的地方。'
                      '对照素材，分清谁对谁做什么、物品归谁。有歧义再补清楚。闭眼不写视线，仍可用眉眼和姿态传情。'
                      '够不到就调站位，神情被挡就从能看见的部分传达原意。能修正就填 fits=true。省去检查结论和外貌清单。')
    reviews = decide('核对入选画面的角色形态',
        '逐组只认本组角色栏的姓名，草稿串名时在 note 纠正。按角色原词核对身份、人数和动作归属，用户指定的变化优先。'
        '先找角色最容易认出的地方，再看所有变化叠在一起的效果。只改一处而其他鲜明特征仍在，通常可以认出。镜头外的特征不必露出。'
        '任何预设都可以为本次表现换衣、变发型、添妆饰或局部幻想特征，也允许临时长出能参与表演的部位。'
        '区分本次新添、原有配饰和真正的身体特征。独立的动物、幻想生物不是出镜人物，它们的特征不属于角色。'
        'materials 只按本组的素材键逐项答，每项已列出素材名和画法。不要按人物编号。'
        '技法、取景和光影本身不改变角色身份。无关外形或身份的项 fits=true，how 留空。'
        + criterion +
        '动作和表情服从本次画面。超出人数的配角移到画外。'
        '只有换造型、挪开手持物或纠正错误时才用 edit=true。其余 edit=false，note 留空。'
        'note 只点明谁的哪一点有变化，直接给一种确定的结果。不要重写场面、罗列外貌或说明理由。'
        + ('用户明确指定不变的部分有改动，或者必须换人、混淆人数、保留该项便认不出本人，填 fits=false，how 写明原因。'
           if note else '必须换人、混淆人数或保留该项便认不出本人且无法修正，才将冲突项填 false，how 写原因。'),
        {'用户要求': note, '角色原词':profiles, '待核角色': cards}, object_type(**schemas), lambda answer: answer, max_output=4600)
    result = {}
    for key, review in reviews.items():
        # Camera and lighting cannot change an OC's identity. A user request can still rule them out.
        tokens = nominations[key][choices[key]['candidate']]['card']['tokens']
        conflicts = {}
        for name, item in review['materials'].items():
            if item['fits']:
                continue
            index = int(name.removeprefix('素材'))
            token = tokens[index - 1]
            if not note and token.get('categoryId') in CAMERA_AND_EFFECTS:
                continue
            conflicts[index] = item['how']
        adjustment = review['note'] if review['edit'] else ''
        result[key] = dict(replace=list(conflicts), note='、'.join(conflicts.values()) or adjustment,
                           shot=review.get('shot', '').strip())
    return result


class NoSelection(ValueError):
    pass


def distill_theme(options, decide):
    def validate(answer):
        used, theme = answer['used'].strip(), answer['theme'].strip()
        if not used or not theme:
            raise ValueError('请分开填写原来的画法和想传达的主题。')
        return {'想传达的主题': theme, '旧办法': used}

    return decide('提炼这张牌的主题',
        options['explore']['方式'] +
        '把原画面拆成两项。used 用一个短语概括原来靠哪一类动作或造型传达它，换了同类物件也能概括进去。'
        'theme 只说为什么值得画。用一句朴素的短话说清谁在意谁、心情里特别的一层或关系里的反差。'
        '设计或形式为主时可写独特的美感，不强加故事。抽掉道具、地点、可见动作，换一件事，theme 仍应成立。',
        {'原画面': options['explore']['原画面参考'], '用户要求': options['note']},
        object_type(used=TEXT, theme=TEXT), validate, max_output=1200)


def select_combinations(pool, options, presets, execute, decide, record, status, ranges, batches, approved, can_refill):
    bold = options.get('exploring', {}).get('mode') == 'bold'
    if bold:
        # Keep the old brief out of the draft, including on a second attempt.
        options = dict(options, explore=distill_theme(options, decide))
    seen = {v['signature'] for v in pool}
    groups, slots = {'共用':pool}, ['A'] if options.get('exploring') else list(KEYS)
    seeds, wishes, adopted = {}, {}, set()
    last_reason = ''
    for round_no in (1, 2):
        def context(table, limits=None):
            data = selection_view(table, options, presets, ranges=limits)
            if limits is not None:
                avoid = options.get('avoidBriefs', []) + [a['proof'] for a in approved.values()]
                if avoid:
                    data['避开已定画面'] = avoid
            if limits is not None and wishes:
                data['需要改善'] = '重新找一件能传达主题的事。' if bold else wishes
            if round_no == 2:
                data['最后一次补抽'] = '不够好就放弃，不再重抽。'
            return data

        def log(key, action, reason, number=0, rejected=''):
            record([dict(kind='decision', round=round_no, branch=KEYS.index(key)+1 if key else 0, candidate=number,
                         action=action, focus=reason, rejected=rejected)])

        nominations, reason, retry = shortlist(groups, slots, context(groups, ranges), decide, bold=bold)
        if reason:
            log(None, 'shortlist' if nominations else 'reject', reason)
        if not nominations:
            last_reason = reason
        actions = {}
        if nominations:
            finals = {key:list(variants.values()) for key,variants in nominations.items()}
            choices = review(nominations, context(finals), decide, shared='共用' in groups, approved=approved, bold=bold)
            cast_reviews = review_cast(choices, nominations, presets, options['note'], decide)
            signatures = {a['variant']['signature'] for a in approved.values()}
            for k, a in choices.items():
                n = a['candidate']
                v = nominations[k][n]
                seeds.setdefault(k, next(iter(nominations[k])))
                card = v['card']
                cast_review = cast_reviews.get(k, {})
                conflicts = cast_review.get('replace', [])
                if conflicts:
                    locks = [i for i in range(1,len(card['tokens'])+1) if i not in conflicts]
                    a = dict(a, action='redraw' if locks else 'fresh', locks=locks, associate=False,
                             focus=cast_review['note'])
                identity = (card['count'], tuple(c['id'] for c in card['characters']),
                            tuple(sorted(t['id'] for t in card['tokens'])))
                if a['action']=='accept' and identity in adopted:
                    a = dict(a, action='fresh', associate=False, focus='与已入选的组合重复。')
                focus = a['focus'].strip()
                action = a['action']
                if action=='accept':
                    signatures.add(v['signature'])
                    adopted.add(identity)
                    # Reuse the resolved scene in both the commission and any subsequent refill.
                    shot = cast_review.get('shot')
                    approved[k] = dict(
                        variant=dict(v,related=picked(v['related'],a.get('related',[]))),
                        number=n, initial=seeds[k], round=round_no,
                        reading=options['explore']['想传达的主题'] if bold else a['impression'].strip(),
                        proof=shot or a['proof'].strip(), staging=None if shot else a['staging'],
                        rendering=a['rendering'], castNote=cast_review.get('note','').strip())
                else:
                    last_reason = focus
                    if action in ('redraw','fresh'):
                        if round_no==1:
                            actions[k] = (a, v, action=='redraw' and not conflicts)
                        else:
                            action = 'exhausted'
                if action == 'accept' and 'take' in a:
                    focus = f"第{a['take']}稿 · {focus}"
                log(k, action, focus, n if action in ('redraw','accept') else 0, a['rejected'])
        retry_batch = not nominations and retry
        if round_no==2 or not (actions or retry_batch) or not can_refill():
            break
        groups = {}
        for k,(a,v,compare_original) in actions.items():
            locks = [t['id'] for i, t in enumerate(v['card']['tokens'], 1)
                     if t.get('pinned') or (a['action']=='redraw' and i in a['locks'])]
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
            wishes = {'共用':reason}
        else:
            break
    if not approved:
        raise NoSelection('当前范围没有选出满意组合。' + last_reason)
