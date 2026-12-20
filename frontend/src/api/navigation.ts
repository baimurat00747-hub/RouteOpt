import type { RouteResponse, RouteStep } from '../types/routing'

export function pointLabel(name: string, index: number) {
  const coordinate = /^[-+]?\d+\.\d+\s*,\s*[-+]?\d+\.\d+$/.test(name.trim())
  return coordinate || !name ? `Точка ${index + 1}` : name.split(',')[0].slice(0, 80)
}

export function validLanes(step: RouteStep) {
  const intersection = step.lane_groups.find(group => group.at_maneuver)
  return intersection?.lanes.flatMap((lane, index) => lane.valid ? [index + 1] : []) ?? []
}

export function routeContext(route: RouteResponse, names: string[]) {
  return {
    provider: route.provider,
    distance_m: route.distance_m,
    duration_s: route.duration_s,
    labels: names.map(pointLabel),
    legs: route.legs?.map(leg => ({
      distance_m: leg.distance_m,
      duration_s: leg.duration_s,
      summary: leg.summary.slice(0, 180),
      maneuvers: leg.steps
        .filter(step => !['depart', 'arrive', 'new name', 'notification'].includes(step.kind))
        .slice(0, 12)
        .map(step => ({
          instruction: step.instruction,
          street: step.street.slice(0, 180),
          offset_m: step.offset_m,
          lanes_from_left: validLanes(step),
        })),
    })),
    alternatives: route.alternatives?.slice(0, 3),
  }
}
