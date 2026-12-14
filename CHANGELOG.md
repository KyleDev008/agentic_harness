# Changelog

All notable changes to `agentic_harness` are listed here, newest first. Each release has a
date and up to four groups: **Breaking**, **Added**, **Changed** and **Fixed**. Versions
follow [Semantic Versioning](https://semver.org/): new `StopReason` values and `RunEvent`
types arrive only in major versions.

Full documentation: [projects.kylecox.co.za/agentic_harness/docs](https://projects.kylecox.co.za/agentic_harness/docs/).

## 2.2.0 - 2026-12-14

### Added

- Skill front matter beyond `name` and `description`: `when_to_use` (added to the index line), `argument-hint`, `arguments` (names for positional arguments), `disable-model-invocation`, `user-invocable` and `model`, on `Skill.whenToUse`, `argumentHint`, `argumentNames`, `modelInvocable`, `userInvocable` and `model`. Every front matter value is kept in `Skill.metadata`.
- User-run skills. `Skill.render(arguments)` fills in `$ARGUMENTS`, `$ARGUMENTS[n]`, `$n` and named arguments (or appends `ARGUMENTS: …` when the instructions have no placeholder). `SkillSet.invoke(name, arguments:)` gives the message to send when a user types `/name …`, `SkillSet.userInvocable()` lists the skills for a host's menu, and `SkillSet.parseInvocation(text)` splits a `/name arguments` message.
- `SubagentTool(skills:)`: the call takes a `skills` list, and those skills' instructions are added to the subagent's system prompt so it starts with them loaded (`SkillSet.preload`). Unknown or user-only names are refused before the subagent starts.

### Changed

- Skills with `disable-model-invocation: true` stay out of the `load_skill` index, and `load_skill` refuses them. A `SkillSet` holding only such skills offers no tools.
- `SKILL.md` front matter unescapes quoted values the way YAML does: `\"` and `\\` (and `\n`, `\t`) in double quotes, `''` in single quotes. Before, the backslashes were kept.
- Loading the same skill twice in one run returns a short note instead of the whole skill again; `load_skill` takes `reload: true` for when the earlier copy is no longer in view (after compaction, for example).

## 2.1.0 - 2026-11-09

### Added

- `RunState.toSignedJson(key)` / `RunState.fromSignedJson(json, key)`: run state signed with HMAC-SHA256, for hosts that store it where others could edit it. An edited state, or one signed with another key, is refused. Adds a dependency on `package:crypto`.
- `PermissionPolicy.isBroaderThan(other)`: whether a policy could run without asking a call that `other` would ask about or refuse.
- `McpOAuth`: OAuth 2.1 sign-in for MCP servers per the 2026-07-28 authorization spec (protected resource and authorization server discovery, PKCE S256, resource indicators, `iss` checks, pre-registered, Client ID Metadata Document or dynamic registration, refresh, step-up on `insufficient_scope`). `McpHttpTransport(onUnauthorized:)` runs it on a 401 or 403 and retries the request once. Tokens are kept in an `McpOAuthStore` you provide. A pre-registered client is used only with its own `issuer`; `allowedIssuers` limits authorization servers; `signInCooldown` stops a server that keeps refusing from opening sign-in after sign-in.
- `tool/export_pricing.dart` writes `PricingTable.builtIn` as a JSON price list (with an `asOf` date) that apps can fetch and layer over their own table with `PricingTable.fromJson` and `withOverrides`.
- Background tasks survive a pause. Results that finished before it are saved in the `RunState` and delivered after resume; tasks still running keep going for `RunConfig.keepBackgroundOnPause` (10 minutes by default) and are taken over by `Runner.resume` in the same process, with their spending added to the resumed run. `Runner.releaseBackground(runId)` stops them for a run you won't resume. Before, every task was cancelled at the pause and its result lost. Set `keepBackgroundOnPause: Duration.zero` for the old behaviour.
- `McpHttpTransport(endpointGuard:)`: checked before every request. Pass `const NetGuard().check` (from `io_tools.dart`) for endpoints a user typed in, so they can't reach loopback, private or cloud-metadata addresses.
- `readOnlyPaths` on `Workspace`, `LocalSandbox` and `DockerSandbox`: workspace-relative folders (a skills folder, for example) that the file tools refuse to write or delete. `DockerSandbox` also mounts them read-only.
- `DockerSandbox.securityWarnings()`: says when the Docker engine runs without a seccomp profile or with it unconfined. `available()` logs these once.
- `McpNotificationSource`, implemented by `McpHttpTransport` and `McpStdioTransport`: server notifications as a stream. `McpToolset` drops its cached tool list on `notifications/tools/list_changed` (over HTTP, when one arrives in a response stream).

### Changed

- Handoffs ask for approval (when `Handoff.requiresApproval` is null and private data was read) whenever the target agent's permissions are broader than the current agent's, not only when the target is in bypass mode.
- An approval recorded in a paused run applies only to the tool definition the user saw. If the tool's description, schema or annotations changed before the run resumes, the call isn't run and the model is told to call it again, which asks again. `ApprovalInterruption.toolFingerprint` carries the definition's fingerprint.
- `OpenAiChatClient` recognises the same reasoning models as `OpenAiResponsesClient` (now including `gpt-6` and later), so it sends `max_completion_tokens` and no sampling parameters for them. The two clients share their endpoint, header and plaintext-key helpers.
- Live tests (real APIs or a real Docker engine) are tagged `live` and skipped by default; run them with `dart test -t live --run-skipped`. `test/live/docker_sandbox_live_test.dart` covers the Docker sandbox. `test/live/providers_live_test.dart` checks the Anthropic and OpenAI Responses request formats through the free token-counting endpoints (including compaction plus both clearing edits in one `edits` array) and streams one 16-token answer per provider; each provider skips without its API key.
- Dev dependencies: `test` is now `^1.28.0` and `frontend_server_client` has a `^4.0.0` floor, so `dart pub downgrade` resolves versions that run on current SDKs.

### Fixed

- `DockerSandbox` on Windows runs containers as `1000:1000` by default instead of the image's user (usually root). Docker Desktop lets any container user write to the workspace, so nothing else changes; pass `runAsRoot: true` for the old behaviour.
- `GitTool` keeps credential files out of whole-tree commands: `show`, `diff`, `log -p` and `add -A` / `add <path>` get exclude pathspecs for the same files the name check refuses, so a tracked `.env` or key file is no longer printed, and an untracked one is no longer staged, without being named. `commit -a` stages tracked changes the same way before committing, so a changed tracked secret isn't committed.
- `GitTool` passes `--no-ext-diff --no-textconv` to `diff`, `show` and `log`, so diff programs configured in a repository don't run.
- `DockerSandbox(readOnlyGit: true)` also mounts nested repositories' `.git` folders and files read-only. Submodules were already covered through the root `.git`. The scan is bounded by `maxGitScanEntries` (20,000 folders by default); past it, or when a nested `.git` is a link, the command is refused rather than run unprotected.
- `GitTool` refuses pathspec globs and magic (`*.env`, `.en?`, `:(top).env`, `:/`), which could reach credential files the name check didn't see.
- `DockerSandbox` hides the workspace's host path from output on Windows in any letter case, with either slash, and when the root is given with a trailing slash.
- `DockerSandbox` logs a warning when it can't remove a container after 5 attempts (`DockerSandbox.reapOrphans()` clears leftovers), and no longer spends about 2 seconds retrying when Docker isn't installed.
- Resuming a run that was about to hand off to an agent the spec no longer includes throws an `ArgumentError` instead of silently staying with the current agent.
- `OpenAiResponsesClient` starts a new response chain when the API key or the `OpenAI-Organization` / `OpenAI-Project` header changes, instead of referring to a response the new account can't see. Transcripts saved before this update resend their full history once.

## 2.0.1 - 2026-10-28

Documentation release. No code changes.

### Changed

- The full guide is published at [projects.kylecox.co.za/agentic_harness/docs](https://projects.kylecox.co.za/agentic_harness/docs/) and linked from pub.dev (`documentation` and `homepage` in the pubspec) and the README.
- The README has a support section, and the repository has a `FUNDING.yml`.
- This changelog uses dated releases grouped into Breaking, Added, Changed and Fixed.

## 2.0.0 - 2026-10-26

### Breaking

Only exhaustive switches break: code written for 1.0 compiles unchanged unless it switches over every `StopReason` value or every `RunEvent` type without a `default`. Add the new cases, or a `default`.

- `StopReason.interrupted` is new. Only interruptible runs (`RunConfig.interruptible`) produce it.
- New `RunEvent` types: `HandoffOccurred`, `BackgroundTaskStarted`, `BackgroundTaskFinished`.

### Added

- **MCP client.** `McpToolset` exposes a Model Context Protocol server's tools as agent tools.
  - Transports: `McpHttpTransport` (Streamable HTTP, JSON or SSE responses) and `McpStdioTransport` (child process, in `io_tools.dart`).
  - Speaks the stateless 2026-07-28 protocol, and falls back to the `initialize` handshake for servers on 2025-11-25, 2025-06-18 or 2025-03-26.
  - Server tool annotations are ignored unless `trustAnnotations: true`, so untrusted servers can't skip approval by claiming to be read-only.
  - Tool names get a required `prefix` and are sanitized; text, image, resource and structured content are converted.
  - Hardened against hostile servers: https required for remote endpoints (`allowInsecureHttp` to override), stdio servers get only an allow-listed environment, size caps on responses, streams, tool lists, schemas and images, permission labels never use server text, and `onToolsChanged` reports tool definitions that change after first use.
- **Durable runs.** With `RunConfig(interruptible: true)` a run stops at an approval or an `ask_user` question with `StopReason.interrupted` and a JSON-serializable `RunResult.state`. Answer it with `RunState.approve` / `reject` / `answer` and continue with `Runner.resume`, even in a new process. `RunConfig.onCheckpoint` snapshots each turn for crash recovery. Tools opt into question replay with `HarnessTool.replayable`.
- **OpenAI Responses API client.** `OpenAiResponsesClient` streams `/v1/responses`: function calls as `function_call` / `function_call_output` items, reasoning summaries as thinking, and reasoning items (encrypted when `store` is off, the default) carried on the transcript and replayed in their original order.
  - Optional `previous_response_id` chaining with `store: true, chainResponses: true`, used only while the earlier history is unchanged; if the stored response has expired or been deleted, the request is resent once with the full history.
  - Failed, cancelled or cut-off responses raise typed errors; buffered JSON responses are handled too; stored reasoning is size-capped and rebuilt from known fields on replay.
- **Native structured output on Anthropic.** `ModelSettings.outputSchema` is sent as `output_config.format`, reduced to the schema subset the API accepts, and the runner still checks the answer against the full schema. Claude 3 and the original Claude 4 models keep the prompt instruction; `AnthropicConfig.nativeStructuredOutput` overrides the choice.
- **Anthropic server-side context management.** `AnthropicConfig.contextManagement` turns on compaction (`compact_20260112`), tool-result clearing and thinking clearing, with the beta headers. Compaction summaries are kept on the transcript and replayed, earlier history is no longer sent, compaction tokens count toward usage, and the run emits `ContextCompacted(stage: 'server')`. `ModelCapabilities.serverCompaction` makes the runner skip its own compaction.
- **Memory tool.** `MemoryTool` with `InMemoryMemoryStore` and `FileMemoryStore` (`io_tools.dart`): a confined `/memories` directory, declared to Claude as the native `memory_20250818` tool through the new `HarnessTool.anthropicType` / `ToolDefinition.anthropicType`.
- **Tracing.** `RunConfig.tracer` receives OpenTelemetry-style spans (run, model calls, tool calls, subagents nested in the same trace) with GenAI attributes and no content; `InMemorySpanExporter` and `OtlpHttpExporter` (OTLP/HTTP JSON) are included. Span errors hold only the error class unless `RunConfig.traceErrorMessages` is set.
- **Cost and budgets.** `RunConfig.pricing` (`PricingTable` / `ModelPricing`) gives `RunResult.cost` and `UsageUpdated.cost`, subagents included, and `RunConfig.maxCost` is a cost budget.
  - Built-in prices (`PricingTable.builtIn`, as of 2026-10-26) for Anthropic, OpenAI and Gemini, with long-prompt tiers and scheduled price changes, free Ollama, and JSON loading (`PricingTable.fromJson`, `withOverrides`, `fallback`).
  - `maxCost` is enforced before each call: the prompt is priced conservatively and the call's output tokens are capped to what the remaining budget can pay for; subagents share the parent's budget; summarizing compaction runs only when affordable and is counted. `ModelCapabilities.maxOutputTokens` (set by the Anthropic client) bounds the cap.
  - `BudgetLedger`: calls reserve their worst-case cost up the run tree, concurrent subagents get fair shares, and a call that doesn't fit waits for in-flight calls before stopping. `RunTelemetry` carries the ledger, depth and background starter.
  - Tools that declare `HarnessTool.startsRuns` (like `SubagentTool`) get `ToolContext.telemetry` to pass to `Runner.run(telemetry:)`.
- **Handoffs.** `AgentSpec.handoffs` (`Handoff`, `HandoffFilters`) give the model `transfer_to_<agent>` tools that hand the rest of the run to another agent on the same transcript; `HandoffOccurred`, `RunResult.agentName`, `RunConfig.maxHandoffs`; `Handoff.requiresApproval` (asks by default when moving to a bypass-mode agent after private data was read); paused runs resume with the active agent.
- **Background subagents.** `SubagentTool(background: true)` returns a task id at once; results reach the parent as messages in an unforgeable wrapper and the parent waits for outstanding tasks before finishing (`BackgroundTaskStarted` / `BackgroundTaskFinished`, `RunConfig.maxBackgroundTasks`, `backgroundTaskTimeout`, `maxBackgroundResultChars`). `RunConfig.maxSubagentDepth` caps nesting.
- **Skills.** `Skill` / `SkillSet` (a `ToolProvider`) give the model a `load_skill` tool indexing every skill and a `read_skill_file` tool, so instructions and reference files load on demand; `Skill.fromMarkdown` parses `SKILL.md`, and `DirectorySkillSource` (`io_tools.dart`) loads skill folders with confined, capped reads. `HarnessTool.readsPrivateData` lets tools that read only host content (skills, handoffs) leave the private-data flag alone.
- **Tool search.** `DeferredTools` (or `HarnessTool.deferLoading`) keeps tools out of the prompt; the run offers `search_tools` (BM25 keyword search, or `select:` exact names, via `ToolSearchIndex` / `ToolSearchTool`) and loaded tools are offered from the next call. `RunConfig.maxLoadedTools`; loaded tools persist in `RunState`.
- **Sandboxes.** `Sandbox` (confined file operations plus running programs), `LocalSandbox` and `DockerSandbox` (a fresh container per command with the program as entrypoint, non-root user, no network by default, capabilities dropped, no-new-privileges, read-only root, memory/CPU/process/file limits, `--pull=never`, removed on timeout or cancel; `pullImage`, `reapOrphans`, `readOnlyGit`). `FileSystemTool`, `GitTool`, `TerminalTool` and `BuildTestTool` take a `sandbox` as an alternative to `workspaceRoot`.
- The runner logs a warning when two tools share a name (the first one wins).

### Changed

- `RunResult.cost` is now filled for known models without any configuration (`PricingTable.none` turns it off).
- A run with `maxCost` on a model without a price now stops with `StopReason.budget` (and a `StateError` in `RunResult.error`) instead of ignoring the limit.
- Tools with `startsRuns` no longer run in a parallel batch.
- `OtlpHttpExporter` requires https for remote collectors and never follows redirects.
- The `workspace` getter on the IO tools is deprecated in favour of `sandbox`.

### Fixed

- `HttpTransport`'s plaintext-HTTP credential warning recognises only literal private addresses as local (`10.example.com` no longer counts).
- Credential-file checks also catch Windows stream and trailing-dot names.

## 1.0.0 - 2026-10-25

First release as `agentic_harness`.

### Added

- **Loop:** a native tool-use loop (`Runner`). The model can call tools repeatedly until it is done.
  - Every tool use gets exactly one result.
  - Read-only calls run in parallel; destructive calls run in order.
  - Inputs are validated against JSON Schema, with simple values coerced to the declared type.
  - Repeated identical calls are detected.
  - Structured output with one repair attempt, and an empty-response retry.
  - Limits: wall-clock budget, token budget and turn budget.
  - Host-initiated tool calls (`Runner.run(initialToolCalls:)`) go through the same permission pipeline.
- **Model clients:**
  - `OpenAiChatClient`: OpenAI-compatible endpoints and Azure.
  - `AnthropicClient`: adaptive thinking, prompt caching, eager input streaming, refusal fallback.
  - `OllamaClient`: native `/api/chat`, with capabilities probed via `/api/show`.
  - `GeminiClient`: thought signatures stored and replayed (required by Gemini 3 for multi-step tool use), a validator-bypass signature for calls Gemini did not generate, provider call ids echoed in `functionCall`/`functionResponse`, `thinkingLevel` (Gemini 3+) or `thinkingBudget` (2.5), native structured output.
  - `PromptedToolCallingClient`: tool calling for models without native tools.
- **`HttpTransport`:** typed errors, retries that honour `retry-after`, abort on cancel, idle timeouts, no redirects.
- **Tools:**
  - `HarnessTool` and `FunctionTool`.
  - `ToolAnnotations` with per-call classification.
  - `ToolOutput` with separate model-facing and host-facing payloads.
  - `ToolProvider`.
  - Built-ins: `AskUserTool` (including multi-field forms), `TodoWriteTool`, `SubagentTool`.
- **Governance:** `PermissionPolicy` (rules, modes, fail-closed `canUseTool`) and `Hooks` (pre/post tool use).
- **`ContextManager`:** compaction calibrated against reported usage, keeping each tool use together with its result. `RunConfig.contextWindow` can lower a client's window but never raise it.
- **Events:** one sealed, serializable `RunEvent` stream.
- **`package:agentic_harness/io_tools.dart`:** hardened IO tools.
  - Filesystem: symlink-safe workspace, no writes into `.git`.
  - Git: subcommand allow-list, config and hook injection blocked.
  - Terminal and build/test: no shell, allow-lists, kill on timeout or cancel.
  - HTTP: SSRF guard, every redirect re-validated.
  - `loadImageBlock`.
- **`package:agentic_harness/testing.dart`:** `FakeModelClient`.
