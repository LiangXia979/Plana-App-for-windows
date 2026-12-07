"""Two-phase Idea workflow: choose a brief before granting the launcher a draw."""
import base64
import copy
import json
import secrets
import subprocess
import threading
import uuid
from pathlib import Path

from constellation_clients import HIDDEN, TEXT, ModelReplyError, array, object_type
from constellation_prompts import STYLE_IDS, prepare_scene_fields
from constellation_selection import CAST_GUIDANCE, KEYS, select_combinations
from idea_store import IdeaStore

SCOPE_NAMES = {'common': '常用精选', 'reviewed': '全部已审核'}
DRAFT = object_type(title=TEXT, brief=TEXT, reason=TEXT)
FRAMING = {'type':'string','enum':['portrait','landscape','square']}



def material_list(tokens):
    return [{'id': t['id'], 'label': t['label']} for t in tokens]


def cast_ids(card):
    return [c['id'] for c in card['characters']]


def form_profiles(casts):
    return {c['id']: {'形态': c['displayName'], '设定原词': c['prompt']} for cast in casts for c in cast}


def writing_context(key, variant):
    card = variant['card']
    tokens = card['tokens']
    return {'人数': card['count'], '角色': cast_ids(card), '来源': [
        {'编号': f'{key}{i}', '名称': item['label'], '类型': '抽取' if i <= len(tokens) else '联想',
         '由预设指定': bool(item.get('requiredBy'))}
        for i, item in enumerate(tokens + variant['related'], 1)]}


def resolve_sources(refs, variant, context):
    tokens = variant['card']['tokens']
    index = {row['编号']: i for i, row in enumerate(context['来源'])}
    slots = []
    for ref in dict.fromkeys(refs):
        if ref not in index:
            raise ValueError(f'「{ref}」不在本牌的来源中。可选编号为 {", ".join(index)}。')
        slots.append(index[ref])
    used = [tokens[i] for i in slots if i < len(tokens)]
    supplements = [variant['related'][i-len(tokens)] for i in slots if i >= len(tokens)]
    if not used or any(t.get('requiredBy') and t not in used for t in tokens):
        raise ValueError('创作要求至少使用一项抽取素材，并体现所有必选项。')
    return used, supplements


def engine(root, args, script='constellation_engine.cjs'):
    p = subprocess.run(['node', str(Path(__file__).with_name(script)), str(root)],
        input=json.dumps(args, ensure_ascii=False), capture_output=True, encoding='utf-8',
        timeout=120, creationflags=HIDDEN)
    if p.returncode:
        raise ValueError(p.stderr.strip()[:500] or '抽取失败')
    return json.loads(p.stdout)


def sample_batches(presets, options):
    rule, scope = options['preset'], options['scope']
    if (rule and rule not in presets) or (scope and scope not in SCOPE_NAMES):
        raise ValueError('选定的预设或素材范围已失效。')
    scopes = [scope] if scope else list(SCOPE_NAMES)
    if rule:
        rules = [rule]
    else:
        # Give the judge several real rule/scope pairs in the first comparison.
        rules = secrets.SystemRandom().sample(list(presets), len(presets))
        rules.sort(key=lambda r: presets[r].split('·')[-1].strip() not in options['note'])
        rules = rules[:6 // len(scopes)]
    pairs = [(r, s) for r in rules for s in scopes]
    if not pairs:
        raise ValueError('素材库中没有可用抽取预设。')
    return [dict(rule=r, scope=s, size=24 // len(pairs) + (i < 24 % len(pairs)))
            for i, (r, s) in enumerate(pairs)]


def plan(root, options, status, observe, ask, oc_entries, check_stop=lambda: None):
    manifest = json.loads((root/'idea-library.json').read_text(encoding='utf-8'))
    presets = {p['id']: p['name'] for p in manifest['rulePresets']}
    batches = sample_batches(presets, options)
    records = [] if options['noCast'] else IdeaStore(root).ocs(oc_entries)['records']

    events = []
    def record(entries):
        events.extend(entries)
        observe(list(events))

    def execute(round_no, branch, **operation):
        check_stop()
        result = engine(root, dict(cast=options['cast'], noCast=options['noCast'], records=records, **operation))
        record(dict(e, round=round_no, branch=branch) for e in result['events'])
        if result.get('error'):
            raise ValueError(result['error'])
        return result

    def decide(stage, instruction, data, schema, validate, *, recover_format=None):
        repaired = False
        label = stage
        while True:
            check_stop()
            status(label)
            def dispatched():
                record([dict(kind='model', branch=0, stage=label,requestedStream=options.get('plannerStream',False))])
            try:
                answer = ask(instruction, data, schema, attempts=1, on_request=dispatched)
            except ModelReplyError as err:
                if recover_format and (err.complete or repaired):
                    check_stop()
                    return recover_format(err.complete)
                problem = str(err)
                if repaired:
                    raise ModelReplyError(f'{stage}未完成：{problem}（本步格式校正机会已用完）',
                                          complete=err.complete) from err
            else:
                try:
                    check_stop()
                    return validate(answer)
                except ValueError as err:
                    problem = str(err)
            if repaired:
                raise ValueError(f'{stage}未完成：{problem}（本步格式校正机会已用完）')
            repaired = True
            label = '校正' + stage
            instruction += '\n上次回复需要修正：' + problem

    status('正在本地抽取首批 24 组候选')
    pool = execute(1, 0, batches=batches)['cards']
    approved = select_combinations(pool, options, presets, execute, decide, record, status)
    def finish(drafts):
        cards = []
        for key in order:
            result = approved[key]
            draft = drafts[key]
            v = result['variant']
            title, brief = draft['title'].strip(), draft['brief'].strip()
            if not brief:
                raise ValueError(f'{key} 请填写创作要求。')
            branch = KEYS.index(key)+1
            cards.append(dict(id=uuid.uuid4().hex, title=title, brief=brief, sourceBrief=brief,
                characters=v['card']['characters'], count=v['card']['count'],
                materials=material_list(v['card']['tokens']), supplements=[r['label'] for r in v['related']],
                reason=draft['reason'].strip() or result['reason'], rule=presets[v['rule']], scope=SCOPE_NAMES[v['scope']],
                audit={'branch':branch, 'initial':result['initial'], 'variant':result['number'],
                       'approvedRound':result['round'], 'events':[e for e in events if e['branch'] in (0,branch)]}))
        return cards

    order = {key: DRAFT for key in KEYS if key in approved}
    cards = decide('为已选定的素材写牌',
        '素材已确认满意，请为每组写一个不同的画面。每张独立起一个完整的一至五字短标题。'
        'brief 是给绘图 AI 的独立中文艺术委托，要让本组每项选定素材在画面中发挥具体作用，写清构图、可见动作、空间和照明。'
        '沿用核准的画面、素材表现和角色位置。角色校订优先于试排细节；把校订与具体的小改落实在委托里。'
        'reason 用一句话概括实际的选择依据，和最终画面一致。正文只描述画面。' + CAST_GUIDANCE,
        {'用户要求':options['note'],
         '角色资料':form_profiles(a['variant']['card']['characters'] for a in approved.values()),
         '已选定': {k: {
             '已核准的画面': a['scene'], '必选素材的画面表现': a['rendering'],
             '角色位置': a['staging'], **({'角色校订': a['castNote']} if a['castNote'] else {}),
             '选择依据': a['reason'], **writing_context(k, a['variant']),
         } for k, a in approved.items()}},
        object_type(**order), finish)

    taken = set()
    rename = {}
    for key, card in zip(order, cards):
        title = card['title']
        if 1 <= len(title) <= 5 and title not in taken:
            taken.add(title)
        else:
            rename[key] = card
    if rename:
        def choose_names(proposals):
            used = taken.copy()
            names = {}
            for key, pair in proposals.items():
                options = (pair['first'].strip(), pair['second'].strip())
                name = next((text for text in options if 1 <= len(text) <= 5 and text not in used), None)
                if name is None:
                    raise ValueError(f'{key} 需要一个与其他牌不同的完整短标题，最多五字。')
                names[key] = name
                used.add(name)
            return names

        names = decide('为需要改名的牌重拟标题',
            '根据每张已经完成的画面重新起名，只返回标题。各拟两个不同的二至四字中文短标题，最多五字。'
            '抓住有辨识度的动作或意象；不要截取旧标题的前几个字。避开已有牌名。',
            {'已有牌名': sorted(taken), '待命名的画面': {k: c['brief'] for k, c in rename.items()}},
            object_type(**dict.fromkeys(rename, object_type(first=TEXT, second=TEXT))), choose_names)
        for key, title in names.items():
            rename[key]['title'] = title
    return cards


def write_scene(context, ask):
    instruction = ('将已确认的创作要求写成一张插画的提示词。这里仅交付启动器指定的 JSON 字段。'
        'framing 选择画面需要的比例。启动器会另行应用画风串和质量预设，请勿在这些字段里重复或填入占位符。'
        '使用独立角色栏。prompt 写人数、构图、场景、光照及简短的相对位置或互动关系；'
        '各人的姿势、动作、表情、视线、持物及交互前缀写在对应角色栏。prompt 里不写 Character N: 分段。')
    cast = context['characters']
    if cast:
        slots = [f'Character {i}' for i in range(1, len(cast)+1)]
        instruction += ('\n本牌已有 OC。启动器将按顺序直接写入库内角色原词。'
            '除用户明确要求的造型变化外，外貌以 characters 中该形态的 prompt 为准。'
            '若委托把配饰误写成身体特征，按原词处理；镜头外的特征不写成可见动作或构图要点。'
            '按角色编号填写 role_details。direction 只写本次该角色的表演或明确要求的造型变化，'
            '启动器会把这行追加在原词后面。negative_prompt 填该角色单独需要排除的内容，没有就留空。')
        role = object_type(direction=TEXT, negative_prompt=TEXT)
        schema = object_type(framing=FRAMING, negative=TEXT,
                             role_details=object_type(**dict.fromkeys(slots, role)), prompt=TEXT)
        words = ask(instruction, context, schema, recover_fields=True)
        details = words.pop('role_details')
        words['characters'] = []
        for slot, character in zip(slots, cast):
            role = details[slot]
            prompt = character['prompt']
            direction = role['direction'].strip()
            if direction:
                prompt += ('\n' if prompt and not prompt.endswith('\n') else '') + direction
            words['characters'].append(dict(prompt=prompt, negative_prompt=role['negative_prompt']))
    else:
        instruction += '\n自由角色的外貌、服装和当次表演写入各自的 characters[].prompt，角色负词写入对应的 negative_prompt；无人场景填空数组。'
        schema = object_type(framing=FRAMING, negative=TEXT, prompt=TEXT,
                             characters=array(object_type(prompt=TEXT, negative_prompt=TEXT)))
        words = ask(instruction, context, schema, recover_fields=True)
    return words


def draw(root, card, status, ask, native, styles):
    style = next((s for s in styles if s['id']==card.get('style')), None)
    if style is None and card.get('style'):
        matches = [s for s in styles if s['name']==card['styleName']]
        if len(matches)!=1: raise ValueError('本牌的画风已删除或重名，请先核对画风库。')
        style = matches[0]
    context = {k:card[k] for k in ('title','brief','characters','count','materials','supplements')}
    words = write_scene(context, ask)
    width,height = {'portrait':(832,1216),'landscape':(1216,832),'square':(1024,1024)}[words['framing']]
    req = dict(prompt=words['prompt'],negative_prompt=words['negative'],characters=words['characters'])
    cast = card['characters']
    # Plana inserts the current original from the form ID at generation time.
    for i,c in enumerate(req['characters']):
        if cast: c['prompt']=c['prompt'].removeprefix(cast[i]['prompt']).strip()
    def repair(brief, fields):
        return ask('仅修改列出的字段，去除画师名称及风格串，保留本次动作、构图与光照。',
                   {'委托':brief,'待修字段':fields},object_type(**dict.fromkeys(fields,TEXT)),recover_fields=True)
    prepare_scene_fields(req,[dict(id=k,content=v) for k,v in zip(STYLE_IDS,(style['positive'],style['negative']))] if style else [],context,repair,allow_empty_roles=bool(cast))
    roles=[]
    for i,c in enumerate(req['characters']):
        role={'positive':c['prompt'],'negative':c['negative_prompt']}
        if cast: role.update(formId=cast[i].get('entryId') or cast[i]['id'],name=cast[i]['displayName'],owner=cast[i].get('owner',''))
        roles.append(role)
    prepared=native(dict(op='prepare',mode='draw',styleId=style['id'] if style else None,prompt=req['prompt'],negative=req['negative_prompt'],
                         characters=roles,width=width,height=height))
    status(f"绘制原图 · 预计 {prepared['estimatedAnlas']} Anlas")
    result=native(dict(op='draw',id=prepared['id']))
    return Path(result['image']), prepared.get('style')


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
        self.state = json.loads(self.path.read_text(encoding='utf-8')) if self.path.exists() else {'phase':'idle','cards':[]}
        if self.state['phase'] in ('planning','drawing'):
            self.update(phase='error', message='上次任务已中断。若已提交绘制，请先在启动器画廊核对。')

    def update(self, **changes):
        with self.lock:
            self.state.update(changes)
            self.path.parent.mkdir(exist_ok=True)
            temp = self.path.with_suffix('.tmp')
            temp.write_text(json.dumps(self.state, ensure_ascii=False),encoding='utf-8')
            temp.replace(self.path)

    def public(self):
        with self.lock:
            s = copy.deepcopy(self.state)
        for card in s['cards']:
            card['cast'] = [c['displayName'] for c in card['characters']]
            del card['characters']
            card.pop('imagePath',None)
        return s

    def start(self, action, body, oc_entries=None, styles=()):
        with self.lock:
            if action == 'stop-plan':
                if self.state['phase'] == 'planning':
                    self.stop.set()
                    self.update(stopping=True, message='正在停止抽牌，等待当前调用结束')
                return self.public()
            if self.state['phase'] in ('planning','drawing'):
                raise ValueError('已有进行中的任务。')
            available = self.state['cards']
            if action == 'set-style':
                card = next((c for c in available if c['id']==body['id']), None)
                if not card or card.get('image'): raise ValueError('请选择尚未绘制的牌。')
                card.update(style=body['style'],styleName=body['styleName'])
                self.update()
                return self.public()
            if action=='edit':
                card = next((c for c in available if c['id']==body.get('id')), None)
                brief = str(body.get('brief','')).strip()
                if not card or not brief: raise ValueError('请选择当前方案并填写创作要求。')
                card['brief'] = brief
                self.update()
                return self.public()
            if action in ('plan','options'):
                options = {key: str(body.get(key,'')).strip() for key in ('preset','scope','note','planner','writer')}
                options.update(plannerStream=body.get('plannerStream') is True, cast=body.get('cast',[]), noCast=bool(body.get('noCast')))
                if not isinstance(options['cast'],list) or len(options['cast'])>6:
                    raise ValueError('每次可选最多六位角色。')
                if action=='options':
                    self.update(options=options)
                    return self.public()
                self.stop.clear()
                def check_stop():
                    if self.stop.is_set():
                        raise PlanStopped()
                def progress(message):
                    with self.lock:
                        check_stop()
                        self.update(message=message)
                self.update(options=options,runEvents=[],stopping=False,phase='planning',message='正在读取词库并选择抽取规则',active=None)
                def work():
                    cards = plan(self.root,options,progress,lambda e:self.update(runEvents=e), lambda *a,**kw:self.ask(*a,model=options['planner'],stream=options['plannerStream'],**kw), oc_entries, check_stop)
                    with self.lock:
                        check_stop()
                        self.update(cards=cards,recalled=None,phase='ready',message='三张方案已就绪。' if len(cards)==3
                                    else f'选定 {len(cards)} 张牌，其余方向在当前条件下没有选到满意组合。')
            elif action == 'draw':
                card = next((c for c in available if c['id']==body.get('id')),None)
                brief = str(body.get('brief','')).strip()
                if not card or not brief or card.get('imagePath'):
                    raise ValueError('请选取当前的一张未绘制卡片，并填写创作要求。')
                card['brief'] = brief
                preset = body['writerPreset']
                self.update(active=card['id'], phase='drawing',message=f"正在写词 · {preset['name']}")
                def write(instruction, *args, **kwargs):
                    system = '\n\n'.join(filter(None, (preset['text'], instruction)))
                    return self.writer(system,*args,model=self.state.get('options',{}).get('writer',''),**kwargs)
                def work():
                    path, used_style = draw(self.root,card,lambda m:self.update(message=m),write,self.native,styles)
                    with self.lock:
                        card.update(writerPresetName=preset['name'],drawnStyleName=used_style or '无画风', imagePath=str(path), image=card['id'], imageLabel='原图已保存')
                        self.update(phase='ready', message='绘制完成', active=None)
            else:
                raise ValueError('未知星座卡操作。')
            def worker():
                try:
                    work()
                except Exception as exc:
                    with self.lock:
                        if action == 'plan' and self.stop.is_set():
                            self.update(phase='ready' if self.state['cards'] else 'idle', stopping=False,
                                        message='已停止抽牌', active=None)
                        else:
                            message = str(exc) or type(exc).__name__
                            if action == 'plan' and self.state['cards']:
                                message = '本次抽牌未完成，当前显示上次的牌。' + message
                            self.update(phase='error',message=message,active=None)
            threading.Thread(target=worker,daemon=True).start()
            return self.public()

    def image(self, ident):
        with self.lock:
            available = self.state['cards']
            path = next((c.get('imagePath') for c in available if c['id']==ident), None)
        return Path(path) if path else None
