import { authenticatedFetch } from './auth'
import { webSnapRadiusM } from './routing'
import type {
  RouteRequest,
  RouteResponse,
} from '../types/routing'

import type { GPSPoint } from '../types/trip'

export interface TripResponse {
  id: string
  status: 'active' | 'finished'
  started_at: string
  finished_at: string | null
  route: RouteResponse
}

export interface GPSBatchResponse {
  received: number
  inserted: number
  duplicates: number
}

const BASE_URL = '/api/v1/trips'

async function request<T>(
  path: string,
  options?: RequestInit,
): Promise<T> {
  const response = await authenticatedFetch(
    `${BASE_URL}${path}`,
    {
      ...options,

      headers: {
        'Content-Type': 'application/json',
        ...options?.headers,
      },
    },
  )

  const data = await response.json()

  if (!response.ok) {
    throw new Error(
      data.error?.message ??
      `HTTP error: ${response.status}`,
    )
  }

  return data as T
}


export function createTrip(
  body: RouteRequest,
  idempotencyKey: string,
): Promise<TripResponse> {
  return request<TripResponse>('', {
    method: 'POST',

    headers: {
      'Idempotency-Key': idempotencyKey,
    },

    body: JSON.stringify({ ...body, snap_radius_m: body.snap_radius_m ?? webSnapRadiusM }),
  })
}


export function uploadPoints(
  tripId: string,
  points: GPSPoint[],
): Promise<GPSBatchResponse> {
  return request<GPSBatchResponse>(
    `/${tripId}/points`,
    {
      method: 'POST',

      body: JSON.stringify({
        points: points.map(point => ({
          latitude: point.lat,
          longitude: point.lon,
          accuracy_m: point.accuracy,
          speed_mps: point.speed,
          heading: point.heading,
          recorded_at: new Date(
            point.timestamp,
          ).toISOString(),
        })),
      }),
    },
  )
}


export function finishTrip(
  tripId: string,
): Promise<TripResponse> {
  return request<TripResponse>(
    `/${tripId}/finish`,
    {
      method: 'POST',
    },
  )
}


export function getTrips(
  limit = 20,
  offset = 0,
  signal?: AbortSignal,
): Promise<TripResponse[]> {
  return request<TripResponse[]>(
    `?limit=${limit}&offset=${offset}`, { signal },
  )
}


export function getTrip(
  tripId: string,
): Promise<TripResponse> {
  return request<TripResponse>(`/${tripId}`)
}

type StoredPoint = {
  latitude: number
  longitude: number
  accuracy_m: number
  speed_mps: number | null
  heading: number | null
  recorded_at: string
}

export async function getTripTrack(tripId: string, signal: AbortSignal): Promise<GPSPoint[]> {
  const limit = 2000
  const points: GPSPoint[] = []
  for (let offset = 0; ; offset += limit) {
    const batch = await request<StoredPoint[]>(
      `/${encodeURIComponent(tripId)}/points?limit=${limit}&offset=${offset}`,
      { signal },
    )
    points.push(...batch.map(point => ({
      lat: point.latitude,
      lon: point.longitude,
      accuracy: point.accuracy_m,
      speed: point.speed_mps,
      heading: point.heading,
      timestamp: Date.parse(point.recorded_at),
    })))
    if (batch.length < limit) return points
  }
}
