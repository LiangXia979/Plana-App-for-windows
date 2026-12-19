"""Star casting against the packaged library. Stop just before any model call."""
from collections import Counter
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'windows/workshop'))
import constellation as cs
from idea_store import IdeaStore
from migrate import migrate


class InitialPool(Exception):
    pass


class StarCastingTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.root = Path(temp.name) / 'workshop'
        migrate(cls.root, builtin=True)
        cls.roles = [
            dict(id=str(i), name=name, tags=['OC', name],
                 content=('1girl' if i < 4 else '1boy') + ', green eyes')
            for i, name in enumerate('甲乙丙丁戊己')
        ]
        cls.roles += [dict(cls.roles[0], id=f'form{i}', name=f'甲（衣装{i}）') for i in range(8)]
        cls.options = dict(preset='recommended-open-everyday', scope='', note='',
                           cast=[], noCast=False, randomCast=True, randomCount=1, randomGirls=False)

    def pool(self, **changes):
        options = {**self.options, **changes}
        with self.assertRaises(InitialPool) as caught:
            cs.plan(self.root, options, lambda _: None, lambda _: None, self.stop, self.roles)
        return caught.exception.args[0]

    @staticmethod
    def stop(instruction, data, schema, **kwargs):
        raise InitialPool(data)

    def groups(self, **changes):
        data = self.pool(**changes)
        names = data['角色资料']
        groups = [[names[k][0].partition('（')[0] for k in row[-1]] for row in data['候选']['共用']]
        self.assertEqual(len(groups), 24)
        self.assertTrue(all(len(g) == len(set(g)) for g in groups))
        return groups

    def test_rotation_by_identity_across_scopes_respects_preset_size_and_filter(self):
        groups = self.groups(preset='recommended-company', randomGirls=True)
        self.assertTrue(all(len(g) == 2 for g in groups))
        self.assertEqual(Counter(n for g in groups for n in g), dict.fromkeys('甲乙丙丁', 12))
        with self.assertRaisesRegex(ValueError, '只有 4 位'):
            self.pool(randomGirls=True, randomCount=5)

    def test_priority_draw_uses_remote_forms_in_order_without_leaking_the_library(self):
        self.roles = [dict(id=f'pub_{i}', name=f'云{i}', sourceId='public', sourceLabel='公共库',
                           content='1girl, green eyes', tags=[]) for i in range(24)]
        self.roles += [dict(id='ext:1', name='夏装', sourceId='ext', sourceLabel='外部库',
                            content='private profile', negative='private negative', tags=[])]
        data = self.pool(roleSources={'mode': 'priority'})
        self.assertNotIn('private profile', str(data))
        self.assertNotIn('公共库', str(data))
        fixed = self.pool(randomCast=False, cast=['ext:1'])
        self.assertIn('private profile', str(fixed))
        self.assertNotIn('private negative', str(fixed))
        self.assertNotIn('green eyes', str(fixed))

    def test_sampler_weights_libraries_or_people_only_after_filters_and_fixed_slots(self):
        engine_dir = Path(cs.__file__).parent
        subprocess.run(['node', '-e', """
          const E = require('./idea-engine.js'), assert = require('node:assert/strict');
          const row = (id,name,sourceId,genderHint='girl')=>({id,name,sourceId,genderHint});
          const pool = [row('a','A','local'), row('a2','A','local'),
                        row('b','B','other','boy'), row('c','C','other'), row('d','D','other')];
          const draw=(mode,random,extra={}) => E.ideaCast(pool,
            {count:1, roleSources:{mode},...extra},null,()=>random).map(c=>c.name);
          assert.deepEqual(draw('priority',.9), ['A']);
          assert.deepEqual(draw('priority',.9,{count:2,selected:['a2']}), ['A','D']);
          assert.deepEqual(draw('balanced',.4), ['A']);
          assert.deepEqual(draw('all',.4), ['B']);
          assert.deepEqual(draw('balanced',.55,{girlsOnly:true}), ['D']);
          assert.deepEqual(draw('priority',0,{castUsage:new Map([['a',1]])}), ['B']);
          assert.deepEqual(draw('all',0,{count:2,selected:['b'], girlsOnly:true}), ['B','A']);
        """], cwd=engine_dir, check=True)

    def test_recast_avoids_original_and_other_cards_while_fresh_preserves_people(self):
        people = IdeaStore(self.root).ocs(self.roles)['records']
        card = dict(rule='日常动作', count=1, materials=[], characters=people[:1],
                    origin=dict(scope='common', rule=self.options['preset'], randomGirls=True))
        keep = cs.exploration_options(card, dict(mode='fresh'), self.options)
        self.assertEqual(self.groups(**keep), [['甲']] * 24)
        swap = cs.exploration_options(card, dict(mode='recast'), self.options)
        self.assertEqual(self.groups(**swap, otherCast=['乙','丙']), [['丁']] * 24)
        del card['origin']['randomGirls']
        with self.assertRaisesRegex(ValueError, '随机出场'):
            cs.exploration_options(card, dict(mode='recast'), self.options)

    def test_small_roster_reuses_only_the_minimum_and_never_claims_a_fake_swap(self):
        groups = self.groups(randomGirls=True, randomCount=3, swapCast=list('甲乙丙'))
        self.assertTrue(all('丁' in g and len(g) == 3 for g in groups))
        with self.assertRaisesRegex(ValueError, '没有其他可换'):
            self.pool(randomGirls=True, randomCount=4, swapCast=list('甲乙丙丁'))

    def test_design_is_explicit_and_never_uses_saved_oc_forms(self):
        for mode in [dict(cast=['0'], randomCast=False), dict(randomCount=3)]:
            data = self.pool(preset=cs.DESIGN_RULE, **mode)
            self.assertNotIn('角色资料', data)
            self.assertNotIn('角色编号', data['每组各栏'])
            self.assertEqual({c['出镜人数'] for c in data['抽取配置'].values()}, {1})
            self.assertTrue(all(any('外观' in t or '外形' in t for t in row[2])
                                for row in data['候选']['共用']))
        data = self.pool(preset='', note='原创角色设计')
        self.assertNotIn('人物 · 原创角色设计', [c['预设'] for c in data['抽取配置'].values()])
        self.assertNotIn('角色资料', self.pool(noCast=True, randomCast=False))
