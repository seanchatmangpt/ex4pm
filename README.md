# ex4pm

ex4pm is a BEAM-native, evidence-oriented process-intelligence library (`mix.exs` app `:ex4pm`, version 26.11.10,
MIT). Its `mix.exs` `description:` field reads "BEAM-native, evidence-oriented process intelligence: OCEL/XES ingest,
POWL discovery/conformance/simulation, BRCE-gated DO, receipts and replay." (`mix.exs`). It is derived from the semantic
laws of wasm4pm rather than from its directory structure, and keeps process semantics portable while using OTP for
supervision, streaming, distributed execution, planning, and continuously operating process intelligence
(`lib/ex4pm.ex`, `Ex4pm` moduledoc: "Public orchestration API for BEAM-native process intelligence.").

Every analytical function in `Ex4pm` (`discover/2`, `conform/3`, `simulate/2`, `optimize/3`, `plan/2`, `cmca/2`,
`ferroplan/3`, `statistics/3`, `forecast/2`) is CONSTRUCT-only: it runs an engine, records a pending and an outcome
receipt through `Ex4pm.Evidence.Store`, and returns `{:ok, %Ex4pm.Run{}}` or `{:error, %Ex4pm.Refusal{}}`.
Only `operate/3` crosses the BRCE/DO boundary, and it requires an explicit authority map.

## Governing calculus

```text
observation
  -> parse
  -> route
  -> admit | refuse
  -> construct
  -> BRCE
  -> DO
  -> receipt
  -> replay
  -> bounded standing
```

`SELECT`, `CONSTRUCT`, and `DO` are intentionally separate. Hooks and planners can manufacture intents and candidate
plans, but only the BRCE broker (`Ex4pm.Evidence.BRCE`, `lib/ex4pm/evidence.ex`) may execute a state-changing callback.

## DfCM engine graph

`Ex4pm.Engine.Registry` (`lib/ex4pm/engine.ex`) preserves these candidates simultaneously:

- `:beam` - native deterministic Elixir algorithms;
- `:ex4pm_plan` - pinned ex4pm-plan cloud planning worker protocol;
- `:wasm` - Wasmex/Wasmtime execution of admitted WebAssembly artifacts;
- `:wasm_<algo>` - 33 per-algorithm adapters (`Ex4pmEngine.Wasm.*`) over the admitted wasm4pm-ex4pm-bindings artifact;
- `:cmca_wasm` - CMCA wasm engine (`Ex4pm.Engine.CmcaWasm`);
- `:ferroplan` - PDDL/HTN/FOND planning via the bundled, sha256-pinned ferroplan wasm (explicit `engine: :ferroplan`);
- `:nif` - configured native NIF module;
- `:remote` - configured remote engine callback;
- `:wasm_remote` - remote wasm route, explicit-opt only (`Ex4pm.Engine.WasmRemote`).

Selection is capability- and evidence-driven. An unavailable edge yields a typed standing/refusal instead of silently
disappearing.

## Installation

The package is a hex-publishable Mix library (`package: package()` in `mix.exs`, `@source_url`
`https://github.com/seanchatmangpt/ex4pm`). Whether a given release is published on hex.pm is not recorded in the
tree, so the dependency line below is the git form:

```elixir
def deps do
  [
    {:ex4pm,
     git: "https://github.com/seanchatmangpt/ex4pm.git", rev: "c4e14ee79dce55baf6858b30a5ed76b6e66cd323"}
  ]
end
```

`mix.exs` requires Elixir `~> 1.17`; `.tool-versions` pins `elixir 1.20.4-otp-29` / `erlang 29.1.1`, and the CI workflow
(`.github/workflows/ci.yml`) runs on `elixir-version: '1.18.4'` / `otp-version: '27.3.4'`.

## Library layout

ex4pm is a single flat, hex-publishable Mix library (app `:ex4pm`) with no separate OTP apps. `lib/` holds 422 files
under these top-level directories:

- `lib/ex4pm.ex` - public orchestration API (`Ex4pm`, `Ex4pm.Run`);
- `lib/ex4pm/cli.ex` - command-line projection (`Ex4pm.CLI`);
- `lib/ex4pm/contracts.ex` - canonical ontology, SHACL, WIT component contract, and receipt schema;
- `lib/ex4pm/aloop.ex` - independent online process intelligence over ALOOP OCEL event logs (episodes, loop
  depth/recurrence, causal edges, DFG/variants/precision, conformance, analysis receipts);
- `lib/ex4pm/core.ex` and `lib/ex4pm/core/` - `Ex4pm.Standing`, `Ex4pm.Refusal`, `Ex4pm.Subject`,
  `Ex4pm.Core.Hash`, `Ex4pm.Core.Capability`, plus bounded file access and OLAP helpers;
- `lib/ex4pm_core/` - canonical semantic objects (observation IR, POWL, capsule graph, extractor, blueprints);
- `lib/ex4pm/evidence.ex` and `lib/ex4pm/evidence/` - `Ex4pm.Evidence.Receipt`, `Store`, `Replay`, `BRCE`, batch and
  dets stores, git containment, replay chain;
- `lib/ex4pm/engine.ex` and `lib/ex4pm/engine/` - engine calculus (`Ex4pm.Engine` and `Ex4pm.Engine.Registry`, both
  defined in `lib/ex4pm/engine.ex`), BEAM discovery/conformance/simulation, ex4pm-plan, WASM/NIF/remote adapters,
  ferroplan, differential verification, online/incremental miners (under `lib/ex4pm/engine/`);
- `lib/ex4pm_engine/` - engine-side modules, including `lib/ex4pm_engine/wasm/` (33 algorithm adapters plus `adapter`,
  `admission`, `algo_registry`, `real_transport`, `ferroplan_transport`, `host`);
- `lib/ex4pm/runtime/` - POWL planning, planning pool, POWL executor, distributed runtime, receipted OTP execution;
- `lib/ex4pm/stream/` - Broadway ingestion with backpressure and acknowledgement (`Ex4pm.Stream.Producer`,
  `Ex4pm.Stream.Pipeline`), ingest, metrics, drift/sensor sinks;
- `lib/ex4pm/domain/` and `lib/ex4pm_domain/` - Ash/ETS semantic-control-plane resources and the explicit
  `Ex4pm.Domain.Projector`;
- `lib/ex4pm/information/`, `lib/ex4pm/qualification/`, `lib/ex4pm_qualification/` - information plane, Reactor
  middleware, and qualification courts (POWL certificates, exposure court, rails, release contract, crown);
- `lib/ex4pm/develop/` and `lib/ex4pm/explore/` - develop/explore algorithm modules (distributed, search, semantic;
  A*, Dijkstra, Markov, temporal logic, POWL unfold, and others);
- `lib/mix/tasks/` - 20 `mix ex4pm.*` tasks (for example `ex4pm.health`, `ex4pm.wasm.doctor`, `ex4pm.ferroplan.plan`,
  `ex4pm.lint.truth`, `ex4pm.exposure.court`, `ex4pm.ggen.sync`, `ex4pm.ggen.verify_determinism`).

The Phoenix/LiveView demo web app lives outside the published library, under `test/demo_web/`, compiled only in the
`:test` environment (`elixirc_paths(:test)` in `mix.exs`). Contract artifacts ship under `priv/`:
`priv/ontology/ex4pm.ttl`, `priv/shacl/ex4pm-shapes.ttl`, `priv/wit/ex4pm.wit`, `priv/schema/receipt.schema.json`,
`priv/wasm4pm/`, `priv/ferroplan/`.

## Public API

```elixir
{:ok, dataset} = Ex4pm.ingest(ocel_map)
{:ok, dataset} = Ex4pm.ingest_xes(xes_xml)
{:ok, run} = Ex4pm.discover(dataset, algorithm: :dfg, object_type: "Order")
{:ok, report} = Ex4pm.conform(dataset, run.value)
{:ok, paths} = Ex4pm.simulate(run.value, max_depth: 12, max_paths: 128)
{:ok, candidates} = Ex4pm.optimize(dataset, run.value)
{:ok, plan} = Ex4pm.plan(problem, ex4pm_plan_fun: planner_transport)
{:ok, replayed} = Ex4pm.replay(run.receipt.hash)
{:ok, contract} = Ex4pm.contracts()
```

Also exported: `cmca/2`, `ferroplan/3`, `statistics/3`, `forecast/2`, `wasm/1`, `health/1`, `stream/2`, `operate/3`,
`capabilities/2`, and `differential/5` (all in `lib/ex4pm.ex`). Standing is one of
`:unknown | :partial_alive | :alive | :blocked | :build_broken | :unsupported`; refusals are typed `%Ex4pm.Refusal{}`.

`plan/2` is an analytical CONSTRUCT path. Its planner transport is explicit, its result is receipted, and an exact
ex4pm-plan capsule reaches `ALIVE` only when the transport reports the pinned source identity plus an image digest and
the worker reports replay verification. The planner adapter never receives ambient cloud credentials.

`operate/3` is different: it requires an explicit authority map and all task callbacks cross the BRCE boundary. A plan
returned by `plan/2` has no ambient DO authority.

## ex4pm-plan bridge

The maintained planning worker is [seanchatmangpt/ex4pm-plan](https://github.com/seanchatmangpt/ex4pm-plan), an 80/20
downstream distribution of Airbus scikit-decide. `Ex4pm.Engine.Ex4pmPlan`
(`lib/ex4pm/engine/ex4pm_plan.ex`) is pinned to exact worker source `99816fb389670174be44ddaaf3b42f00496e6f21`
(`@source_sha`) and protocol `ex4pm-plan/v1`.

The injected `ex4pm_plan_fun` is the cloud-placement boundary. It may launch an OCI worker through Kubernetes, AWS,
Azure, GCP, Fly.io, or another scheduler, but provider credentials and launch authority remain outside the planner
adapter. The callback returns the worker response and, when available, an observed capsule identity:

```elixir
fn request, opts ->
  {:ok, response,
   %{
     observed: true,
     source_sha: Ex4pm.Engine.Ex4pmPlan.source_sha(),
     image_digest: "sha256:..."
   }}
end
```

A response without observed capsule identity remains `PARTIAL_ALIVE`; a mismatched observed source is refused.

## Canonical contracts

`Ex4pm.Contracts` (`lib/ex4pm/contracts.ex`) carries four executable identity surfaces:

- RDF/Turtle ontology for observations, models, engines, authority, actuation, and receipts (`priv/ontology/ex4pm.ttl`);
- SHACL shapes for event/model/receipt closure (`priv/shacl/ex4pm-shapes.ttl`);
- WIT component-world contract for portable process engines (`priv/wit/ex4pm.wit`, `world ex4pm-engine`);
- JSON Schema for receipt interchange (`priv/schema/receipt.schema.json`).

`Ex4pm.contracts/0` reads and hashes all four artifacts, verifies required semantic terms, and produces one contract
hash. These are canonical public semantic surfaces; Ash records and engine-specific structs are projections.

## wasm4pm bridge

`Ex4pm.Engine.Wasm` is the raw Wasmex-backed route: because wasm4pm builds can expose build-specific ABIs, it does not
invent an OCEL string ABI and only executes a configured export/parameter contract.

The working path for the `wasm4pm-ex4pm-bindings` artifact is admission plus a real transport:
`Ex4pmEngine.Wasm.Admission` (sha256 pin, compile, import allowlist, required exports) and
`Ex4pmEngine.Wasm.RealTransport` (ptr/len UTF-8 JSON ABI through a real Wasmex instance). A run reaches `ALIVE` only
when the exact admitted artifact, export, request and replay evidence are bound to one run. The WIT component contract
remains a forward portable engine boundary; arbitrary historical wasm-bindgen bundles do not implement that world.

There are 33 algorithm adapters in `Ex4pmEngine.Wasm.AlgoRegistry`. The registry is generated by `mix ex4pm.ggen.sync`
from `priv/ontology/ex4pm.ttl` and the vendored `ex4pm-wasm4pm-bindings-pack` (`priv/ggen/vendor/`), not hand-written;
see `docs/ALGORITHM-REGISTRY-GENERATION.md`.

### The artifact

Since 26.10.1 the admitted artifact is bundled at `priv/wasm4pm/wasm4pm_ex4pm_bindings.wasm` (zero imports, 70 function
exports, per `priv/wasm4pm/MANIFEST.json`), and `Ex4pmEngine.Wasm.Host` (supervised by the application) boots it with no
configuration. To use another build, build it in the sibling `wasm4pm` repo with
`crates/wasm4pm-ex4pm-bindings/scripts/build-wasm.sh` (path relative to the wasm4pm repo root, not ex4pm) and set
`EX4PM_WASM_ARTIFACT` / `config :ex4pm, :wasm4pm_artifact`. The digest is pinned in `priv/wasm4pm/MANIFEST.json`
(override with `config :ex4pm, :wasm4pm_sha256`); a missing, mismatched or import-bearing artifact yields a typed
`%Ex4pm.Refusal{}`. `artifact.path` in the manifest is informational only.
`scripts/refresh-wasm4pm-artifact.sh` re-pins.

```elixir
{:ok, transports} = Ex4pmEngine.Wasm.RealTransport.all_transports("/path/to/wasm4pm_ex4pm_bindings.wasm")

{:ok, result} =
  Ex4pmEngine.Wasm.Discover.execute(:discover, %{traces: [["a", "b", "c"], ["a", "b"]]}, transports)

result.standing                #=> :alive
result.evidence.replay_verified #=> true
```

Runnable: `mix run examples/real_wasm_discover.exs`. Guide: `docs/guides/real-wasm.md`. Doctor: `mix ex4pm.wasm.doctor`.

## Planning with ferroplan

```elixir
alias Ex4pm.Engine.Ferroplan

domain  = File.read!("test/support/fixtures/ferroplan/logistics_domain.pddl")
problem = File.read!("test/support/fixtures/ferroplan/logistics_p1.pddl")
{:ok, %{"plan" => plan}} = Ferroplan.plan(domain, problem)
```

The ferroplan wasm ships in `priv/ferroplan` with a sha256 pin (`priv/ferroplan/MANIFEST.json`); planning is
CONSTRUCT-only. Runnable: `mix run examples/ferroplan_plan.exs`, or `mix ex4pm.ferroplan.plan <domain> <problem>`.
Guides: `docs/guides/planning-with-ferroplan.md`, `docs/guides/choosing-an-engine.md`, reference
`docs/FERROPLAN-RUNTIME.md`.

## OCEL and XES

OCEL-v2-style object-centric data and XES case logs converge on the same canonical `Ex4pm.EventLog` IR
(`lib/ex4pm/ocel.ex`, `lib/ex4pm/ocel2.ex`, `lib/ex4pm/xes.ex`). XES parsing disables DTD processing before
XPath projection. A malformed activity/timestamp still reaches canonical admission and receives the same typed
refusal as equivalent malformed OCEL.

## Ash control plane

Bulk event rows remain in the canonical event-log/artifact plane. Ash resources
(`lib/ex4pm/domain/`, `lib/ex4pm_domain/`) model datasets, process models, interventions, capabilities, and
receipt projections. Projection is explicit via `Ex4pm.Domain.Projector` so persistence cannot silently change
semantic truth.

## Streaming

`Ex4pm.Stream.Pipeline` (`lib/ex4pm/stream.ex`) accepts an event enumeration through a finite Broadway producer,
normalizes each event, provides backpressure, and invokes an explicit sink function. The sink receives observations; it
does not gain ambient DO authority.

## Command line

`Ex4pm.CLI` (`lib/ex4pm/cli.ex`) projects the canonical API: `doctor`, `contracts`, `discover <path>`,
`discover-xes <path>`, `health`, `wasm verify`, `ferroplan version|readiness|plan <domain.pddl> <problem.pddl>`,
`forecast <json>`, `help`. Failures print a typed refusal to stderr and exit 1.

## Verification

```bash
$ mix deps.get
$ mix verify
```

`verify` is a `mix.exs` alias: `format --check-formatted`, `compile --warnings-as-errors`, `ex4pm.lint.truth`,
`ex4pm.exposure.court`, `ex4pm.ggen.verify_determinism --all`, `test --include integration --include stress`,
`ex4pm.powl.court`, `ex4pm.sabotage.court`. Other aliases: `test.stress`, `test.integration`, `chicago` (`test --only
chicago --seed 0`), and `falsify.wasm` (`scripts/falsify-wasm-e2e.sh`). Plain `mix test` excludes `:integration` and
`:stress` tags (`test/test_helper.exs`).

The CI workflow (`.github/workflows/ci.yml`) checks the exact subject sha, runs `scripts/check-release-version.py`,
`mix deps.get --check-locked`, warnings-as-errors compilation, the test suite including integration/stress, formatting,
and uploads `mix.lock` as a reproducibility artifact. `.github/workflows/` holds 29 workflows in total.

## Documentation

`docs/README.md` is the index: `docs/diataxis/` (tutorials, how-to guides, reference, explanation) is the current user
documentation; `docs/guides/` holds `real-wasm.md`, `planning-with-ferroplan.md`, and `choosing-an-engine.md`;
`docs/ARCHITECTURE.md` carries the full graph and falsifiers; `docs/archive/` is historical. `AGENTS.md` and `CLAUDE.md`
state the agent operating contract. `CHANGELOG.md` follows Keep a Changelog (current release 26.11.10; `[Unreleased]`
records PathConfinement and planner allow-list hardening).

## Standing

Repository-wide standing begins at `PARTIAL_ALIVE`. Individual BEAM routes can become `ALIVE` after exact execution and
replay. The ex4pm-plan route requires exact worker/capsule identity and replay evidence before `ALIVE`; optional
WASM/NIF/remote routes remain `UNSUPPORTED`, `BLOCKED`, or `PARTIAL_ALIVE` until their exact runtime subjects execute.

## Repository status

| Field | Value |
|---|---|
| As-of commit | `c4e14ee79d` (`git -C /Users/sac/ex4pm rev-parse HEAD` -> `c4e14ee79dce55baf6858b30a5ed76b6e66cd323`) |
| Branch | `main` (`git -C /Users/sac/ex4pm branch --show-current`) |
| Primary language | Elixir: `.ex` 46492 + `.exs` 22640 lines; next are Turtle `.ttl` 5710, YAML 2461, Python 1399 (HEAD blobs) |
| Active source lines | 69132 Elixir lines (`lib/` `.ex` 43689 + `test/` `.exs` 21328 + remaining `.ex`/`.exs`) |
| Line-count command (Elixir) | `git -C /Users/sac/ex4pm ls-tree -r --name-only HEAD` then `grep '\.ex$'` piped to `xargs wc -l` gives 46494 on this checkout; 46492 when summed from `HEAD` blobs with `git show HEAD:<path>` |
| Line-count command (other) | for each ext in ttl, yml, yaml, py: `git ls-tree -r --name-only HEAD \| grep "\.<ext>$"` then `git show HEAD:<path> \| wc -l` summed -> ttl 5710 (28 files), yml+yaml 2461, py 1399 |
| Symlink note | `ggen/bindings/ontology.ttl` is a 72-byte symlink blob (ls-tree mode 120000) at HEAD; its 3117-line target is not counted in 5710 |
| Last commit date | 2026-12-05T22:10:30-08:00 (`git -C /Users/sac/ex4pm log -1 --format=%cI`), "chore: preserve in-flight work (sweep 2026-12-05)" |
| Status | active |
| Status evidence | Last commit is 3 days before this README was drafted (2026-12-08); the previous README edit landed 2026-12-05T04:12:44-08:00 (`git log -1 --format=%cI -- README.md`, commit `4476334`) and release v26.11.10 on 2026-11-10 (`9211952`) |
