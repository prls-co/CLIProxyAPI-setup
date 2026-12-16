# Retry ownership for the shared CPA gateway

## 1. Decision accepted and deployed on December 16, 2026

The shared gateway allows **zero additional CPA retry rounds** for Codex and
Gemini. Keep one credential per round and leave provider cooling enabled.
Harden-LLM decides when to retry the requests it handles. This replaces the
earlier recommendation to keep three extra rounds on the shared service.

A retry inside CPA can hide several provider attempts behind one HTTP response.
Waiting for those attempts consumes the caller's timeout and can make a
quick refusal look like slow inference during tests. The caller can now track
its own attempts and waits. A slow first attempt can still reach the deadline.

| Request path | Who decides whether to retry | Where to see progress |
| --- | --- | --- |
| Ordinary Harden-LLM request | The recovery policy bounds retries and repairs under one deadline. | [Request status](<https://github.com/prls-co/harden-llm/blob/v0.2.2/docs/request-status.md>) shows the stage, elapsed time, attempts used and next eligible attempt. |
| Harden-LLM batch job | The Temporal dispatcher requeues explicit capacity refusals and honors `Retry-After`. Each provider activity runs once per scheduled attempt. | Temporal shows the shared queue and timers. `GET /v1/jobs/{jobID}` reports job progress. |
| Direct CPA request, including a guest | The client receives the failure and decides whether a retry is safe. | The client records its own attempts and honors cooldown hints. |

A generic 503, a lost response or a broken stream alone cannot establish that
the provider rejected a request before processing it. Never automatically
replay an uncertain inference. See Harden-LLM's
[provider activity](<https://github.com/prls-co/harden-llm/blob/v0.2.2/stateful/batch/attempt_workflow.go#L111-L124>)
and [error classification](<https://github.com/prls-co/harden-llm/blob/v0.2.2/stateful/batch/activities.go#L215-L263>).

For a short ordinary test, set `harden.timeout_ms` to `10000` and
`harden.diagnostics` to `true`. Send a fresh UUID in `X-HLLM-Tracking-ID`.
Keep the POST open and poll `GET /v1/requests/{trackingID}` with the same
Harden-LLM key. The stage `admission_wait` means the request is waiting for
capacity. The stage `retry_wait` means Harden-LLM has scheduled a retry.
The status lookup cannot extend the deadline or restart inference.

## 2. Deployment and rollback

Set `CPA_REQUEST_RETRY` explicitly to `0` in the shared deployment's protected
`.env`, including after a machine move. The example and the renderer use
the generic defaults below. A blank or missing retry count restores three
extra rounds. An inference request or a different client key cannot change
this policy. Keep management access with the CPA operator.

| Environment variable | CPA setting | Generic default | Accepted range |
| --- | --- | --- | --- |
| `CPA_REQUEST_RETRY` | `request-retry` | 3 | 0–10 |
| `CPA_MAX_RETRY_CREDENTIALS` | `max-retry-credentials` | 1 | 0–1000 |
| `CPA_MAX_RETRY_INTERVAL_SECONDS` | `max-retry-interval` | 30 | 0–3600 seconds |

- The retry count allows additional rounds after the initial round. A provider
  credential can override the count for every caller using that credential.
- The credential limit applies to each round. Zero permits all eligible
  credentials, so keep it at one for a single credential per round.
- The interval bounds a positive cooldown wait between rounds. Setting it to
  zero still permits immediate retries. Keep provider cooling enabled.
- These settings leave account quotas and concurrency limits unchanged.
  See the [pinned CPA definitions](<https://github.com/router-for-me/CLIProxyAPI/blob/466d4c96b57575601b078317a09e5ee12a142f54/internal/config/config.go#L118-L129>).

Validate changes on an isolated deployment before applying them to the shared
gateway. When no requests are active, render and recreate the CPA service.

```bash
python3 scripts/render-cpa-config.py &&
  docker compose up -d --no-deps --force-recreate --wait cli-proxy-api
```

Invalid settings leave the last valid configuration in place. To roll back
this decision, restore only the previous retry count of three and repeat the
steps above. Check any provider credential overrides independently.

### Verification

On December 16, the private `GET /v8/management/config/routing/retry` readback
confirmed zero additional rounds, one credential per round and the unchanged
30-second wait bound. With no further rounds, the bound adds no wait. Codex
inherits the shared count. The Gemini credential already specified zero.
Owner and guest model discovery passed locally and publicly. Anonymous
requests returned HTTP 401.

Harden-LLM v0.2.2 had a running Temporal dispatcher and active workflow and
activity pollers. Its focused retry tests and isolated
`go-temporal-integration` suite passed. These checks used simulated provider
failures. [Issue #6](<https://github.com/prls-co/CLIProxyAPI-setup/issues/6>)
tracks separate work on admission, keepalives and timeout behavior.

## 3. Reproduce the comparison

On December 16, 2026 UTC, `TEST-024` exercised `v8.1.27-prls.2` at
`sha256:9572811e274da309af7d34c26c18340a470d8591324c5bcc16db448899582655`.
The loopback upstream returned one 503 and then success. Both cases used one
credential per round, a 30-second wait limit and a synthetic three-second
cooldown. Only the retry count varied.

| Additional rounds allowed | What the client saw | Upstream calls |
| --- | --- | --- |
| 0 | 503 in 20 ms, a blocked follow-up with `Retry-After: 3`, then 200 after waiting | 2 across 3 requests |
| 3 | 200 after 3,396 ms | 2 within 1 request |

The test client only retries the first 503 because it controls the simulated
failure. It checks that an immediate follow-up cannot reach the cooling
credential. The test uses no live account or Temporal worker. It measures
recovery behavior for this failure, without establishing live capacity.
The [October comparison](../artifacts/temporal-retry-qualification-20261016/summary.json)
used an older image.

Run both cases with fresh output paths and an image pinned by digest.

```bash
node tests/integration/patched_image_recovery.cjs PINNED_IMAGE FRESH_OUTPUT_0_JSON 0
node tests/integration/patched_image_recovery.cjs PINNED_IMAGE FRESH_OUTPUT_3_JSON 3
```

`make test-unit` verifies rendering, guest key preservation and rollback with
synthetic settings. `make test-static` checks repository and deployment contracts.
