import json
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'windows/workshop'))
import constellation as studio
from constellation_clients import LauncherModel


class PlanBudgetTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / 'idea-library.json').write_text(json.dumps(
            {'rulePresets':[{'id':'r','name':'规则'}]}), encoding='utf-8')
        self.enterContext(patch.object(studio, 'engine', side_effect=self.engine))
        self.options = dict(note='', cast=[], noCast=True, preset='', scope='', style='')
        self.attempts = []
        self.log = []
        self.invalid = set()
        self.truncate_sketch = False
        self.unavailable_rival = False
        self.blank = set()
        self.rounds = {}
        self.calls = []
        self.minimum = dict(A=2, B=4, C=2)
        self.original = set()
        self.audit_reject_once = set()
        self.cast = []
        self.absent_once = set()
        self.incompatible_once = set()
        self.titles = {}

    def variant(self, name):
        return {'card':{'count':len(self.cast) or 1, 'characters':self.cast,
                        'tokens':[dict(id=t,label=t) for t in ('核心'+name, '待换'+name)]},
                'signature':name,'related':[], 'scope':'common', 'rule':'r'}

    def engine(self, root, op):
        if 'batches' in op:
            self.assertEqual(sum(batch['size'] for batch in op['batches']), 24)
            return dict(cards=[self.variant(str(i)) for i in range(24)],
                        events=[dict(kind='draw', count=24, unique=24)])
        base = op['base']
        self.calls.append(op)
        self.assertIn(base['signature'],op['seen'])
        batch = []
        if base['signature'] not in self.blank:
            for i in range(32):
                v = self.variant(f'{len(self.calls)}/{i}')
                v['card']['tokens'] = [t for t in base['card']['tokens'] if t['id'] in op['locks']] + v['card']['tokens'][:1]
                if op['associate']:
                    v['related'] = [dict(id='rel', label='联想')]
                batch.append(v)
        return dict(variants=[base,*batch],events=[dict(kind='draw',count=len(batch),unique=len(batch))])

    def send(self, frame):
        self.assertEqual((frame['stage'],frame['model']),('planner','test-channel-A'))
        self.attempts.append(frame)
        data = frame['input']
        if len(self.attempts) in self.invalid:
            text = '{"A":'
        elif '待命名的画面' in data:
            text = json.dumps({k:dict(first='曦',second='余晖') for k in data['待命名的画面']})
        elif '待核角色' in data:
            reviews = {k: dict(note='把道具交给乙', materials={
                f'{i} {label}': dict(how='角色与素材核对', fits=k not in self.incompatible_once or i != 2)
                for i, label in enumerate(v['素材'], 1)
            }) for k, v in data['待核角色'].items()}
            self.incompatible_once.difference_update(reviews)
            text = json.dumps(reviews)
        elif '已选定' in data:
            self.assertNotIn('画风',data)
            self.assertNotIn('style',str(frame['schema']))
            text = json.dumps({k:dict(title=self.titles.get(k,k),brief='具体画面',
                                      reason='校订后的选择依据' if '角色校订' in v else '判断'+k)
                               for k,v in data['已选定'].items()})
        elif 'scene' in str(frame['schema']) and 'rendering' in str(frame['schema']):
            drafts={}
            for slot,rows in data['候选'].items():
                self.assertEqual(len(rows),1)
                key=slot[0]
                reject = key in self.audit_reject_once
                if slot.endswith('2'):
                    self.audit_reject_once.discard(key)
                drafts[slot]=dict(rendering={f'{n} {t}': dict(shown=not (reject and n==2),detail=t)
                                             for n,t in enumerate(rows[0][2],1)},scene='可见画面'+key)
                if self.cast:
                    drafts[slot]['staging'] = {
                        f"{n} {c['displayName']}": dict(shown=key not in self.absent_once or n==1,
                                                     detail='扶住车门' if n==1 else '抬手接住滑落的包')
                        for n,c in enumerate(self.cast, 1)
                    }
                    if slot.endswith('2'):
                        self.absent_once.discard(key)
                if rows[0][-1]:
                    drafts[slot]['related']=[1]
            text=json.dumps(drafts)
            if self.truncate_sketch and len(self.attempts) == 2:
                text = json.dumps({k:drafts[k] for k in ('A1','A2')})[:-1] + ', "B1":{"scene":"截断'
            if self.unavailable_rival and len(self.attempts) == 2:
                text = json.dumps({k:v for k,v in drafts.items() if k != 'C2'})[:-1] + ', "C2":{"scene":"截断'
            if self.unavailable_rival and set(drafts) == {'C1','C2'}:
                text = json.dumps({'C1':drafts['C1']})[:-1] + ', "C2":'
            if self.unavailable_rival and set(drafts) == {'C2'}:
                text = '![image](image.jpg)' if len(self.attempts) == 3 else '我是一个文本 AI，这超出了我的能力范围。'
        elif '首批' in data['候选']:
            self.assertEqual(len(data['候选']['首批']),24)
            text = json.dumps({k:dict(candidate=i, rival=i+3) for i,k in enumerate(studio.KEYS,1)})
        elif 'rival' not in str(frame['schema']) and 'candidate' in str(frame['schema']) and 'action' not in str(frame['schema']):
            text = json.dumps({k:dict(candidate=len(rows)) for k,rows in data['候选'].items()})
        else:
            self.assertIn('其他已定方向',data)
            actions = {}
            for k, group in data['候选'].items():
                self.assertLessEqual(len(group),2)
                self.rounds[k] = self.rounds.get(k,0)+1
                accept = self.rounds[k]>=self.minimum[k]
                n = 1 if self.rounds[k]==1 or k in self.original else len(group)
                actions[k] = dict(candidate=n, action='accept' if accept else 'redraw',locks=[1],
                                  associate=True,focus='判断'+k)
            text = json.dumps(actions)
        self.model.receive(dict(modelResponse=frame['modelRequest'],text=text))

    def plan(self, check_stop=lambda:None):
        self.model = LauncherModel(self.send)
        return studio.plan(self.root,self.options,lambda _:None,lambda e:self.log.append(e),lambda *a,**kw:self.model.ask(*a,model='test-channel-A',**kw),
                           oc_entries=[],check_stop=check_stop)

    def test_only_unfinished_branches_go_back_for_another_batch(self):
        cards = self.plan()
        self.assertTrue(all('style' not in c and 'styleName' not in c for c in cards))
        self.assertEqual([set(f['input']['候选']) for f in self.attempts if 'action' in str(f['schema'])],
                         [set('ABC'),set('ABC'),{'B'},{'B'}])
        self.assertEqual(self.rounds,self.minimum)
        self.assertEqual([c['audit']['approvedRound'] for c in cards],[2,4,2])
        self.assertEqual([c['audit']['variant'] for c in cards],[33]*3)
        self.assertEqual(len(self.attempts),13)
        self.assertEqual(len(self.calls),5)
        self.assertIn(self.calls[3]['base']['signature'],self.calls[4]['seen'])
        for c in cards:
            self.assertEqual(c['supplements'],['联想'])
            self.assertTrue(c['materials'][0]['label'].startswith('核心'))
            self.assertNotIn('reserve',c)
        self.assertEqual(set(self.attempts[-1]['input']['已选定']),set('ABC'))
        self.assertNotIn('候选',self.attempts[-1]['input'])
        self.assertTrue(all(c['reason'].startswith('判断') for c in cards))

    def test_exhausted_branch_does_not_force_weak_card_or_discard_finished_ones(self):
        self.blank = {'1'}
        cards = self.plan()
        self.assertEqual([c['title'] for c in cards],['A','C'])
        self.assertEqual(set(self.attempts[-1]['input']['已选定']),{'A','C'})
        self.assertTrue(any(e.get('action')=='exhausted' for e in self.log[-1]))

    def test_nobody_satisfied_does_not_call_writer(self):
        self.blank = {'0','1','2'}
        self.minimum = dict.fromkeys(studio.KEYS,100)
        with self.assertRaisesRegex(ValueError,'没有选出满意组合'):
            self.plan()
        self.assertEqual(len(self.attempts),5)

    def test_first_round_can_finish_without_reroll_or_lock(self):
        self.minimum=dict.fromkeys(studio.KEYS,1)
        cards=self.plan()
        self.assertEqual(self.calls,[])
        self.assertEqual([c['audit']['approvedRound'] for c in cards],[1,1,1])
        self.assertEqual(len(self.attempts),4)
        writing = self.attempts[-1]['input']['已选定']['A']
        self.assertEqual(writing['已核准的画面'], '可见画面A')
        self.assertEqual(writing['必选素材的画面表现'], {'核心0': '核心0', '待换0': '待换0'})

    def test_independent_review_reopens_only_the_weak_slot(self):
        self.minimum=dict.fromkeys(studio.KEYS,1)
        self.audit_reject_once={'B'}
        cards=self.plan()
        self.assertEqual(len(self.calls),1)
        self.assertEqual(self.calls[0]['locks'],['核心1'])
        self.assertEqual([c['audit']['approvedRound'] for c in cards],[1,2,1])
        self.assertEqual([len(f['input']['候选']) for f in self.attempts if 'rendering' in str(f['schema'])],[6,2])

    def test_missing_cast_member_reopens_only_affected_direction(self):
        self.minimum = dict.fromkeys(studio.KEYS, 1)
        self.cast = [dict(id=name, displayName=name, prompt='外貌') for name in ('甲', '乙')]
        self.absent_once = {'B'}
        cards = self.plan()
        self.assertEqual([c['audit']['approvedRound'] for c in cards], [1, 2, 1])
        self.assertEqual(len(self.calls), 1)
        self.assertEqual(self.attempts[-1]['input']['已选定']['B']['角色位置'],
                         {'1 甲': '扶住车门', '2 乙': '抬手接住滑落的包'})

    def test_incompatible_form_keeps_only_compatible_materials(self):
        self.minimum = dict.fromkeys(studio.KEYS, 1)
        self.cast = [dict(id=name, displayName=name, prompt='人类') for name in ('甲', '乙')]
        self.incompatible_once = {'C'}
        cards = self.plan()
        self.assertEqual([c['audit']['approvedRound'] for c in cards], [1, 1, 2])
        self.assertEqual(self.calls[0]['locks'], ['核心2'])
        self.assertEqual(self.attempts[-1]['input']['已选定']['C']['角色校订'], '把道具交给乙')

    def test_rename_only_bad_titles_keeps_written_cards_and_draws(self):
        self.minimum = dict.fromkeys(studio.KEYS, 1)
        self.titles = {'A': '曦', 'B': '这个标题实在是太长', 'C': '晚风'}
        cards = self.plan()
        self.assertEqual([c['title'] for c in cards], ['曦', '余晖', '晚风'])
        self.assertEqual(self.calls, [])
        self.assertEqual(sum('已选定' in f['input'] for f in self.attempts), 1)
        self.assertEqual(set(self.attempts[-1]['input']['待命名的画面']), {'B'})

    def test_better_original_can_win_after_reroll(self):
        self.minimum=dict.fromkeys(studio.KEYS,2)
        self.original={'A'}
        cards=self.plan()
        self.assertEqual(cards[0]['audit']['variant'],1)
        self.assertEqual(cards[0]['materials'][1]['id'],'待换0')

    def test_stop_after_model_reply_never_sends_next_request(self):
        def check():
            if len(self.attempts)==4:
                raise studio.PlanStopped()
        with self.assertRaises(studio.PlanStopped):
            self.plan(check)
        self.assertEqual(len(self.attempts),4)
        self.assertEqual(len(self.calls),3)

    def test_stop_through_studio_preserves_previous_deck_and_releases_planning(self):
        entered, release = threading.Event(), threading.Event()
        def planning(_root, _options, _progress, _observe, _ask, _ocs, check_stop):
            entered.set()
            self.assertTrue(release.wait(3))
            check_stop()
            self.fail('stopped planning continued')
        session=studio.Studio(self.root,None,None,None)
        old=[dict(id='old',characters=[],title='上一张')]
        session.update(cards=old)
        with patch.object(studio,'plan',side_effect=planning):
            session.start('plan',self.options)
            self.assertTrue(entered.wait(3))
            try:
                state=session.start('stop-plan',{})
                self.assertTrue(state['stopping'])
            finally:
                release.set()
            until=time.monotonic()+3
            while session.public()['phase']=='planning' and time.monotonic()<until:
                time.sleep(.01)
        self.assertEqual(session.public()['phase'],'ready')
        self.assertEqual(session.state['cards'],old)
        self.assertEqual(session.public()['message'],'已停止抽牌')

    def test_one_repair_is_counted_and_does_not_advance_sampling(self):
        self.minimum = dict.fromkeys(studio.KEYS,2)
        self.invalid = {2,5}
        self.assertEqual(len(self.plan()),3)
        self.assertEqual(len(self.calls),3)
        self.assertEqual(len(self.attempts),9)
        self.assertEqual(len([e for e in self.log[-1] if e['kind']=='model']),9)

    def test_truncated_sketch_only_retries_missing_pairs_without_redrawing(self):
        self.truncate_sketch = True
        self.minimum = dict.fromkeys('ABC', 1)
        self.assertEqual(len(self.plan()), 3)
        batches = [list(f['input']['候选']) for f in self.attempts if 'rendering' in str(f['schema'])]
        self.assertEqual(batches, [['A1','A2','B1','B2','C1','C2'], ['B1','B2'], ['C1','C2']])
        self.assertFalse(self.calls)

    def test_unreadable_batch_is_retried_in_pairs_using_the_original_candidates(self):
        self.invalid = {2,3}
        self.minimum = dict.fromkeys('ABC', 1)
        self.assertEqual(len(self.plan()), 3)
        sketches = [f['input']['候选'] for f in self.attempts if 'rendering' in str(f['schema'])]
        self.assertEqual(sketches[0], sketches[1])
        self.assertEqual(set().union(*sketches[2:]), set(sketches[0]))
        for pair in sketches[2:]:
            self.assertEqual(len(pair), 2)
            for ident, rows in pair.items():
                self.assertEqual(rows[0][2:], sketches[0][ident][0][2:])
        self.assertFalse(self.calls)

    def test_unavailable_rival_keeps_five_valid_sketches_and_still_requires_review(self):
        self.unavailable_rival = True
        self.minimum = dict.fromkeys('ABC', 1)
        self.minimum['C'] = 2
        cards = self.plan()
        reviews = [f['input']['候选'] for f in self.attempts if 'action' in str(f['schema'])]
        self.assertEqual([len(reviews[0][k]) for k in 'ABC'], [2,2,1])
        self.assertEqual(list(reviews[1]), ['C'])
        self.assertEqual(len(reviews[1]['C']), 1)
        self.assertEqual(len(cards), 3)
        self.assertEqual(len(self.calls), 1)
        self.assertTrue(any(e['kind']=='unavailable' and e['branch']==3 for e in self.log[-1]))

    def test_repeated_invalid_response_stops_without_writing(self):
        self.invalid={1,2}
        with self.assertRaisesRegex(ValueError,'校正机会已用完'):
            self.plan()
        self.assertEqual(len(self.attempts),2)

    def test_fixed_rule_scope_and_mentioned_rule(self):
        options=dict(preset='3',scope='common',note='')
        rules={str(i):f'自由创作 · 方案{i}号' for i in range(10)}
        self.assertEqual(studio.sample_batches(rules, options),[dict(rule='3',scope='common',size=24)])
        result=studio.sample_batches(rules,dict(preset='',scope='',note='我想用方案8号'))
        self.assertIn('8',{r['rule'] for r in result})
        self.assertEqual(sum(r['size'] for r in result),24)
