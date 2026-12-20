import { pointLabel, validLanes } from '../api/navigation'
import type { RouteResponse } from '../types/routing'

function distance(meters: number) {
  return meters < 1000 ? `${Math.round(meters)} м` : `${(meters / 1000).toFixed(2)} км`
}

export default function RouteDirections({ route, names }: {route: RouteResponse; names: string[]}) {
  const labels = names.map(pointLabel)
  if (!route.legs?.length) return null
  return (
    <details className="route-directions">
      <summary>Участки и манёвры</summary>
      {route.legs.map((leg, index) => (
        <section key={index}>
          <strong>{labels[index]} → {labels[index + 1]}</strong>
          <p>{distance(leg.distance_m)} · {Math.round(leg.duration_s / 60)} мин</p>
          {leg.summary && <p>{leg.summary}</p>}
          <ol>
            {leg.steps.map((step, i) => {
              const lanes = validLanes(step)
              return (
                <li key={i}>
                  <span>{distance(step.offset_m)}</span>
                  <div>
                    {step.instruction}{step.street && ' · ' + step.street}
                    {step.exits && <small>Съезд {step.exits}</small>}
                    {step.destinations && <small>По указателям на {step.destinations}</small>}
                    {lanes.length > 0 && <small>Полосы слева — {lanes.join(', ')}</small>}
                  </div>
                </li>
              )
            })}
          </ol>
        </section>
      ))}
      {route.alternatives?.map((alternative, index) => (
        <section key={index}>
          <strong>Другой вариант · {distance(alternative.distance_m)} · {Math.round(alternative.duration_s / 60)} мин</strong>
          <p>{alternative.summary}</p>
        </section>
      ))}
    </details>
  )
}
