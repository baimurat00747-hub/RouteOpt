import { useEffect, useState, type FormEvent } from 'react'
import {
  changePassword,
  updateProfile,
  type AuthUser,
} from '../api/auth'

interface Props {
  user: AuthUser
  tripActive: boolean
  onClose: () => void
  onSignOut: () => Promise<void>
}

type Tab = 'profile' | 'password'

export default function AccountCabinet({
  user,
  tripActive,
  onClose,
  onSignOut,
}: Props) {
  const [tab, setTab] = useState<Tab>('profile')

  const [fullName, setFullName] = useState(user.full_name)
  const [email, setEmail] = useState(user.email)
  const [emailPassword, setEmailPassword] = useState('')
  const [profileBusy, setProfileBusy] = useState(false)
  const [profileError, setProfileError] = useState('')
  const [profileSuccess, setProfileSuccess] = useState('')

  const [currentPassword, setCurrentPassword] = useState('')
  const [newPassword, setNewPassword] = useState('')
  const [confirmPassword, setConfirmPassword] = useState('')
  const [passwordBusy, setPasswordBusy] = useState(false)
  const [passwordError, setPasswordError] = useState('')
  const [passwordSuccess, setPasswordSuccess] = useState('')

  useEffect(() => {
    function onKeyDown(event: KeyboardEvent) {
      if (event.key === 'Escape') {
        onClose()
      }
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [onClose])

  const normalizedName = fullName.trim()
  const normalizedEmail = email.trim().toLowerCase()
  const nameChanged = normalizedName !== user.full_name
  const emailChanged = normalizedEmail !== user.email.toLowerCase()
  const profileDirty = nameChanged || emailChanged

  async function submitProfile(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!profileDirty || profileBusy) return

    setProfileBusy(true)
    setProfileError('')
    setProfileSuccess('')

    try {
      await updateProfile({
        ...(nameChanged ? { full_name: normalizedName } : {}),
        ...(emailChanged
          ? {
              email: normalizedEmail,
              current_password: emailPassword,
            }
          : {}),
      })
      setEmailPassword('')
      setProfileSuccess('Данные профиля обновлены')
    } catch (reason) {
      setProfileError(
        reason instanceof Error
          ? reason.message
          : 'Не удалось обновить профиль',
      )
    } finally {
      setProfileBusy(false)
    }
  }

  async function submitPassword(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (passwordBusy) return

    if (newPassword !== confirmPassword) {
      setPasswordError('Новые пароли не совпадают')
      setPasswordSuccess('')
      return
    }

    setPasswordBusy(true)
    setPasswordError('')
    setPasswordSuccess('')

    try {
      await changePassword(currentPassword, newPassword)
      setCurrentPassword('')
      setNewPassword('')
      setConfirmPassword('')
      setPasswordSuccess('Пароль успешно изменён')
    } catch (reason) {
      setPasswordError(
        reason instanceof Error
          ? reason.message
          : 'Не удалось изменить пароль',
      )
    } finally {
      setPasswordBusy(false)
    }
  }

  const createdLabel = user.created_at
    ? new Date(user.created_at).toLocaleDateString('ru-RU')
    : null

  return (
    <div
      className="cabinet-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label="Личный кабинет"
      onClick={event => {
        if (event.target === event.currentTarget) {
          onClose()
        }
      }}
    >
      <div className="cabinet-modal">
        <header className="cabinet-header">
          <div className="cabinet-user-summary">
            <div className="cabinet-avatar" aria-hidden="true">
              {user.full_name.slice(0, 1).toUpperCase()}
            </div>
            <div className="cabinet-user-meta">
              <h2>{user.full_name}</h2>
              <p>{user.email}</p>
            </div>
          </div>

          <button
            type="button"
            className="cabinet-close"
            title="Закрыть"
            aria-label="Закрыть кабинет"
            onClick={onClose}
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
              <path d="M18 6 6 18" />
              <path d="m6 6 12 12" />
            </svg>
          </button>
        </header>

        <div className="cabinet-tabs" role="tablist">
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'profile'}
            className={`cabinet-tab ${tab === 'profile' ? 'is-active' : ''}`}
            onClick={() => setTab('profile')}
          >
            Профиль
          </button>
          <button
            type="button"
            role="tab"
            aria-selected={tab === 'password'}
            className={`cabinet-tab ${tab === 'password' ? 'is-active' : ''}`}
            onClick={() => setTab('password')}
          >
            Пароль
          </button>
        </div>

        {tab === 'profile' ? (
          <form className="cabinet-form" onSubmit={submitProfile}>
            <label className="cabinet-field">
              <span>Имя</span>
              <input
                value={fullName}
                onChange={event => {
                  setFullName(event.target.value)
                  setProfileError('')
                  setProfileSuccess('')
                }}
                autoComplete="name"
                required
                minLength={2}
                maxLength={100}
                disabled={profileBusy}
              />
            </label>

            <label className="cabinet-field">
              <span>Почта</span>
              <input
                type="email"
                value={email}
                onChange={event => {
                  setEmail(event.target.value)
                  setProfileError('')
                  setProfileSuccess('')
                }}
                autoComplete="email"
                required
                disabled={profileBusy}
              />
            </label>

            {emailChanged && (
              <label className="cabinet-field">
                <span>Текущий пароль (для смены почты)</span>
                <input
                  type="password"
                  value={emailPassword}
                  onChange={event => {
                    setEmailPassword(event.target.value)
                    setProfileError('')
                    setProfileSuccess('')
                  }}
                  autoComplete="current-password"
                  placeholder="Введите текущий пароль"
                  required
                  disabled={profileBusy}
                />
              </label>
            )}

            {profileError && (
              <p className="error" role="alert">{profileError}</p>
            )}

            {profileSuccess && (
              <p className="cabinet-success" role="status">{profileSuccess}</p>
            )}

            <button
              type="submit"
              className="primary"
              disabled={!profileDirty || profileBusy}
            >
              {profileBusy ? 'Сохранение...' : 'Сохранить профиль'}
            </button>
          </form>
        ) : (
          <form className="cabinet-form" onSubmit={submitPassword}>
            <label className="cabinet-field">
              <span>Текущий пароль</span>
              <input
                type="password"
                value={currentPassword}
                onChange={event => {
                  setCurrentPassword(event.target.value)
                  setPasswordError('')
                  setPasswordSuccess('')
                }}
                autoComplete="current-password"
                required
                disabled={passwordBusy}
              />
            </label>

            <label className="cabinet-field">
              <span>Новый пароль</span>
              <input
                type="password"
                value={newPassword}
                onChange={event => {
                  setNewPassword(event.target.value)
                  setPasswordError('')
                  setPasswordSuccess('')
                }}
                autoComplete="new-password"
                placeholder="Минимум 12 символов"
                required
                minLength={12}
                maxLength={128}
                disabled={passwordBusy}
              />
            </label>

            <label className="cabinet-field">
              <span>Повторите новый пароль</span>
              <input
                type="password"
                value={confirmPassword}
                onChange={event => {
                  setConfirmPassword(event.target.value)
                  setPasswordError('')
                  setPasswordSuccess('')
                }}
                autoComplete="new-password"
                required
                minLength={12}
                maxLength={128}
                disabled={passwordBusy}
              />
            </label>

            {passwordError && (
              <p className="error" role="alert">{passwordError}</p>
            )}

            {passwordSuccess && (
              <p className="cabinet-success" role="status">{passwordSuccess}</p>
            )}

            <button
              type="submit"
              className="primary"
              disabled={passwordBusy}
            >
              {passwordBusy ? 'Обновление...' : 'Изменить пароль'}
            </button>
          </form>
        )}

        <footer className="cabinet-footer">
          <span className="cabinet-created">
            {createdLabel ? `В RouteOpt с ${createdLabel}` : 'Аккаунт RouteOpt'}
          </span>
          <button
            type="button"
            className="secondary cabinet-logout"
            disabled={tripActive}
            title={tripActive ? 'Сначала завершите поездку' : undefined}
            onClick={() => {
              onClose()
              void onSignOut()
            }}
          >
            Выйти
          </button>
        </footer>
      </div>
    </div>
  )
}
