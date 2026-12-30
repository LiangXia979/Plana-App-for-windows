"""Two-phase Idea workflow: choose a brief before granting the launcher a draw."""
import base64
import copy
import json
import hashlib
import random
import secrets
import shutil
import subprocess
import threading
import uuid
from contextvars import copy_context
from pathlib import Path

from constellation_clients import HIDDEN, TEXT, ModelReplyError, array, object_type
from constellation_prompts import STYLE_IDS, prepare_scene_fields
from constellation_selection import KEYS, NoSelection, material_caption, role_label, select_combinations
from idea_store import IdeaStore

SCOPE_NAMES = {'common': '常用精选', 'reviewed': '全部已审核'}
FRAMING = {'type':'string','enum':['portrait','landscape','square']}
MAX_PLAN_CALLS = 7
DEFAULT_PLAN_TOKEN_BUDGET = 20000
WRITING_RESERVE = 4000


DESIGN_RULE = 'plana-character-design'


# The numerals printed on the illustrations in assets/workshop/covers/.
COVER_IDS = tuple(range(1, 14))


def bind_covers(cards, avoid=None):
    """Keep existing covers and deal unused ones to new or legacy cards."""
    pool = list(COVER_IDS)
    missing = []
    for card in cards:
        cover = card.get('coverId')
        if type(cover) is int and cover in pool:
            pool.remove(cover)
        else:
            missing.append(card)
    for card in missing:
        # Each deal has fresh UUIDs. Seeding per card also makes read-only
        # sessions from earlier versions stable until their next save.
        choices = [n for n in pool if n != avoid] or pool
        cover = random.Random(card['id']).choice(choices)
        card['coverId'] = cover
        pool.remove(cover)


class PlanLimit(ValueError):
    pass


def estimate_tokens(text):
    # Planning estimate only. Actual usage replaces this when the provider reports it.
    ascii_count = len(text.encode('ascii','ignore'))
    return len(text) - ascii_count + (ascii_count+2)//3



def material_list(tokens):
    return [{'id': t['id'], 'label': t['label']} for t in tokens]


def writing_context(approved, presets, *, use_preset_hint):
    variant = approved['variant']
    card = variant['card']
    # Pass only this winner's visual decisions; no comparison notes or discarded materials.
    result = {'预设': presets[variant['rule']], '人数': card['count'],
              '关键画面': approved['proof']}
    if approved['staging'] is not None:
        result['角色位置'] = approved['staging']
    # Keep the material names when a resolved shot replaces earlier poses and expressions.
    pose_categories = {'actions', 'interactions', 'gestures', 'object_relations', 'expressions'}
    uses = []
    for token, detail in zip(card['tokens'], approved['rendering']):
        entry = [material_caption(token)]
        if approved['staging'] is not None or token.get('categoryId') not in pose_categories:
            entry.append(detail)
        uses.append(entry)
    result['采用的素材和画法'] = uses
    if (use_preset_hint or variant['rule'] == DESIGN_RULE) and card.get('direction'):
        result['预设参考'] = card['direction']
    if variant['related']:
        result['已采用的联想'] = [item['label'] for item in variant['related']]
    if card['characters']:
        result['角色'] = [role_label(c) for c in card['characters']]
        if approved['castNote']:
            result['角色校订'] = approved['castNote']
    result['看画时的感受'] = approved['reading']
    return result


def node_executable():
    here = Path(__file__).resolve().parent
    if here.name == 'idea' and here.parent.name == 'tools':
        node = here.parent / 'node' / 'node.exe'
        if not node.is_file():
            raise ValueError('缺少灵感工坊内置的 Node.js。请完整解压便携包或重新运行安装程序。')
        return str(node)
    # Standalone engine tests run from windows/workshop in the source tree.
    node = shutil.which('node')
    if not node:
        raise ValueError('直接运行工坊源码需要 Node.js 18 或更高版本。')
    return node


def engine(root, args, script='constellation_engine.cjs'):
    p = subprocess.run([node_executable(), str(Path(__file__).with_name(script)), str(root)],
        input=json.dumps(args, ensure_ascii=False), capture_output=True, encoding='utf-8',
        timeout=120, creationflags=HIDDEN)
    if p.returncode:
        raise ValueError(p.stderr.strip()[:500] or '抽取失败')
    return json.loads(p.stdout)


def sample_batches(presets, options, restricted=()):
    rule, scope = options['preset'], options['scope']
    if (rule and rule not in presets) or (scope and scope not in SCOPE_NAMES):
        raise ValueError('选定的预设或素材范围已失效。')
    scopes = [scope] if scope else list(SCOPE_NAMES)
    if rule:
        if rule in restricted:
            if scope == 'common':
                raise ValueError('「常用精选」中没有限制题材素材，请选择「全部已审核」或更换规则。')
            scopes = ['reviewed']
        rules = [rule]
    else:
        # Give the judge several real rule/scope pairs in the first comparison.
        rules = [r for r in presets if r not in restricted]
        secrets.SystemRandom().shuffle(rules)
        # Give different kinds of work a chance before repeating a preset family.
        named = [r for r in rules if presets[r].split('·')[-1].strip() in options['note']]
        families = {presets[r].partition('·')[0].strip() for r in named}
        lead, rest = [], []
        for r in rules:
            if r in named:
                continue
            family = presets[r].partition('·')[0].strip()
            (rest if family in families else lead).append(r)
            families.add(family)
        rules = (named + lead + rest)[:6 // len(scopes)]
    pairs = [(r, s) for r in rules for s in scopes]
    if not pairs:
        raise ValueError('素材库中没有可用抽取预设。')
    return [dict(rule=r, scope=s, size=24 // len(pairs) + (i < 24 % len(pairs)))
            for i, (r, s) in enumerate(pairs)]


def plan_token_budget(options):
    budget = options.get('tokenBudget', DEFAULT_PLAN_TOKEN_BUDGET)
    if type(budget) is not int or budget <= 0:
        raise ValueError('Token 预算须为正整数。')
    return budget


def plan(root, options, status, observe, ask, oc_entries, check_stop=lambda: None):
    token_budget = plan_token_budget(options)
    manifest = json.loads((root/'idea-library.json').read_text(encoding='utf-8'))
    options = dict(options, purposes={})
    revisit = options.get('exploring')
    if revisit and not options['preset']:
        # Cards dealt before exploration stored display names only.
        matches = [r['id'] for r in manifest['rulePresets'] if r['name'] == revisit['rule']]
        if len(matches) != 1:
            raise ValueError('找不到这张牌的原预设，请重新抽牌。')
        options['preset'] = matches[0]
    # A design is opt-in, independent of the regular cast selection.
    designing = options['preset'] == DESIGN_RULE
    if designing:
        options.update(noCast=True, cast=[], randomCast=False,
                       task='单人原创角色设计。让人一眼记住角色的造型和性格。')
    random_cast = options.get('randomCast', False) and not options['noCast'] and not options['cast']
    cast_size = revisit['count'] if revisit else (0 if options['noCast'] else len(options['cast']))
    if random_cast and not revisit and not options['preset']:
        cast_size = options['randomCount']
    presets, restricted = {}, set()
    random_count = options.get('randomCount', 1)
    for preset in manifest['rulePresets']:
        rule, name = preset['id'], preset['name']
        settings = preset.get('settings', {})
        categories = settings.get('categories', {})
        if rule == DESIGN_RULE and not options['preset']:
            continue
        # Work-specific references belong to an explicitly chosen rule.
        if not options['preset'] and any(categories.get(c, {}).get('enabled')
                                        for c in ('cosplay', 'fictional', 'culture', 'styles')):
            continue
        options['purposes'][rule] = {key: slot['purpose'] for key, slot in categories.items()
                                     if slot.get('enabled') and slot.get('purpose')}
        count = settings.get('count')
        if rule == options['preset'] and count is not None:
            random_count = count
        if cast_size and count is not None and count != cast_size:
            if rule == options['preset']:
                raise ValueError(f'「{name}」需要 {count} 位角色，当前已选 {cast_size} 位。请调整角色或换个预设。')
            continue
        presets[rule] = name
        if categories.get('restricted', {}).get('enabled'):
            restricted.add(rule)
    batches = sample_batches(presets, options, restricted)
    records = [] if options['noCast'] else IdeaStore(root).ocs(oc_entries)['records']

    random_settings = {}
    if random_cast:
        count = revisit['count'] if revisit else random_count
        girls = options.get('randomGirls', False)
        names = {r['name'].strip().lower() for r in records if not girls or r['genderHint']=='girl'}
        if len(names) < count:
            raise ValueError(f'这次需要 {count} 位 OC，符合筛选的只有 {len(names)} 位。请调整人数或筛选。')
        random_settings = dict(randomCast=True, randomCount=count, randomGirls=girls)
        if options.get('swapCast'):
            excluded = set(options['swapCast'])
            if not names - excluded:
                raise ValueError('没有其他可换的 OC。可以保留角色重抽，或放宽角色筛选。')
            random_settings['avoidCast'] = list(excluded)
            random_settings['otherCast'] = options.get('otherCast', [])
    events, ranges = [], {}
    calls = spent = refill_steps = 0
    def record(entries):
        events.extend(entries)
        observe(list(events))

    def execute(round_no, branch, **operation):
        check_stop()
        result = engine(root, dict(cast=options['cast'], noCast=options['noCast'], records=records,
                                   roleSources=options.get('roleSources', {}),
                                   note=options['note'], **random_settings, **({'exploring': revisit} if revisit else {}), **operation))
        ranges.update(result.get('ranges', {}))
        record(dict(e, round=round_no, branch=branch) for e in result['events'])
        if result.get('error'):
            raise ValueError(result['error'])
        return result

    def decide(stage, instruction, data, schema, validate, *, max_output, reserve=True):
        nonlocal calls, spent, refill_steps
        repaired = False
        label = stage
        while True:
            check_stop()
            prompt_size = 100 + estimate_tokens(instruction + json.dumps([data,schema],ensure_ascii=False,separators=(',',':')))
            # Leave a request and room for the final commission before starting optional work.
            future = max(1, refill_steps) if reserve else 0
            remaining = token_budget - spent - prompt_size
            if future:
                remaining -= WRITING_RESERVE + 1800 * (future - 1)
            if calls + future >= MAX_PLAN_CALLS or remaining < 1000:
                message = ('剩余请求次数不足，停止本步。' if calls + future >= MAX_PLAN_CALLS else
                           f'本批剩余 Token 预算不足（上限 {token_budget:,}）。可在「抽牌设置」中调高预算。')
                record([dict(kind='budget',branch=0,message=message)])
                raise PlanLimit(message)
            status(label)
            event = dict(kind='model', branch=0, stage=label, requestedStream=options.get('plannerStream',False))
            def dispatched():
                nonlocal calls
                calls += 1
                record([event])
            def received(response):
                nonlocal spent
                usage = response.get('usage') or dict(inputTokens=prompt_size,
                    outputTokens=estimate_tokens(response['text']),estimated=True)
                spent += usage['inputTokens'] + usage['outputTokens']
                event['usage'] = usage
                observe(list(events))
            ceiling = min(remaining, max_output)
            try:
                answer = ask(instruction, data, schema, attempts=1, on_request=dispatched,
                             on_response=received, max_output=ceiling)
            except ModelReplyError as err:
                problem = str(err)
                usage = event.get('usage', {})
                if not usage.get('estimated') and usage.get('outputTokens',0) >= ceiling:
                    raise ModelReplyError(f'{stage}用完了输出额度，未返回完整结果。可调低模型的思考强度。') from err
            else:
                try:
                    check_stop()
                    result = validate(answer)
                    if reserve and refill_steps:
                        refill_steps -= 1
                    return result
                except ValueError as err:
                    problem = str(err)
            if repaired:
                raise ModelReplyError(f'{stage}未完成：{problem}（本步格式校正机会已用完）')
            repaired = True
            label = '校正' + stage
            instruction += '\n上次回复需要修正：' + problem

    status('正在根据这张牌重新构思' if revisit else '正在本地抽取首批 24 组候选')
    pool = execute(1, 0, batches=batches)['cards']
    approved = {}

    def can_refill():
        # Budget for a complete comparison and writing, including any OC check.
        nonlocal refill_steps
        steps = 2 + int(any(v['card']['characters'] for v in pool))
        if calls + steps + 1 > MAX_PLAN_CALLS or spent + WRITING_RESERVE + 1800 * steps > token_budget:
            record([dict(kind='budget',branch=0,message='剩余额度不够完成补抽和复审，停止补抽。')])
            return False
        refill_steps = steps
        return True

    try:
        select_combinations(pool, options, presets, execute, decide, record, status, ranges, batches, approved, can_refill)
    except PlanLimit:
        if not approved:
            raise
    except ModelReplyError as err:
        if not approved:
            raise
        record([dict(kind='budget', branch=0, message=f'补抽未完成，保留先前入选的方案。{err}')])

    def finish(drafts):
        cards, taken = [], set(options.get('avoidTitles', []))
        for key in order:
            result = approved[key]
            draft = drafts[key]
            v = result['variant']
            names = [draft['title'].strip(), draft['shortTitle'].strip()]
            names.extend(t['label'] for t in reversed(v['card']['tokens']))
            title = next((n for n in names if 1 <= len(n) <= 5 and n not in taken), '方案 ' + key)
            taken.add(title)
            sources = {t['id']: t['sourceLabel'] for t in v['card']['tokens'] if t.get('sourceLabel')}
            opening = draft.get('opening', '').strip()
            if options['note'] and not opening:
                raise ValueError(f'{key} 请在 opening 写出融入用户要求的首句。')
            look = draft.get('look', '').strip()
            if designing and not look:
                raise ValueError(f'{key} 请在 look 写出角色造型。')
            body = draft['brief'].strip()
            if not body:
                raise ValueError(f'{key} 请填写完整的中文委托。')
            brief = ''.join((opening + look + body).splitlines())
            branch = KEYS.index(key)+1
            cards.append(dict(id=uuid.uuid4().hex, title=title, brief=brief, sourceBrief=brief,
                characters=v['card']['characters'], count=v['card']['count'],
                origin=dict(rule=v['rule'], scope=v['scope'], note=options['note'],
                            **({'sceneSources':sources} if sources else {}),
                            **({'randomGirls': v['card']['girlsOnly']} if 'girlsOnly' in v['card'] else {}),
                            categories={t['id']: t.get('categoryId') for t in v['card']['tokens']}),
                materials=material_list(v['card']['tokens']), supplements=[r['label'] for r in v['related']],
                reason=draft['reason'].strip() or result['reading'], rule=presets[v['rule']], scope=SCOPE_NAMES[v['scope']],
                audit={'branch':branch, 'initial':result['initial'], 'variant':result['number'],
                       'approvedRound':result['round']}))
        return cards

    draft_type = object_type(**({'opening': TEXT} if options['note'] else {}),
                             **({'look': TEXT} if designing else {}),
                             brief=TEXT, title=TEXT, shortTitle=TEXT, reason=TEXT)
    order = {key: draft_type for key in KEYS if key in approved}
    instruction = (
        '把每张牌写成单独发给插画师的中文委托 brief。写词助手只会收到正文和已有的角色原词。'
        '正文自然交代指定人数，互动的配角也算。多出的角色放到画外。'
        '把“关键画面”写成自然的一小段，保留打动人的地方和原有取景。换人时点名，动作和对象要分清。'
        '对照采用的素材，点明此刻做的事和流露的神情。手势可以简写，别漏了动作本身。'
        '影响意思的数量、品种和款式要认得出。让姿态、表情和光色落在同一瞬间。'
        '把联想融进画面。“看画时的感受”只提示情绪和主题，别从中添加动作。'
        '素材名旁的英文仅供辨义。术语写成看得见的形状、方向或动作，不附译名。'
        '站在镜头的位置写，能看见才写对视，够得着才写接触。闭眼时保留朝向和神情，别写在看什么。'
        '重要的动作留在画内，别逐指摆位。相同的细节写一次就够。通常约百字，不写检查结论。'
        '只给确定画法，别写备选或删改说明。不列标签，不另加媒介或画风。预设仅供参考。'
        'title 取画中可见的细节，写自然的两到四字短语，另给两字备用名 shortTitle。'
        'reason 用一句口语点出画里最动人的地方，只根据 brief，不另编情节或夸技法。')
    if any(a['variant']['card']['characters'] for a in approved.values()):
        instruction += ('本张角色栏的姓名和代词为准，笔记里叫错的要改正。'
                        '代词提示不属于姓名。单人点名后自然省略主语，多人换人时直接用名字。角色校订优先于试排细节，只写落实后的画面。'
                        '助手另有完整原词。角色校订只补有变化的地方，已有造型写到与眼前这件事有关就够了。'
                        '有造型变化才写这次谁换穿或新添了什么，它怎样参与画面。保持角色身份。')
    if designing:
        instruction += ('单人原创角色设计，每张设计一个不同的人。look 直接写出发型发色、脸部辨识点、衣装轮廓和配色。'
                        '草稿缺的造型由你设计。brief 接着用一个人就能做的习惯动作显出性格和生活，造型清楚，其他人物留在画外。')
    if options['note']:
        parts = 'opening、look、brief' if designing else 'opening 和 brief'
        instruction += (f'用户要求优先于所有笔记。每张委托由 {parts} 连写成一段。opening 是正文第一句，'
                        '自然带出用户指定的主题、内容和限制，保留专名，允许少量改写，不复述请求口吻。'
                        '用户明确说不要的内容也要写清。brief 接着往下写，只补充前文还没写过的画面细节，不从头再讲一遍。')
    cards = decide('为已选定的素材写牌', instruction,
        {'已选定': {k: writing_context(a, presets, use_preset_hint=not options['note']) for k, a in approved.items()},
         '用户要求':options['note']},
        object_type(**order), finish, max_output=3800, reserve=False)

    for card in cards:
        audit = card['audit']
        audit['roleSources'] = [f"{c['displayName']} · {c['sourceLabel']}"
                                for c in card['characters'] if c.get('sourceLabel')]
        audit['events'] = [e for e in events if e['branch'] in (0,audit['branch'])]
    return cards


def writer_context(brief, cast):
    # Only the current commission and the named OC originals go to the writer.
    context = {'brief': brief}
    if cast:
        context['characters'] = [dict(displayName=c['displayName'], prompt=c['prompt']) for c in cast]
    return context


def write_scene(context, ask, *, semantic_blocks=False):
    instruction = ('将已确认的创作要求写成一张插画的提示词。这里仅交付启动器指定的 JSON 字段。'
        'framing 选择画面需要的比例。启动器会另行应用画风串和质量预设，请勿在这些字段里重复或填入占位符。'
        '使用独立角色栏。所有提示词字段都按写词预设的语言要求填写，角色动作也与主提示词同语种，画中文字按委托原文保留。'
        'prompt 写人数、构图、场景、光照及简短的相对位置或互动关系；'
        '各人的姿势、动作、表情、视线、持物及交互前缀写在对应角色栏。prompt 里不写 Character N: 分段。')
    annotations = {}
    if semantic_blocks:
        # Bundled semantic presets omit labels for empty fields.
        annotations['blocks'] = dict(object_type(positive=array(TEXT), negative=array(TEXT)), required=[])
        instruction += ('\n按预设的语义分块规则分行。画面和每个角色各自填写 blocks。'
            'positive 依次标注本对象 prompt 或 direction 的每个非空行，negative 对应 negative 或 negative_prompt。'
            '每行一个“类别·短名”标签，可按预设追加图标名。类别为角色、场景、画风或其它，空字段可省略对应标签。'
            '只标注本次写的词，不标注库内原词。标签不要写进提示词。')
    cast = context.get('characters', [])
    if cast:
        slots = [f'Character {i}' for i in range(1, len(cast)+1)]
        instruction += ('\n本牌已有 OC。启动器将按顺序直接写入库内角色原词。'
            '除用户明确要求的造型变化外，外貌以 characters 中该形态的 prompt 为准。'
            '若委托把配饰误写成身体特征，按原词处理；镜头外的特征不写成可见动作或构图要点。'
            '按 displayName 对应委托中的人物，按 characters 的顺序填写 role_details。'
            'direction 是追加到角色原词后的绘图提示词，只写本次表演或委托要求的造型变化。'
            'negative_prompt 填该角色单独需要排除的内容，没有就留空。')
        role = object_type(direction=TEXT, negative_prompt=TEXT, **annotations)
        schema = object_type(framing=FRAMING, negative=TEXT,
                             role_details=object_type(**dict.fromkeys(slots, role)), prompt=TEXT,
                             **annotations)
        words = ask(instruction, context, schema, recover_fields=True)
        details = words.pop('role_details')
        words['characters'] = []
        for slot, character in zip(slots, cast):
            role = details[slot]
            prompt = character['prompt']
            direction = role['direction'].strip()
            if direction:
                prompt += ('\n' if prompt and not prompt.endswith('\n') else '') + direction
            row = dict(prompt=prompt, negative_prompt=role['negative_prompt'])
            if semantic_blocks:
                row['blocks'] = role['blocks']
            words['characters'].append(row)
    else:
        instruction += '\n自由角色的外貌、服装和当次表演写入各自的 characters[].prompt，角色负词写入对应的 negative_prompt；无人场景填空数组。'
        role = object_type(prompt=TEXT, negative_prompt=TEXT, **annotations)
        schema = object_type(framing=FRAMING, negative=TEXT, prompt=TEXT,
                             characters=array(role), **annotations)
        words = ask(instruction, context, schema, recover_fields=True)
    return words


SIZES = {'portrait': (832, 1216), 'landscape': (1216, 832), 'square': (1024, 1024)}


def card_style(card, styles):
    style = next((s for s in styles if s['id']==card.get('style')), None)
    if style is None and card.get('style'):
        matches = [s for s in styles if s['name']==card['styleName']]
        if len(matches)!=1: raise ValueError('本牌的画风已删除或重名，请先核对画风库。')
        style = matches[0]
    return style


def scene_request(context, cast, ask, style, *, semantic_blocks=False):
    words = write_scene(context, ask, semantic_blocks=semantic_blocks)
    req = dict(prompt=words['prompt'],negative_prompt=words['negative'],characters=words['characters'])
    # Plana inserts the current original from the form ID at generation time.
    for i,c in enumerate(req['characters']):
        if cast: c['prompt']=c['prompt'].removeprefix(cast[i]['prompt']).strip()
    def repair(brief, fields):
        return ask('仅修改列出的字段，去除画师名称及风格串，保留本次动作、构图与光照。',
                   {'委托':brief,'待修字段':fields},object_type(**dict.fromkeys(fields,TEXT)),recover_fields=True)
    fields = [req, *req['characters']]
    originals = [(c['prompt'], c['negative_prompt']) for c in fields]
    prepare_scene_fields(req,[dict(id=k,content=v) for k,v in zip(STYLE_IDS,(style['positive'],style['negative']))] if style else [],context,repair,allow_empty_roles=bool(cast))
    if semantic_blocks:
        # Repaired fields can have different lines. Never attach stale labels.
        req['blocks'] = words['blocks']
        for c, (pos, neg) in zip(fields, originals):
            if pos != c['prompt']:
                c['blocks']['positive'] = []
            if neg != c['negative_prompt']:
                c['blocks']['negative'] = []
    roles=[]
    for i,c in enumerate(req['characters']):
        role={'positive':c['prompt'],'negative':c['negative_prompt']}
        if semantic_blocks: role['blocks'] = c['blocks']
        if cast: role.update(formId=cast[i].get('entryId') or cast[i].get('id'),name=cast[i]['displayName'],owner=cast[i].get('owner',''))
        roles.append(role)
    scene = dict(prompt=req['prompt'], negative=req['negative_prompt'], characters=roles,
                 framing=words['framing'])
    if semantic_blocks: scene['blocks'] = req['blocks']
    return scene


EXPLORATIONS = {
    'reframe': '保持这一情境、人物动作和画意，换一个更能让人感受到它的机位、取景或空间安排。',
    'mood': '只提取原画面的光色、氛围或表现方式，换一个情境，不沿用旧情节和道具清单。',
    'keep': '围绕这次指定保留的素材重新构思，不必沿用以前的画面。',
    'bold': '想传达的主题或情感不变，另找一种一眼能懂的表达。',
    'fresh': '',
}


def exploration_options(card, body, settings):
    mode = body.get('mode')
    change_cast = mode == 'recast'
    if change_cast:
        if not card['characters'] or 'randomGirls' not in card.get('origin', {}):
            raise ValueError('只可为随机出场的 OC 换人。')
        mode = 'fresh'
    if mode not in EXPLORATIONS:
        raise ValueError('请选择探索方式。')
    ids = body.get('keep', []) if mode == 'keep' else []
    if mode == 'keep' and (not ids or not set(ids) <= {m['id'] for m in card['materials']}):
        raise ValueError('请从当前牌中选择要保留的素材。')
    origin = card.get('origin', {})
    scope = origin.get('scope') or next((k for k, name in SCOPE_NAMES.items() if name == card['scope']), None)
    if not scope:
        raise ValueError('找不到这张牌的原素材范围。')
    explore = {}
    if mode != 'fresh':
        explore['方式'] = EXPLORATIONS[mode]
    if mode in ('reframe', 'mood', 'bold'):
        explore['原画面参考'] = card['brief']
    if ids:
        explore['指定保留'] = [m['label'] for m in card['materials'] if m['id'] in ids]
    scenes = {m['id']: m['label'] for m in card['materials'] if m['id'] in origin.get('sceneSources', {})}
    casting = {}
    if change_cast:
        casting = dict(randomCast=True, randomCount=card['count'], randomGirls=origin['randomGirls'],
                       swapCast=[c['name'].strip().lower() for c in card['characters']])
    return dict(planner=settings.get('planner', ''), plannerStream=settings.get('plannerStream', False),
                tokenBudget=plan_token_budget(settings),
                roleSources=settings.get('roleSources', {}),
                preset=origin.get('rule', ''), scope=scope, note=origin.get('note', ''),
                cast=[] if change_cast else [c['id'] for c in card['characters']], noCast=not card['characters'],
                **casting,
                explore=explore, exploring=dict(rule=card['rule'], count=card['count'], mode=mode, keep=ids,
                    materials=card['materials'], categories=origin.get('categories', {}), scenes=scenes))


class PlanStopped(Exception):
    pass


class Studio:
    def __init__(self, root, ask, writer, native):
        self.writer,self.native=writer,native
        self.ask = ask
        self.root = root
        self.path = root/'.data-work'/'constellation-session.json'
        self.lock = threading.RLock()
        self.stop = threading.Event()
        self.model_error = False
        self.state = json.loads(self.path.read_text(encoding='utf-8')) if self.path.exists() else {'phase':'idle','cards':[]}
        if 'options' in self.state:
            self.state['options'].setdefault('tokenBudget', DEFAULT_PLAN_TOKEN_BUDGET)
        bind_covers(self.state['cards'])
        if self.state['phase'] in ('planning','drawing'):
            self.update(phase='error', message='上次任务已中断。若已提交绘制，请先在启动器画廊核对。')

    def update(self, *, avoid_cover=None, **changes):
        with self.lock:
            if 'cards' in changes:
                bind_covers(changes['cards'], avoid=avoid_cover)
            self.state.update(changes)
            self.path.parent.mkdir(exist_ok=True)
            temp = self.path.with_suffix('.tmp')
            temp.write_text(json.dumps(self.state, ensure_ascii=False),encoding='utf-8')
            temp.replace(self.path)

    def public(self):
        with self.lock:
            s = copy.deepcopy(self.state)
            if self.model_error and s['phase'] == 'error':
                s['modelError'] = True
        for card in s['cards']:
            card['cast'] = [c['displayName'] for c in card['characters']]
            card['castIds'] = [c.get('entryId') or c.get('id') for c in card['characters']]
            if any(c.get('preview') for c in card['characters']):
                card['castPreviews'] = [c.get('preview') for c in card['characters']]
            del card['characters']
            card.pop('sceneCache', None)
            card.pop('imagePath',None)
            previous = card.pop('previous', None)
            if previous:
                card['previousId'] = previous['id']
        return s

    def start(self, action, body, oc_entries=None, styles=()):
        with self.lock:
            if action == 'stop-plan':
                if self.state['phase'] == 'planning':
                    self.stop.set()
                    # Release the desk now. The outstanding model call may
                    # finish later, but it no longer owns this session.
                    self.update(phase='ready' if self.state['cards'] else 'idle',
                                stopping=False, active=None, message='已停止抽牌')
                    return dict(self.public(), cancelled=True)
                return self.public()
            if self.state['phase'] in ('planning','drawing'):
                raise ValueError('已有进行中的任务。')
            available = self.state['cards']
            if action in ('set-style', 'set-ratio'):
                card = next((c for c in available if c['id']==body['id']), None)
                if not card:
                    raise ValueError('请选择当前批次的牌。')
                if action == 'set-style':
                    card.update(style=body['style'], styleName=body['styleName'])
                else:
                    if body.get('ratio') not in ('auto', 'canvas', *SIZES):
                        raise ValueError('请选择有效的画面比例。')
                    card['ratio'] = body['ratio']
                self.update()
                return self.public()
            if action=='edit':
                card = next((c for c in available if c['id']==body.get('id')), None)
                brief = str(body.get('brief','')).strip()
                if not card or not brief: raise ValueError('请选择当前方案并填写创作要求。')
                card['brief'] = brief
                self.update()
                return self.public()
            if action in ('explore', 'switch'):
                original = next((c for c in available if c['id'] == body.get('id')), None)
                if not original:
                    raise ValueError('请选择当前的一张牌。')
                source = dict(original, brief=str(body.get('brief', '')).strip() or original['brief'])
                if action == 'switch':
                    other = source.pop('previous', None)
                    if not other:
                        raise ValueError('当前没有上一版。')
                    other['previous'] = source
                    available[available.index(original)] = other
                    self.update(cards=available, phase='ready', message='已切换这张牌的版本。', runEvents=[])
                    return self.public()
                options = exploration_options(source, body, self.state.get('options', {}))
                if body.get('mode') in ('fresh', 'recast'):
                    options['avoidBriefs'] = [c.get('sourceBrief') or c['brief'] for c in available]
                    options['avoidTitles'] = [c['title'] for c in available]
                if body.get('mode') == 'recast':
                    options['otherCast'] = [r['name'].strip().lower() for c in available if c is not original for r in c['characters']]
            if action in ('plan','options'):
                options = {key: str(body.get(key,'')).strip() for key in ('preset','scope','note','planner','writer')}
                options['tokenBudget'] = plan_token_budget(body if 'tokenBudget' in body else self.state.get('options', {}))
                if 'roleSources' in body:
                    options['roleSources'] = body['roleSources']
                options.update(plannerStream=body.get('plannerStream') is True, cast=body.get('cast',[]), noCast=bool(body.get('noCast')))
                if not isinstance(options['cast'],list) or len(options['cast'])>6:
                    raise ValueError('每次可选最多六位角色。')
                options.update(randomCast=body.get('randomCast') is True, randomGirls=body.get('randomGirls') is True,
                               randomCount=body.get('randomCount', 1))
                if type(options['randomCount']) is not int or not 1 <= options['randomCount'] <= 6:
                    raise ValueError('随机 OC 人数应为 1 到 6 人。')
                if action=='options':
                    self.update(options=options)
                    return self.public()
            if action in ('plan', 'explore'):
                # A subsequent draw must never clear a previous draw's stop.
                stop = self.stop = threading.Event()
                def check_stop():
                    if stop.is_set():
                        raise PlanStopped()
                def publish(**changes):
                    with self.lock:
                        check_stop()
                        # The planner later fills in usage on its own events.
                        self.update(**copy.deepcopy(changes))
                if action == 'plan':
                    self.state['options'] = options
                self.update(runEvents=[],stopping=False,phase='planning',message='正在读取词库并选择抽取规则',active=body.get('id') if action=='explore' else None)
                def work():
                    def ask(*args, **kwargs):
                        check_stop()
                        return self.ask(*args, model=options['planner'], stream=options['plannerStream'], **kwargs)
                    cards = plan(self.root, options, lambda message: publish(message=message),
                                 lambda events: publish(runEvents=events), ask, oc_entries, check_stop)
                    with self.lock:
                        check_stop()
                        if action == 'explore':
                            replacement, = cards
                            source.pop('previous', None)
                            replacement.update(previous=source, ratio=source.get('ratio','auto'))
                            if 'randomGirls' in source.get('origin', {}):
                                replacement['origin']['randomGirls'] = source['origin']['randomGirls']
                            if source.get('style'):
                                replacement.update(style=source['style'], styleName=source['styleName'])
                            available[available.index(original)] = replacement
                            self.update(cards=available, avoid_cover=source['coverId'], active=None,
                                        phase='ready', message='已重新构思这张牌，可切回上一版。')
                            return
                        self.update(cards=cards,recalled=None,phase='ready',message='三张方案已就绪。' if len(cards)==3
                                    else f'选定 {len(cards)} 张牌，其余方向在当前条件下没有选到满意组合。')
            elif action in ('draw', 'write', 'preview-writer'):
                card = next((c for c in available if c['id'] == body.get('id')), None)
                brief = str(body.get('brief', '')).strip()
                if not card or not brief:
                    raise ValueError('请选择当前方案并填写创作要求。')
                drawing = action == 'draw'
                if drawing and card.get('imagePath') and body.get('redraw') is not True:
                    raise ValueError('该牌已出图，请使用「再画一张」。')
                preset = body['writerPreset']
                writer = preset.get('writer', self.state.get('options', {}).get('writer', ''))
                context = writer_context(brief, card['characters'])
                # Include the stable OC source as well as the visible commission in the cache key.
                sources = [(c.get('entryId') or c.get('id'), c.get('owner')) for c in card['characters']]
                key = hashlib.sha256(json.dumps([context, sources, writer, preset], sort_keys=True).encode()).hexdigest()
                cached = card.get('sceneCache', {})
                reuse = cached.get('key') == key
                if action == 'preview-writer':
                    return dict(input=context, reuse=reuse)

                style = card_style(card, styles)
                card['brief'] = brief
                self.update(active=card['id'], phase='drawing',
                            message='正在应用已缓存的提示词' if reuse else f"正在写词 · {preset['name']}")

                agy_sent = False

                def write(instruction, data, schema, **kwargs):
                    nonlocal agy_sent
                    if isinstance(writer, str) and writer.startswith('agy:'):
                        if agy_sent:
                            raise ModelReplyError('本张卡已请求过 Antigravity，请检查写词结果后手动重试。')
                        agy_sent = True
                        kwargs.update(attempts=1, recover_fields=False)
                    system = '\n\n'.join(filter(None, (preset['text'], preset.get('apiSupplement'), instruction)))
                    return self.writer(system, data, schema, model=writer, **kwargs)

                def work():
                    scene = cached['scene'] if reuse else scene_request(
                        context, card['characters'], write, style, semantic_blocks=preset.get('semanticBlocks') is True)
                    ratio = card.get('ratio', 'auto')
                    width, height = (None, None) if ratio == 'canvas' else SIZES[
                        scene['framing'] if ratio == 'auto' else ratio]
                    # Save before contacting the canvas. Changing it during writing can
                    # cancel this single-use submission without losing the model reply.
                    with self.lock:
                        card.update(sceneCache=dict(key=key, scene=scene), writerPresetName=preset['name'],
                                    written=dict(brief=brief, **scene))
                        self.update(message='正在准备画布')
                    # A remote form may have no local copy. Bind its original
                    # text only on the private canvas pipe, never by name.
                    roles = copy.deepcopy(scene['characters'])
                    for role, original in zip(roles, card['characters']):
                        if original.get('sourceId', 'local') != 'local':
                            role['libraryForm'] = dict(positive=original['prompt'], negative=original.get('negative', ''),
                                                       preview=original.get('preview'))
                    prepared = self.native(dict(op='prepare', mode=action, cardId=card['id'],
                        section=card['title'], blocks=scene.get('blocks'),
                        styleId=style['id'] if style else None,
                        prompt=scene['prompt'], negative=scene['negative'], characters=roles,
                        width=width, height=height, canvasId=body.get('canvasId'),
                        newCanvas=body.get('newCanvas') is True))
                    with self.lock:
                        card['written'].update(prepared.get('preview', {}))
                        self.update(message=f"绘制原图 · 预计 {prepared['estimatedAnlas']} Anlas"
                                    if drawing else '正在填入画布')
                    result = self.native(dict(op='draw' if drawing else 'fill', id=prepared['id']))
                    with self.lock:
                        if drawing:
                            card.update(drawnStyleName=prepared.get('style') or '无画风',
                                        imagePath=result['image'], image=card['id'], imageLabel='原图已保存',
                                        imageRevision=uuid.uuid4().hex,
                                        imageWidth=card['written'].get('width'),
                                        imageHeight=card['written'].get('height'))
                        card['canvasId'] = result.get('canvasId')
                        self.update(phase='ready', message='绘制完成' if drawing else '提示词已填入画布', active=None)
            else:
                raise ValueError('未知星座卡操作。')
            def worker():
                try:
                    work()
                except Exception as exc:
                    with self.lock:
                        if action in ('plan', 'explore') and stop.is_set():
                            return
                        elif isinstance(exc, NoSelection):
                            previous = '当前显示上次的牌。' if self.state['cards'] else ''
                            self.update(phase='empty', message=previous+str(exc), active=None)
                        else:
                            message = str(exc) or type(exc).__name__
                            self.model_error = isinstance(exc, ModelReplyError)
                            if action in ('plan', 'explore') and self.state['cards']:
                                message = '本次抽牌未完成，当前显示上次的牌。' + message
                            self.update(phase='error',message=message,active=None)
            self.model_error = False
            threading.Thread(target=copy_context().run, args=(worker,), daemon=True).start()
            return self.public()

    def image(self, ident):
        with self.lock:
            available = self.state['cards']
            path = next((c.get('imagePath') for c in available if c['id']==ident), None)
        return Path(path) if path else None
