import { useState } from 'react'
import type { FormEvent } from 'react'
import type { Coordinate, RouteResponse } from '../types/routing'

interface Props {
  route: RouteResponse | null
  location: Coordinate | null
  locating: boolean
  locationError: string
  onLocate: () => void
  disabled: boolean
  onAsk: (text: string) => Promise<string>
}

export default function AssistantPanel({ route, location, locating, locationError, onLocate, disabled, onAsk }: Props) {
  const [question, setQuestion] = useState('')
  const [answer, setAnswer] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  async function ask(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const text = question.trim()
    if (!text || busy) return
    setBusy(true)
    setAnswer('')
    setError('')
    try {
      setAnswer(await onAsk(text))
      setQuestion('')
    } catch (reason) {
      setError(reason instanceof Error ? reason.message : 'Ассистент недоступен.')
    } finally {
      setBusy(false)
    }
  }

  return (
    <details className="assistant-qa">
      <summary className="assistant-qa-summary">
        <span>Вопрос ИИ-ассистенту</span>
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
      <div className="assistant-qa-body">
        <button type="button" className="secondary" onClick={onLocate} disabled={locating}>
          {locating ? 'Определяем…' : 'Определить моё местоположение'}
        </button>
        {location && (
          <p className="assistant-qa-meta" role="status">
            Позиция: {location.lat.toFixed(5)}, {location.lon.toFixed(5)}
          </p>
        )}
        {locationError && <p className="error" role="alert">{locationError}</p>}
        <form className="assistant-qa-form" onSubmit={ask}>
          <input
            aria-label="Вопрос ассистенту"
            value={question}
            required
            maxLength={1000}
            placeholder={route ? 'Как рассчитано время поездки?' : 'Что умеет RouteOpt?'}
            onChange={event => setQuestion(event.target.value)}
          />
          <button className="primary" disabled={busy || disabled || !question.trim()}>
            {busy ? '…' : 'Спросить'}
          </button>
        </form>
        {answer && <p className="assistant-qa-answer" role="status">{answer}</p>}
        {error && <p className="error" role="alert">{error}</p>}
      </div>
    </details>
  )
}
