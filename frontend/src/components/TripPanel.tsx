import type { useTripTracker } from '../hooks/useTripTracker'
import type { useTripSync } from '../hooks/useTripSync'

interface Props {
  tracker: ReturnType<typeof useTripTracker>
  sync: ReturnType<typeof useTripSync>
  hasRoute: boolean
  onStart: () => void
}

function formatTime(seconds: number): string {
  const hours = Math.floor(seconds / 3600)
  const minutes = Math.floor(seconds % 3600 / 60)
  const secs = Math.floor(seconds % 60)

  return [hours, minutes, secs]
    .map(value => String(value).padStart(2, '0'))
    .join(':')
}

export default function TripPanel({
  tracker,
  sync,
  hasRoute,
  onStart,
}: Props) {
  const recording = sync.status === 'recording'

  const finishing = sync.status === 'finishing'

  const completed = sync.status === 'completed'

  const finishError = sync.status === 'finish_error'

  return (
    <section className="trip-panel">
      {(recording || finishing || finishError) && (
        <>
          <div className="trip-hud">
            <div className="trip-hud-top">
              <div className="trip-status">
                <span className="recording-dot" />
                <span>
                  {recording
                    ? 'Поездка активна'
                    : 'Сохранение поездки'}
                </span>
              </div>

              <div className="sync-pill">
                <span
                  className={`sync-indicator ${
                    sync.syncing ? 'is-syncing' : ''
                  }`}
                  aria-hidden="true"
                />
                <span>
                  БД {sync.syncedCount}/{tracker.points.length}
                </span>
              </div>
            </div>

            <div className="trip-hud-body">
              <div className="trip-speed">
                <strong>
                  {Math.round(tracker.speed)}
                </strong>
                <span>км/ч</span>
              </div>

              <div className="trip-metrics">
                <div>
                  <small>Расстояние</small>
                  <strong>
                    {(tracker.distance / 1000).toFixed(2)} км
                  </strong>
                </div>

                <div>
                  <small>Время</small>
                  <strong>
                    {formatTime(tracker.duration)}
                  </strong>
                </div>

                <div>
                  <small>GPS-точки</small>
                  <strong>
                    {tracker.points.length}
                  </strong>
                </div>
              </div>
            </div>

            <div className="sync-info">
              <span>
                Сохранено в БД:{' '}
                <strong>
                  {sync.syncedCount}/{tracker.points.length}
                </strong>
              </span>
              <span>
                {sync.syncing
                  ? 'Синхронизация...'
                  : 'Ожидает отправки: ' +
                    Math.max(
                      0,
                      tracker.points.length - sync.syncedCount,
                    )}
              </span>
            </div>
          </div>

          <button
            className="stop-trip-button"
            disabled={finishing}
            onClick={() => void sync.stop()}
          >
            <svg
              width="15"
              height="15"
              viewBox="0 0 24 24"
              fill="currentColor"
              aria-hidden="true"
            >
              <rect x="6" y="6" width="12" height="12" rx="2" />
            </svg>
            <span>
              {finishing
                ? 'Сохранение...'
                : finishError
                  ? 'Повторить сохранение'
                  : 'Завершить поездку'}
            </span>
          </button>
        </>
      )}

      {(sync.status === 'idle' ||
        sync.status === 'starting' ||
        completed) && (
        <button
          className="start-trip-button"
          disabled={
            !hasRoute ||
            sync.status === 'starting'
          }
          onClick={onStart}
        >
          <svg
            width="16"
            height="16"
            viewBox="0 0 24 24"
            fill="currentColor"
            aria-hidden="true"
          >
            <path d="M5 3.868a1 1 0 0 1 1.53-.848l13.011 8.132a1 1 0 0 1 0 1.696L6.53 20.98A1 1 0 0 1 5 20.132V3.868Z" />
          </svg>
          <span>
            {sync.status === 'starting'
              ? 'Создание поездки...'
              : 'Начать поездку'}
          </span>
        </button>
      )}

      {tracker.error && (
        <p className="error" role="alert">
          {tracker.error}
        </p>
      )}

      {sync.error && (
        <p className="error" role="alert">
          {sync.error}
        </p>
      )}

      {completed && (
        <div className="trip-summary">
          <div className="trip-summary-header">
            <span className="trip-summary-badge" aria-hidden="true">
              <svg
                width="13"
                height="13"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2.8"
                strokeLinecap="round"
                strokeLinejoin="round"
              >
                <path d="M20 6 9 17l-5-5" />
              </svg>
            </span>
            <h3>Поездка сохранена</h3>
          </div>

          <div className="trip-summary-grid">
            {tracker.summary && (
              <>
                <div className="trip-summary-cell">
                  <span>Расстояние</span>
                  <strong>
                    {(tracker.summary.distance_m / 1000).toFixed(2)} км
                  </strong>
                </div>

                <div className="trip-summary-cell">
                  <span>Время</span>
                  <strong>
                    {formatTime(tracker.summary.duration_s)}
                  </strong>
                </div>

                <div className="trip-summary-cell">
                  <span>Ср. скорость</span>
                  <strong>
                    {tracker.summary.average_speed_kmh.toFixed(1)} км/ч
                  </strong>
                </div>
              </>
            )}

            <div className="trip-summary-cell">
              <span>GPS-точек в БД</span>
              <strong>{sync.syncedCount}</strong>
            </div>
          </div>

          <p className="trip-id" title={sync.tripId ?? undefined}>
            ID: {sync.tripId}
          </p>
        </div>
      )}
    </section>
  )
}
