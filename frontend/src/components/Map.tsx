import { useEffect, useRef, useState } from 'react'
import * as maplibregl from 'maplibre-gl'
import 'maplibre-gl/dist/maplibre-gl.css'
import type { GPSPoint } from '../types/trip'
import workerUrl from 'maplibre-gl/dist/maplibre-gl-worker.mjs?worker&url'

import type {
  Coordinate,
  RouteResponse,
} from '../types/routing'

maplibregl.setWorkerUrl(workerUrl)

interface Props {
  onSelect: (point: Coordinate) => void
  origin: Coordinate | null
  destination: Coordinate | null
  route: RouteResponse | null
  userLocation: Coordinate | null
  trackPoints: GPSPoint[]
  tracking: boolean
  waypoints?: Coordinate[]
  fitTrack?: boolean
}

export default function Map({
  onSelect,
  origin,
  destination,
  route,
  userLocation,
  trackPoints,
  tracking,
  fitTrack = false,
  waypoints,
}: Props) {
  const container = useRef<HTMLDivElement>(null)
  const map = useRef<maplibregl.Map | null>(null)
  const markers = useRef<maplibregl.Marker[]>([])
  const onSelectRef = useRef(onSelect)

  const [mapReady, setMapReady] = useState(false)


  useEffect(() => {
    onSelectRef.current = onSelect
  }, [onSelect])


  useEffect(() => {
    if (!container.current) return

    const instance = new maplibregl.Map({
      container: container.current,

      style: {
        version: 8,

        sources: {
          osm: {
            type: 'raster',
            tiles: [
              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            ],
            tileSize: 256,
            attribution: '© OpenStreetMap contributors',
            maxzoom: 19,
          },
        },

        layers: [
          {
            id: 'osm',
            type: 'raster',
            source: 'osm',
          },
        ],
      },

      center: [76.945, 43.238],
      zoom: 14,
    })

    map.current = instance

    instance.addControl(
      new maplibregl.NavigationControl(),
      'top-right',
    )

    instance.on('load', () => {
      instance.addSource('route', {
        type: 'geojson',
        data: {
          type: 'FeatureCollection',
          features: [],
        },
      })


      instance.addLayer({
        id: 'route-outline',
        type: 'line',
        source: 'route',

        layout: {
          'line-join': 'round',
          'line-cap': 'round',
        },

        paint: {
          'line-color': '#ffffff',
          'line-width': 11,
        },
      })


      instance.addLayer({
        id: 'route-line',
        type: 'line',
        source: 'route',

        layout: {
          'line-join': 'round',
          'line-cap': 'round',
        },

        paint: {
          'line-color': '#2563eb',
          'line-width': 7,
        },
      })
      instance.addSource('gps-track', {
  type: 'geojson',
  data: {
    type: 'FeatureCollection',
    features: [],
  },
})

instance.addLayer({
  id: 'gps-track-line',
  type: 'line',
  source: 'gps-track',

  layout: {
    'line-join': 'round',
    'line-cap': 'round',
  },

  paint: {
    'line-color': '#f97316',
    'line-width': 5,
    'line-opacity': 0.9,
  },
})
      setMapReady(true)

      console.log('Map initialized')
    })

    instance.on('click', event => {
      onSelectRef.current({
        lat: event.lngLat.lat,
        lon: event.lngLat.lng,
      })
    })

    instance.on('error', event => {
      console.error('MapLibre error:', event.error)
    })

    return () => {
      markers.current.forEach(marker => marker.remove())
      markers.current = []

      instance.remove()

      map.current = null
      setMapReady(false)
    }
  }, [])

useEffect(() => {
  const instance = map.current

  if (!instance || !mapReady) return

  const source = instance.getSource(
    'gps-track',
  ) as maplibregl.GeoJSONSource | undefined

  if (!source) return

  if (trackPoints.length < 2) {
    source.setData({
      type: 'FeatureCollection',
      features: [],
    })

    return
  }

  source.setData({
    type: 'Feature',
    properties: {},
    geometry: {
      type: 'LineString',
      coordinates: trackPoints.map(point => [
        point.lon,
        point.lat,
      ]),
    },
  })
  if (fitTrack) {
    const bounds = new maplibregl.LngLatBounds()
    for (const point of trackPoints) bounds.extend([point.lon, point.lat])
    instance.fitBounds(bounds, { padding: 70, maxZoom: 17, duration: 600 })
  }
}, [trackPoints, mapReady, fitTrack])

  useEffect(() => {
    const instance = map.current

    if (!instance || !mapReady) return

    markers.current.forEach(marker => marker.remove())
    markers.current = []

    const points = [
      {
        point: origin,
        color: '#16a34a',
      },
      {
        point: destination,
        color: '#dc2626',
      },
      ...(waypoints ?? []).map(point => ({ point, color: '#8b5cf6' })),
    ]

    points.forEach(({ point, color }) => {
      if (!point) return

      const marker = new maplibregl.Marker({
        color,
      })
        .setLngLat([point.lon, point.lat])
        .addTo(instance)

      markers.current.push(marker)
    })
  }, [origin, destination, waypoints, mapReady])


  useEffect(() => {
    const instance = map.current

    if (!instance || !mapReady || !userLocation) return

    const element = document.createElement('div')
    element.className = 'user-location-marker'

    const marker = new maplibregl.Marker({
      element,
    })
      .setLngLat([
        userLocation.lon,
        userLocation.lat,
      ])
      .addTo(instance)

    if (tracking) {
  instance.easeTo({
    center: [
      userLocation.lon,
      userLocation.lat,
    ],
    duration: 500,
  })
} else {
  instance.flyTo({
    center: [
      userLocation.lon,
      userLocation.lat,
    ],
    zoom: 16,
    duration: 1200,
  })
}

    return () => {
      marker.remove()
    }
}, [userLocation, mapReady, tracking])


  useEffect(() => {
    const instance = map.current

    if (!instance || !mapReady) return

    const source = instance.getSource(
      'route',
    ) as maplibregl.GeoJSONSource | undefined

    if (!source) return

    if (!route) {
      source.setData({
        type: 'FeatureCollection',
        features: [],
      })

      return
    }

    const coordinates = route.geometry.coordinates

    if (coordinates.length < 2) {
      console.error('Invalid route coordinates')
      return
    }

    source.setData({
      type: 'Feature',
      properties: {},
      geometry: {
        type: 'LineString',
        coordinates,
      },
    })

    const bounds = new maplibregl.LngLatBounds()

    coordinates.forEach(point => {
      bounds.extend(point)
    })

    instance.fitBounds(bounds, {
      padding: 100,
      maxZoom: 17,
      duration: 800,
    })

    console.log('Drawing route:', route.geometry)
  }, [route, mapReady])

  return (
    <div
      ref={container}
      style={{
        width: '100%',
        height: '100%',
      }}
    />
  )
}