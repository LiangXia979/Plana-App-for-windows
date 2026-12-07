"""One-time import of the active library. The old launcher is never started."""
import json
import os
import shutil
import tempfile
from pathlib import Path


def migrate(target, source=None):
    if (target/'idea-library.json').is_file():
        return
    source = source or Path(os.environ['LOCALAPPDATA'])/'nai-launcher'/'Idea'
    if not (source/'idea-library.json').is_file():
        raise ValueError('找不到原 Idea 库。请在灵感工坊选择包含 idea-library.json 的目录。')
    target.parent.mkdir(parents=True, exist_ok=True)
    raw = (source/'idea-library.json').read_bytes()
    manifest = json.loads(raw)
    catalog = manifest['catalogFile']
    if Path(catalog).name != catalog:
        raise ValueError('素材库清单的目录文件名不正确。')
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        ready = Path(tmp)/'library'
        work = ready/'.data-work'
        work.mkdir(parents=True)
        for name in (catalog,'idea-reviewed-data.json','idea-relations.json.gz'):
            shutil.copyfile(source/name,ready/name)
        (ready/'idea-library.json').write_bytes(raw)
        old = source/'.data-work'
        for name in ('oc-selection-ids.json',):
            if (old/name).is_file(): shutil.copyfile(old/name,work/name)
        session = old/'constellation-session.json'
        if session.is_file():
            saved = json.loads(session.read_bytes())
            for row in [*saved['cards'],saved.get('recalled')]:
                if row and row.get('imagePath'):
                    image = Path(row['imagePath'])
                    if image.is_file() and image.parent.resolve()==old.resolve():
                        shutil.copyfile(image,work/image.name)
                        row['imagePath'] = str(target/'.data-work'/image.name)
            (work/session.name).write_text(json.dumps(saved,ensure_ascii=False),encoding='utf-8')
        if raw != (source/'idea-library.json').read_bytes():
            raise ValueError('原库刚刚有更新，请重试。')
        ready.rename(target)

