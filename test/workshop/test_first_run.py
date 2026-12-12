from collections import Counter
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'windows/workshop'))
from migrate import migrate
from worker import LauncherModel, Workspace, engine


class FirstRunTest(unittest.TestCase):
    def test_bundled_library_works_without_an_oc_or_online_model(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)/'workshop'
            self.assertFalse(migrate(root))
            self.assertFalse(root.exists())
            self.assertTrue(migrate(root, builtin=True))
            w = Workspace(root, LauncherModel(self.fail))
            catalog = w.library.catalog()
            data = w.store.read()
            self.assertEqual({p.name for p in root.iterdir()}, {
                'idea-library.json', 'idea-reviewed-data.json', 'idea-relations.json.gz',
                json.loads((root/'idea-library.json').read_bytes())['catalogFile'],
            })
            self.assertEqual(catalog['total'], 85112)
            self.assertEqual(len(catalog['categories']), 45)
            self.assertEqual(len(catalog['rulePresets']), 39)
            self.assertEqual(len(catalog['presets']), 6)
            self.assertFalse(data['favorites'])
            self.assertFalse(data['settings']['selected'])
            self.assertFalse(data['settings']['useOC'])
            self.assertFalse(data['lastResults'])
            self.assertEqual(w.library.search({'status':'common'})['total'], 4797)
            self.assertEqual(w.library.search({'status':'reviewed'})['total'], 65753)
            self.assertEqual(w.library.search({'status':'archived'})['total'], 14562)
            state = w.manual('state', {})
            self.assertEqual(state['settings']['materialScope'], 'common')
            self.assertGreater(state['eligible'], 0)
            result = w.manual('deal', dict(revision=state['revision']))
            self.assertEqual(len(result['cards']), 6)
            for card in result['cards']:
                self.assertFalse(card['characters'])
                self.assertEqual(len(card['tokens']), 2)
            # Neither setup nor importing into another directory loses the saved batch.
            self.assertTrue(migrate(root, builtin=True))
            other = Path(folder)/'copy'
            self.assertTrue(migrate(other, root))
            copy = Workspace(other, LauncherModel(self.fail))
            self.assertEqual(copy.manual('state', {})['cards'], result['cards'])

    def test_each_bundled_rule_can_draw_in_its_supported_scopes(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)/'workshop'
            migrate(root, builtin=True)
            rules = json.loads((root/'idea-library.json').read_bytes())['rulePresets']
            batches = {'common': [], 'reviewed': []}
            for rule in rules:
                settings = rule['settings']
                self.assertFalse(settings.get('selected'))
                if settings['categories'].get('restricted', {}).get('enabled'):
                    self.assertEqual(settings['materialScope'], 'reviewed')
                else:
                    batches['common'].append(dict(rule=rule['id'], scope='common', size=6))
                batches['reviewed'].append(dict(rule=rule['id'], scope='reviewed', size=6))
            # A single run deduplicates identical cards across both scopes.
            for scope, group in batches.items():
                with self.subTest(scope=scope):
                    result = engine(root, dict(cast=[], noCast=True, records=[], batches=group, seen=[]))
                    self.assertEqual(Counter(c['rule'] for c in result['cards']),
                                     {b['rule']: b['size'] for b in group})
