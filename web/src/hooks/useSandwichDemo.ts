import { useCallback, useEffect, useState } from 'react'
import { useAccount } from 'wagmi'
import { getAccount } from 'wagmi/actions'
import { type Hash } from 'viem'
import { wagmiConfig } from '@/config/wagmi'
import { demo, demoError } from '@/config/sandwichDemo'
import { getTransport } from './useWalletActions'
import {
  DEMO_PHASES, joinBatch, readDemo, recoverBatch, refuseDirectSwap, runAttack, seedPools, settleBatch,
  type DemoState,
} from '@/protocol/sandwichDemo'
import { type Progress } from '@/protocol/client'

export type DemoStep = 'seed' | 'attack' | 'refuse' | 'join' | 'settle' | 'recover'

/// Serialized across the whole demo flow. A step is only valid in the phase the
/// previous step left behind, so overlapping actions would produce a receipt that
/// does not belong to the reported state.
let demoInFlight = false

export function useSandwichDemo() {
  const wallet = useAccount()
  const [state, setState] = useState<DemoState | null>(null)
  const [reading, setReading] = useState(!!demo)
  const [readError, setReadError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [stage, setStage] = useState('')
  const [hash, setHash] = useState<Hash | null>(null)
  const [actionError, setActionError] = useState<string | null>(null)

  const refresh = useCallback(async () => {
    if (!demo) return
    try {
      setState(await readDemo(getTransport(), demo))
      setReadError(null)
    } catch (e) {
      setState(null)
      setReadError(e instanceof Error ? e.message : 'Reading the demo contract failed.')
    } finally {
      setReading(false)
    }
  }, [])

  useEffect(() => {
    if (!demo) return
    let cancelled = false
    const run = async () => { if (!cancelled) await refresh() }
    void run()
    const timer = setInterval(() => { void run() }, 15_000)
    return () => { cancelled = true; clearInterval(timer) }
  }, [refresh])

  const run = useCallback(async (step: DemoStep) => {
    if (!demo) { setActionError(demoError); return }
    if (demoInFlight) { setActionError('Another demo step is pending in this tab. Wait for its result.'); return }
    const current = getAccount(wagmiConfig)
    if (!current.address || current.chainId !== demo.chainId) {
      setActionError('Connect the intended wallet on Ethereum Sepolia.')
      return
    }
    demoInFlight = true
    setBusy(true); setStage(''); setHash(null); setActionError(null)
    try {
      const onProgress: Progress = (next, tx) => { setStage(next); if (tx) setHash(tx) }
      const io = getTransport(), account = current.address
      const result = step === 'seed' ? await seedPools(io, demo, account, onProgress)
        : step === 'attack' ? await runAttack(io, demo, account, onProgress)
        : step === 'refuse' ? await refuseDirectSwap(io, demo, account, onProgress)
        : step === 'join' ? await joinBatch(io, demo, account, onProgress)
        : step === 'recover' ? await recoverBatch(io, demo, account, onProgress)
        : await settleBatch(io, demo, account, onProgress)
      setHash(result)
      const after = getAccount(wagmiConfig)
      if (after.address?.toLowerCase() !== current.address.toLowerCase() || after.chainId !== current.chainId) {
        throw new Error('Wallet changed before the result was applied. Inspect the transaction.')
      }
      setStage('Confirmed on Sepolia')
      await refresh()
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Demo step failed.')
      setStage('Step not confirmed; inspect any transaction link before retrying')
    } finally {
      demoInFlight = false
      setBusy(false)
    }
  }, [refresh])

  const isOwner = !!state && !!wallet.address && state.owner.toLowerCase() === wallet.address.toLowerCase()
  return {
    config: demo, configured: !!demo, configError: demoError,
    state, reading, readError, busy, stage, hash, error: actionError,
    phaseLabel: state ? DEMO_PHASES[state.phase] ?? 'Unknown' : null,
    isOwner, connected: wallet.isConnected, chainId: wallet.chainId,
    run, refresh,
  }
}
