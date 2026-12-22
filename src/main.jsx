import React from 'react'
import { createRoot } from 'react-dom/client'
import { HashRouter } from 'react-router-dom'
import '@fontsource/josefin-sans/latin-300.css'
import '@fontsource/josefin-sans/latin-400.css'
import '@fontsource-variable/hanken-grotesk'
import './index.css'
import App from './App'

createRoot(document.getElementById('root')).render(<HashRouter><App /></HashRouter>)
