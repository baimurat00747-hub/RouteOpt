from probe import call
call('street-geometry','catalog.api.2gis.com','/3.0/items/byid',{'id':'9430150454182051','fields':'items.point,items.geometry.selection,items.geometry.centroid,items.geometry.hover'})
call('crossroads-pilot','catalog.api.2gis.com','/3.0/items',{'type':'crossroad,road','lon':76.947,'lat':43.2385,'radius':300,'region_id':67,'fields':'items.point,items.geometry.selection,items.geometry.centroid','page_size':3})
call('parking-attributes','catalog.api.2gis.com','/3.0/items',{'type':'parking','lon':76.947,'lat':43.2385,'radius':500,'region_id':67,'fields':'items.point,items.geometry.selection,items.capacity,items.is_paid,items.access,items.paving_type','page_size':2})
