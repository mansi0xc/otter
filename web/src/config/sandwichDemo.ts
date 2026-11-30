import manifest from './sandwichDemo.json'
import { parseSandwichDemo } from './__demo/parse.ts'

/// Kept separate from `./__demo/parse.ts` so the parser can be unit-tested under
/// Node's TypeScript strip loader, which cannot import a JSON module.
/// This wrapper is the only place the manifest is read.
let demo: ReturnType<typeof parseSandwichDemo> = null
let demoError = 'The sandwich demo is not configured. Deploy OtterSandwichDemo, then fill in web/src/config/sandwichDemo.json.'
try {
  demo = parseSandwichDemo(manifest.demo)
  if (demo) demoError = ''
} catch (e) {
  demoError = e instanceof Error ? e.message : 'Invalid sandwich demo manifest.'
}
export { demo, demoError }
export type { SandwichDemoConfig } from './__demo/parse.ts'
