"""Local client for the opt-in Plana Windows bridge. Uses only the standard library."""
import argparse
import base64
import http.client
import json
import os
from pathlib import Path
import sys
import time

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="op", required=True)
    for name in ("health","canvas"):
        commands.add_parser(name)
    for name in ("oc","styles"):
        commands.add_parser(name).add_argument("query", nargs="?", default="")
    for name in ("form","submit","status","apply","cancel","discard","wait"):
        commands.add_parser(name).add_argument("id")
    commands.add_parser("prepare").add_argument("file", help="JSON file or - for UTF-8 stdin")
    p=commands.add_parser("existing");p.add_argument("formId");p.add_argument("file")
    for name in ("offline-oc","offline-form"):
        commands.add_parser(name).add_argument("query")
    args=vars(parser.parse_args())
    root=Path(os.environ.get("PLANA_SUPPORT_DIR") or Path(os.environ["APPDATA"])/"com.plana"/"Plana app for windows")
    if args["op"].startswith("offline-"):
        # Only the managed library is authoritative; web caches and old Hive snapshots are excluded.
        stores=[]
        for path in (root/"external_oc").glob("*/source.json"):
            doc=json.loads(path.read_text(encoding="utf-8-sig"))
            if doc.get("managed") is True: stores.append(doc)
        if len(stores)!=1: raise ValueError("需要一份已迁入 Plana 的本地 OC 库")
        exact=args["op"]=="offline-form"
        items=[]
        for c in stores[0]["catalog"]["characters"]:
            for f in c["forms"]:
                if exact and f["id"]!=args["query"]:continue
                if not exact and args["query"].casefold() not in " ".join([c["name"],f["name"],c.get("owner",""),*c.get("aliases",[])]).casefold():continue
                item={"id":f["id"],"name":f["name"],"owner":c.get("owner","")}
                if exact:item.update(positive=f["prompt"],negative=f.get("negativePrompt",""),portrait=f.get("originalImage"))
                items.append(item)
        return {"matches":len(items),"items":items[:50]}
    cfg=json.loads((root/"codex-local"/"endpoint.json").read_text(encoding="utf-8-sig"))
    def send(data):
        conn=http.client.HTTPConnection("127.0.0.1",cfg["port"],timeout=45)
        try:
            conn.request("POST","/v1",json.dumps(data,ensure_ascii=False).encode("utf-8"),
                         {"Content-Type":"application/json","Authorization":"Bearer "+cfg["key"]})
            r=conn.getresponse()
            if r.status==403: raise ValueError("本次连接未获授权，请检查 Plana 是否已重启")
            result=json.loads(r.read())
            if r.status!=200: raise ValueError(result.get("error","Plana 请求失败"))
            return result
        finally:conn.close()
    if args["op"]=="prepare":
        raw=sys.stdin.buffer.read() if args["file"]=="-" else Path(args["file"]).read_bytes()
        args={**json.loads(raw.decode("utf-8-sig")),"op":"prepare"}
    elif args["op"]=="existing":
        args["imageBase64"]=base64.b64encode(Path(args.pop("file")).read_bytes()).decode("ascii")
    if args["op"]=="wait":
        args["op"]="status"
        while True:
            result=send(args)
            if result["status"] not in ("running","applying"):return result
            time.sleep(1)
    return send(args)

if __name__=="__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    try: print(json.dumps(main(),ensure_ascii=False,indent=2))
    except (OSError,ValueError,http.client.HTTPException) as e:
        sys.exit(f"Plana: {e}")

