from probe import call
host='catalog.api.2gis.com'
call('regions-almaty',host,'/2.0/region/search',{'q':'Алматы'})
call('geocode-pilot',host,'/3.0/items/geocode',{'lon':76.945,'lat':43.24,'type':'building','fields':'items.point,items.geometry.centroid','page_size':1})
call('places-pilot',host,'/3.0/items',{'q':'Сатпаева','point':'76.945,43.24','radius':1500,'type':'street','fields':'items.point,items.geometry','page_size':3})
call('suggest-pilot',host,'/3.0/suggests',{'q':'Абая','location':'76.945,43.24','suggest_type':'street','fields':'items.point','page_size':3})
call('markers-pilot',host,'/3.0/markers',{'q':'парковка','point':'76.945,43.24','radius':500,'page_size':3})
