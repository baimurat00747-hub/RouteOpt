import { useEffect, useRef, useState, type ReactNode } from 'react'
import { searchAddress } from '../api/geocoding'
import type { SearchResult } from '../types/geocoding'

interface Props {
  label: string
  value: string
  onChange: (value: string) => void
  onSelect: (result: SearchResult) => void
  disabled?: boolean
  marker?: 'origin' | 'destination'
  placeholder?: string
  trailingAction?: ReactNode
}

export default function SearchBar({
  label,
  value,
  onChange,
  onSelect,
  disabled = false,
  marker,
  placeholder = 'Введите адрес',
  trailingAction,
}: Props) {
  const [results, setResults] = useState<SearchResult[]>([])
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')
  const [searchedValue, setSearchedValue] = useState('')
  const pending = useRef<AbortController | null>(null)

  useEffect(() => () => pending.current?.abort(), [value, disabled])
  useEffect(() => () => { pending.current = null }, [])

  async function search() {
    const query = value.trim()
    if (query.length < 3 || disabled || (pending.current && !pending.current.signal.aborted)) return

    const controller = new AbortController()
    pending.current = controller
    setSearchedValue(value)
    setLoading(true)
    setError('')
    setResults([])

    try {
      const data = await searchAddress(query, controller.signal)
      if (controller.signal.aborted) return
      setResults(data)
      if (data.length === 0) setError('Ничего не найдено')
    } catch (err) {
      if (!controller.signal.aborted) {
        setError(err instanceof Error ? err.message : 'Ошибка поиска')
      }
    } finally {
      if (pending.current === controller) {
        pending.current = null
        setLoading(false)
      }
    }
  }

  function select(result: SearchResult) {
    onSelect(result)
    setResults([])
    setError('')
  }

  return (
    <div className="search-container">
      <div className="search-row">
        {marker && (
          <span
            className={`point-dot point-dot--${marker}`}
            aria-hidden="true"
          />
        )}

        <input
          aria-label={label}
          value={value}
          disabled={loading || disabled}
          placeholder={placeholder}
          onChange={event => {
            pending.current?.abort()
            onChange(event.target.value)
            setResults([])
            setError('')
          }}
          onKeyDown={event => {
            if (event.key === 'Enter') {
              void search()
            }
          }}
        />

        {trailingAction}

        <button
          className="search-button"
          title="Найти адрес"
          aria-label={`Найти: ${label}`}
          onClick={search}
          disabled={
            loading ||
            disabled ||
            value.trim().length < 3
          }
        >
          {loading ? (
            <span className="spinner-dots" aria-hidden="true">•••</span>
          ) : (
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
              <circle cx="11" cy="11" r="8" />
              <path d="m21 21-4.3-4.3" />
            </svg>
          )}
        </button>
      </div>

      {searchedValue === value && error && (
        <p className="error search-error" role="alert">
          {error}
        </p>
      )}

      {searchedValue === value && results.length > 0 && (
        <div className="search-results">
          {results.map(result => (
            <button
              key={result.id}
              className="search-result"
              disabled={disabled}
              onClick={() => select(result)}
            >
              <svg
                className="search-result-icon"
                width="15"
                height="15"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2"
                strokeLinecap="round"
                strokeLinejoin="round"
                aria-hidden="true"
              >
                <path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z" />
                <circle cx="12" cy="10" r="3" />
              </svg>
              <span className="search-result-text">
                {result.name}
              </span>
            </button>
          ))}
        </div>
      )}
    </div>
  )
}
