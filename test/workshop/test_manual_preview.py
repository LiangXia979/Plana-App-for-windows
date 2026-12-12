"""Exercise the real Python/Node bridge without touching the user's library."""
from copy import deepcopy
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'windows/workshop'))
from idea_native import signature
from idea_store import DEFAULT_PRESETS, encoded
from worker import LauncherModel, Workspace


class ManualPreviewTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        categories = [
            dict(id='action', name='动作', group='theme', family='人物'),
            dict(id='outfit', name='服装', group='theme', family='人物'),
            dict(id='things', name='物品', group='theme', family='道具'),
            dict(id='color', name='配色', group='visual', family='表现'),
            dict(id='format', name='画幅', group='visual', family='构图'),
            dict(id='only', name='仅查阅', group='visual', randomizable=False),
            dict(id='restricted', name='限制题材', group='theme', defaultEnabled=False),
        ]
        rows = [
            dict(id='a', label='run', aliases=['奔跑'], categoryIds=['action']),
            dict(id='b', label='牵手', minPeople=2, categoryIds=['action']),
            dict(id='c', label='典故', drawGroup='sceneMeme', categoryIds=['action']),
            dict(id='d', label='回头', categoryIds=['action']),
            dict(id='e', label='跳跃', categoryIds=['action']),
            dict(id='f', label='衬衫', categoryIds=['outfit']),
            dict(id='g', label='鲜红', categoryIds=['color']),
            dict(id='h', label='横图', categoryIds=['format']),
            dict(id='i', label='仅查阅', categoryIds=['only']),
            dict(id='shared', label='穿雨衣', categoryIds=['action','outfit']),
            dict(id='opt-in', label='测试专用', categoryIds=['restricted']),
        ] + [dict(id=f'p{i}', label=f'玩具{i}', categoryIds=['things']) for i in range(44)]
        file = 'idea-catalog-' + '0'*20 + '.json'
        self.settings = dict(
            useOC=False, count=1, themeCount=1, visualCount=1, batchCount=1, sceneMemeMode='off',
            categories={c['id']:dict(enabled=c['id'] not in ('only','things','restricted')) for c in categories},
            rulePresetId='r', mode='mixed', distinctCategories=True, materialScope='common')
        self.data = dict(revision=1, catalogFile=file, categories=categories, presets=DEFAULT_PRESETS,
                         settings=self.settings, lastResults=[], rulePresets=[])
        self.path = self.root/'idea-library.json'
        self.path.write_bytes(encoded(self.data))
        (self.root/file).write_bytes(encoded(rows))
        status = {'d':'reviewed', 'e':'archived', 'opt-in':'reviewed'}
        reviews = {m['id']:[signature(m), status.get(m['id'], 'common')] for m in rows}
        (self.root/'idea-reviewed-data.json').write_bytes(encoded(dict(items=reviews)))
        self.workspace = Workspace(self.root, LauncherModel(self.fail))

    def manual(self, action, oc_entries=None, **args):
        revision = self.workspace.store.read()['revision']
        return self.workspace.dispatch(dict(path='manual/'+action, ocEntries=oc_entries,
                                            body=dict(revision=revision, **args)))

    def test_find_active_categories_merge_memberships_and_respect_rule_limits(self):
        result = self.manual('find', activeOnly=True)
        self.assertEqual(result['total'], 5)
        by_id = {m['id']:m['categoryIds'] for m in result['rows']}
        self.assertEqual(set(by_id), {'a','shared','f','g','h'})
        self.assertEqual(by_id['shared'], ['action','outfit'])
        self.assertEqual(self.manual('find', category='things', activeOnly=True)['total'], 0)
        outfit = self.manual('find', category='outfit', q='雨')
        self.assertEqual(outfit['rows'], [dict(id='shared', label='穿雨衣', categoryIds=['outfit'])])
        self.settings['categories']['action']['materialIds'] = ['a']
        self.path.write_bytes(encoded(self.data))
        self.assertEqual(self.manual('find', activeOnly=True, q='雨')['rows'], outfit['rows'])
        self.assertEqual(self.manual('find', category='action', q='R_UN')['rows'][0]['label'], '奔跑')

    def test_find_random_uses_all_filtered_results_skips_previous_and_is_read_only(self):
        before = self.path.read_bytes()
        page = self.manual('find', category='things', offset=40)
        self.assertEqual((page['total'], page['offset'], len(page['rows'])), (44, 40, 4))
        chosen = self.manual('find', category='things', q='玩具43', random=True, skip='p43')
        self.assertEqual((chosen['total'], chosen['picked'], chosen['offset']), (1, 'p43', 0))
        self.assertEqual(chosen['rows'], page['rows'][-1:])
        for skip, expected in [('a','shared'), ('shared','a')]:
            result = self.manual('find', category='action', random=True, skip=skip)
            self.assertEqual((result['total'], result['picked']), (2, expected))
        empty = self.manual('find', category='things', q='不存在', random=True)
        self.assertEqual(empty, dict(total=0, offset=0, rows=[]))
        self.assertEqual(self.path.read_bytes(), before)

    def test_random_pick_prefers_materials_not_already_on_this_card(self):
        self.data['lastResults'] = [dict(id='card', count=1, useOC=False,
            tokens=[dict(id='a', label='奔跑', group='theme', categoryId='action')])]
        self.path.write_bytes(encoded(self.data))
        result = self.manual('find', category='action', id='card', random=True)
        self.assertEqual((result['total'],result['picked']), (2,'shared'))

    def test_find_uses_card_headcount_and_hides_restricted_until_explicitly_requested(self):
        self.assertEqual(self.manual('find', category='restricted')['total'], 0)
        self.settings['materialScope'] = 'reviewed'
        self.data['lastResults'] = [dict(id='pair', count=2, useOC=False, tokens=[])]
        self.path.write_bytes(encoded(self.data))
        before = self.path.read_bytes()
        one = self.manual('find', category='action')
        pair = self.manual('find', id='pair', category='action')
        self.assertEqual({m['id'] for m in one['rows']}, {'a','d','shared'})
        self.assertEqual({m['id'] for m in pair['rows']}, {'a','b','d','shared'})
        self.assertEqual(self.manual('find', q='测试专用', random=True)['total'], 0)
        self.assertEqual(self.manual('find', category='restricted', random=True)['picked'], 'opt-in')
        self.assertEqual(self.path.read_bytes(), before)

    def test_short_names_search_without_changing_review_or_scope(self):
        query = dict(q='雨披', alsoMatch='穿雨衣\n回头')
        self.assertEqual(self.manual('find', **query)['total'], 1)
        rows = self.manual('candidates', category='action', **query)['rows']
        self.assertEqual([r['id'] for r in rows], ['shared'])
        library = self.workspace.library.search(dict(query, status='common'))
        self.assertEqual([r['label'] for r in library['rows']], ['穿雨衣'])
        self.assertEqual(self.manual('find', q='穿雨衣')['rows'][0]['id'], 'shared')

    def test_rule_retains_current_scope_and_existing_cards(self):
        rule = dict(mode='category', categories={'action': dict(enabled=True, materialIds=['a', 'd'])})
        self.data['rulePresets'] = [dict(id='test', name='限定动作', settings=rule)]
        self.path.write_bytes(encoded(self.data))
        cards = self.manual('deal')['cards']
        self.assertEqual(self.workspace.library.catalog()['ruleMaterials'], {'a':'run', 'd':'回头'})
        applied = self.manual('rule', rule='test')
        self.assertEqual(applied['eligible'], 1)
        self.assertEqual(applied['settings']['materialScope'], 'common')
        self.assertEqual(applied['cards'], cards)

    def test_scope_switch_intersects_preset_limits_for_preview_deal_and_reroll(self):
        # a is common, d reviewed, e archived. The common 'shared' is outside the rule.
        limit = ['a', 'd', 'e']
        rule = dict(mode='category', categories={'action': dict(enabled=True, materialIds=limit)})
        self.data['rulePresets'] = [dict(id='r', name='限定动作', settings=rule)]
        self.path.write_bytes(encoded(self.data))
        self.manual('rule', rule='r')
        for scope, expected in [('common', {'a'}), ('reviewed', {'a', 'd'}), ('common', {'a'})]:
            with self.subTest(scope=scope):
                view = self.manual('settings', settings=dict(materialScope=scope, batchCount=len(expected),
                                                             varyBatch=True))
                self.assertEqual(view['settings']['rulePresetId'], 'r')
                self.assertEqual(view['settings']['categories']['action']['materialIds'], limit)
                self.assertEqual(view['eligible'], len(expected))
                self.assertFalse(view['problems'])
                rows = self.manual('candidates', category='action')['rows']
                self.assertEqual({m['id'] for m in rows}, expected)
                cards = self.manual('deal')['cards']
                self.assertEqual({c['tokens'][0]['id'] for c in cards}, expected)
                card = self.manual('reroll', id=cards[0]['id'])['cards'][0]
                self.assertIn(card['tokens'][0]['id'], expected)

    def test_reroll_uses_new_rule_headcount_but_keeps_the_original_note(self):
        rule = dict(count=2, mode='category', categories={'action': dict(enabled=True, materialIds=['b'])})
        self.data['rulePresets'] = [dict(id='pair', name='双人互动', settings=rule)]
        self.settings['note'] = '原卡备注'
        self.path.write_bytes(encoded(self.data))
        card = self.manual('deal')['cards'][0]
        self.manual('rule', rule='pair')
        self.manual('settings', settings=dict(note='新备注'))
        new = self.manual('reroll', id=card['id'])['cards'][0]
        self.assertEqual((new['count'], new['tokens'][0]['id'], new['note']), (2, 'b', '原卡备注'))

    def test_reroll_does_not_resize_a_locked_cast(self):
        roster = [dict(id=k, name=k, content='girl', tags=[]) for k in ('A', 'B')]
        self.manual('settings', settings=dict(useOC=True, selected=['A']))
        card = self.manual('deal', oc_entries=roster)['cards'][0]
        self.manual('cast-lock', id=card['id'])
        self.manual('settings', settings=dict(count=2, selected=['B']))
        with self.assertRaisesRegex(ValueError, '锁定角色数量'):
            self.manual('reroll', id=card['id'], oc_entries=roster)
        self.manual('settings', settings=dict(count=1))
        new = self.manual('reroll', id=card['id'], oc_entries=roster)['cards'][0]
        self.assertTrue(new['castLocked'])
        self.assertEqual(new['characters'][0]['id'], 'A')

    def test_draft_and_pages_are_read_only_and_follow_sampling_filters(self):
        before = self.path.read_bytes()
        state = self.manual('state')
        self.assertEqual(state['eligible'],5)  # Shared material counted once.
        self.assertEqual(state['available']['action']['examples'],['奔跑','穿雨衣'])
        self.assertNotIn('only', state['available'])
        self.assertFalse(state['available']['things']['active'])
        draft = dict(deepcopy(state['settings']), count=2, materialScope='reviewed')
        plan = self.manual('check', settings=draft)
        self.assertEqual(plan['available']['action']['count'],4)
        self.assertEqual(plan['eligible'],7)
        self.assertEqual(plan['problems'],[])
        last = self.manual('candidates', settings=draft, category='things', q='玩具', offset=40)
        self.assertEqual((last['total'],len(last['rows'])),(44,4))
        result = self.manual('candidates', settings=draft, category='action', q='RUN')
        self.assertEqual(result['rows'][0]['label'],'奔跑')
        draft['categories']['action']['materialIds'] = ['a','c','b','e']
        limited = self.manual('check', settings=draft)
        self.assertEqual(limited['available']['action']['examples'],['奔跑','牵手'])
        rows = self.manual('candidates', settings=draft, category='action')['rows']
        self.assertEqual([r['id'] for r in rows], ['a','b'])
        self.assertEqual(self.path.read_bytes(), before)
        self.assertEqual(self.manual('recall'), state)
        with self.assertRaisesRegex(ValueError,'已更新'):
            self.workspace.manual('check', dict(revision=0,settings=draft))

    def test_required_family_and_child_consume_one_slot_and_match_deal(self):
        draft = self.manual('state')['settings']
        draft['categories']['action']['required']=True
        draft['families']={k:dict(required=True) for k in ('人物','构图与表现','构图')}
        saved = self.manual('settings', settings=draft)
        self.assertFalse(saved['problems'])
        self.assertEqual(saved['eligible'],3)
        self.assertEqual([k for k,row in saved['available'].items() if row['active']],['action','format'])
        card = self.manual('deal')['cards'][0]
        self.assertEqual({t['categoryId'] for t in card['tokens']},{'action','format'})
        draft['categories']['outfit']['required']=True
        self.assertIn('必抽需要 2', self.manual('check',settings=draft)['problems'][0])

    def test_fixed_slots_ignore_random_priorities_and_flag_shortages(self):
        draft = self.manual('state')['settings']
        draft.update(mode='category',families={'人物':dict(required=True)})
        for k,r in draft['categories'].items():
            r.update(enabled=k=='color',count=1,required=True)
        saved = self.manual('settings',settings=draft)
        self.assertEqual(saved['eligible'],1)
        self.assertFalse(saved['problems'])
        self.assertEqual(self.manual('deal')['cards'][0]['tokens'][0]['id'],'g')
        draft['categories']['color']['count']=2
        self.assertIn('只有 1 项', self.manual('check', settings=draft)['problems'][0])

    def test_locked_cards_warn_when_scope_or_batch_excludes_them(self):
        token = dict(id='b',categoryId='action',group='theme',label='牵手',locked=True)
        card = dict(id='one',count=2,useOC=False,tokens=[token])
        self.data['lastResults'] = [card,dict(card,id='two')]
        self.path.write_bytes(encoded(self.data))
        warnings = self.manual('state')['problems']
        self.assertIn('牵手',warnings[0])
        self.assertIn('至少 2 张',warnings[1])
        self.assertFalse(self.manual('unlock')['problems'])

    def test_preset_round_trip_includes_scope_and_batch_but_not_commission(self):
        draft = self.manual('state')['settings']
        draft.update(materialScope='reviewed', varyBatch=True, note='委托原文')
        self.workspace.store.mutate('rule-preset-save',dict(revision=1,preset=dict(id='r',name='规则',settings=draft)))
        applied = self.manual('rule',rule='r')['settings']
        self.assertEqual((applied['materialScope'],applied['varyBatch'],applied['note']),('reviewed',True,''))
        edited = self.manual('settings',settings=dict(applied,note='只改委托'))['settings']
        self.assertEqual(edited['rulePresetId'],'r')
        changed = self.manual('settings',settings=dict(edited,themeCount=2))['settings']
        self.assertEqual(changed['rulePresetId'],'')
        recipe = self.manual('settings',settings=dict(changed,themeCount=1,rulePresetId='@general/x'))['settings']
        self.assertEqual(recipe['rulePresetId'],'@general/x')

    def test_editor_rule_without_distinct_flag_allows_two_items_from_one_category(self):
        settings = dict(mode='mixed', themeCount=2, visualCount=0, count=1, useOC=False,
                        categories={'action':dict(enabled=True, materialIds=['a', 'shared'])})
        self.data['rulePresets'] = [dict(id='custom', name='两个动作', settings=settings)]
        self.path.write_bytes(encoded(self.data))
        applied = self.manual('rule', rule='custom')
        self.assertFalse(applied['settings']['distinctCategories'])
        self.assertFalse(applied['problems'])
        card = self.manual('deal')['cards'][0]
        self.assertEqual({t['id'] for t in card['tokens']}, {'a', 'shared'})

    def test_sparse_rule_defaults_match_editor_and_keep_inherited_cast(self):
        self.settings.update(count=2, useOC=False, mode='category', distinctCategories=False)
        rule = dict(distinctCategories=True, categories=self.settings['categories'])
        self.data['rulePresets'] = [dict(id='sparse', name='旧预设', settings=rule)]
        self.path.write_bytes(encoded(self.data))
        applied = self.manual('rule', rule='sparse')['settings']
        self.assertEqual((applied['mode'], applied['themeCount'], applied['visualCount']), ('mixed', 2, 2))
        self.assertTrue(applied['distinctCategories'])
        self.assertEqual((applied['count'], applied['useOC']), (2, False))

    def test_sparse_recipe_survives_reopening_and_editing_a_note(self):
        settings = dict(mode='category', rulePresetId='@general/action',
                        categories={'action':dict(enabled=True, count=1)})
        selected = self.manual('settings',settings=settings)['settings']
        self.assertEqual(self.manual('state')['settings'], selected)
        self.assertEqual(self.manual('settings',settings=dict(selected,note='备注'))['settings']['rulePresetId'],
                         '@general/action')
        self.assertEqual(self.manual('state')['eligible'],2)

    def test_same_material_in_two_required_categories_cannot_fill_two_slots(self):
        draft = self.manual('state')['settings']
        draft.update(themeCount=2)
        for k in ['action','outfit']:
            draft['categories'][k].update(required=True, materialIds=['shared'])
        self.assertTrue(self.manual('check',settings=draft)['problems'])

    def test_locked_item_still_occupies_a_slot_after_disabling_its_category(self):
        token = dict(id='a',categoryId='action',group='theme',label='run',locked=True)
        self.data['lastResults'] = [dict(id='one',count=1,useOC=False,tokens=[token])]
        self.path.write_bytes(encoded(self.data))
        draft = self.manual('state')['settings']
        draft['categories']['action']['enabled']=False
        draft['categories']['outfit']['enabled']=False
        self.assertFalse(self.manual('settings',settings=draft)['problems'])
        dealt = self.manual('deal')['cards'][0]
        self.assertTrue(any(t['id']=='a' and t['locked'] for t in dealt['tokens']))
        self.assertTrue(self.manual('unlock')['problems'])

    def test_small_manual_pool_can_be_reused_across_batches(self):
        s = self.manual('state')['settings']
        s.update(mode='category', batchCount=3)
        for key, item in s['categories'].items():
            item['enabled'] = key == 'action'
        s['categories']['action']['materialIds'] = ['a','shared']
        self.assertIn('每批张数', self.manual('check', settings=s)['problems'][0])
        s['batchCount'] = 2
        self.assertFalse(self.manual('settings',settings=s)['problems'])
        first = self.manual('deal')['cards']
        self.assertEqual({c['tokens'][0]['id'] for c in first}, {'a','shared'})
        self.assertIn('复用', self.manual('deal')['message'])
        card = self.manual('state')['cards'][0]
        token = card['tokens'][0]['id']
        self.manual('lock', id=card['id'], token=token)
        next_batch = self.manual('deal')['cards']
        self.assertEqual(next_batch[0]['tokens'][0]['id'], token)
        self.assertNotEqual(next_batch[1]['tokens'][0]['id'], token)
