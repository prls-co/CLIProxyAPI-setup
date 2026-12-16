# CPA retries and Harden-LLM

## 1. Choose who schedules a retry

For the shared gateway, keep the existing defaults. A short provider outage can
then clear during one HTTP request, which helps callers that have no queue.
The caller waits for that recovery and may time out before it sees the result.
One successful response can represent several provider attempts.

For a deployment serving only durable jobs, an operator can set
`CPA_REQUEST_RETRY=0` and keep the other defaults. That exposes the first
failure to the job dispatcher. Harden-LLM can release capacity, honor
`Retry-After` and schedule a new attempt after a confirmed rejection.
This requires a running dispatcher and persistent job state. A generic 503
alone does not prove the provider rejected the request before processing it.
Never replay a request solely because a response was lost or a stream broke.

Harden-LLM [runs the provider activity once per attempt](<https://github.com/prls-co/harden-llm/blob/1ef88065f73b43e51e2dbbf4a01c411dfda0313e/stateful/batch/attempt_workflow.go#L111-L124>).
Its [error classifier](<https://github.com/prls-co/harden-llm/blob/1ef88065f73b43e51e2dbbf4a01c411dfda0313e/stateful/batch/activities.go#L215-L265>)
distinguishes an explicit refusal from an uncertain outcome. Keep inference
credentials separate from CPA management access. A client can configure its
own attempts but cannot change CPA's retry limit through an inference request.
Giving Harden-LLM another client key on this instance would use the same policy.

## 2. Optional deployment settings

The renderer reads the following settings from the operator's protected
`.env`. Blank or missing entries retain the defaults.

| Environment variable | CPA setting | Default | Accepted range |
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

Invalid values stop rendering before the current configuration is replaced.
To restore defaults, remove the three settings and repeat the same steps.
Shared admission and keepalive qualification remain in [issue #6](<https://github.com/prls-co/CLIProxyAPI-setup/issues/6>).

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
