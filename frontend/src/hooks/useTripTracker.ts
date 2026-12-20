import { useEffect, useRef, useState } from 'react'

import type {
  GPSPoint,
  TripStatus,
  TripSummary,
} from '../types/trip'


function haversine(a: GPSPoint, b: GPSPoint): number {
  const R = 6371000
  const rad = (value: number) => value * Math.PI / 180

  const dLat = rad(b.lat - a.lat)
  const dLon = rad(b.lon - a.lon)

  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(a.lat)) *
    Math.cos(rad(b.lat)) *
    Math.sin(dLon / 2) ** 2

  return 2 * R * Math.asin(
    Math.sqrt(Math.min(1, h))
  )
}

export function useTripTracker() {
  const [status, setStatus] =
    useState<TripStatus>('idle')

  const [points, setPoints] =
    useState<GPSPoint[]>([])

  const [speed, setSpeed] = useState(0)
  const [distance, setDistance] = useState(0)
  const [duration, setDuration] = useState(0)
  const [error, setError] = useState('')

  const [summary, setSummary] =
    useState<TripSummary | null>(null)

  const watchId = useRef<number | null>(null)
  const watchGeneration = useRef(0)
  const startedAt = useRef(0)
  const distanceRef = useRef(0)
  const pointsRef = useRef<GPSPoint[]>([])
  const activeRef = useRef(false)


  useEffect(() => {
    if (status !== 'active') return

    const timer = window.setInterval(() => {
      setDuration(
        Math.floor((Date.now() - startedAt.current) / 1000)
      )
    }, 1000)

    return () => window.clearInterval(timer)
  }, [status])


  useEffect(() => {
    return () => {
      activeRef.current = false

      if (watchId.current !== null) {
        navigator.geolocation.clearWatch(watchId.current)
        watchId.current = null
      }
    }
  }, [])

  function startTrip() {
    if (activeRef.current) return

    setError('')

    if (!navigator.geolocation) {
      setError('Геолокация недоступна')
      return
    }

    startedAt.current = Date.now()
    distanceRef.current = 0
    pointsRef.current = []
    activeRef.current = true
    const generation = ++watchGeneration.current

    setPoints([])
    setDistance(0)
    setDuration(0)
    setSpeed(0)
    setSummary(null)
    setStatus('active')

    watchId.current = navigator.geolocation.watchPosition(
      position => {
        if (!activeRef.current || generation !== watchGeneration.current) return

        const point: GPSPoint = {
          lat: position.coords.latitude,
          lon: position.coords.longitude,
          accuracy: position.coords.accuracy,
          speed: position.coords.speed,
          heading: position.coords.heading,
          timestamp: position.timestamp,
        }


        if (point.accuracy > 50) {
          setError('Низкая точность GPS')
          return
        }

        setError('')

        const previous =
          pointsRef.current[pointsRef.current.length - 1]

        if (previous) {
          const meters = haversine(previous, point)

          const seconds =
            (point.timestamp - previous.timestamp) / 1000

          if (seconds <= 0) return


          if (meters < 5) {
            setSpeed(
              Math.max(0, point.speed ?? 0) * 3.6
            )
            return
          }

          const calculatedSpeed = meters / seconds


          if (calculatedSpeed > 80) return

          distanceRef.current += meters
          setDistance(distanceRef.current)

          const speedMS = point.speed ?? calculatedSpeed

          setSpeed(Math.max(0, speedMS) * 3.6)
        } else {
          setSpeed(
            Math.max(0, point.speed ?? 0) * 3.6
          )
        }

        pointsRef.current.push(point)
        setPoints([...pointsRef.current])
      },

      gpsError => {
        if (!activeRef.current || generation !== watchGeneration.current) return

        setError(gpsError.message)
        setSpeed(0)

        if (gpsError.code === 1) {
          activeRef.current = false

          if (watchId.current !== null) {
            navigator.geolocation.clearWatch(watchId.current)
            watchId.current = null
          }

          setStatus('idle')
        }
      },

      {
        enableHighAccuracy: true,
        maximumAge: 0,
        timeout: 15000,
      },
    )
  }

  function stopTrip(): TripSummary | null {
    if (!activeRef.current) return null

    activeRef.current = false

    if (watchId.current !== null) {
      navigator.geolocation.clearWatch(watchId.current)
      watchId.current = null
    }

    const completedAt = Date.now()

    const durationSeconds =
      (completedAt - startedAt.current) / 1000

    const result: TripSummary = {
      startedAt: startedAt.current,
      completedAt,
      duration_s: durationSeconds,
      distance_m: distanceRef.current,

      average_speed_kmh:
        durationSeconds > 0
          ? distanceRef.current / durationSeconds * 3.6
          : 0,

      points: [...pointsRef.current],
    }

    setSummary(result)
    setDuration(Math.floor(durationSeconds))
    setSpeed(0)
    setStatus('completed')

    return result
  }

  return {
    status,
    points,
    speed,
    distance,
    duration,
    error,
    summary,
    currentPosition: points[points.length - 1] ?? null,
    startTrip,
    stopTrip,
  }
}