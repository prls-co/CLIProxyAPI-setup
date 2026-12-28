# Maintained pinned CPA image

Owner: [#4](https://github.com/prls-co/CLIProxyAPI-setup/issues/4), with
cancellation lifecycle evidence tracked in [#3](https://github.com/prls-co/CLIProxyAPI-setup/issues/3).
The user approved deploying a maintained pinned patched image on 2026-09-15.

`images/cpa/source.json` pins the upstream commit, patch hash, Go builder,
runtime image and platform. `scripts/build-patched-cpa.sh` archives only that
upstream revision into a fresh context and applies the verified patch. It never
loads `.env` or copies this checkout's credentials, state, artifacts or logs.
The runtime layer is the previous deployed CPA image, with only the rebuilt
binary and upstream license added. Go dependencies remain pinned by upstream
`go.mod` / `go.sum`; no apt packages are refreshed.

Run `Publish pinned patched CPA` manually on the desired committed revision.
The workflow runs the patch's Go regression gates inside the builder, publishes
`ghcr.io/prls-co/cli-proxy-api-patched:<version>-<setup-commit>`, and retains
`patched-image-build.json` and BuildKit provenance. It uses the workflow's
short-lived `GITHUB_TOKEN`, not a new stored provider/deployment secret.
See [GitHub's GHCR publication contract](https://docs.github.com/en/actions/tutorials/publish-packages/publish-docker-images)
and [Docker provenance guidance](https://docs.docker.com/build/ci/github-actions/attestations/).
Local compilation/testing is `bash scripts/build-patched-cpa.sh --load`;
local Docker loading does not retain provenance attestations.

Do not deploy a mutable tag. Pull the published digest, inspect its source,
version and patch labels, and record its binary SHA-256. Take a fresh backup
using `scripts/backup.sh` and verify it with `scripts/restore-test.sh`. Keep the
previous immutable image locally. Change both CPA uses in `compose.yaml` and
`tests/static/test_compose_contract.sh` together, then follow the existing
[upgrade gates](operations.md). The backup/restore helper
images can remain on the original digest: those only execute shell tools.

Rollback changes only the CPA image pin back to the previous recorded digest
and recreates `cli-proxy-api`; it must not restore old OAuth or CPAMP database
state over newly collected state. Use a state restore only for an independently
verified state-corruption incident. Do not prune either image during the gate.

Historical v7 full upstream tests have reproduced failures described in
[recovery-deadlines.md](recovery-deadlines.md). Focused regression/build success
is not an all-green upstream suite claim. Require the local, public, collection,
backup/recovery and complete hosted clustering gates after image promotion.
The historical clustering campaign below remains its own bounded consumer
evidence. This upgrade does not rerun that campaign; its hosted consumer gate
remains open rather than inheriting the historical result.

## Release `v8.1.27-prls.3`

The [published build]( https://github.com/prls-co/CLIProxyAPI-setup/actions/runs/52257554917 ) used setup commit `31846feb69f14fd2384135e44d3c79fe8d61bb07` on the same upstream, builder and runtime as prls.2.

| Image identity | SHA-256 |
| --- | --- |
| OCI index | `8ea9bca8c630b2fbd81479b79701a1a8f2d0e61f3e3d8bc136767eb9d277e1ca` |
| Linux amd64 binary | `7db55cf833baecdacd78008545cb8a60bdb84529c56e840aac240814d58d1d4a` |
| Patch | `c23f2ad909cacdd9a78e16795539621a0edf3e1f539a666f2b64f2e94e76ed13` |

Compose enables `CPA_CODEX_ADMISSION=1` for the single HTTP Codex process.
Both direct and proxied callers reach `doCodexRequest`. Every upstream
submission, including a second send after compression rejection, spends
one of 200 starts in a sliding 61-second window. A start occupies one of
128 active slots until the body closes or the transport fails. The limit
is an operating estimate. It cannot promise provider acceptance.

A full window, full set of active streams or subscription cooldown returns
a request-scoped 429 before submission. Only the calculated Retry-After
passes the default header filter. A recently denied authenticated client
gets a short turn at the next opening. Only a digest of its identifier
lives in process memory. An abandoned turn expires two seconds after the
advised retry. The caller owns delayed delivery. The process never sleeps
on a slot or triggers an alternate credential.

The first 61 seconds after every restart refuse Codex requests so starts
before restart cannot be double-spent. Health still reports process liveness.
Drain active streams and allow one window before inference probes. Keep
the singleton and HTTP transport. A second replica, WebSocket conversion
or another process using the same subscription requires a new admission
design. No other provider participates.

TEST-024 used a loopback upstream and synthetic credentials. Across two
client keys with alternating stream modes it observed cold 429, then
200 actual sends and a 201st refusal carrying Retry-After with no new
send. The zero and three retry controls each reached their simulated
upstream exactly twice. Five race-detector passes covered a concurrent
burst of 512, release on errors, client turns and provider cooldowns.

## Previous release `v8.1.27-prls.2`

The [December 15 upgrade](<https://github.com/prls-co/CLIProxyAPI-setup/pull/9>)
uses [upstream v8.1.27](<https://github.com/router-for-me/CLIProxyAPI/releases/tag/v8.1.27>)
at `466d4c96b57575601b078317a09e5ee12a142f54`. The
[publish workflow](<https://github.com/prls-co/CLIProxyAPI-setup/actions/runs/49706551709>)
tested and built source `a329a758e166cb47353ae3e31c2b4ac204f7f345`.
The deployed index is
`ghcr.io/prls-co/cli-proxy-api-patched@sha256:9572811e274da309af7d34c26c18340a470d8591324c5bcc16db448899582655`.
The running binary SHA-256 is
`a80432711bd1b485c5b2fe0ccfbe5779a538174f1b3bdbc6df34f00243f28681`.
The patch SHA-256 is
`9c3a47abf77daaf0061a515bdb76101dcc0f2b1012a3f659bbad58c9b95f192c`.

The initial `prls.1` build never served production. The promoted build includes
the v8 management adapter for the official Manager Plus 1.x client, cancellation
logging and the ownership fix for both Codex and the shared atomic file writer
used by Claude. Both file writers preserve the existing regular file's Linux
owner before sync and rename. The container regression uses synthetic files.

Manager Plus `v1.14.14` was promoted separately. Its disconnected database
rehearsal retained all 143,697 usage rows and passed SQLite `quick_check`.
The operator and migration instructions are in [operations](operations.md#management-api-compatibility).
The previous `v8.0.69-prls.2` image below remains the immediate CPA rollback.

The [release receipt](../artifacts/upgrades/2026-12-15-cpa-v8.1.27/receipt.json)
records deployment checks, retained failures and owner boundaries.
Four [search diagnostics](../artifacts/upgrades/2026-12-15-cpa-v8.1.27/search-capabilities.json)
completed. Explicit results plus sources returned 12 text results and 12 source
references with valid strict JSON. The image query returned text results and
zero image results. Counts vary by response. Consumer work is tracked in
[Harden-LLM #194](<https://github.com/prls-co/harden-llm/issues/194>).

The Claude account reported an invalid grant on the preceding digest.
It still requires operator reauthentication. The Claude public smoke received
HTTP 503. See [login instructions](operations.md) and repeat the public checks
after renewing that credential. The full public suite remains open.

## Retained release `v8.0.69-prls.2`

- Upstream source: `f7ae8feeb3710319f524730849fbe32fde1751e4` ([v8.0.69](https://github.com/router-for-me/CLIProxyAPI/releases/tag/v8.0.69)).
- Build source: `a83a0af9cf3f4c8cccddb053f4bbe15ac2f471ee`.
- [Publish workflow](https://github.com/prls-co/CLIProxyAPI-setup/actions/runs/43466319815): passed all image regression gates, compilation and publication.
- Published tag: `ghcr.io/prls-co/cli-proxy-api-patched:v8.0.69-prls.2-a83a0af9cf3f4c8cccddb053f4bbe15ac2f471ee`.
- Index digest: `sha256:dfbda6b94b96218c90e69a959eb7d023fcd397f19c811024539cfc79daa72fc5`.
- Running binary SHA-256: `ffdf7f6c6110f55d7c309559e0f83b604afd0250574b39a7d80986c7c676db2a`.
- Applied patch SHA-256: `d51aa0bfcba9b99c21fd9563a18e5b7d1f97b0a75525ea8b6b67e2db02867deb`.
- Go builder: pinned Go 1.26; the runtime base is unchanged.

The v8 binary reads the existing v7 configuration and `/v0/management` contract.
The deployed runtime configuration SHA-256 remains
`d4a6f7ebe8004fcee3151c49e3533afdbde85a02d1c516e3eddc1e8ebf1337f8`.
The cancellation patch was ported to v8 without creating usage on cancellation.
The exact image passed isolated `TEST-024` recovery with request retry 0 and 3;
each scenario made exactly two synthetic upstream requests. The build also gates
the upstream configuration and Codex Responses translator tests.

The first v8 image exposed a real credential-ownership regression: root-owned
atomic replacement made the host's Codex file unreadable to the operator.
`prls.2` preserves the existing Linux UID/GID before rename. A real root/CAP_CHOWN
synthetic-file regression failed before the correction and passed after it.
Existing credential contents were retained; only file ownership was reconciled
before the corrected deployment. Both canonical files remain operator-owned
mode `0600` after restart. The failed first gate is retained in the receipt.

V8 now preserves `max_output_tokens`; the old contract expected it to be
discarded. The revised live contract asserts the requested limit survives and
an explicitly unsupported `user` field is removed, while retaining the strict
schema and exact sentinel assertions.

Fresh public Luna/low search probes returned 12 URL source references and two
citations for text, and 12 references plus one citation with valid strict JSON.
These are per-response reference counts, not a guarantee of completeness or
unique sources. A requested image-result probe completed but returned no raw
results or image results. The pinned Codex translator preserves
`web_search_call.action.sources` and still filters `web_search_call.results`;
the image probe therefore does not establish whether the upstream backend
could supply raw results if that include were forwarded.

The public GPT/Codex contract, utility-llm and reasoning checks passed. The
Claude smoke returned HTTP 503; private management reports `invalid grant
(retrying)` for its existing OAuth credential. Claude acceptance remains open
until that account is reauthenticated and its smoke passes. The previous
image's behavior with that credential was not retested, so this is not evidence
that the failure predates the upgrade. Do not call the full public suite green.

See the [sanitized release receipt](../artifacts/upgrades/2026-11-13-cpa-v8.0.69/receipt.json)
and [search probe metadata](../artifacts/upgrades/2026-11-13-cpa-v8.0.69/search-capabilities.json)
for the final check inventory and remaining gate. The previous `v7.3.8-prls.3`
digest below remains the immediate rollback; rollback does not restore old
credentials or CPAMP data. No browser or fresh hosted clustering campaign ran.

## Retained Astra release: `v7.3.8-prls.3`

- Upstream source: `c93978c4ea2e908255a2a06c37599fda3651554a` (`v7.3.8`).
- Published tag: `ghcr.io/prls-co/cli-proxy-api-patched:v7.3.8-prls.3-f375487d29a06bd4cb0ad204cc19dbcf6e7dfb6d`.
- Index digest: `sha256:99bedd436cf04530451aeff67b88d3e76dfff2f2c48691dbf68d07e0c27c7288`.
- Linux/amd64 manifest: `sha256:9981fc7dcf07340b01f9d3808b880d1f0c6966641713f361bc061cf4763fbbe6`.
- Running binary SHA-256: `cfbb273fe3d7dcb1c9d5f3d3c3b29147ba8f306cdc531fe036df10066543e29e`.
- Applied patch SHA-256: `50141c6d2fec71ddb8627a77aa4c0db6bb9bd3feb4b2f8a93097064d0fc15660`.
- Runtime base: `eceasy/cli-proxy-api@sha256:6c2c8a7904799bd29a3f7f92a598555d8321b6a5682000b87af4495c5704fa72`.

Compose is promoted to the index digest above. Docker gates passed, followed by
live Astra requests at `low`, `medium`, `high`, `xhigh`, and `max`, the full
Responses contract, and the cancellation lifecycle diagnostic. The normal
stack was recreated from the immutable digest and reported healthy.

## First image and pre-deployment gate (superseded)

- Build source: `c77a5d0486bfcb9ab5f2d7404156526b56db6347`.
- [Publish workflow](https://github.com/prls-co/CLIProxyAPI-setup/actions/runs/34995869919): passed, including all focused Go tests and compilation.
- Index digest: `sha256:1c7851e4c0952ccadb123bb4981dc4d703d1f4c820195cbb895d85b836e436f2`.
- Linux/amd64 manifest: `sha256:defb725cb81adda85f4ae221fec9bf791dfa0c51205c7203c52ea9e4f5bec9bc`.
- GHCR package is private, linked to this repository; existing host registry
  authentication successfully pulled the exact digest. Fresh hosts require
  package read access. No registry credentials were added to the source/build.

`TEST-024` runs the real image against a synthetic loopback upstream, with a
test-only three-second cooldown and `passthrough-headers: false`. The old image
fails because `auth_unavailable` omits `Retry-After`; the patched digest returns
the remaining hint, makes no upstream request while blocked, and completes
after that hint. Exactly two upstream calls occur (injected 503, then 200).
Production cooldown configuration and OAuth state are not used or changed.
An initial fixture startup error was a test-container UID/0600 mount mismatch;
running the unprivileged fixture as its file owner corrected the harness.

Run it explicitly with:

```bash
node tests/integration/patched_image_recovery.cjs IMAGE_AT_DIGEST FRESH_PRIVATE_JSON
```

The pre-deployment backup passed all six file hash/mode/ownership checks.
Hosted and shared-runtime post-deployment results are recorded separately.

## First image verification found two additional boundaries

The first image was healthy and served a completed Luna native `max` stream.
Public cancellation request `e3b3641e` reached its cancellation log, but
`LogFormatter.Format` at `internal/logging/global_logger.go:91` filters fields
outside `logFieldOrder`. Consequently hook assertions passed while persisted
text omitted `event`, `outcome`, and `provider_usage_known`. The `prls.2` patch
keeps the same structured fields and includes their non-secret constant values
in the cancellation message. The test now formats the captured entry through
the actual `LogFormatter`; it fails on `prls.1` and passes on the correction.
No global formatter policy, usage publication, or credential state changes.

The first `make verify` stopped at `TEST-005`: its default `gpt-5.4-mini` is
absent from both the live catalog and the remote catalog loaded by
`StartModelsUpdater`. The embedded source snapshot still lists it. The patch
does not change registry behavior; the test assumed a mutable upstream catalog
would keep the older model. Smoke fixtures/defaults now use the user-selected
`gpt-5.6-luna`, at explicit native `low` per setup routing policy. `TEST-016`
and all hosted clustering calls continue testing native `max` separately.
`TEST-005` also now applies its existing `MODEL` selection to the outgoing
request, rather than only checking the catalog and sending the old fixture.
`TEST-025` checks these boundaries. Existing time limits are unchanged.
The operator `.env` also retained `MODEL=gpt-5.4-mini`, overriding corrected
defaults via `load_env`; its non-secret model selection was aligned to Luna.
Provider keys and rendered CPA runtime policy remain unchanged.

## Deployed correction: `v7.2.135-prls.2`

- Build source: `0f0b42d137ead26fd1e2fb2632117f23e7645545`.
- [Publish workflow](https://github.com/prls-co/CLIProxyAPI-setup/actions/runs/34996922032): passed, including focused Go tests, compilation and provenance publication.
- Index digest: `sha256:4c6edfdbeff8baa252fb1295a14a99d1d4e434051a407e326ded47e6cce83c39`.
- Linux/amd64 manifest: `sha256:ec5d8f65e2686aa5c71754f1d8cf955a1f4bf1852497e5f423cb3794b4316383`.
- Running binary SHA-256: `92c7976a11e88216145d132c4673917e5b48f03a3c77426780931c238c843953`.
- Applied patch SHA-256: `3a86cc53679b243bdc5465d3082912e64b8af32f0b063702a9df86d8e39abdb1`.
- Compose promotion: `e4ade74182d19e2b2e678cc5ac06a0cfff99c5f4`.

The registry digest, source/version/patch labels, deployed image and running
binary were read back. Both patched images and the original upstream digest
remain available for rollback; the original runtime is still the build base.
The new six-file backup again passed all hash/mode/ownership checks before
promotion. `TEST-024` passed against this exact digest too.

Final `make verify`, `make test-public`, Compose reproducibility, and
`tests/eval/recovery_rehearsal.sh` passed. These cover strict schemas in streaming
and non-streaming Responses, web search, filtering, utility-llm, Claude, public
authentication, CPAMP persistence/collection and backup/restart recovery.
Recovery measured 13.284 seconds against the existing 180-second gate. The
public connector remained unchanged; no live state restore was needed.

The public `TEST-016` probe completed at native `max` in 1.958 seconds, with a
matching successful CPAMP record. A second request cancelled after
`response.created` in 809 ms. Exact request correlation found one persisted
`event=codex.stream.cancelled outcome=cancelled provider_usage_known=false`
entry and no CPAMP usage record, as intended. This is unknown usage, not zero.
Raw probe/log/database read-back evidence remains private.

The normal rendered CPA configuration hash remained unchanged throughout.
Only non-secret operator `MODEL` and `CPA_VERSION` selections were aligned to
the chosen model/image. No new key, Secret Manager resource, credential mirror,
provider fallback, concurrency limit, retry count or timeout was introduced.
Complete concurrent hosted clustering verification followed these service gates.

## Hosted outcome and remaining consumer issue

The complete follow-up ran two forced output-limit checks, six normal 10-item
requests, and three sequential waves of 18 concurrent 100-item requests. All
60 normal requests completed with HTTP 200. Exact 100-item partitions passed
18/18, 18/18, and 17/18: 53/54, not an all-green semantic gate.

All 27 retried calls recovered from 45 HTTP 429 attempts. The 18 locally
generated `model_cooldown` errors carried 1–2-second `Retry-After` values;
saved utility waits honored each minimum plus jitter. No availability retry
exhaustion, normal output-limit recurrence or HTTP 504 occurred. The temporary
503 recovery hint is proven by `TEST-024`, not claimed as an observed 503
recovery in this hosted campaign.

The 100-item cohort's 647 calls, 692 attempts, 1,339 root/attempt artifacts and
647 Firestore documents were fully read back. CPAMP was queried read-only by
retained CPA request IDs. It also confirms internal CPA retries separately from
client attempts; missing/cancelled usage remains unknown, not zero.

The remaining exact-partition failure is a model reference-binding error:
valid refs for Flint Harbor and Grove Harbor were incorrectly merged, and the
consumer's second pass cannot split that initial component. Clustering code,
prompts and build were unchanged. [Clustering #3](https://github.com/prls-co/clustering/issues/3)
tracks the captured fixture, source-level RCA and separately proposed semantic
correction. This is not evidence that the CPA patch caused the semantic error,
nor a reason to hide it with provider retries or image rollback.
