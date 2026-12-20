import type {
  RouteRequest,
  RouteResponse,
} from '../types/routing'

export const webSnapRadiusM = 75

export async function getRoute(
  request: RouteRequest,
  signal?: AbortSignal,
): Promise<RouteResponse> {

  const response = await fetch('/api/v1/routes', {
    method: 'POST',
    signal,

    headers: {
      'Content-Type': 'application/json',
    },

    body: JSON.stringify({
      ...request,
      snap_radius_m: request.snap_radius_m ?? webSnapRadiusM,
    }),
  })

  const data = await response.json()

  if (!response.ok) {
    throw new Error(
      data.error?.message ?? 'Routing failed'
    )
  }

  return data
}