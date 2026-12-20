import { useCallback, useEffect, useRef, useState } from 'react'

import {
  createTrip,
  uploadPoints,
  finishTrip,
} from '../api/trips'

import type { useTripTracker } from './useTripTracker'
import type { GPSPoint } from '../types/trip'
import type { RouteRequest } from '../types/routing'

type Tracker = ReturnType<typeof useTripTracker>

type SyncStatus =
  | 'idle'
  | 'starting'
  | 'recording'
  | 'finishing'
  | 'finish_error'
  | 'completed'

const BATCH_SIZE = 500
const SYNC_INTERVAL = 10000

export function useTripSync(tracker: Tracker) {
  const [tripId, setTripId] =
    useState<string | null>(null)

  const [status, setStatus] =
    useState<SyncStatus>('idle')

  const [syncedCount, setSyncedCount] = useState(0)
  const [syncing, setSyncing] = useState(false)
  const [error, setError] = useState('')

  const tripIdRef = useRef<string | null>(null)
  const statusRef = useRef<SyncStatus>('idle')
  const sentRef = useRef(0)

  const pointsRef = useRef<GPSPoint[]>([])
  const finalPointsRef = useRef<GPSPoint[]>([])

  const inFlightRef =
    useRef<Promise<void> | null>(null)

  const startKeyRef = useRef<{
    body: string
    key: string
  } | null>(null)

  useEffect(() => {
    pointsRef.current = tracker.points
  }, [tracker.points])

  function changeStatus(next: SyncStatus) {
    statusRef.current = next
    setStatus(next)
  }


  const flushPoints = useCallback(
    async (points: GPSPoint[]) => {
      const id = tripIdRef.current

      if (!id) return

      while (sentRef.current < points.length) {
        const batch = points.slice(
          sentRef.current,
          sentRef.current + BATCH_SIZE,
        )

        const result = await uploadPoints(id, batch)

        if (
          result.received !== batch.length ||
          result.inserted + result.duplicates !== batch.length
        ) {
          throw new Error(
            'Некорректное подтверждение записи GPS',
          )
        }



        sentRef.current += batch.length

        setSyncedCount(sentRef.current)
      }
    },
    [],
  )


  useEffect(() => {
    if (status !== 'recording') return

    const timer = window.setInterval(() => {
      if (
        statusRef.current !== 'recording' ||
        inFlightRef.current
      ) return

      if (
        sentRef.current >= pointsRef.current.length
      ) return

      setSyncing(true)

      const task = flushPoints(pointsRef.current)
        .then(() => {
          setError('')
        })
        .catch(err => {
          setError(
            err instanceof Error
              ? err.message
              : 'Ошибка синхронизации GPS',
          )
        })
        .finally(() => {
          inFlightRef.current = null
          setSyncing(false)
        })

      inFlightRef.current = task

    }, SYNC_INTERVAL)

    return () => window.clearInterval(timer)

  }, [status, flushPoints])


  async function start(body: RouteRequest) {
    if (
      statusRef.current !== 'idle' &&
      statusRef.current !== 'completed'
    ) return null

    if (!navigator.geolocation) {
      setError('Геолокация недоступна')
      return null
    }

    changeStatus('starting')
    setError('')

    const bodyKey = JSON.stringify(body)

    if (startKeyRef.current?.body !== bodyKey) {
      startKeyRef.current = {
        body: bodyKey,
        key: crypto.randomUUID(),
      }
    }

    try {
      const trip = await createTrip(
        body,
        startKeyRef.current.key,
      )

      if (trip.status !== 'active') {
        throw new Error('Поездка уже завершена')
      }

      tripIdRef.current = trip.id
      setTripId(trip.id)

      sentRef.current = 0
      pointsRef.current = []
      finalPointsRef.current = []

      setSyncedCount(0)
      startKeyRef.current = null

      tracker.startTrip()

      changeStatus('recording')

      return trip

    } catch (err) {
      setError(
        err instanceof Error
          ? err.message
          : 'Не удалось создать поездку',
      )

      changeStatus('idle')

      return null
    }
  }


  async function stop() {
    if (
      statusRef.current !== 'recording' &&
      statusRef.current !== 'finish_error'
    ) return null

    const id = tripIdRef.current

    if (!id) return null

    if (statusRef.current === 'recording') {
      const summary = tracker.stopTrip()

      finalPointsRef.current =
        summary?.points ?? pointsRef.current
    }

    changeStatus('finishing')
    setError('')
    setSyncing(true)

    try {

      if (inFlightRef.current) {
        await inFlightRef.current
      }


      await flushPoints(finalPointsRef.current)


      const result = await finishTrip(id)

      changeStatus('completed')

      return result

    } catch (err) {
      setError(
        err instanceof Error
          ? err.message
          : 'Не удалось завершить поездку',
      )

      changeStatus('finish_error')

      return null

    } finally {
      setSyncing(false)
    }
  }

  const locked =
    status === 'starting' ||
    status === 'recording' ||
    status === 'finishing' ||
    status === 'finish_error'

  return {
    tripId,
    status,
    syncedCount,
    syncing,
    error,
    locked,
    start,
    stop,
  }
}