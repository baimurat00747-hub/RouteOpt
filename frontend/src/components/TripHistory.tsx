import { useEffect, useRef, useState } from 'react'
import { getTrips, getTripTrack } from '../api/trips'
import type { TripResponse } from '../api/trips'
import type { GPSPoint } from '../types/trip'

export type TripPreview = { trip: TripResponse; points: GPSPoint[] }

const pageSize = 20
const dateFormat = new Intl.DateTimeFormat('ru', { dateStyle: 'medium', timeStyle: 'short' })
const errorText = (error: unknown) => error instanceof Error ? error.message : 'Не удалось загрузить историю'

export default function TripHistory({ onPreview }: { onPreview: (preview: TripPreview | null) => void }) {
  const [trips, setTrips] = useState<TripResponse[] | null>(null)
  const [hasMore, setHasMore] = useState(false)
  const [pageLoading, setPageLoading] = useState(false)
  const [error, setError] = useState('')
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const [detailLoading, setDetailLoading] = useState(false)
  const [detailError, setDetailError] = useState('')
  const [detail, setDetail] = useState<TripPreview | null>(null)
  const listRequest = useRef<AbortController | null>(null)
  const detailRequest = useRef<AbortController | null>(null)

  useEffect(() => {
    const controller = new AbortController()
    listRequest.current = controller
    void getTrips(pageSize, 0, controller.signal).then(page => {
      if (controller.signal.aborted) return
      setTrips(page)
      setHasMore(page.length === pageSize)
    }).catch(reason => {
      if (!controller.signal.aborted) setError(errorText(reason))
    })
    return () => {
      listRequest.current?.abort()
      detailRequest.current?.abort()
    }
  }, [])

  async function loadPage(offset: number) {
    listRequest.current?.abort()
    const controller = new AbortController()
    listRequest.current = controller
    setPageLoading(true)
    setError('')
    try {
      const page = await getTrips(pageSize, offset, controller.signal)
      if (controller.signal.aborted) return
      setTrips(previous => offset ? [...(previous ?? []), ...page] : page)
      setHasMore(page.length === pageSize)
    } catch (reason) {
      if (!controller.signal.aborted) setError(errorText(reason))
    } finally {
      if (!controller.signal.aborted) setPageLoading(false)
    }
  }

  async function select(trip: TripResponse) {
    detailRequest.current?.abort()
    const controller = new AbortController()
    detailRequest.current = controller
    setSelectedId(trip.id)
    setDetailLoading(true)
    setDetailError('')
    setDetail(null)
    onPreview(null)
    try {
      const points = await getTripTrack(trip.id, controller.signal)
      if (controller.signal.aborted) return
      const preview = { trip, points }
      setDetail(preview)
      onPreview(preview)
    } catch (reason) {
      if (!controller.signal.aborted) setDetailError(errorText(reason))
    } finally {
      if (!controller.signal.aborted) setDetailLoading(false)
    }
  }

  return (
    <section className="trip-history" aria-label="История поездок">
      {trips === null && !error && <p role="status">Загружаем поездки…</p>}
      {error && <p className="error" role="alert">{error}</p>}
      {error && <button className="secondary" disabled={pageLoading} onClick={() => void loadPage(trips?.length ?? 0)}>Повторить загрузку</button>}
      {trips?.length === 0 && <p>Сохранённых поездок пока нет.</p>}
      {trips?.map(trip => (
        <button key={trip.id} className="trip-history-item" aria-pressed={trip.id === selectedId}
          onClick={() => void select(trip)}>
          <strong>{dateFormat.format(new Date(trip.started_at))}</strong>
          <span>{(trip.route.distance_m / 1000).toFixed(1)} км по плану · {trip.status === 'finished' ? 'Завершена' : 'Активна'}</span>
        </button>
      ))}
      {hasMore && !error && <button className="secondary" disabled={pageLoading} onClick={() => void loadPage(trips?.length ?? 0)}>
        {pageLoading ? 'Загружаем…' : 'Показать ещё'}
      </button>}
      {detailLoading && <p role="status">Загружаем путь поездки…</p>}
      {detailError && <p className="error" role="alert">{detailError}</p>}
      {detail && <p role="status">{detail.points.length >= 2
        ? `Оранжевая линия — записанный GPS-трек (${detail.points.length} точек).`
        : 'Синяя линия — плановый маршрут. Для GPS-трека недостаточно точек.'}</p>}
    </section>
  )
}
