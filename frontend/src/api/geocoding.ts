import type { SearchResult } from '../types/geocoding'

export async function searchAddress(
  query: string,
  signal?: AbortSignal,
  options?: { viewbox?: string },
): Promise<SearchResult[]> {
  const params = new URLSearchParams({
    q: query,
  })
  if (options?.viewbox) {
    params.set('viewbox', options.viewbox)
  }

  const response = await fetch(
    `/api/v1/geocoding/search?${params}`, { signal }
  )

  const data = await response.json()

  if (!response.ok) {
    throw new Error(
      data.error?.message ?? 'Ошибка поиска'
    )
  }

  return data
}
