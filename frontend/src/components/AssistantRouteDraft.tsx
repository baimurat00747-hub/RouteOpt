import { useEffect, useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { routeContext } from '../api/navigation'
import { assistantRequest, requestPlan } from '../api/dialogs'
import type { Conversation, Thread } from '../api/dialogs'
import AssistantPanel from './AssistantPanel'
import type { Coordinate, RouteResponse } from '../types/routing'

type DraftPoint = { name: string; point: Coordinate | null }
export type SelectedDraft = {
  origin: DraftPoint
  stops: DraftPoint[]
  destination: DraftPoint
  route: RouteResponse | null
}
export default function AssistantRouteDraft({
  userId, names, location, disabled, onLocate, onApply, onReset, route, locating, locationError, canRestore,
}: {
  userId: string
  names: string[]
  location: Coordinate | null
  disabled: boolean
  onLocate: () => Promise<Coordinate | null>
  onApply: (draft: SelectedDraft) => void
  onReset: () => void
  route: RouteResponse | null
  locating: boolean
  locationError: string
  canRestore: boolean
}) {
  const [text, setText] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [threads, setThreads] = useState<Thread[]>([])
  const [panelKey, setPanelKey] = useState(0)
  const [dialog, setDialog] = useState<Conversation | null>(null)
  const storageKey = 'routeopt.dialog.' + userId
  const plan = dialog?.plan
  const candidates = plan?.points ?? []
  const pending = useRef<AbortController | null>(null)
  const latest = useRef({ location, disabled, onLocate, onApply, canRestore })

  useEffect(() => {
    latest.current = { location, disabled, onLocate, onApply, canRestore }
  }, [location, disabled, onLocate, onApply, canRestore])

  function apply(value: Conversation) {
    const saved = value.plan
    if (!saved || !saved.points.length || latest.current.disabled) return
    const points = saved.points.map(({ name, point }) => ({ name, point }))
    latest.current.onApply({
      origin: points[0],
      stops: points.slice(1, -1),
      destination: points[points.length - 1],
      route: saved.route,
    })
  }

  useEffect(() => {
    const controller = new AbortController()
    pending.current = controller
    async function restore() {
      const list = await assistantRequest<Thread[]>('threads', controller.signal)
      if (controller.signal.aborted) return
      setThreads(list)
      const id = sessionStorage.getItem(storageKey)
      if (!id) return
      const saved = await assistantRequest<Conversation>('threads/' + id, controller.signal)
      if (controller.signal.aborted) return
      setDialog(saved)
      if (!list.some(item => item.thread_id === id)) {
        setThreads([{ thread_id: id, title: saved.title }, ...list])
      }
      if (latest.current.canRestore) apply(saved)
    }
    void restore().catch(reason => {
      if (!controller.signal.aborted) setError(reason.message)
    })
    return () => pending.current?.abort()
  }, [storageKey])

  function save(value: Conversation) {
    setDialog(value)
    sessionStorage.setItem(storageKey, value.thread_id)
    setThreads(previous => [
      { thread_id: value.thread_id, title: value.title },
      ...previous.filter(item => item.thread_id !== value.thread_id),
    ])
  }

  function begin() {
    pending.current?.abort()
    const controller = new AbortController()
    pending.current = controller
    setBusy(true)
    setError('')
    return controller.signal
  }

  async function manage(id: string, remove = false) {
    if (busy || disabled) return
    if (!id) {
      onReset()
      return
    }
    if (remove && !window.confirm('Удалить диалог и сохранённый маршрут из ассистента?')) return
    const signal = begin()
    try {
      const value = await assistantRequest<Conversation>(
        'threads/' + id, signal, undefined, remove ? 'DELETE' : 'GET',
      )
      if (signal.aborted) return
      if (remove) {
        onReset()
        return
      }
      setText('')
      setPanelKey(key => key + 1)
      save(value)
      if (value.plan?.points.length) apply(value)
      else latest.current.onApply({
        origin: {name: '', point: null}, destination: {name: '', point: null}, stops: [], route: null,
      })
    } catch (reason) {
      if (!signal.aborted) setError(reason instanceof Error ? reason.message : 'Ошибка диалога.')
    } finally {
      if (!signal.aborted) setBusy(false)
    }
  }

  const reference = dialog ? {thread_id: dialog.thread_id, version: dialog.version} : {}

  async function ask(question: string) {
    const signal = begin()
    try {
      const value = await assistantRequest<Conversation>('ask', signal, {
        ...reference, question, has_location: location !== null,
        route: route && routeContext(route, names),
      })
      if (!signal.aborted) save(value)
      return value.messages.at(-1)?.text ?? ''
    } finally {
      if (!signal.aborted) setBusy(false)
    }
  }

  async function calculate(path: 'run' | 'resume', body: object) {
    if (disabled || busy) return
    const signal = begin()
    try {
      let value = await requestPlan(path, path === 'run' ? { ...reference, ...body } : body, signal)
      if (signal.aborted) return
      save(value)
      if (value.plan.status === 'need_location') {
        const location = latest.current.location ?? await latest.current.onLocate().catch(() => null)
        if (signal.aborted) return
        value = await requestPlan('resume', {
          token: value.plan.token, action: 'location', location,
        }, signal)
        if (signal.aborted) return
        save(value)
      }
      setText('')
      setPanelKey(key => key + 1)
      apply(value)
    } catch (reason) {
      if (!signal.aborted) setError(reason instanceof Error ? reason.message : 'Не удалось построить маршрут.')
    } finally {
      if (!signal.aborted) setBusy(false)
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (text.trim()) void calculate('run', { text: text.trim() })
  }

  function choose(index: number, action: 'accept' | 'reject' | 'select', optionId?: string) {
    if (plan?.token) {
      void calculate('resume', { token: plan.token, action, index, option_id: optionId })
    }
  }

  const unresolved = candidates.some(candidate => !candidate.point)

  return (
    <section className="ai-draft-card" aria-label="ИИ-заполнение маршрута">
      {threads.length > 0 && (
        <div className="ai-dialog-row">
          <select aria-label="Диалоги ассистента" disabled={disabled || busy}
            value={dialog?.thread_id ?? ''} onChange={event => void manage(event.target.value)}>
            <option value="">Новый диалог</option>
            {threads.map(thread => (
              <option key={thread.thread_id} value={thread.thread_id}>{thread.title}</option>
            ))}
          </select>
          {dialog && <>
            <button className="secondary" disabled={disabled || busy}
              onClick={() => void manage(dialog.thread_id)} aria-label="Обновить диалог" title="Обновить диалог">↻</button>
            <button className="secondary" disabled={disabled || busy} onClick={onReset}>Новый</button>
            <button className="secondary" disabled={disabled || busy}
              onClick={() => void manage(dialog.thread_id, true)}>Удалить</button>
          </>}
        </div>
      )}
      {dialog && (
        <details className="assistant-qa">
          <summary className="assistant-qa-summary">История диалога · {dialog.messages.length}</summary>
          <div className="ai-dialog-messages">
            {dialog.messages.map((message, index) => (
              <p key={index}><strong>{message.role === 'user' ? 'Вы' : 'RouteOpt'}</strong> {message.text}</p>
            ))}
          </div>
        </details>
      )}
      {plan?.status === 'need_location' && !busy && (
        <button className="secondary" disabled={disabled} onClick={async () => {
          const point = location ?? await onLocate().catch(() => null)
          await calculate('resume', {token: plan.token, action: 'location', location: point})
        }}>Продолжить с моей геопозицией</button>
      )}
      <form className="ai-draft-form" onSubmit={submit}>
        <div className="ai-draft-row">
          <span className="ai-draft-badge" title="ИИ-помощник (Ollama)" aria-hidden="true">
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
              <path d="m12 3-1.9 5.8a2 2 0 0 1-1.3 1.3L3 12l5.8 1.9a2 2 0 0 1 1.3 1.3L12 21l1.9-5.8a2 2 0 0 1 1.3-1.3L21 12l-5.8-1.9a2 2 0 0 1-1.3-1.3Z" />
            </svg>
          </span>
          <input
            aria-label="Запрос для ИИ-маршрута"
            value={text}
            maxLength={1000}
            required
            disabled={disabled || busy}
            placeholder={dialog?.plan ? 'Например, добавь по пути аптеку' : 'ИИ: от Меги до Медеу через Арбат'}
            onChange={event => {
              setText(event.target.value)
              setError('')
            }}
          />
          <button
            className="ai-draft-btn"
            title="Заполнить поля с помощью ИИ"
            disabled={disabled || busy || !text.trim()}
          >
            {busy ? '…' : 'ИИ'}
          </button>
        </div>
      </form>

      {error && <p role="alert" className="error">{error}</p>}

      {unresolved && (
        <div className="ai-refine-list">
          {candidates.map((candidate, index) => {
            const label =
              index === 0
                ? 'Откуда'
                : index === candidates.length - 1
                  ? 'Куда'
                  : `Остановка ${index}`

            if (candidate.point || candidate.category) return null

            if (candidate.proposal) {
              const { option, direction, extra_seconds: extraSeconds } = candidate.proposal
              return (
                <div key={index} className="ai-stop-proposal">
                  <p className="ai-refine-note">
                    {label}. В пределах 1 км от маршрута АЗС нет. Ближайший вариант {direction}
                    {' — '}{option.name}.
                    {extraSeconds > 0 && ` Объезд добавит около ${Math.ceil(extraSeconds / 60)} мин.`}
                  </p>
                  <div className="ai-stop-proposal-actions">
                    <button type="button" className="secondary" disabled={disabled || busy}
                      onClick={() => choose(index, 'accept')}>
                      Добавить АЗС
                    </button>
                    <button type="button" className="secondary" disabled={disabled || busy}
                      onClick={() => choose(index, 'reject')}>
                      Отклонить
                    </button>
                  </div>
                </div>
              )
            }

            if (candidate.options.length) {
              return (
                <label key={index} className="ai-refine-item">
                  <span>{label}. {candidate.notice}</span>
                  <select
                    value=""
                    disabled={disabled || busy}
                    onChange={event => choose(index, 'select', event.target.value)}
                  >
                    <option value="" disabled>Выберите место</option>
                    {candidate.options.map(option => (
                      <option value={option.id} key={option.id}>
                        {option.name}
                      </option>
                    ))}
                  </select>
                </label>
              )
            }

            return (
              <p key={index} className="ai-refine-note">
                {label}. {candidate.notice}
              </p>
            )
          })}
        </div>
      )}
      <AssistantPanel
        key={panelKey}
        route={route} location={location} locating={locating} locationError={locationError}
        onLocate={() => { void onLocate().catch(() => {}) }}
        disabled={disabled || busy} onAsk={ask}
      />
    </section>
  )
}
