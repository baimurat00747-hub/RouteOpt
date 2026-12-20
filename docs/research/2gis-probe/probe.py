import json, urllib.request, urllib.parse, urllib.error, sys, datetime, pathlib, hashlib
ROOT=pathlib.Path(__file__).resolve().parents[3]
import os, tempfile
OUT=pathlib.Path(os.environ.get('DGIS_PROBE_OUTPUT', tempfile.mkdtemp(prefix='dgis-probe-')))
OUT.mkdir(parents=True,exist_ok=True)
if os.environ.get('DGIS_PROBE_LIVE') != '1':
 raise SystemExit('Live API calls disabled. Read README.md; set DGIS_PROBE_LIVE=1 only for an authorized bounded run.')
KEY=os.environ.get('MAPGL_API_KEY', '').strip()
if not KEY:
 raise SystemExit('Set MAPGL_API_KEY for the live probe.')
def clean(v):
 if isinstance(v,str): return v.replace(KEY,'[REDACTED]')
 if isinstance(v,list): return [clean(x) for x in v]
 if isinstance(v,dict): return {k:('[REDACTED]' if k.lower() in ('key','api_key','apikey','token','authorization') else clean(x)) for k,x in v.items()}
 return v
def call(label, host, path, params=None, body=None):
 params=dict(params or {}); params['key']=KEY
 url='https://'+host+path+'?'+urllib.parse.urlencode(params)
 req=urllib.request.Request(url,data=None if body is None else json.dumps(body).encode(),headers={'Content-Type':'application/json','User-Agent':'RouteOpt/0.1 data-feasibility-probe'})
 try:
  with urllib.request.urlopen(req,timeout=25) as r: status=r.status; raw=r.read(2_000_001); content_type=r.headers.get('Content-Type')
 except urllib.error.HTTPError as e: status=e.code; raw=e.read(2_000_001); content_type=e.headers.get('Content-Type')
 except Exception as e:
  result={'label':label,'retrieved_at':datetime.datetime.now(datetime.timezone.utc).isoformat(),'transport_error':type(e).__name__,'message':clean(str(e))}
  (OUT/(label+'.json')).write_text(json.dumps(result,ensure_ascii=False,indent=2)); print(json.dumps(result,ensure_ascii=False)); return
 try: payload=json.loads(raw)
 except Exception: payload={'non_json_preview':raw[:1000].decode('utf8','replace')}
 result=clean({'label':label,'retrieved_at':datetime.datetime.now(datetime.timezone.utc).isoformat(),'method':'GET' if body is None else 'POST','host':host,'path':path,'params':{k:v for k,v in params.items() if k!='key'},'request_body':body,'http_status':status,'content_type':content_type,'bytes':len(raw),'payload':payload})
 (OUT/(label+'.json')).write_text(json.dumps(result,ensure_ascii=False,indent=2))
 if len(json.dumps(payload))<2200: preview=clean(payload)
 else: preview={'top_fields':list(payload),'saved_bytes':len(raw)}
 print(json.dumps({'label':label,'http_status':status,'payload':preview},ensure_ascii=False))
A={'lat':43.2381943,'lon':76.9449783}; B={'lat':43.2421729,'lon':76.9449367}
if __name__=='__main__':
 mode=sys.argv[1]
 if mode=='initial':
  call('routing-jam','routing.api.2gis.com','/routing/7.0.0/global',body={'points':[dict(type='stop',**p) for p in (A,B)],'transport':'driving','route_mode':'fastest','traffic_mode':'jam','output':'detailed','alternative':1,'locale':'ru'})
  call('places-street','catalog.api.2gis.com','/3.0/items',{'q':'Алматы улица Сатпаева','type':'street','fields':'items.point,items.geometry.centroid','page_size':1})
