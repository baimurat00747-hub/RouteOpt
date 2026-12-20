import { authenticatedFetch } from './auth'
import type { SearchResult } from '../types/geocoding'
import type { Coordinate, RouteResponse } from '../types/routing'

export type Candidate = {
  name: string
  point: Coordinate | null
  options: SearchResult[]
  category: string | null
  notice: string | null
  proposal: { option: SearchResult; direction: string; extra_seconds: number } | null
}

export type Plan = {
  status: 'need_location' | 'need_input' | 'ready'
  points: Candidate[]
  token: string | null
  route: RouteResponse | null
}

export type Thread = { thread_id: string; title: string }
export type Conversation = Thread & {
  version: string
  messages: { role: 'user' | 'assistant'; text: string }[]
  plan: Plan | null
}

export async function assistantRequest<T>(
  path: string, signal: AbortSignal, body?: object, method = body ? 'POST' : 'GET',
): Promise<T> {
  const response = await authenticatedFetch('/api/v1/assistant/' + path, {
    method,
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: body ? JSON.stringify(body) : undefined,
    signal,
  })
  const data = response.status === 204 ? null : await response.json().catch(() => null)
  if (!response.ok || (!data && response.status !== 204)) {
    throw new Error(data?.error?.message ?? 'Не удалось загрузить диалог.')
  }
  return data
}

export async function requestPlan(path: 'run' | 'resume', body: object, signal: AbortSignal) {
  const result = await assistantRequest<Conversation & Plan>(path, signal, body)
  const { thread_id, title, version, messages, ...plan } = result
  return { thread_id, title, version, messages, plan }
}
