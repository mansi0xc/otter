import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

/// The repository holds three datasets that are easy to confuse, and several
/// surfaces that used to claim more than the code does. A reader who confuses
/// them, or who believes an unearned "guarantee", gets a wrong impression.
///
/// The scan below covers EVERY user-facing surface in this list, not just the
/// three that carry a dataset badge. An earlier version only checked the labelled
/// ones, which is how "every guarantee is reproducible from the deployed,
/// source-verified contracts" survived in the demo story.

const read = (p: string) => readFileSync(new URL(p, import.meta.url), "utf8");

const LABEL = read("../src/components/DatasetLabel.tsx");
const HERO = read("../src/components/VictimOutcomeHero.tsx");
const PANEL = read("../src/components/SandwichDemoPanel.tsx");
const ATTRIB = read("../src/components/OpeningAttribution.tsx");
const STORY = read("../src/hooks/useDemoStory.ts");
const PROOF = read("../src/components/ProofRail.tsx");
const OUTCOME = read("../src/components/OutcomePanel.tsx");
const UNIQUE = read("../../docs/UNIQUE.md");

/// Every component, discovered rather than listed: a new surface that overclaims
/// should fail this suite without anyone remembering to add it here.
import { readdirSync } from "node:fs";
const COMPONENTS: ReadonlyArray<[string, string]> = readdirSync(
  new URL("../src/components", import.meta.url),
)
  .filter(f => f.endsWith(".tsx"))
  .map(f => [f, read(`../src/components/${f}`)]);

/// The paper's title contains "MEV-Resilient". Quoting a title is a citation, not
/// a claim, so the scanner strips exactly that string before looking for the
/// phrase. Anything else that says it still fails.
const stripPaperTitle = (src: string) =>
  src.replace(/Otter: A Provably MEV-Resilient Automated Market Maker via Surplus Redistribution/g, "[paper title]");

/// Every surface that shows a number or a claim to a user.
const SURFACES: ReadonlyArray<[string, string]> = [
  ["hero", HERO],
  ["demo panel", PANEL],
  ["attribution", ATTRIB],
  ["demo story", STORY],
  ["proof rail", PROOF],
  ["outcome panel", OUTCOME],
  ["dataset label", LABEL],
];

test("every dataset surface is labelled", () => {
  assert.match(HERO, /<DatasetLabel kind="ceiling"/, "hero shows the ceiling harness");
  assert.match(PANEL, /<DatasetLabel kind="onchain"/, "demo panel shows the on-chain demo");
  assert.match(ATTRIB, /<DatasetLabel kind="fixture"/, "attribution shows the six-order fixture");
});

test("the labels name the distinguishing parameter, not just a name", () => {
  assert.match(LABEL, /100× attacker/);
  assert.match(LABEL, /5× attacker/);
  assert.match(LABEL, /5\.7% payment band/);
  assert.match(LABEL, /upper bound, not the expected loss/);
});

test("the labels point at the page that defines them", () => {
  assert.match(LABEL, /docs\/UNIQUE\.md/);
  assert.match(UNIQUE, /on-chain two-order demo/i);
  assert.match(UNIQUE, /six-order solver fixture/i);
  assert.match(UNIQUE, /ceiling harness/i);
});

test("the hero's percentage is stated as the ceiling, not the demo", () => {
  assert.match(HERO, /ceiling/i);
  assert.match(HERO, /not the demo/i);
  assert.match(HERO, /on-chain demo uses a 5× attacker/i);
});

test("the demo story says its figure is the ceiling too", () => {
  assert.match(STORY, /unlimited-slippage ceiling/i);
  assert.match(STORY, /different number/i);
});

/// The claim this suite was named for. It scans every surface for overclaims,
/// including copy that sounds positive but is not implemented.
test("no surface claims a guarantee it does not have", () => {
  const forbidden: ReadonlyArray<[RegExp, string]> = [
    [/\bMEV-resilient\b/i, "MEV resilience"],
    [/\baudited\b/i, "an audit"],
    [/\bproduction[- ]ready\b/i, "production readiness"],
    // The specific claim removed from the demo story. "Every guarantee" asserts a
    // completeness the tree does not have, and "reproducible from the deployed"
    // points at the historical instance.
    [/every guarantee/i, "that every guarantee holds"],
    [/reproducible from the deployed/i, "reproducibility of the deployed instance"],
    [/guarantees? (are|is) reproducible/i, "reproducible guarantees"],
  ];
  for (const [name, src] of [...SURFACES, ...COMPONENTS]) {
    const scoped = stripPaperTitle(src);
    for (const [pattern, what] of forbidden) {
      assert.doesNotMatch(scoped, pattern, `${name} must not claim ${what}`);
    }
  }
});

/// The surplus figures differ by dataset, so a bare "LP surplus redistributed"
/// next to a number implies that number is the demo's. Each label must name its
/// source or point at the receipt.
test("surplus labels name their source", () => {
  // ProofRail's footer is adjacent to the demo.
  assert.match(PROOF, /opening-LP surplus: credited \(see receipt\)/);
  assert.doesNotMatch(PROOF, /LP surplus: redistributed/);

  // OutcomePanel renders the six-order fixture's surplus, so it says so.
  assert.match(OUTCOME, /opening-LP surplus, six-order fixture/);
  assert.doesNotMatch(OUTCOME, /LP surplus redistributed/);
});

/// The settlement story must describe what is enforced, not what is targeted.
test("the settlement story does not claim canonical enforcement", () => {
  assert.match(STORY, /feasibility, not a canonical outcome/i);
  assert.match(STORY, /Canonical payments are not enforced/i);
  assert.match(STORY, /one-sided attempt stopped at a documented mismatch/i);
  // And it must not describe the historical deployment as the live one.
  assert.doesNotMatch(STORY, /reproducible from the deployed/i);
});
