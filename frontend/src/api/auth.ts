export type AuthUser = {
  id: string
  email: string
  full_name: string
  is_active?: boolean
  is_admin?: boolean
  created_at?: string
}

type Session = {
  access_token: string
  user: AuthUser
}

let session: Session | null = null
let refreshing: Promise<Session | null> | null = null
const listeners = new Set<() => void>()

export const currentSession = () => session
export function subscribeSession(listener: () => void) {
  listeners.add(listener)
  return () => { listeners.delete(listener) }
}

function setSession(value: Session | null) {
  session = value
  for (const listener of listeners) listener()
}

function post(path: string, body?: object) {
  return fetch(`/api/v1/auth/${path}`, {
    method: 'POST',
    credentials: 'same-origin',
    headers: {
      'X-RouteOpt-Client': 'web',
      ...(body ? { 'Content-Type': 'application/json' } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  })
}

async function read<T>(response: Response): Promise<T> {
  const data = await response.json().catch(() => null)
  if (!response.ok) throw new Error(data?.error?.message ?? `Ошибка сервера (${response.status})`)
  return data as T
}

export function refreshSession() {
  refreshing ??= (async () => {
    const response = await post('refresh')
    const value = response.status === 401 ? null : await read<Session>(response)
    setSession(value)
    return value
  })().finally(() => { refreshing = null })
  return refreshing
}

export async function signIn(email: string, password: string, fullName?: string) {
  if (refreshing) await refreshing.catch(() => null)
  if (fullName !== undefined) await read(await post('register', { email, password, full_name: fullName }))
  setSession(await read<Session>(await post('login', { email, password })))
}

export async function signOut() {
  if (refreshing) await refreshing.catch(() => null)
  const response = await post('logout')
  if (!response.ok) await read(response)
  setSession(null)
}

export async function authenticatedFetch(path: string, options: RequestInit = {}) {
  const initial = session ?? await refreshSession()
  if (!initial) throw new Error('Войдите, чтобы управлять поездкой.')
  const send = (value: Session) => {
    const headers = new Headers(options.headers)
    headers.set('Authorization', `Bearer ${value.access_token}`)
    return fetch(path, { ...options, headers, credentials: 'same-origin' })
  }
  const response = await send(initial)
  if (response.status !== 401 || session?.user.id !== initial.user.id) return response
  const renewed = session !== initial ? session : await refreshSession()
  return renewed?.user.id === initial.user.id ? send(renewed) : response
}

export async function updateProfile(payload: {
  full_name?: string
  email?: string
  current_password?: string
}): Promise<AuthUser> {
  const userId = session?.user.id
  const response = await authenticatedFetch('/api/v1/auth/me', {
    method: 'PATCH',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  })
  const updated = await read<AuthUser>(response)
  if (session && session.user.id === userId && updated.id === userId) {
    setSession({ ...session, user: updated })
  }
  return updated
}

export async function changePassword(
  currentPassword: string,
  newPassword: string,
): Promise<void> {
  const response = await authenticatedFetch('/api/v1/auth/password', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      current_password: currentPassword,
      new_password: newPassword,
    }),
  })
  if (!response.ok) {
    await read(response)
  }
}
