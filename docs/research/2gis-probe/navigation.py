from probe import call,A,B,OUT,ROOT
import json, math, datetime
call('matrix-pilot','routing.api.2gis.com','/get_dist_matrix',{'version':'2.0'},body={'points':[A,B],'sources':[0],'targets':[1],'transport':'driving','type':'jam'})
call('isochrone-pilot','routing.api.2gis.com','/isochrone/2.0.0',body={'start':A,'durations':[60],'transport':'driving'})
src=json.loads(json.loads((ROOT/'app/assets/offline/almaty-pilot.roads.json').read_text())['osm_json'])
nodes={x['id']:x for x in src['elements'] if x['type']=='node'}
for w in src['elements']:
 if w['type']!='way' or 'Сәтбаев' not in w.get('tags',{}).get('name',''): continue
 pts=[nodes[i] for i in w['nodes'] if i in nodes]
 found=False
 for a,b in zip(pts,pts[1:]):
  if not all(43.236<p['lat']<43.241 and 76.94<p['lon']<76.95 for p in [a,b]): continue
  distance=math.hypot((a['lat']-b['lat'])*111000,(a['lon']-b['lon'])*81000)
  if distance<65: continue
  t0=int(datetime.datetime.now(datetime.timezone.utc).timestamp())-90
  query=[{'lat':a['lat']+(b['lat']-a['lat'])*i/9,'lon':a['lon']+(b['lon']-a['lon'])*i/9,'utc':t0+i*5} for i in range(10)]
  (OUT/'matching-input-provenance.json').write_text(json.dumps({'synthetic':True,'source':'bundled public OSM pilot','way_id':w['id'],'note':'Interpolated test points and artificial timestamps, NOT recorded GPS or measured traffic','distance_m':distance},indent=2))
  call('map-matching-pilot','routing.api.2gis.com','/map_matching/1.0.0',body={'query':query,'need_speed_limits':True,'bad_point_tolerance':'low'})
  found=True;break
 if found: break
call('geocode-address','catalog.api.2gis.com','/3.0/items/geocode',{'q':'Алматы проспект Абая 10','fields':'items.point,items.geometry.centroid','page_size':1})
call('categories-parking','catalog.api.2gis.com','/2.0/catalog/rubric/search',{'q':'парковки','region_id':67,'page_size':3})
