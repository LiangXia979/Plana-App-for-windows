"""Run the packaged Idea worker against an isolated copy of a real Idea library.
Tests local selection and storage. The writer and generation backend are fixtures.
"""
import argparse
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

def check(worker,source):
    with tempfile.TemporaryDirectory() as temp:
        root=Path(temp)/'idea'
        proc=subprocess.Popen([sys.executable,'-B','-X','utf8','-u',str(worker),'--data-dir',str(root)],
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,encoding='utf8')
        frames=[]; calls=[]; serial=0
        def send(obj):
            proc.stdin.write(json.dumps(obj,ensure_ascii=False)+'\n');proc.stdin.flush()
        def call(path,body=None,**kw):
            nonlocal serial
            serial+=1
            send(dict(id=serial,path=path,body=body,importFrom=str(source),**kw))
            while line:=proc.stdout.readline():
                frame=json.loads(line)
                if 'modelRequest' in frame:
                    ident=frame['modelRequest']
                    if 'native' in frame:
                        op=frame['native'];calls.append(op)
                        result={'id':'fixture','estimatedAnlas':0} if op['op']=='prepare' else {'image':str(Path(temp)/'fake.png')}
                    else:
                        assert frame['instruction'].count('fixture-writer-rule') == 1 and 'nai5-writing' not in frame['instruction']
                        frames.append((frame['stage'],frame['model']))
                        schema=frame['schema']['properties']
                        result={'framing':'portrait','prompt':'soft daylight','negative':''}
                        if 'role_details' in schema:result['role_details']={k:{'direction':'waving','negative_prompt':''} for k in schema['role_details']['properties']}
                        else:result['characters']=[]
                    send(dict(modelResponse=ident,text=json.dumps(result)));continue
                assert 'error' not in frame, frame.get('error')
                assert frame['id']==serial
                return frame['value']
            raise RuntimeError('worker exited before sending a response')
        try:
            catalog=call('ideas/catalog')
            manual=call('manual/state',{})
            search=call('ideas/search',query={'q':'雨'})
            state=call('constellation/state')
            assert catalog['total']>0 and search['total']>0
            orig=json.loads((source/'idea-library.json').read_bytes())
            assert catalog['revision']==orig['revision']
            assert len(manual['cards'])==len(orig['lastResults'])
            cards=state['cards']
            opt=dict(state.get('options',{}), planner='channel-A',writer='channel-B')
            saved=call('constellation/options',opt)
            assert saved['options']['planner']=='channel-A' and saved['options']['writer']=='channel-B'
            old=next((c for c in cards if not c.get('image')),None)
            if old:
                raw=next(c for c in json.loads((root/'.data-work/constellation-session.json').read_bytes())['cards'] if c['id']==old['id'])
                Path(temp,'fake.png').write_bytes(b'fixture')
                call('constellation/draw',{'id':old['id'],'brief':raw['brief'],'writerPreset':{'name':'Fixture','text':'fixture-writer-rule'}},styles=[{'id':'local-style','name':raw['styleName'],'positive':'watercolor painting','negative':'monochrome'}])
                for i in range(150):
                    state=call('constellation/state')
                    if state['phase']!='drawing':break
                    time.sleep(.02)
                assert state['phase']=='ready',state.get('message')
                assert frames==[('writer','channel-B')] and [o['op'] for o in calls]==['prepare','draw'],(frames,calls)
                assert next(c for c in state['cards'] if c['id']==old['id'])['writerPresetName']=='Fixture'
                assert calls[0]['styleId']=='local-style' and len(calls[0]['characters'])==len(raw['characters'])
            assert json.loads((source/'idea-library.json').read_bytes())==orig
            print(json.dumps(dict(materials=catalog['total'],rules=len(catalog['rulePresets']),manual=len(manual['cards']),cards=len(cards),writer=frames,generated=0)))
        finally:
            proc.stdin.close();proc.wait(10);proc.stdout.close()

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('worker',type=Path);p.add_argument('source',type=Path)
    a=p.parse_args();check(a.worker,a.source)

