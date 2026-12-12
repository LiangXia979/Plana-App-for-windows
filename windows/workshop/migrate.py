"""First-run setup. Neither option requires launching another application."""
import json
import shutil
import tempfile
from pathlib import Path
from zipfile import ZipFile
from idea_store import encoded


def migrate(target, source=None, *, builtin=False):
    if (target/'idea-library.json').is_file():
        return True
    if not builtin and source is None:
        return False
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
        ready = Path(tmp)/'library'
        if builtin:
            with ZipFile(Path(__file__).with_name('materials.zip')) as materials:
                materials.extractall(ready)
        else:
            copy_library(source, ready, target)
        ready.rename(target)
    return True


def copy_library(source, ready, target):
    if not (source/'idea-library.json').is_file():
        raise ValueError('所选目录中没有找到 idea-library.json。')
    raw = (source/'idea-library.json').read_bytes()
    manifest = json.loads(raw)
    catalog = manifest['catalogFile']
    if Path(catalog).name != catalog:
        raise ValueError('素材库清单的目录文件名不正确。')
    work = ready/'.data-work'
    work.mkdir(parents=True)
    for name in (catalog,'idea-reviewed-data.json','idea-relations.json.gz'):
        shutil.copyfile(source/name,ready/name)
    (ready/'idea-library.json').write_bytes(raw)
    old = source/'.data-work'
    mapping = old/'oc-selection-ids.json'
    if mapping.is_file():
        shutil.copyfile(mapping, work/mapping.name)
    session = old/'constellation-session.json'
    if session.is_file():
        saved = json.loads(session.read_bytes())
        for row in [*saved['cards'],saved.get('recalled')]:
            if row and row.get('imagePath'):
                image = Path(row['imagePath'])
                if image.is_file() and image.parent.resolve()==old.resolve():
                    shutil.copyfile(image,work/image.name)
                    row['imagePath'] = str(target/'.data-work'/image.name)
        (work/session.name).write_bytes(encoded(saved))
    if raw != (source/'idea-library.json').read_bytes():
        raise ValueError('原库刚刚有更新，请重试。')
