import { decodeEventLog, type Hex } from 'viem'
import { SANDWICH_DEMO_ABI } from './sandwichDemoAbi.ts'
import type { Call, Progress, Receipt, Transport } from './client.ts'
import type { SandwichDemoConfig } from '../config/__demo/parse.ts'

/// The demo's phases, in the contract's own order. The UI shows all four as a
/// stepper: a batch window cannot be skipped, so "waiting" is a real state the
/// user needs to see rather than a spinner with no explanation.
export const DEMO_PHASES = ['Empty', 'Pools seeded', 'Sandwiched', 'In batch window', 'Settled'] as const

export interface SandwichReport {
  fairOut: bigint
  sandwichedOut: bigint
  searcherCapital: bigint
  searcherProfit: bigint
  victimLoss: bigint
}

export interface BatchReport {
  batchId: bigint
  victimOut: bigint
  unfilledReturned: bigint
  botSpotValue: bigint
  burn: bigint
  /// true when the epoch expired and the demo refunded instead of settling
  expired: boolean
}

export interface DemoState {
  phase: number
  sandwich: SandwichReport
  batch: BatchReport
  otterSwapBlocked: boolean
  otterSwapRevert: Hex
  victimBatchId: bigint
  victimSize: bigint
  botSize: bigint
  seedLiquidity: bigint
  owner: SandwichDemoConfig['owner']
  /** earliest on-chain time at which settleBatch may be called by this demo */
  settleAt: bigint
  isSolver: boolean
  timestamp: bigint
}

const call = (d: SandwichDemoConfig, functionName: string): Call =>
  ({ address: d.address, abi: SANDWICH_DEMO_ABI, functionName })

/// One shared block for every read, so the phase and the reports cannot be read
/// from different moments. The demo writes `phase` last in each step, so a
/// torn read would otherwise show a settled report with a stale phase.
export async function readDemo(io: Transport, d: SandwichDemoConfig): Promise<DemoState> {
  const block = await io.block()
  const names = ['phase', 'sandwich', 'batch', 'otterSwapBlocked', 'otterSwapRevert', 'victimBatchId',
    'victimSize', 'botSize', 'seedLiquidity', 'owner', 'settleEligibleAt']
  const values = await Promise.all(names.map(n => io.read(call(d, n), block.number)))
  const [phase, sandwich, batch, blocked, revert, batchId, victimSize, botSize, seedLiquidity, owner, eligible] =
    values as [number, readonly bigint[], readonly bigint[], boolean, Hex, bigint, bigint, bigint, bigint,
      SandwichDemoConfig['owner'], readonly [bigint, boolean]]
  const report = (v: readonly bigint[]): SandwichReport =>
    ({ fairOut: v[0], sandwichedOut: v[1], searcherCapital: v[2], searcherProfit: v[3], victimLoss: v[4] })
  const batchReport = (v: readonly bigint[]): BatchReport =>
    ({ batchId: v[0], victimOut: v[1], unfilledReturned: v[2], botSpotValue: v[3], burn: v[4], expired: v[5] === 1n })
  return {
    phase, sandwich: report(sandwich), batch: batchReport(batch), otterSwapBlocked: blocked, otterSwapRevert: revert,
    victimBatchId: batchId, victimSize, botSize, seedLiquidity, owner,
    settleAt: eligible[0], isSolver: eligible[1], timestamp: block.timestamp,
  }
}

/// Which step the connected wallet may perform next, and why not if it may not.
export function nextStep(state: DemoState, account: string | undefined, isOwner: boolean): {
  step: 'seed' | 'attack' | 'join' | 'settle' | 'done'
  enabled: boolean
  reason: string
} {
  if (!isOwner) return { step: 'done', enabled: false, reason: `Only the demo owner (${state.owner}) can advance it.` }
  switch (state.phase) {
    case 0: return { step: 'seed', enabled: true, reason: 'Seeds two plain pools at the Otter pool\'s own price and liquidity.' }
    case 1: return { step: 'attack', enabled: true, reason: 'Runs the sandwich and measures what the victim loses.' }
    case 2: return { step: 'join', enabled: true, reason: 'Submits both orders into one Otter epoch — after the swap was refused.' }
    case 3:
      return state.timestamp >= state.settleAt
        ? { step: 'settle', enabled: true, reason: 'The window has closed. Settle and measure what the batch paid.' }
        : { step: 'settle', enabled: false, reason: `Waiting for the batch window and the exclusivity period. Settles after ${new Date(Number(state.settleAt) * 1000).toISOString()}.` }
    default: return { step: 'done', enabled: false, reason: 'This batch is settled. Deploy a fresh demo to run it again.' }
  }
}

function same(a: string, b: string) { return a.toLowerCase() === b.toLowerCase() }
const need = (ok: boolean, message: string) => { if (!ok) throw new Error(message) }

/// The demo's own session check. It deliberately does not reuse
/// `assertSession`, which is bound to the wallet `Deployment` and its manifest;
/// the demo is configured separately and must not inherit that manifest's state.
async function assertDemoSession(io: Transport, d: SandwichDemoConfig, account: `0x${string}`) {
  const current = await io.session()
  need(current.chainId === d.chainId && same(current.address, account),
    'Wallet account or network changed. Start again with the intended Sepolia account.')
}

async function transact(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, functionName: string,
  progress: Progress, stage: string): Promise<Receipt> {
  await assertDemoSession(io, d, account)
  const request = await io.simulate(call(d, functionName), account)
  await assertDemoSession(io, d, account)
  progress(stage)
  const hash = await io.send(request, account)
  progress('Waiting for confirmation', hash)
  const receipt = await io.wait(hash)
  progress('Checking confirmed transaction', receipt.transactionHash)
  need(receipt.status === 'success', 'Transaction reverted. No demo step has been confirmed.')
  await assertDemoSession(io, d, account)
  return receipt
}

/// Decode only the demo's own logs and only the expected event, so a receipt from
/// an unrelated contract cannot be presented as a confirmed demo step.
function demoEvents(receipt: Receipt, d: SandwichDemoConfig) {
  return receipt.logs.flatMap(log => {
    if (!same(log.address, d.address)) return []
    try { return [decodeEventLog({ abi: SANDWICH_DEMO_ABI, data: log.data, topics: log.topics as [Hex, ...Hex[]] })] }
    catch { return [] }
  })
}

export async function seedPools(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, progress: Progress) {
  const receipt = await transact(io, d, account, 'seedPlainPools', progress, 'Confirm demo pool seeding in your wallet')
  const events = demoEvents(receipt, d).filter(e => e.eventName === 'PlainPoolsSeeded')
  need(events.length === 1, 'Successful receipt did not contain exactly one pool-seeding event. Inspect it before retrying.')
  return receipt.transactionHash
}

export async function runAttack(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, progress: Progress) {
  const receipt = await transact(io, d, account, 'runVanillaAttack', progress, 'Confirm the sandwich measurement in your wallet')
  const events = demoEvents(receipt, d).filter(e => e.eventName === 'VanillaAttackMeasured')
  need(events.length === 1, 'Successful receipt did not contain exactly one attack measurement. Inspect it before retrying.')
  return receipt.transactionHash
}

/// The victim's identical order, straight at the Otter pool. The transaction
/// succeeds and the demo records that the swap reverted: the hook refuses it, it
/// does not merely return a flag. A receipt without the rejection event means the
/// gate did not fire and the demo must not claim otherwise.
export async function refuseDirectSwap(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, progress: Progress) {
  const receipt = await transact(io, d, account, 'attemptOtterSwap', progress, 'Send the victim order straight at the Otter pool')
  const events = demoEvents(receipt, d).filter(e => e.eventName === 'OtterSwapRejected')
  need(events.length === 1, 'The Otter pool did not record a rejected direct swap. Do not present this as a gated pool.')
  return receipt.transactionHash
}

export async function joinBatch(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, progress: Progress) {
  const receipt = await transact(io, d, account, 'joinBatch', progress, 'Confirm joining the Otter batch in your wallet')
  const events = demoEvents(receipt, d).filter(e => e.eventName === 'BatchJoined')
  need(events.length === 1, 'Successful receipt did not contain exactly one batch-join event. Inspect it before retrying.')
  return receipt.transactionHash
}

/// Adopt an epoch someone else settled, or that expired and refunded. This is the
/// demo's recovery path; without it a third party could leave it stuck forever.
export async function recoverBatch(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, progress: Progress) {
  const receipt = await transact(io, d, account, 'recoverBatch', progress, 'Adopt the epoch\'s terminal state')
  const events = demoEvents(receipt, d).filter(e => e.eventName === 'BatchRecovered')
  need(events.length === 1, 'Successful receipt did not contain exactly one recovery event. Inspect it before retrying.')
  return receipt.transactionHash
}

export async function settleBatch(io: Transport, d: SandwichDemoConfig, account: `0x${string}`, progress: Progress) {
  const receipt = await transact(io, d, account, 'settleBatch', progress, 'Confirm permissionless settlement in your wallet')
  const events = demoEvents(receipt, d).filter(e => e.eventName === 'BatchSettled')
  need(events.length === 1, 'Successful receipt did not contain exactly one settlement event. Inspect it before retrying.')
  return receipt.transactionHash
}

/// Etherscan links are the only place a reader can verify the numbers without
/// trusting this page, so a missing explorer is a visible absence, not a fallback.
export const explorer = (kind: 'tx' | 'address', value: string) => `https://sepolia.etherscan.io/${kind}/${value}`
