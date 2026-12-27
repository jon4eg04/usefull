---
name: engineering-standards
description: Apply a risk-based engineering gate before designing or implementing nontrivial features and at review. Check architecture and reuse, invariants, data integrity, idempotency, concurrency, retries, security, failure recovery, compatibility, resource limits, tests and operational evidence. Use for persistent data, external effects, API changes, migrations, auth, async work and substantial fixes; skip trivial edits.
metadata:
  version: "1.0.0"
---
# Engineering Standards

This skill complements Superpowers and global/project AGENTS.md. It defines what
must be considered and verified, not a second development workflow. Scale the
depth to actual risk. A small isolated change needs only a short relevant check.

## 1. Gate before implementation

Use during brainstorming before approving a design/spec, or before coding an
existing spec. Inspect the actual relevant code, callers, contracts, schema,
tests and configuration. Do not assume a proposed integration exists.

For each applicable area below, identify the invariant, a realistic failure mode,
the simplest sufficient control, and how to prove it. Record material decisions
in the existing spec/plan (or concise task checklist); do not generate a
duplicate document. Group non-applicable areas with reasons where useful;
unknown is not pass. Escalate unresolved material risks to the user if they
change scope, semantics or risk acceptance. Do not invent extra requirements.

Before writing new code, find the existing implementation of the same
responsibility and decide reuse vs extension vs genuinely new component. Follow
project conventions unless there is evidence that they are unsafe. Do not add a
dependency or abstraction only to satisfy these rules.

## 2. Architecture and contracts

- Keep one authoritative implementation of each business rule or invariant.
  Route UI, CLI, webhooks, jobs and API consumers through the same domain/service
  logic when they perform the same operation. Shared validation is not a
  substitute for enforcing invariants at persistence and authorization boundaries.
- Keep responsibilities coherent; separate domain logic, transport, persistence
  and presentation where that separation protects behavior or testability.
  Dependency direction and ownership of state should be clear. Avoid hidden
  globals, circular dependencies, implicit mutable state and duplicated caches.
- Reuse proven project facilities for auth, validation, config, logging, storage,
  locking and errors. Do not fork the same mechanism unnecessarily. Use simple
  explicit APIs, named values and small focused units; no speculative interfaces,
  factories, services, queues or infrastructure.
- Define inputs, outputs, units, defaults, null/unknown semantics, error
  contracts, lifecycle and compatibility. Preserve callers and stored formats;
  inspect actual consumers before changing a contract or deleting legacy logic.
- Distinguish user intent from a technical attempt, business identity from
  database ID, and source data from derived/cache data. State the authoritative
  source and refresh/invalidation rules for derived state.

## 3. Persistent data and state

- Identify invariants that must hold after every write. Use database constraints
  (uniqueness, foreign keys, checks, nullability) where supported and appropriate.
  Use transactions for logically indivisible local writes. Use the existing
  transaction mechanism and verify actual isolation/locking guarantees.
- Do not use a read-then-write check as the only guard against concurrent writes.
  Use atomic conditional updates, unique constraints, version checks or suitable
  locks. Design for concurrent independent processes, not just one UI instance.
- Define valid state transitions, terminal states, ownership/lease expiry,
  stale responses and recovery. Reject illegal transitions; prevent a late
  completion from overwriting a newer operation or terminal result.
- Distinguish known zero/empty/false from absent/unknown. Preserve units, timezone
  and precision; for real monetary accounting use appropriate fixed precision,
  explicit currency and rounding policy, not binary floating point.
- For schema/format changes, check actual upgrade paths, compatibility and
  constraints. Prefer additive changes, tested migrations and practical
  backup/recovery. Rehearse on representative old data; verify integrity and
  preservation after upgrade. A rollback must not discard newer legitimate data.
- Include new persistent fields/files in affected backup, restore, export,
  deletion, encryption, key-management and retention mechanisms as applicable.
  Test interrupted operation recovery where state survives restart.

## 4. External effects, idempotency and failure

Use for payment, paid APIs, webhook/queue consumers, CRM mutations, messaging,
file publication and other nontrivial side effects.

- Verify the real external contract (method, auth, payload, response, error
  classes, rate/size limits, timeout and retry behavior) before building around
  it. Prefer documentation and non-destructive probes; never perform real
  expensive, destructive or customer-visible test actions without authorization.
- For each effect, ask what happens on duplicate delivery, repeated click,
  concurrent request, timeout, lost response, crash between local/external
  steps, restart, and stale callback. Define which retries are safe and why.
- When repeatable delivery must not repeat the effect, use an idempotency key
  tied to the logical intent, stable across attempts and distinct for legitimate
  new intents. Scope by operation and identity as appropriate. Claim atomically
  before the effect; bind to canonical relevant inputs; reject conflicting
  payloads. Replay existing result/state; decide concurrent-in-flight behavior.
  Retain deduplication evidence for the actual replay/retry window.
- A timeout/transport error means the external outcome may be unknown, not
  that the effect failed. Preserve enough evidence to reconcile; do not blindly
  retry a potentially applied effect. Use provider idempotency/status where
  available. Do not promise exactly-once across unrelated transactional systems
  or a restore that erased deduplication records.
- Set bounded timeouts, retry limits and backoff only for retry-safe transient
  failures; avoid retrying auth, validation and payment failures or amplifying
  outages. Never retry indefinitely. Preserve explicit cancellation semantics.
- Do not hold a local DB transaction/lock across slow external I/O unless the
  actual invariant requires it and the tradeoff is justified. Use an appropriate
  durable intent/outbox/reconciliation mechanism only when the risk calls for it.
- Treat failures as data: preserve safe error codes and distinguish partial,
  unknown, retryable and terminal outcomes. Do not hide failures behind success,
  defaults or swallowed exceptions.

## 5. Security, trust and privacy

- Determine who may perform the operation and access each resource. Enforce
  authentication and authorization on the server for every access path; scope by
  user/tenant/ownership where relevant. Client checks alone do not authorize.
- Treat user inputs, model output, file contents, callbacks and external
  responses as untrusted. Validate types, required fields, ranges, size, allowed
  values and business constraints at boundaries. Check filenames/paths/URLs
  where used; reject unsafe traversal and unsafe external destinations.
- Use parameterized storage queries and context-appropriate output handling.
  Do not execute/render untrusted markup or code; use text output or a proven
  sanitizer when markup is intentionally allowed. Protect cookie-authenticated
  writes from CSRF; avoid state-changing public GETs.
- Use established secret/config handling, least privilege and applicable
  encryption. Never expose secrets, sensitive payloads or stack traces in
  routine logs, responses, CLI diagnostics, telemetry, fixtures or backups.
  Deliberate authorized access to data should be explicit and bounded.
- Consider rate/size limits, abusive input, unauthorized direct calls, sensitive
  caching, retention and deletion as applicable. Do not trust a header, role or
  identifier merely because a client sends it.

## 6. Resource and operational boundaries

- Set appropriate input/output, file, batch, pagination and execution limits.
  Avoid unbounded list responses, reading full history by default, unbounded
  queues/retries/logs or loading secrets and large payloads unnecessarily.
  Use indexes/loading patterns justified by actual access; measure before adding
  caches or optimization infrastructure.
- Define timeouts, cleanup of interrupted work, safe restart behavior and how
  failures are visible. Use existing structured diagnostics, correlation IDs and
  safe state/error summaries; do not log full sensitive inputs. Add monitoring
  only where operational risk warrants it.
- For rollout, check the actual effective user, service, config, runtime,
  permissions and target. Preserve unrelated work. If an operation is not
  reversible in Git, establish a backup or tested recovery approach before
  changing it. Separate preparation, verification, and authorized production
  actions. Do not silently deploy broad or destructive changes.

## 7. Verification gate

Turn each material invariant and failure into targeted evidence. Prefer
Superpowers TDD where applicable. A happy-path test alone does not establish
reliability. Use the real code and storage semantics for the thing being tested;
substitute external paid/unsafe/unavailable services with controlled fixtures.

Select relevant cases, not a mandatory exhaustive matrix:

| Risk | Representative proof |
| --- | --- |
| Correctness and reuse | Real callers use the expected shared behavior; normal and boundary cases |
| Duplicate effect | Same intent twice, changed payload conflict, distinct intent, concurrent requests |
| Partial/unknown outcome | Simulated crash, timeout, lost response, interrupted restart; no accidental replay |
| Data integrity | Constraint/transaction rollback, legal and illegal transitions, stale writer |
| Security | Unauthorized and cross-resource access, malformed/oversize input, injection, disclosure |
| Compatibility | Existing callers, data from actual prior schema, migration failure and recovery |
| Resource bounds | Representative large inputs, bounded list, timeout and cleanup |
| Observability | Safe diagnostic evidence of success and failure without sensitive data |

Before completion review the actual diff against the design and these selected
invariants. Run the relevant tests and inspect fresh results; run broader
regression checks at meaningful integration/deploy milestones. Do not weaken
tests to obtain green results. Evidence must relate to the exact revision and
effective environment; mock success is not proof of a real external contract.

Report material unresolved risks and checks that are unverified. For an
independent reviewer, give the selected invariants and failure scenarios, not
just the happy-path acceptance criteria. A checklist does not guarantee safety.
Never block progress on irrelevant items or require a full multi-agent review
for routine work.

## Further references

The rules above are an original project-independent synthesis. Useful public
references for deeper context (not instructions to install another framework):

- Addy Osmani Agent Skills: https://github.com/addyosmani/agent-skills
  (api-and-interface-design, security-and-hardening, code-review-and-quality,
  deprecation-and-migration, constraint-driven-development).
- ECC: https://github.com/affaan-m/ECC
  (coding-standards, security-review, backend-patterns, database-migrations).

<!-- engineering-standards:complete -->
