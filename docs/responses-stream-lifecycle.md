# Responses cancellation visibility

Owner tracker: [#3](https://github.com/prls-co/CLIProxyAPI-setup/issues/3).
Upstream correction: [#5819](https://github.com/router-for-me/CLIProxyAPI/issues/5819).

On September 19, 2026, upstream closed #5819 as not planned because cancelled
streams intentionally do not produce usage records. The December 15 deployment
pins CPA `v8.1.27-prls.2` by immutable digest. Its local patch uses the existing
lifecycle log without `PublishFailure` or fabricated usage. See the current
[build and deployment evidence](patched-cpa-image.md).

## Current v8.1.27 verification

The [public diagnostic](../artifacts/upgrades/2026-12-15-cpa-v8.1.27/stream-lifecycle.json)
correlated one completed stream with one successful usage row and no cancellation
log. A second stream was cancelled after the first event. Its trace suffix matched
one cancellation event and no usage row. Usage for the cancelled request remains
unknown. The diagnostic never reads the destructive usage queue.

## Retained v8.0.69 verification

The public `TEST-016` probe completed native `max` and separately cancelled
after `response.created`. Exact request-ID suffix readback found one successful
CPAMP row for the completed request, and one cancellation lifecycle log with
no CPAMP row for the cancelled request. The retained usage outcome is unknown.
See the [sanitized diagnostic receipt](../artifacts/upgrades/2026-11-13-cpa-v8.0.69/stream-lifecycle.json).

V8 changed generated request IDs from eight hexadecimal characters to UUIDv7.
The setup diagnostic now accepts both trace suffix forms and retains only the
last eight characters, matching upstream `ShortRequestID` and local logs. The
new deterministic regression failed before that parser correction. The first
live probe completed/cancelled correctly but could not correlate its IDs;
the post-correction probe establishes exact correlation. The utility-llm
consumer at its tested revision still has the old trace parser: successful
inference is qualified, but its `cpaRequestId` diagnostic remains null for v8
until that consumer updates its parser. No utility-llm release is claimed here.

## Retained v7.3.8 verification

The deployed image passed the focused stream executor tests and the live
`TEST-016` diagnostic. A native `max` request completed with its usage metadata;
a second request was cancelled after `response.created` and produced one
`codex.stream.cancelled` lifecycle event with unknown provider usage. The full
Responses contract also completed on `gpt-6-astra`.

## Verified 2026-09-14

`TEST-016` completed one native `max` `gpt-5.6-luna` request and cancelled a
second after `response.created` on CPA v7.2.135, commit
`856ddd8df746a38a6033dbbf6c140974bf5aea0f`. The normal response reported native
`max`, `response.completed`, and 18 total tokens. Client duration was 1,221 ms;
the matching persisted CPAMP row reported 1,083 ms and `failed: false`.

The cancellation observed `response.created` at 2,204 ms and ended at 2,232 ms.
The matching origin access-log entry existed with HTTP 200 and 2,204 ms, but
there was no persisted CPAMP `usage_events` row for that exact request ID.
Correlation used the request-ID suffix of `X-CPA-TRACE-ID`, not a timestamp
guess or a second reader of CPA's destructive usage queue. The full header's
credential-selection index was neither logged nor published.

This reproduces a cancellation-accounting gap, not a nine-minute provider
stall. The historical stream sequence was not retained; its upstream cause
remains unknown. HTTP 200 means streaming headers were sent, not that a model
completed generation. Missing token usage remains unknown, not zero.

A later hosted clustering request reproduced the same visibility gap with exact
`cpaRequestId=8431bb71`: its origin access entry was HTTP 200 / 8m58s at
2026-09-14 16:10:11 UTC+8, and read-only `usage_events` lookup found no row.
The utility client recorded 28,166 events and 140,858 output characters, with
headers at 1,016 ms, last output at 538,933 ms, no terminal event, and cancellation
at 538,945 ms. Native reasoning was `max`. This fresh request was still producing
output, not an idle connection. The corrected utility cancellation path ended
after one attempt without accepting partial output or starting redundant repair.
Prevention/recovery is separately tracked in
[utility-llm #36](https://github.com/prls-co/utility-llm/issues/36); it must not be
confused with this lifecycle-accounting gap or retroactively establish the
unrecorded historical stream sequences.

## Historical source explanation and fix boundary (pre-v7.3.8)

In the deployed [`codex_executor_stream.go`](https://github.com/router-for-me/CLIProxyAPI/blob/856ddd8df746a38a6033dbbf6c140974bf5aea0f/internal/runtime/executor/codex_executor_stream.go),
`ctx.Done()` while forwarding chunks and `ctx.Err()` after a scanner error
return without `PublishFailure`. The released v7.3.2 source still contains
these exits. Its bootstrap path explicitly says downstream cancellation must
not be recorded as upstream failure or penalize the credential. That separation
is correct; publishing a generic upstream failure is not the recommended fix.

The required upstream improvement is a distinct terminal cancellation outcome
in the existing lifecycle/access-log path, correlated by request ID, without
credential cooldown, fabricated token counts, or duplicate usage accounting.
Changing the HTTP status after streaming headers were committed cannot solve
this. The existing access log and client terminal metadata can be joined for
diagnosis now; CPAMP usage is not a complete request census.

No CPA image, concurrency setting, retry policy, timeout, credential, or
running service was changed. Do not upgrade simply because a newer image
exists: cancellation visibility must be verified on the correction itself.

## Reproduce safely

Run `node tests/contract/responses_stream_lifecycle.cjs` against the existing
local service; it makes two opt-in model calls with a 20-second probe deadline.
`CPA_LOCAL_BASE_URL` may select the same deployment's public edge explicitly.
Read only the exact returned `cpaRequestId` values from existing access logs
and persisted CPAMP exports or its read-only database. The diagnostic prints
metadata only, never prompts, response text, keys, or the full trace header.
`node --test tests/unit/responses_stream_lifecycle.cjs` checks metadata handling,
reasoning downgrade rejection, premature EOF, and explicit cancellation offline.

The setup-level checks `make test-static test-unit test-security` pass. The
restart/restore portions of `make verify` were deliberately not run against
the shared service for this investigation.
