import { authenticatedFetch } from './auth'

type ProviderStatus = { status: 'ok' | 'error'; checked_at: string; http_status: number }

export type Overview = {
  system: {
    api: string
    postgresql: string
    routing_provider: string
    routing: ProviderStatus | null
    geocoding: ProviderStatus | null
  }
  trips: { active: number; finished: number; gps_points: number }
  gps: { accepted_batches: number; failed_batches: number; updated_at: string | null }
}

export type ErrorEntry = {
  time: string
  component: string
  code: string
  request_id: string
  status: number
}

async function read<T>(path: string, signal: AbortSignal): Promise<T> {
  const response = await authenticatedFetch(`/api/v1/admin/${path}`, { signal })
  const body = await response.json().catch(() => null)
  if (!response.ok) throw new Error(body?.error?.message ?? `Ошибка HTTP ${response.status}`)
  return body as T
}

export function getOverview(signal: AbortSignal) {
  return read<Overview>('overview', signal)
}

export function getErrors(requestId: string, signal: AbortSignal) {
  const query = new URLSearchParams({ limit: '50' })
  if (requestId.trim()) query.set('request_id', requestId.trim())
  return read<ErrorEntry[]>(`logs?${query}`, signal)
}
