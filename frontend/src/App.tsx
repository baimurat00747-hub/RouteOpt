import { useEffect, useRef, useState, useSyncExternalStore } from 'react'
import { useTripTracker } from './hooks/useTripTracker'
import TripPanel from './components/TripPanel'
import RouteDirections from './components/RouteDirections'
import AuthPanel from './components/AuthPanel'
import AssistantRouteDraft from './components/AssistantRouteDraft'
import type { SelectedDraft } from './components/AssistantRouteDraft'
import TripHistory from './components/TripHistory'
import type { TripPreview } from './components/TripHistory'
import { currentSession, subscribeSession } from './api/auth'
import Map from './components/Map'
import SearchBar from './components/SearchBar'
import { getRoute } from './api/routing'
import { useGeolocation } from './hooks/useGeolocation'
import { useTripSync } from './hooks/useTripSync'
import type {
  Coordinate,
  RouteResponse,
  RouteRequest,
} from './types/routing'

import type { SearchResult } from './types/geocoding'

import './App.css'

function App() {
  const [origin, setOrigin] =
    useState<Coordinate | null>(null)
  const gps = useGeolocation()
  const tracker = useTripTracker()
  const session = useSyncExternalStore(subscribeSession, currentSession)
const sync = useTripSync(tracker)

const tripActive = sync.locked
  const [showHistory, setShowHistory] = useState(false)
  const [preview, setPreview] = useState<{ userId: string; trip: TripPreview } | null>(null)
  const historyTrip = showHistory && preview?.userId === session?.user.id ? preview?.trip : null
  const historyPoints = historyTrip?.points ?? []
  const showTrack = historyPoints.length >= 2
  const historyRoute = historyTrip?.trip.route
  const historyGeometry = historyRoute?.geometry.coordinates ?? []
  const asPoint = (point?: [number, number]) => point ? { lon: point[0], lat: point[1] } : null
  const historyEndpoints = showTrack
    ? [historyPoints[0], historyPoints[historyPoints.length - 1]]
    : [asPoint(historyGeometry[0]), asPoint(historyGeometry.at(-1))]
  const [destination, setDestination] =
    useState<Coordinate | null>(null)

  const [originName, setOriginName] = useState('')
  const [destinationName, setDestinationName] = useState('')
  const [stops, setStops] = useState<{ id: number; name: string; point: Coordinate | null }[]>([])
  const nextStop = useRef(0)
  const [pickStop, setPickStop] = useState<number | null>(null)
  const waypoints = stops.flatMap(stop => stop.point ? [stop.point] : [])
  const routeNames = [originName, ...stops.map(stop => stop.name), destinationName]
  const stopsReady = waypoints.length === stops.length

  function updateStop(id: number, name: string, point: Coordinate | null) {
    setStops(current => current.map(stop => stop.id === id ? { id, name, point } : stop))
    setRoute(null)
    setError('')
  }

  const [route, setRoute] =
    useState<RouteResponse | null>(null)

  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')
  const routeRequest = useRef<AbortController | null>(null)
  const gpsRevision = useRef(0)

  useEffect(() => () => {
    routeRequest.current?.abort()
    routeRequest.current = null
    gpsRevision.current++
  }, [])

  const lastAccount = useRef(session?.user.id)
  useEffect(() => {
    if (lastAccount.current && lastAccount.current !== session?.user.id) {
      routeRequest.current?.abort()
      routeRequest.current = null
      gpsRevision.current++
      setLoading(false)
      setOrigin(null)
      setDestination(null)
      setOriginName('')
      setDestinationName('')
      setStops([])
      setPickStop(null)
      setRoute(null)
      setError('')
    }
    lastAccount.current = session?.user.id
  }, [session?.user.id])

  function coordinateName(point: Coordinate) {
    return `${point.lat.toFixed(5)}, ${point.lon.toFixed(5)}`
  }

  function selectPoint(point: Coordinate) {
    if (routeRequest.current) return
    if (tripActive) return

    if (pickStop !== null) {
      updateStop(pickStop, coordinateName(point), point)
      setPickStop(null)
      return
    }

    setError('')
    setRoute(null)

    if (!origin) {
      gpsRevision.current++
      setOrigin(point)
      setOriginName(coordinateName(point))
    } else if (!destination) {
      setDestination(point)
      setDestinationName(coordinateName(point))
    } else {
      gpsRevision.current++
      setOrigin(point)
      setOriginName(coordinateName(point))
      setDestination(null)
      setDestinationName('')
    }
  }

  function selectOrigin(result: SearchResult) {
    if (tripActive) return
    gpsRevision.current++
    setOrigin({
      lat: result.lat,
      lon: result.lon,
    })

    setOriginName(result.name)
    setRoute(null)
    setError('')
  }

  function selectDestination(result: SearchResult) {
    if (tripActive) return
    setDestination({
      lat: result.lat,
      lon: result.lon,
    })

    setDestinationName(result.name)
    setRoute(null)
    setError('')
  }
  async function startTrip() {
  if (
    !origin ||
    !destination ||
    !stopsReady ||
    !route ||
    loading ||
    gps.loading ||
    tripActive
  ) return

  const trip = await sync.start({
    origin,
    destination,
    waypoints,
  })

  if (trip) {
    setRoute(trip.route)
  }
}
  function swapPoints() {
    if (routeRequest.current) return
    if (tripActive) return
    gpsRevision.current++
    setOrigin(destination)
    setDestination(origin)
    setStops(current => [...current].reverse())
    setPickStop(null)

    setOriginName(destinationName)
    setDestinationName(originName)

    setRoute(null)
    setError('')
  }
  async function useCurrentLocation() {
  if (loading || gps.loading) return
  if (tripActive) return
  setError('')

  const revision = ++gpsRevision.current
  try {
    const point = await gps.locate()
    if (gpsRevision.current !== revision) return

    setOrigin(point)
    setOriginName('Моё местоположение')
    setRoute(null)
  } catch {

  }
}
  async function requestRoute(body: RouteRequest) {
    if (routeRequest.current) return
    const controller = new AbortController()
    routeRequest.current = controller
    setLoading(true)
    setError('')
    setRoute(null)

    try {
      const result = await getRoute(body, controller.signal)
      if (!controller.signal.aborted) setRoute(result)
    } catch (err) {
      if (!controller.signal.aborted) {
        setError(err instanceof Error ? err.message : 'Ошибка маршрутизации')
      }
    } finally {
      if (routeRequest.current === controller && !controller.signal.aborted) {
        routeRequest.current = null
        setLoading(false)
      }
    }
  }

  function buildRoute() {
    if (!origin || !destination || !stopsReady || gps.loading || tripActive) return
    void requestRoute({ origin, destination, waypoints })
  }

  function applyAssistantDraft(draft: SelectedDraft) {
    if (routeRequest.current || tripActive || showHistory) return
    gpsRevision.current++
    setOrigin(draft.origin.point)
    setOriginName(draft.origin.name)
    setDestination(draft.destination.point)
    setDestinationName(draft.destination.name)
    setStops(draft.stops.map(stop => ({ ...stop, id: ++nextStop.current })))
    setPickStop(null)
    setError('')
    setRoute(draft.route)
  }

  const [dialogRevision, setDialogRevision] = useState(0)
  function reset() {
    if (tripActive || routeRequest.current) return
    if (session) sessionStorage.removeItem('routeopt.dialog.' + session.user.id)
    setDialogRevision(value => value + 1)
    gpsRevision.current++
    setOrigin(null)
    setDestination(null)

    setOriginName('')
    setDestinationName('')
    setStops([])
    setPickStop(null)

    setRoute(null)
    setError('')
  }

  return (
    <main className="app">
      <Map
  onSelect={showHistory ? () => {} : selectPoint}
  origin={showHistory ? historyEndpoints[0] : origin}
  destination={showHistory ? historyEndpoints[1] : destination}
  route={showHistory ? (showTrack ? null : historyRoute ?? null) : route}
  userLocation={
    showHistory ? null : tracker.currentPosition ?? gps.location
  }
  trackPoints={showHistory ? historyPoints : tracker.points}
  fitTrack={showHistory}
  waypoints={showHistory ? historyRoute?.waypoints : route?.waypoints ?? waypoints}
  tracking={sync.status === 'recording'}
/>

      <aside className="panel">
        <header className="panel-header">
          <div className="brand">
            <div className="brand-mark" aria-hidden="true">
              <svg
                width="18"
                height="18"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2.3"
                strokeLinecap="round"
                strokeLinejoin="round"
              >
                <polygon points="3 11 22 2 13 21 11 13 3 11" />
              </svg>
            </div>
            <div className="brand-text">
              <h1>RouteOpt</h1>
              <span className="subtitle">Алматы</span>
            </div>
          </div>

          <div className="header-badges">
            {gps.accuracy !== null && (
              <span className="gps-accuracy" title="Точность GPS">
                ±{Math.round(gps.accuracy)} м
              </span>
            )}
            {tripActive && (
              <span className="header-live-pill">LIVE</span>
            )}
          </div>
        </header>

        <AuthPanel tripActive={tripActive} />
        <nav className="secondary-actions" aria-label="Разделы RouteOpt">
          <button className="secondary" aria-pressed={!showHistory} onClick={() => { setShowHistory(false); setPreview(null) }}>Маршрут</button>
          <button className="secondary" aria-pressed={showHistory} disabled={tripActive} onClick={() => setShowHistory(true)}>История поездок</button>
        </nav>
        {showHistory ? (
          session ? <TripHistory key={session.user.id} onPreview={trip => setPreview(trip ? { userId: session.user.id, trip } : null)} />
            : <p>Войдите, чтобы открыть историю поездок.</p>
        ) : <>
        {session ? (
          <AssistantRouteDraft
            key={session.user.id + ':' + dialogRevision}
            userId={session.user.id}
            route={route}
            names={routeNames}
            locating={gps.loading}
            locationError={gps.error}
            onReset={reset}
            canRestore={!origin && !destination && !stops.length}
            location={tracker.currentPosition ?? gps.location}
            disabled={loading || tripActive}
            onLocate={() => gps.locate().catch(() => null)}
            onApply={applyAssistantDraft}
          />
        ) : (
          <p className="ai-draft-locked">
            Войдите в аккаунт выше, чтобы заполнять маршрут через ИИ.
          </p>
        )}

        <div className="route-inputs-card">
          <div className="route-inputs-track" aria-hidden="true">
            <span className="track-line" />
          </div>

          <div className="route-inputs-fields">
            <SearchBar
              label="Откуда"
              marker="origin"
              placeholder="Откуда (или выберите на карте)"
              value={originName}
              disabled={loading || tripActive}
              onChange={value => {
                gpsRevision.current++
                setOriginName(value)
                setOrigin(null)
                setRoute(null)
                setError('')
              }}
              onSelect={selectOrigin}
              trailingAction={
                <button
                  className="location-button"
                  title="Моё местоположение"
                  aria-label="Моё местоположение"
                  disabled={gps.loading || loading}
                  onClick={useCurrentLocation}
                >
                  <svg
                    className={gps.loading ? 'is-spinning' : undefined}
                    width="16"
                    height="16"
                    viewBox="0 0 24 24"
                    fill="none"
                    stroke="currentColor"
                    strokeWidth="2.2"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                    aria-hidden="true"
                  >
                    <circle cx="12" cy="12" r="3" />
                    <path d="M12 2v3" />
                    <path d="M12 19v3" />
                    <path d="M2 12h3" />
                    <path d="M19 12h3" />
                    <circle cx="12" cy="12" r="7" />
                  </svg>
                </button>
              }
            />

            <div className="inputs-divider" aria-hidden="true" />

            {stops.map((stop, index) => (
              <div key={stop.id} className="routeopt-stop">
                <SearchBar
                  label={`Остановка ${index + 1}`}
                  placeholder={`Остановка ${index + 1}`}
                  value={stop.name}
                  disabled={loading || tripActive}
                  onChange={name => updateStop(stop.id, name, null)}
                  onSelect={result => {
                    updateStop(stop.id, result.name, { lat: result.lat, lon: result.lon })
                    setPickStop(null)
                  }}
                />
                <button type="button" className="secondary" aria-pressed={pickStop === stop.id}
                  disabled={loading || tripActive}
                  onClick={() => setPickStop(pickStop === stop.id ? null : stop.id)}>
                  {pickStop === stop.id ? 'Нажмите на карту' : 'На карте'}
                </button>
                <button type="button" className="secondary" disabled={loading || tripActive}
                  onClick={() => {
                    setStops(current => current.filter(item => item.id !== stop.id))
                    if (pickStop === stop.id) setPickStop(null)
                    setRoute(null)
                    setError('')
                  }}>Удалить</button>
              </div>
            ))}
            <button type="button" className="secondary" disabled={loading || tripActive || stops.length >= 8}
              onClick={() => {
                const id = ++nextStop.current
                setStops(current => [...current, { id, name: '', point: null }])
                setRoute(null)
                setError('')
              }}>Добавить остановку</button>

            <SearchBar
              label="Куда"
              marker="destination"
              placeholder="Куда"
              value={destinationName}
              disabled={loading || tripActive}
              onChange={value => {
                setDestinationName(value)
                setDestination(null)
                setRoute(null)
                setError('')
              }}
              onSelect={selectDestination}
            />
          </div>

          <button
            className="swap-button"
            title="Поменять местами"
            aria-label="Поменять местами"
            disabled={!origin || !destination || loading}
            onClick={swapPoints}
          >
            <svg
              width="16"
              height="16"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.2"
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <path d="m7 4-4 4 4 4" />
              <path d="M3 8h11" />
              <path d="m17 20 4-4-4-4" />
              <path d="M21 16H10" />
            </svg>
          </button>
        </div>

        {gps.error && (
          <p className="error" role="alert">{gps.error}</p>
        )}

        <div className="actions-bar">
          <button
            className="primary"
            disabled={!origin || !destination || !stopsReady || loading}
            onClick={buildRoute}
          >
            <svg
              width="16"
              height="16"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.2"
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <circle cx="6" cy="19" r="3" />
              <path d="M9 19h8.5a3.5 3.5 0 0 0 0-7h-11a3.5 3.5 0 0 1 0-7H15" />
              <circle cx="18" cy="5" r="3" />
            </svg>
            <span>
              {loading
                ? 'Построение...'
                : 'Построить маршрут'}
            </span>
          </button>

          <button
            className="reset-button"
            title="Сбросить"
            aria-label="Сбросить маршрут"
            disabled={loading}
            onClick={reset}
          >
            <svg
              width="16"
              height="16"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.1"
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8" />
              <path d="M3 3v5h5" />
            </svg>
          </button>
        </div>

        {error && (
          <p className="error" role="alert">{error}</p>
        )}

        {route && (
          <section className="result">
            <div className="result-summary">
              <div className="result-main-metric">
                <strong>
                  {Math.ceil(route.duration_s / 60)}
                </strong>
                <span>мин</span>
              </div>

              <span className="result-dot" aria-hidden="true" />

              <div className="result-sub-metric">
                <strong>
                  {(route.distance_m / 1000).toFixed(2)}
                </strong>
                <span>км</span>
              </div>
            </div>

            <div className="result-meta">
              <span className="result-ready">Маршрут готов</span>
              <span className="result-tag">Авто</span>
            </div>
            <RouteDirections route={route} names={routeNames} />
          </section>
        )}

        <TripPanel
          tracker={tracker}
          sync={sync}
          hasRoute={
            session !== null &&
            route !== null &&
            !loading &&
            !gps.loading
          }
          onStart={() => void startTrip()}
        />
        </>}
      </aside>
    </main>
  )
}

export default App