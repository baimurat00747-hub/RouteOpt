export interface GPSPoint {
  lat: number
  lon: number
  accuracy: number
  speed: number | null
  heading: number | null
  timestamp: number
}

export type TripStatus =
  | 'idle'
  | 'active'
  | 'completed'

export interface TripSummary {
  startedAt: number
  completedAt: number
  duration_s: number
  distance_m: number
  average_speed_kmh: number
  points: GPSPoint[]
}