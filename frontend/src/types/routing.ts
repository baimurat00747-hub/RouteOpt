export interface Coordinate {
  lat: number
  lon: number
}

export interface RouteRequest {
  origin: Coordinate
  destination: Coordinate
  waypoints?: Coordinate[]
  snap_radius_m?: number
}

export interface RouteResponse {
  api_version: number
  provider: 'osrm' | 'local_graph'

  geometry: {
    type: 'LineString'
    coordinates: [number, number][]
  }

  distance_m: number
  duration_s: number
  warnings: string[]
  legs?: RouteLeg[]
  alternatives?: RouteSummary[]
  waypoints?: Coordinate[]
}
export interface RouteSummary {
  summary: string
  distance_m: number
  duration_s: number
}

export interface RouteStep {
  kind: string
  modifier: string | null
  instruction: string
  street: string
  offset_m: number
  distance_m: number
  duration_s: number
  destinations: string | null
  exits: string | null
  lane_groups: {
    at_maneuver: boolean
    lanes: {valid: boolean; indications: string[]}[]
    location: [number, number]
  }[]
}

export interface RouteLeg extends RouteSummary {
  steps: RouteStep[]
  segment_duration_s: number | null
}
