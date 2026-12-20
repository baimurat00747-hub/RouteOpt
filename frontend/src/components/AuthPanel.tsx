import { useEffect, useState, useSyncExternalStore } from 'react'
import type { FormEvent } from 'react'
import { currentSession, refreshSession, signIn, signOut, subscribeSession } from '../api/auth'
import AccountCabinet from './AccountCabinet'

export default function AuthPanel({ tripActive }: { tripActive: boolean }) {
  const session = useSyncExternalStore(subscribeSession, currentSession)
  const [register, setRegister] = useState(false)
  const [busy, setBusy] = useState(true)
  const [error, setError] = useState('')
  const [cabinetOpen, setCabinetOpen] = useState(false)

  useEffect(() => {
    let mounted = true
    void refreshSession().catch(() => null).finally(() => {
      if (mounted) setBusy(false)
    })
    return () => { mounted = false }
  }, [])

  async function run(action: () => Promise<void>) {
    setBusy(true)
    setError('')
    try {
      await action()
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Не удалось выполнить запрос')
    } finally {
      setBusy(false)
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const data = new FormData(event.currentTarget)
    void run(() => signIn(String(data.get('email')), String(data.get('password')),
      register ? String(data.get('fullName')) : undefined))
  }

  return (
    <section className="routeopt-account" aria-label="Аккаунт">
      {session ? (
        <>
          <div className="routeopt-account-row">
            <div className="routeopt-account-user">
              <span className="routeopt-account-avatar" aria-hidden="true">
                <svg
                  width="14"
                  height="14"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2.2"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                >
                  <path d="M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2" />
                  <circle cx="12" cy="7" r="4" />
                </svg>
              </span>
              <strong title={session.user.email}>{session.user.full_name}</strong>
            </div>
            <div className="routeopt-account-btns">
              {session.user.is_admin && !tripActive && <a href="/admin">Админ-панель</a>}
              <button
                type="button"
                className="secondary routeopt-cabinet-btn"
                disabled={busy}
                onClick={() => setCabinetOpen(true)}
              >
                Кабинет
              </button>
              <button
                type="button"
                className="secondary routeopt-logout-btn"
                disabled={busy || tripActive}
                title={tripActive ? 'Сначала завершите поездку' : undefined}
                onClick={() => void run(signOut)}
              >
                Выйти
              </button>
            </div>
          </div>

          {cabinetOpen && (
            <AccountCabinet
              user={session.user}
              tripActive={tripActive}
              onClose={() => setCabinetOpen(false)}
              onSignOut={() => run(signOut)}
            />
          )}
        </>
      ) : (
        <details className="routeopt-account-details">
          <summary className="routeopt-account-summary">
            <span className="routeopt-account-summary-label">
              <svg
                width="14"
                height="14"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2.2"
                strokeLinecap="round"
                strokeLinejoin="round"
                aria-hidden="true"
              >
                <path d="M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2" />
                <circle cx="12" cy="7" r="4" />
              </svg>
              <span>{busy ? 'Проверяем сессию…' : 'Войти для сохранения поездок'}</span>
            </span>
            <svg
              className="routeopt-chevron"
              width="14"
              height="14"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.2"
              strokeLinecap="round"
              strokeLinejoin="round"
              aria-hidden="true"
            >
              <path d="m6 9 6 6 6-6" />
            </svg>
          </summary>
          <form className="routeopt-account-form" onSubmit={submit}>
            {register && <label>Имя<input name="fullName" autoComplete="name" required minLength={2} maxLength={100} /></label>}
            <label>Почта<input name="email" type="email" autoComplete="username" required /></label>
            <label>Пароль<input name="password" type="password"
              autoComplete={register ? 'new-password' : 'current-password'}
              required minLength={register ? 12 : 1} maxLength={128} /></label>
            <div className="routeopt-account-actions">
              <button className="primary" disabled={busy}>{register ? 'Создать аккаунт' : 'Войти'}</button>
              <button type="button" className="secondary" disabled={busy} onClick={() => { setRegister(!register); setError('') }}>
                {register ? 'Уже есть аккаунт' : 'Зарегистрироваться'}
              </button>
            </div>
          </form>
        </details>
      )}
      {error && <p className="error" role="alert">{error}</p>}
    </section>
  )
}
