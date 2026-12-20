import { useEffect, useState, useSyncExternalStore } from 'react'
import { getErrors, getOverview } from '../api/admin'
import type { ErrorEntry, Overview } from '../api/admin'
import { currentSession, subscribeSession } from '../api/auth'
import AuthPanel from './AuthPanel'
import './AdminPage.css'

function date(value: string | null) {
  return value ? new Date(value).toLocaleString('ru-RU') : '—'
}

function AdminDashboard() {
  const [overview, setOverview] = useState<Overview | null>(null)
  const [overviewError, setOverviewError] = useState('')
  const [logs, setLogs] = useState<ErrorEntry[] | null>(null)
  const [logsError, setLogsError] = useState('')
  const [query, setQuery] = useState('')
  const [filter, setFilter] = useState('')
  const [revision, setRevision] = useState(0)

  useEffect(() => {
    const controller = new AbortController()
    void getOverview(controller.signal).then(value => {
      if (!controller.signal.aborted) {
        setOverview(value)
        setOverviewError('')
      }
    }).catch(error => {
      if (!controller.signal.aborted) setOverviewError(String(error.message ?? error))
    })
    return () => controller.abort()
  }, [revision])

  useEffect(() => {
    const controller = new AbortController()
    void getErrors(filter, controller.signal).then(value => {
      if (!controller.signal.aborted) {
        setLogs(value)
        setLogsError('')
      }
    }).catch(error => {
      if (!controller.signal.aborted) setLogsError(String(error.message ?? error))
    })
    return () => controller.abort()
  }, [filter, revision])

  return <>
    <section>
      <h2>Состояние системы</h2>
      {overviewError && <p role="alert">{overviewError}</p>}
      {overview ? (
        <dl>
          <dt>FastAPI</dt><dd>{overview.system.api}</dd>
          <dt>PostgreSQL</dt><dd>{overview.system.postgresql}</dd>
          <dt>Маршрутизатор · {overview.system.routing_provider}</dt>
          <dd>{overview.system.routing
            ? `HTTP ${overview.system.routing.http_status} · ${date(overview.system.routing.checked_at)}`
            : 'Запросов пока не было'}</dd>
          <dt>Поиск адресов</dt>
          <dd>{overview.system.geocoding
            ? `HTTP ${overview.system.geocoding.http_status} · ${date(overview.system.geocoding.checked_at)}`
            : 'Запросов пока не было'}</dd>
        </dl>
      ) : !overviewError && <p>Загрузка…</p>}
    </section>
    <section>
      <h2>Поездки и GPS</h2>
      {overview && <dl>
        <dt>Активные поездки</dt><dd>{overview.trips.active}</dd>
        <dt>Завершённые поездки</dt><dd>{overview.trips.finished}</dd>
        <dt>Точки в базе</dt><dd>{overview.trips.gps_points}</dd>
        <dt>Принятые GPS-пакеты</dt><dd>{overview.gps.accepted_batches}</dd>
        <dt>Ошибки синхронизации</dt><dd>{overview.gps.failed_batches}</dd>
        <dt>Последний запрос GPS</dt><dd>{date(overview.gps.updated_at)}</dd>
      </dl>}
    </section>
    <section>
      <h2>Ошибки и логи</h2>
      <form onSubmit={event => { event.preventDefault(); setFilter(query.trim()); setRevision(value => value + 1) }}>
        <label>Request ID<input value={query} maxLength={32} onChange={event => setQuery(event.target.value)} /></label>
        <button type="submit">Найти</button>
        <button type="button" onClick={() => setRevision(value => value + 1)}>Обновить</button>
      </form>
      {logsError && <p role="alert">{logsError}</p>}
      {logs?.length === 0 && !logsError && <p>Ошибок не найдено.</p>}
      {logs && logs.length > 0 && <div className="admin-table"><table>
        <thead><tr><th>Время</th><th>Компонент</th><th>Ошибка</th><th>Request ID</th></tr></thead>
        <tbody>{logs.map(entry => <tr key={entry.request_id}>
          <td>{date(entry.time)}</td><td>{entry.component}</td>
          <td>{entry.code} · {entry.status}</td><td><code>{entry.request_id}</code></td>
        </tr>)}</tbody>
      </table></div>}
    </section>
  </>
}

export default function AdminPage() {
  const session = useSyncExternalStore(subscribeSession, currentSession)
  return (
    <main className="admin-page">
      <header><h1>Админ-панель RouteOpt</h1><a href="/">К навигатору</a></header>
      <AuthPanel tripActive={false} />
      {session?.user.is_admin ? <AdminDashboard key={session.user.id} /> :
        <p>{session ? 'Для просмотра нужна роль администратора.' : 'Войдите под аккаунтом администратора.'}</p>}
    </main>
  )
}
