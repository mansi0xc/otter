import React from 'react'
import { Routes, Route, Navigate, useNavigate, useLocation } from 'react-router-dom'
import { Header } from '@/components/Header'
import { HomePage } from '@/components/HomePage'
import { DemoStory } from '@/components/DemoStory'
import { SepoliaStatus } from '@/components/SepoliaStatus'
import { OpeningAttribution } from '@/components/OpeningAttribution'
import { GasChart } from '@/components/GasChart'
import { Docs } from '@/components/Docs'
import styles from './App.module.css'

type AppMode = 'home' | 'demo' | 'sepolia' | 'surplus' | 'docs'

const PATH_TO_MODE: Record<string, AppMode> = {
  '/': 'home', '/demo': 'demo', '/sepolia': 'sepolia',
  '/surplus': 'surplus', '/docs': 'docs',
}

const MODE_TO_PATH: Record<AppMode, string> = {
  home: '/', demo: '/demo', sepolia: '/sepolia',
  surplus: '/surplus', docs: '/docs',
}

export default function App() {
  const navigate = useNavigate()
  const location = useLocation()
  const mode: AppMode = location.pathname.startsWith('/docs')
    ? 'docs'
    : PATH_TO_MODE[location.pathname] ?? 'home'
  const setMode = (next: AppMode) => navigate(MODE_TO_PATH[next])

  return (
    <>
      <Header mode={mode} onModeChange={setMode} />

      <main className={styles.main} role="main">
        <div className={styles.container}>

          {/* ── Mode content ── */}
          <Routes>
            <Route
              path="/"
              element={
                <HomePage
                  onEnterDemo={() => setMode('demo')}
                  onEnterSepolia={() => setMode('sepolia')}
                />
              }
            />
            <Route path="/demo" element={<DemoStory />} />
            <Route path="/surplus" element={<OpeningAttribution />} />
            <Route path="/docs" element={<Docs />} />
            <Route path="/docs/:slug" element={<Docs />} />
            <Route path="/sepolia" element={(
            <div className={styles.sandboxLayout}>
              <div className={styles.sandboxLeft}>
                <div className={styles.sandboxBanner}>
                  <span className="tag tag-live">Sepolia sandbox</span>
                  <p>
                    Inspect the hardened wallet flow. Signing and recovery require
                    a reviewed version 2 deployment; the historical September addresses are references.
                  </p>
                </div>
                <SepoliaStatus />
              </div>
              <div className={styles.sandboxRight}>
                <div className={styles.sandboxInfo}>
                  <h2 className={styles.sandboxInfoTitle}>How it works</h2>
                  <ol className={styles.sandboxSteps}>
                    <li>Connect a Sepolia wallet via the header.</li>
                    <li>Check the configured pool and asset addresses.</li>
                    <li>Choose a side, budget, and minimum acceptable price.</li>
                    <li>Approve the token spend and sign the EIP-712 Order payload.</li>
                    <li>Wait for confirmed admission and save its epoch and order index.</li>
                    <li>If execution times out, recover the stored order and withdraw your funded claim.</li>
                  </ol>
                  <div className={styles.sandboxNote}>
                    <strong>Settlement note:</strong> No public solver is running.
                    The current contracts do not enforce canonical payments or establish
                    the paper’s full incentive guarantees. The Demo story uses a historical fixture.
                    Switch to <button className={styles.inlineLink} onClick={() => setMode('demo')}>Demo story</button> to
                    inspect that recorded batch.
                  </div>
                  <GasChart />
                </div>
              </div>
            </div>
            )} />
            <Route path="*" element={<Navigate to="/" replace />} />
          </Routes>

        </div>
      </main>

      <footer className={styles.footer} role="contentinfo">
        <span>
          Otter — Research prototype based on Shi, Zhang, Chung &amp; Li,{' '}
          <em>Otter: A Provably MEV-Resilient Automated Market Maker via Surplus Redistribution</em>{' '}
          (ePrint 2026/1877).{' '}
          <a href="https://github.com/mansi0xc/otter" target="_blank" rel="noopener noreferrer">
            Source ↗
          </a>
        </span>
      </footer>
    </>
  )
}
