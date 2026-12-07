"""Small paged views of the same library used by the sampler."""
import json
from idea_store import encoded, normalized


def signature(m):
    return encoded([m['label'], sorted(m['categoryIds']), m.get('minPeople', 1),
                    sorted(m.get('aliases', []))]).decode()


class NativeLibrary:
    def __init__(self, store):
        self.store = store
        self.key = None
        self.rows = ()

    def catalog(self):
        data = self.store.read()
        result = {k: data[k] for k in ('revision', 'categories', 'rulePresets', 'presets')}
        result['total'] = len(data['materials'])
        return result

    def search(self, params):
        data = self.store.read()
        path = self.store.root/'idea-reviewed-data.json'
        key = (data['revision'], path.stat().st_mtime_ns if path.exists() else None)
        if key != self.key:
            reviews = json.loads(path.read_text('utf8'))['items'] if path.exists() else {}
            reviews.update(data.get('settings', {}).get('materialReviews', {}))
            rows = []
            for m in data['materials']:
                review = reviews.get(m['id'])
                status = review[1] if review and review[0] == signature(m) else 'pending'
                rows.append((m, normalized(' '.join([m['label'], *m.get('aliases', [])])), status))
            self.rows, self.key = rows, key
        query = normalized(params.get('q', ''))
        category = params.get('category')
        status = params.get('status')
        matches = [(m, s) for m, terms, s in self.rows if (not query or query in terms)
                   and (not category or category in m['categoryIds']) and (not status or status == s)]
        start = max(0, int(params.get('page', '0'))) * 40
        return {'total':len(matches), 'revision':data['revision'],
                'rows':[dict(m, status=s) for m,s in matches[start:start+40]]}


