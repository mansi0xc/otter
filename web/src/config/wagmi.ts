import { http, createConfig } from 'wagmi'
import { sepolia } from 'wagmi/chains'
import { connectorsForWallets } from '@rainbow-me/rainbowkit'
import { injectedWallet, rabbyWallet } from '@rainbow-me/rainbowkit/wallets'

const connectors = connectorsForWallets(
  [
    {
      groupName: 'Wallets',
      wallets: [injectedWallet, rabbyWallet],
    },
  ],
  {
    appName: 'Otter Batch Room',
    projectId: 'otter-batch-room',
  },
)

/// The demo panel refreshes every 15s, and a public endpoint can rate-limit
/// mid-session. A keyed endpoint is read from the environment when present; the
/// public endpoint stays as the fallback so the built app works unconfigured.
///
///   VITE_SEPOLIA_RPC_URL=https://...  (see web/README.md)
///
/// The fallback is deliberately a URL and not a key: nothing secret is baked into
/// the bundle by default. It must be an endpoint that is actually alive — a
/// hosted build does not inherit a shell environment, so the fallback is what a
/// visitor gets. `rpc.sepolia.org` returns 404 and was replaced after a hosted
/// page rendered "HTTP request failed".
export const sepoliaRpcUrl =
  (import.meta.env?.VITE_SEPOLIA_RPC_URL as string | undefined)?.trim() ||
  'https://ethereum-sepolia-rpc.publicnode.com'

export const wagmiConfig = createConfig({
  connectors,
  chains: [sepolia],
  transports: {
    [sepolia.id]: http(sepoliaRpcUrl),
  },
})



