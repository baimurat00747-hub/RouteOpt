import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.tsx'
import AdminPage from './components/AdminPage'

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    {['/admin', '/admin/'].includes(window.location.pathname) ? <AdminPage /> : <App />}
  </StrictMode>,
)
