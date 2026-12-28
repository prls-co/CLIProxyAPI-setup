# Tests

`TEST-028` in `make test-unit` renders retry controls using an isolated synthetic
environment, retaining defaults and rejecting invalid values before publication.
`TEST-024` optionally qualifies the pinned CPA image against a synthetic upstream
with retry policy `0` or `3`; it never mounts real account state. See
[Temporal retry policy](../docs/temporal-retry-policy.md). Append
`--admission` after the retry count to exercise the Codex HTTP path with
two synthetic callers, default header filtering and both response modes.
The real clock run includes a cold-start cooldown and checks that the
201st request cannot reach the loopback upstream.

`node scripts/probe-search-metadata.cjs EXISTING_DIRECTORY/report.json` is an
explicit live capability diagnostic, outside all Make gates. It uses public
CPA with Luna/low and makes four bounded requests without automatic retries.
These cover sources and citations, strict JSON with both includes, results
alone for text, and image search. It
records metadata counts and statuses only. A completed search with zero raw
results does not establish support for `web_search_call.results`; inspect the
pinned translator too. See the current upgrade receipt for observed results.

The maintained v8 image runs the Linux `cpa_ownership` qualification in its root
builder: each atomic credential writer must retain an existing
operator UID/GID and mode `0600`, replace the synthetic token, and remove its
temporary file. It uses no real credential or provider request. The same case
failed against the first v8 image and passed after the ownership correction;
the image build must execute it, rather than skip it on a non-root host.

`TEST-029` compares private v8 usage configuration and credential identities
with Manager Plus, checks the collector and `databaseMaintenance.required == false`,
and reads the in-flight count.
It never reads the destructive queue. The image build runs the management
tests with only v8 routes registered and synthetic credentials.

Set `MODEL=gpt-6-luna` for a single-model Codex verification pass. This
selects the same model for direct HTTP, public HTTP, Utility, reasoning,
collection and recovery. Without the override the original multi-model
checks remain in effect. Report which selection ran. Other providers
have separate opt-in and credential checks.

Test files contain a `TEST-###` tag and evaluation files contain an
`EVAL-###` tag. Tests write sanitized evidence under `artifacts/Pxx/` and do
not print credential values. Fish is a test dependency because the static
login contract parses the operator smoke and the public target executes it.

`tests/e2e/public_dashboard.sh` proves that the dashboard page is public while
CPAMP's native API rejects missing and invalid admin keys. `tests/e2e/utility_llm_shaman.js` loads the real
`/home/kirill/p/utility-llm` Shaman profile and requires `gpt-5.6-luna`, strict
JSON Schema, and native web search in one request with a 20-second hard limit.
It also runs contracted `reasoningEffort: "lowest"` calls for CPA Luna and Sol
using utility-llm's existing per-model mapping and mismatch guard. Each call
has the same 20-second hard limit.
The public target also invokes `tests/e2e/public_claude.sh` (`TEST-030`), which
runs `fish scripts/smoke-claude.fish` only when an active (non-disabled) Claude
OAuth credential is present in `state/cpa/auths/` or `INCLUDE_CLAUDE_SMOKE=1`
is set. When active, it proves that `claude-sonnet-5` is served through the
persisted Claude subscription and prints only the expected `claude-ok` sentinel.

`node tests/contract/responses_stream_lifecycle.cjs` is an opt-in `TEST-016`
diagnostic: it completes one native `max` Astra response and cancels another
immediately after `response.created`, using the existing 20-second probe budget.
It prints only lifecycle metadata and the request-ID suffix from
`X-CPA-TRACE-ID`, not the credential-selection index or response text. Match
`cpaRequestId` against existing origin access logs and persisted CPAMP records;
never consume CPA's pop-based usage queue. HTTP 200 alone is not completion,
and missing CPAMP usage after client cancellation must not be counted as zero
tokens or as an upstream provider failure. The unit target checks this diagnostic
without making model calls. No service restart or configuration change occurs.

`TEST-026` runs in `make test-contract` locally and `make test-public` through
the public gateway. It checks explicit `low` and unsupported `none` both report
CPA-supported `low` for Luna and Astra, with strict schema in streaming and
nonstreaming responses. Public requests must identify the active origin.
The unit target checks negative cases and fragmented SSE. Sanitized reasoning
and consumer acceptance evidence is written under `artifacts/P07/`.
See [reasoning policy](../docs/reasoning-effort.md) for configuration ownership
and the dated per-model capability snapshot.

`TEST-027` exercises the real Claude login wrapper in an isolated workspace
with a mocked Docker command and an interactive terminal. It rejects expired,
unchanged, disabled, malformed, and incomplete credentials, including a CLI
timeout that returns zero. It accepts newly refreshed OAuth state with UTC or
an explicit timezone offset. No real credential or model call is used.

`TEST-007` and `EVAL-004` authenticate to the Manager Plus status API and
read the local SQLite database in read-only mode. They extract only the CPA
request UUID from the trace header and require a unique successful event for
the requested model and time window. This avoids downloading the full history
on every sample. `TEST-007` also verifies the collected event is exposed by
Manager Plus's `POST /v0/management/monitoring/analytics` API, preserves
caller `MODEL` overrides, and checks active Antigravity collection
(`agy/gemini-4-carbon`) when an enabled Antigravity credential is present.
Run these tests on the Compose host with its database mounted.
