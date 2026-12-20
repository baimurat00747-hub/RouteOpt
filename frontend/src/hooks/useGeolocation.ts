import { useState } from 'react'
import type { Coordinate } from '../types/routing'

export function useGeolocation() {
  const [location, setLocation] =
    useState<Coordinate | null>(null)

  const [accuracy, setAccuracy] =
    useState<number | null>(null)

  const [loading, setLoading] = useState(false)
  const [error, setError] = useState('')

  function locate(): Promise<Coordinate> {
    setError('')

    return new Promise((resolve, reject) => {
      if (!window.isSecureContext) {
        const message = 'Для геолокации откройте RouteOpt через HTTPS или localhost.'
        setError(message)
        reject(new Error(message))
        return
      }
      if (!navigator.geolocation) {
        const message = 'Геолокация не поддерживается'

        setError(message)
        reject(new Error(message))
        return
      }

      setLoading(true)

      navigator.geolocation.getCurrentPosition(
        position => {
          const point = {
            lat: position.coords.latitude,
            lon: position.coords.longitude,
          }

          setLocation(point)
          setAccuracy(position.coords.accuracy)
          setLoading(false)

          resolve(point)
        },

        error => {
          const messages: Record<number, string> = {
            1: 'Нет разрешения на геолокацию',
            2: 'Не удалось определить местоположение',
            3: 'Превышено время ожидания GPS',
          }

          const message =
            messages[error.code] ?? 'Ошибка геолокации'

          setError(message)
          setLoading(false)

          reject(new Error(message))
        },

        {
          enableHighAccuracy: true,
          timeout: 15000,
          maximumAge: 0,
        },
      )
    })
  }

  return {
    location,
    accuracy,
    loading,
    error,
    locate,
  }
}