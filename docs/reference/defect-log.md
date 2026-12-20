---
summary: "결함 대응 프로토콜로 축적된 구체 규칙 — 한 번 겪은 부류의 실수를 다시 겪지 않기 위한 원장."
read_when:
  - 결함·회귀·공백을 고치는 중 (프로토콜 4단계의 '부류 스윕'·'영구 캡처' 근거)
  - 동시성/await·옵셔널 판정·캐시 무효화·외부 로그 포맷을 건드릴 때
  - 크기 상한이 없는 사용자 파일을 읽는 코드(사용량 로그 파서)의 메모리를 손볼 때
  - 메뉴바·플로팅 펫 등 상시 표시 애니메이션의 성능을 손볼 때
  - 스프라이트·이미지를 고정 크기 프레임에 그릴 때(비율 왜곡 부류)
  - 세이브 이전/병합·외부 파일 입력 경로를 만들 때
  - `project.yml`(xcodegen)에 리소스·자산 카탈로그를 추가할 때, 앱 아이콘을 교체할 때
  - iCloud/CloudKit 동기화(iPhone 컴패니언 페이로드)를 건드릴 때, 앱을 Xcode Debug 빌드로 상시 운용할 때
---

# 결함 대응 축적 규칙

`CLAUDE.md` §결함 대응 프로토콜의 4단계(근본원인 → 부류 스윕 → 회귀 테스트 → 영구 캡처)를 거쳐
남은 규칙들이다. 각 항목은 실제로 확인한 결함·회귀·표시 공백에 묶여 있다.

## 스프라이트 전환

- **A transient GIF request failure must not become a permanent static state.** `SpriteView` used
  one `.task(id:)` request, showed its PNG fallback, then returned; neither a later cache fill nor
  network recovery changed the task ID. The menu had the same class of defect: nonempty bob
  frames satisfied its loaded-key gate after a failed GIF request. This is a confirmed recovery
  gap, not proof of the cause of the reported floating-pet freeze. Both surfaces now await the
  same cancellable recovery loader, apply a static fallback once, and retry at 2/4/8/16/30-second
  intervals. The 30-second ceiling limits request frequency during long outages, not the number
  of attempts; unsupported species remain static without retrying. The menu owns one load task
  so a late PNG cannot replace a successful GIF, cancels it on subject change/display sleep, and
  retries unfinished loads on wake. Sleep clears unfinished fallback frames rather than resetting
  only the key: graduation can select the nil-key egg while asleep, which would otherwise match
  the invalidated key and reuse the previous Pokémon's nonempty fallback. Successful GIFs stay cached.
  Existing preview tests sampled only the cached first frame
  and helper tests checked identities, so neither exercised a failed first request. Permanent
  guards: `SpriteAnimationRecoveryTests` drive the production recovery/URLSession/cache/decoder
  path with isolated fixtures, including fail-once recovery, another surface's later cache fill,
  bounded backoff, cancellation during sleep/shiny download, unsupported species, and warm form
  caches. These tests are headless; they do not establish ongoing on-screen SwiftUI rendering.

- **움직이는 상세 화면은 첫 렌더부터 캐시된 GIF 프레임을 사용한다.** 정적 PNG는 96px 투명
  캔버스이고 GIF는 본체에 맞춘 작은 캔버스라, PNG를 먼저 보여준 뒤 같은 슬롯에 GIF를 맞추면
  정지한 작은 포켓몬이 뒤늦게 커진다. 디코드 프레임을 캐시해 시드와 재생에서 공유하고 GIF 요청을
  정적 PNG 다운로드 뒤에 직렬화하지 않는다. 미캐시 정적 폴백만 콘텐츠 크롭하고 원본 PNG 상태는
  보존해 정적 보기로 전환할 때 복원한다. `SpriteAnimationPreviewTests`는 실제 SwiftUI 첫 렌더의
  GIF 픽셀·크기, 캐시 재사용, 프레임 지연, 정적 원본 보존을 검사한다.

## 판정·데이터

- **관측 공백 임계값은 창 길이에 맞춘다 — 한 창에 맞춘 상수를 모든 시리즈에 쓰지 않는다.**
  `LimitHistoryStore.windows(from:)` 가 5시간 세션용 `maxGap = 6h` 을 주간 시리즈에도 적용해, Mac 이
  밤마다 잠들 때마다 한 주가 흐린(truncated) 막대로 쪼개졌다 — 실측(2026-09-25) Claude 주간 샘플
  4주치가 막대 24개로, 89% 주 뒤에 같은 주의 흐린 막대 3개가 붙어 "1 of 14 reached 80%" 가 됐다.
  근본원인: 사용률은 창 안에서 **누적**(리셋 전까지 오르기만)이라 창 *안의* 공백은 아무것도 숨기지
  않는다 — 재개 첫 샘플이 공백 중 사용을 이미 포함한다. 공백이 숨기는 건 그 안에 떨어진 **리셋**뿐이고,
  그건 공백 ≥ 창 길이(확실)거나 공백 후 값이 5pp 이상 낮아졌을 때(명백)다. 이제 창 길이는 어댑터별
  `durations`(→ `windowDurations`)로 등록하고, 공백 뒤 재개한 창은 정확하므로 흐리게 하지 않는다.
  테스트가 못 거른 이유: 공백 테스트가 전부 5시간 형태 픽스처에 `maxGap` 하나만 넘겼고, 주간 시리즈에
  공백을 넣은 케이스가 없었다. 회귀 가드: `testRecordedWeeklySeriesAroundAReset`(실데이터),
  `testOvernightGapsInsideTheWeekStayOneExactWindow`, `testDropAcrossShortGapSplitsEvenWithoutHalving`
  — 옛 6h 규칙·하락 분기 제거를 각각 주입해 실패 확인. 남은 사각: 창보다 짧은 공백이 리셋을 걸치고
  새 창 사용이 옛 값을 넘으면 한 창으로 읽힌다(`resets_at` 은 rolling 주간에서 매 fetch 마다 움직여 키가 못 된다).

- **"앱이 꺼져 있었다"의 임계값은 기록 주기(heartbeat)가 아니라 관측 중 최대 행 간격이다.** 위 수정이
  하락 규칙을 `gap > heartbeat`(15분)에 걸었는데, 사용률이 멈춰 있으면 행은 heartbeat 가 지난 *다음
  폴링*에만 쓰이고 폴링 주기는 사용자 설정 최대 15분이라, 앱이 계속 켜져 있어도 행 간격이 ~30분이 된다.
  그래서 10·15분 주기 사용자가 **실시간으로 본 리셋**이 "Mac 꺼짐"으로 흐리게 표시됐다. 이제
  `LimitHistoryStore.maxObservedGap` = heartbeat + 가장 느린 `UsageStore.intervalPresets` + 여유 5분이며
  프리셋에서 파생된다. 테스트가 못 거른 이유: 위 수정은 `LimitHistoryTests` 만 돌렸고, 30분 간격 픽스처로
  이 결함을 그대로 밟던 `PhoneLimitStatusBuilderTests` 2건이 main 에서 실패한 채 머지됐다 — 포크의 CI 가
  한 번도 실행된 적이 없어(Actions 실행 0건) 게이트가 없었다. 회귀 가드:
  `testResetWatchedAtTheSlowestRefreshIsNotDimmed`(옛 임계값 주입 시 실패 확인),
  `testObservedGapCoversTheSlowestRefreshPreset`(더 느린 프리셋 추가 시 실패).

- **Provider opt-out must also cover independently added official limits.** The provider toggle
  and the OpenCode Go/Grok limit integrations passed separately, but their combined refresh
  pipeline still fetched both disabled providers and retained their previous limits and expired-login
  notices. The toggle tests covered only the previously existing limit providers, while the new
  limit tests exercised enabled providers only. Guard every provider-specific limit refresh with
  `isProviderEnabled` and clear its status and auth notice, matching Cursor and Antigravity.
  The class sweep covered Claude (primary/additional), Codex, Cursor, Antigravity, OpenCode Go and
  Grok. Four regression cases cover disabled-at-start with zero fetches and disabling after a
  loaded status followed by HTTP 401. All four fail without the new guards (10 assertions), so the
  tests detect both unwanted external fetches and state left behind by a disabled provider.

- **Legacy save imports must initialize completion history before tracking new catches.**
  Generation-dex completion seeding originally ran only after `load()` in the initializer.
  `applySave` replaced that seeded state with an older save whose missing tracking fields
  decoded to `dexCompletionsSeeded = false`; every later completion check then returned early.
  Restarting silently seeded completions earned in that session, so their notifications were
  lost permanently. Seed immediately after importing and migrating profiles, before saving:
  existing badges become history without notifications and later catches can announce new
  badges. The class sweep covered all state replacements: startup loads already seed, while
  snapshot restoration delegates to `applySave` and needs the same repair. Earlier tests only
  loaded legacy files at startup and missed the import boundary. Permanent guards
  `testLegacyImportSeedsExistingCompletionsBeforeANewHatch` and
  `testLegacyImportWithoutEarnedBadgesStillEnablesFutureCompletions` decode actual old-format
  save envelopes, import them, verify persisted seeding (including no earned badges), then
  hatch the final Johto species and require the new notification key in the same session.
  Both tests failed before the fix with seven assertions and pass after adding import seeding.

- **Cursor usage and limits must share the refreshed login, with cookie and Bearer forms kept
  distinct.** Usage reread the expired SQLite access token on every poll while limits refreshed
  only its private local variable. This left limits working beside frozen/cached usage. A browser
  `CURSOR_SESSION_TOKEN` cookie also became an invalid `Bearer user::jwt` in the limits request.
  The old HTTP test copied the request into `TestCursorLimitsProvider`, bypassing the production
  credential selection and refresh branches. `CursorAuthentication` now pairs access/refresh from
  one selected database root, shares refreshed credentials in memory, and normalizes raw or
  percent-encoded browser cookies for Bearer requests. Explicit overrides never refresh a local
  account. Root/access/refresh/override/logout changes discard refreshed state; a rotated refresh
  token survives transient grants in memory without rewriting Cursor's database. Both fetchers
  retry only 401/403 once, retaining existing non-auth failure/cache semantics. The class sweep
  covered both Cursor callers, Stable/Nightly/custom roots, grant ownership and the live-network
  gate. Two production-path synthetic reproducers failed before the fix (usage remained on the
  old token after a successful limits refresh; limits sent the entire cookie as Bearer).
  The initial 13 production regression tests passed; the final 15 `CursorAuthenticationTests`
  cover recovery in both call orders, cookie encodings, account/root
  invalidation, local-root pairing, override isolation, grant failure/retry/rotation, bounded
  retries and the live grant gate. `CursorLimitsTests` now calls the real provider.

- **A model-price test needs an independent bucket-level oracle.** Sonnet 5.5 copied Sonnet 5's
  cache-read rate ($0.20/MTok) although its official rate is $0.10; source-unpriced Claude logs
  therefore doubled that bucket's estimate. The standard-row test repeated the wrong literal,
  and model coverage only required a positive estimate. Check each newly introduced model row
  and long-context rule against primary pricing, then exercise real-format JSONL through
  `LocalUsageCache` and aggregation. `testSonnet55ClaudeLogPricesColdWarmAndPersistedTokenCaches`
  independently prices input/output/cache-write/cache-read = 100/10/40/1000 as 1,150 tokens and
  $0.0005; old code returns $0.0006000000000000001 and fails all five cold aggregation assertions.
  Fixed cold, warm and persisted-cache paths pass; `ModelPricingTests` has 12 tests and
  `UsageCostTests` 13 (one skipped), zero failures. The class sweep confirmed Claude disk blobs
  persist raw token/model entries, not estimated money: do not bump the parser version or discard
  caches for this price-only change. Keep explicit source cost, including zero, authoritative.

- **Snapshot summaries must carry the current individual's species-resolved form.** Saved Sky
  Shaymin restored correctly but Settings listed its thumbnail as Land: `SaveSnapshot` retained
  species/shiny metadata without a form, and the row omitted `SpriteView.form`. Correct payload
  and restore checks did not cover this derived-summary-to-view boundary. Derive `currentForm`
  for the active current species in create, envelope listing and raw legacy listing, then forward
  it to the sprite; do not copy a future evolution's carried form. The list model is non-Codable,
  so no schema bump, payload rewrite or restore change is needed. Sweep all three constructors
  and preserve `displaysShiny` for disguised Ditto. Guards:
  `testSnapshotKeepsNonDefaultFormInSummaryAndRestoredState` and
  `testSnapshotSummariesResolveCurrentAppearanceAcrossLegacyAndEnvelopeFiles`, including missing/
  invalid forms, legacy Unown, precursor/single-appearance species and eggs. Restoring old summary
  behavior fails both tests with 16 assertions; the fixed `SaveSnapshotTests` passes all 11 tests.
  Non-A Unown already had this display gap; generic forms widened it, without corrupting saves.

- **Temporary refresh failure must retain the credential needed for the next automatic retry.**
  An expired Keychain-only Antigravity credential fell back to its expired access token after a
  grant timeout/429/5xx. Quota401 invalidation then deleted the only cached refresh token, and
  automatic polls could not reopen Keychain. This recovery gap already existed in v2.5.5; it is
  not a newly broken working path. Tests covered successful grants and permanent invalid_grant,
  not transient failure followed by another automatic poll. Cache the acquired credential before
  awaiting the grant; throw temporary errors before sending expired access, classify 429/5xx,
  and preserve valid-token fallback and permanent-error behavior. Sweep provider-specific grant
  ownership rather than copying this policy to Claude/Cursor. Four new recovery tests (timeout,
  503, 429 and initial manual timeout) all fail against old behavior; all 21 fixed
  `CredentialSwitchCacheTests` pass, including valid-token manual fallback, with no automatic
  Keychain reread. These use production token/cache transport with synthetic credentials; the
  quota401-to-invalidate transition is modeled, not a live provider or Keychain verification.

- **Appearance-only forms need an explicit default-data note at both metadata presentations.**
  Home and Pokédex showed an alternate-form name/sprite beside default-form metadata without
  explaining the difference. Existing appearance/collection checks did not test that disclosure;
  the intended species-based API/cache/profile contract itself was not a failed form lookup.
  Keep that contract: do not expand this fix into per-form API data or profile regeneration.
  Show `L.defaultFormDataNote` only for loaded details and a non-default displayed form, using
  Home's current species and the Pokédex's displayed selection/representative, not its aggregate
  input. Sweep both call sites, normalized nil/invalid/foreign forms, eggs, unavailable details
  and all eight localization columns. The two production-view native tests
  `testHomeExplainsLoadedAlternateMetadataOnly` and
  `testDexExplainsTheDisplayedFormRatherThanTheOriginalSelection` pass and cover initial Home
  and Pokédex presentations. Keep mounted picker transitions and localized layout checks
  separate from these initial-render guards.

- **An idle day must not erase historical usage.** The store admitted enrichment-only snapshots
  only for a positive active block, so providers with no usage today lost their week/month totals
  and chart. Earlier tests deliberately rejected even positive historical totals to hide unused
  provider tabs; that conflated "unused today" with "no recorded usage". Keep snapshots when a
  block, period, or daily series has positive tokens, while excluding non-nil all-zero summaries.
  `UsageStoreTests` covers each history source independently, nil today/nil block, repeated
  refresh, enrichment failure, successful empty replacement, and ledger recording. The source
  sweep found this carrier gate was the shared loss point; today-based burn/limit eligibility
  remains intentionally scoped to current activity. Preserve carriers during phase 1 to avoid
  hiding the chart between refresh phases. Removing the history predicates makes the historical
  carrier regression fail; restoring them passes all three history regression tests.
- **Calendar totals are not a "recently used" signal.** Week and month totals reset at their
  boundaries, so a provider used Friday had week = month = 0 on Monday (or after the 1st) and lost
  its tab — and with it the official limits, which the popover can only reach through a snapshot,
  although the limits had been fetched successfully (#336). Why it was missed: every carrier test
  used positive week/month fixtures, so none crossed a boundary. Snapshots now also stay when the
  newest positive-token entry (`lastUsage`, from the shared `ProviderEnrichment.local`) is within
  `LocalUsageReader.recentUseWindow` (7 days, the weekly quota window); zero-token synthetic
  records do not count (#56 boundary). `enrichmentScanStart` covers that window, and snapshots
  keep provider registration order because carriers arrive in task-completion order. Guards:
  `testCarrierForProviderUsedWithinRecentWindowAcrossCalendarBoundaries`,
  `testNoCarrierForProviderIdleBeyondRecentWindow`, `testSnapshotOrderFollowsProviderRegistrationOrder`,
  `testEnrichmentLastUsageIgnoresZeroTokenEntries`, extended `testEnrichmentScanStartCoversAllWindows`.

- **Species ownership is not an individual's appearance.** A species-level shiny flag means
  at least one shiny was collected; using it for the selected individual's badge mislabeled
  normal catches, and earlier evolution pages offered no way to choose their normal appearance.
  Track normal and shiny ownership separately, let detail pages select an owned appearance,
  and keep the selected profile, sprite, and badge consistent. Catch-log rows must always use
  their own persisted color. Existing tests checked aggregate ownership and reload predicates,
  while the catch-log rendering fixture contained only normal individuals; they did not exercise
  mixed-color records together. Cover both acquisition orders and native rendering with distinct
  synthetic sprite colors, without modifying user saves or bundling third-party artwork.
  Native appearance tests must wait for the expected rendered sprite with a bounded deadline,
  then assert both expected pixels and absence of the previous color. A fixed 100ms sleep passed
  locally but sampled the previous sprite in macOS 15 CI: the header had updated while the
  sprite's independent SwiftUI `.task(id:)` had not finished rendering. Keep transition-index
  diagnostics and prove a permanently stale sprite still fails after the readiness deadline.
  Similarly, Pokédex grid cells previously gated shiny sprite rendering on `isSelected` (from
  an older design where tapping toggled selection in place); once tapping opened the detail
  sheet, cells were never selected in place and shiny species always rendered with normal sprites.
  `DexSpeciesCell` must render shiny sprites directly for collected shiny species, verified
  by `DexColorRenderingTests.testPokedexGridRendersShinySpeciesColor`.

- **Bundled CLI discovery must cover the shipped app layout.** ChatGPT moved Codex from
  `Contents/Resources/codex` into `Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex`.
  After an update removed the cached executable, GUI discovery returned nil and hid the limits.
  Fake-response tests bypassed the production candidate list. `CodexRateLimitsProviderTests`
  now checks both bundle layouts in the default candidates and preserves dedicated-install
  precedence; removing the new candidate must fail the regression. The source sweep found
  this provider is the only owner of ChatGPT CLI bundle paths.

- **Localized metadata names must not replace persistent API identifiers.** The dex rendered
  ability, move, and type slugs directly, while existing tests covered species names and profile
  metadata rather than these visible labels. All five detail-view name sites now use a shared
  selected-language → English resolver, with a formatted identifier only after a completed response or failed request.
  Pending metadata must show a neutral placeholder, not an English identifier that flashes before
  translation. Keep a synchronous presentation snapshot for the first frame on detail reentry;
  the API client remains responsible for freshness. Test pending, loaded, partial, and failed
  states separately—the old test incorrectly asserted English during loading.
  Preserve every API language in the cache, normalize legacy language-code casing, and derive
  supported API codes from `AppLanguage` so future languages need no second allowlist.
  Fetch names from mounted detail rows rather than profile preparation. `PokemonNameLocalizationTests`
  covers locale selection, missing translations, future languages, native text rendering, request
  reuse, disk restoration, and offline retry without changing profile identifiers.
  Existing saves need a name-cache version as well: nonempty dictionaries from the old allowlist
  are not complete multilingual responses. `DexNameMigrationTests` covers legacy JSON, duplicate
  catches, offline/partial recovery, progress preservation, and an unavailable language that must
  not trigger repeated fetches. Restoring the old nil-only backfill filter makes the regression fail.
  Catch-log rows must resolve legacy entries even when old names exist, and prefer persisted
  multilingual names over previously rendered strings after a language change.

- **Translate at display time, including errors and accessibility labels.** Storing translated
  error strings left session-key and quota-refresh failures in the previous language. Store the
  failure and resolve it through the shared language selector. `LocalizationErrorsTests` switches
  languages while a real store error remains visible and checks diagnostic preservation.
  English UI literals bypassed the Hangul-only source guard; `LanguageSurfaceRegressionTests`
  now covers usage labels, hidden control labels, selected-language backup dates, and Gen-V
  `light-ball-egg`/`form-change` methods alongside native rendering in all supported languages.

- **Balance numbers in copy come from the runtime value, never a literal.** The shiny hatch
  notification said "(1/64)" in every language after the Shiny Charm made the real odds 1/48, and
  the first-run egg hint kept "~5M tokens" after the growth slider could move the hatch point
  (fixed separately).
  The copy was written before the modifiers existed, and `LocalizationInterpolationTests` only
  checks that placeholders survive, so a number with no placeholder was never compared with the
  value the game uses. Pass the value the logic uses (`CompanionStore.shinyDenominator`, the
  difficulty-scaled threshold) into the string. When a message describes an earlier roll whose
  inputs are not saved, such as a Ditto reveal after hatch, leave the number out rather than guess.
  When adding a modifier (charm, difficulty, boost), grep `Localization.swift` for the constants
  it changes. `ShinyCharmTests` checks the notification odds with and without the charm.

- **Cost availability is not a numeric zero.** Codex providers overwrote priced totals with zero
  while leaving cost UI enabled; earlier tests asserted that subscription policy instead of
  comparing the public provider result with priced log entries. Preserve explicit source zero,
  unknown model/token breakdown, and source/estimate provenance separately through daily, period,
  block, and merged chart totals. An unknown portion must mark a total partial, never complete.
  `UsageCostTests` exercises Codex JSONL through cold/warm cache and the provider, source-zero vs
  missing, mixed totals, menu/chart projections, legacy decoding, and native localized rendering.
  The Codex regression must fail if its provider again overwrites the returned cost with zero.
  Session/turn aggregates (Hermes/Aside), Cursor bubbles without cache buckets, and Kiro text
  estimates cannot be passed to request-size-dependent pricing as if they were single requests.
  Parser semantic changes require the corresponding disk-cache version bump.

- **Incremental transcript parsing must retain cumulative ledgers, not add their totals.** Claude's
  latest `cost-state` reprices the entire session, including entries cached before the appended tail.
  Keep raw entries and the latest ledger together in the blob, then attribute costs after merging.
  Retain that ledger when the next tail has none; discard it on a full reparse. Assistant-only append
  tests miss this semantic conflict with source-cost attribution. `ClaudeReportedCostTests` covers
  changed totals, unchanged cache hits, disk reload without a new ledger, truncation, and partial ledgers.

- **프로필 레벨은 난이도와 반복 부화 보정을 반영한 단계 진행에서 계산한다.** #244/#254의 임계값을
  낮춰도 #264가 원시 토큰을 기본 졸업 비용으로 나누면 졸업한 개체가 레벨 5 또는 52에 남는다.
  완료 단계의 기본 비용과 현재 단계의 실제 임계 대비 진행률을 합산해 표준 성장량을 영속한다.
  난이도 증가·가져오기는 이미 얻은 성장량과 레벨을 낮추지 않으며, 졸업 기록을 만들기 전에 100을
  확정한다. 메타몽 공개는 희귀도 간 성장 단위를 환산하고 개체 정보만 재설정한다.
  `ProfileGrowthIntegrationTests`는 난이도 양 끝·반복 부화·설정 변경·재시작·가져오기·사탕·오프라인을 검증한다.

- **옵셔널 tautology.** 옵셔널 필드라도 *생산자가 항상 채우면* `x != nil` 은 항상 참이다. "값이 있나"는
  의미값으로 검사한다(예: `totalTokens > 0`, 또는 진짜 nil 가능한 필드 `activeBlock`). — weekTotal 회귀(#56).
- **사용량 엔트리의 존재는 실제 사용의 증거가 아니다.** Claude 는 로컬 세션 시작 과정에서 토큰 필드가
  전부 0인 `<synthetic>` assistant 엔트리를 기록할 수 있다. `activeBlock` 이 최근 엔트리 존재만 검사하고,
  store 가 non-nil 블록만 검사하면 오늘 사용량 0인 Claude Code 탭이 생긴다. 블록 집계와 캐리어 스냅샷
  경계 모두 `totalTokens > 0`을 요구한다. 회귀는 비어 있는 배열이 아니라 **non-empty zero-token 입력**으로
  `LocalUsageReaderTests.testActiveBlockIgnoresZeroTokenSyntheticEntries`와
  `UsageStoreTests.testNoCarrierForZeroTokenActiveBlock`에서 고정한다.
- **JSON `null` 은 "값 있음"이 아니다.** `obj["x"] != nil` 은 `NSNull` 에도 참이라 `intValue` 가 0 을 돌려주고,
  그 0 으로 캐시분을 빼면 토큰이 통째로 사라진다. 숫자 필드는 `NSNull`·문자열·부재를 모두 nil 로 만드는
  추출기(`intOrNil`/`doubleOrNil`)로 읽고, 대체 스펠링 폴백은 그 nil 로 판단한다.
  **숫자만의 문제가 아니다** — 존재 판정에도 같은 함정이 있다. `json["claudeAiOauth"] == nil` 로 계정 OAuth
  유무를 보면 `"claudeAiOauth": null`(로그아웃 상태)이 "있음"으로 판정돼 재로그인 안내 대신 엉뚱한 메시지가
  나간다. 기대 타입으로 캐스팅되는지로 판단한다(`(json["x"] as? [String: Any]) == nil`). 회귀 가드는
  부재·`null`·정상 셋을 모두 넣어야 한다 — 부재와 정상만 넣으면 통과하면서 `null` 을 못 잡는다.
- **관대 디코딩(`lenient`/`Lossy`)을 유지하려면 신뢰경계의 값 범위 검증이 짝으로 와야 한다.** 관대 디코딩은
  "한 필드가 깨져도 도감을 안 날린다"를 얻는 대신 "말이 안 되는 값도 통과시킨다"를 떠안는다. 자기 앱이 쓴
  파일만 읽을 땐 무해하지만, **외부 파일을 읽는 경로가 생기는 순간 그 트레이드오프가 라이브가 된다** —
  `Int.max` 같은 값이 그대로 저장되면 이후 산술이 Swift 오버플로 트랩으로 프로세스를 죽이고, 재기동해도
  같은 파일을 읽어 다시 죽는다(`load()` 의 `.corrupt` 복구는 디코드가 *성공*하므로 발동 안 함 → 파일을
  손으로 지우기 전까지 앱 사용 불가). 방어는 다운스트림 산술 지점마다가 아니라 **값이 들어오는 경계 한
  곳**에서(`SaveTransfer.sanitized`). 자르는 대상은 산술에 쓰이는 수치뿐 — 도감·인벤토리 *항목*은 잘라내면
  데이터 손실이다. (딥리뷰 2026-08-03: SIGTRAP 재현.)
- **부화 시 확정되는 개체별 성장 보정은 활성 개체에 영속하고 임계값 소비 경로를 하나로 모은다.** 반복 base의
  가중치는 `chooseBase` 에서만 낮췄고 성장 비용은 희귀도·형태·단계만 읽어서, 이미 졸업한 선형 라인을 다시
  부화해도 새 라인과 같은 총비용을 냈다(#253). 기존 테스트도 전역 밸런스 합계와 첫 부화만 검증해
  `졸업 → 같은 base 재부화` 트리거를 밟지 않았다. 할인 자격은 planned final이 아니라
  `collectedFinals` 의 **base predicate**로 hatch 순간 결정한다 — final 기준이면 아직 공개하지 않은 분기 선택이
  남은 토큰으로 샌다. 결과는 `MonState.hasGrowthBoost` 에 저장하고 Home 표시·일반 성장·메타몽 리빌이 모두
  `stageThreshold(for:)` 에서 `MonState.phaseThreshold` 에 난이도를 곱한 값을 읽는다.
  #244/#254 통합 시 한쪽 임계값만 선택하면 다른 배율이 사라진다. 기존 테스트는 두 기능을 따로 검증했다.
  `testRepeatBoostComposesWithDifficultyAndLiveChanges` 는 실제 졸업·재부화 후 두 배율을 합성하고,
  표시 임계 직전/도달·설정 즉시 변경·최종 졸업까지 검증한다.
  가드: `testRepeatGrowthIsDecidedFromTheCollectedBaseNotThePlannedFinal`·
  `testRepeatGrowthPersistsAcrossRestartWhileLegacyActiveDefaultsToStandardGrowth`·
  `testRoundTripPreservesActiveRepeatGrowthBoost`·`testBoostedDisguiseRevealsAtTheHalvedThresholdAndANewDittoDropsTheBoost`.
  메타몽 리빌은 hatch 뒤에 개체의 base 가 바뀌는 유일한 지점이라 base predicate 를 **리빌 때 메타몽 base 로
  다시 판정**한다. 위장체의 할인은 위장 라인 기준(정체를 숨긴다)이고, 리빌이 그 값을 그대로 넘겨서 이미
  졸업한 메타몽을 다시 얻어도 x2 가 없고 새 메타몽이 위장 라인의 x2 를 가져갔다. 리빌 테스트가 모두
  `collectedFinals: []` 로 시드해 `메타몽 졸업 → 위장 메타몽 재부화` 트리거를 밟지 않았다.
  가드: `testRevealingAnAlreadyGraduatedDittoGrantsTheRepeatBoost`.
- **같은 규칙이 세이브 파일이 아니라 *외부에서 오는 모든 수치*에 적용된다 — 파싱 경계도 포함.** 위 규칙을
  "세이브 파일"로 좁게 읽은 탓에 사용량 로그 파서(`LocalUsageReader`)의 `intValue` 가 무방비로 남았고,
  같은 SIGTRAP 이 Codex·Claude·Gemini 세 경로에서 재현됐다(딥리뷰 2026-08-04). 사용량 로그도 앱이 쓴 게
  아니라 **CLI 가 쓴 외부 파일**이다 — 손편집·전송 손상·업스트림 버그가 그대로 들어온다.
  방어 지점은 추출기 하나(`LocalUsageReader.intValue`/`intOrNil`)이고, **상한을 `Int.max` 로 잡으면 안 된다**:
  클램프 자체는 통과해도 `output + thoughts` 처럼 파싱 직후 더하는 곳에서 다시 트랩난다. 합산 여유가 있는
  상한(`maxParsedTokenValue`)을 쓴다. 회귀 가드는 프로바이더별로 **테스트를 쪼개라** — 트랩은 프로세스를
  끝내므로 한 테스트에 몰면 뒤 케이스가 아예 실행되지 않는다.
  **추출기가 `LocalUsageReader` 밖에 있으면 같은 함정이 그대로 남는다.** OpenCode·Cursor의
  `LocalAdditionalUsageProvider.intValue` 와 Hermes의 `columnInt` 는 `Int.max` 로 포화시킨 뒤
  `input + output` 에서 다시 SIGTRAP 했다(`testCursorHugeTokenCountsDoNotTrapOnTheAdd`·
  `testHermesHugeSessionTokensDoNotTrapOnTheReasoningAdd`). 대시보드 JSON 을 읽는
  `CursorUsageAPI.intValue` 도 같은 포화 후 `makeEntry` 합에서 트랩한다
  (`testParseCursorUsageEventClampsHugeTokenCounts`). Kiro 타임스탬프의 `Int64(Double)` 도
  `Int64.max` 를 넘는 유한값에서 트랩한다. 상한은 더하는 추출기마다 같이 건다.

- **기간 비교의 "데이터가 있는가"는 그 구간의 *가장 오래된* 날로 판정한다.** 사용량 요약이 지난주
  대비를 낼지 말지를 지난 구간의 **첫 날(=가장 최근 날)** 로 판정했더니, 원장이 구간 중간부터 시작해도
  비교가 성립했다 — 빠진 날들은 0 으로 합산돼 실측 delta 가 +200% 로 부풀었다(가드의 목적이던 "신규
  설치가 없던 주 대비 급등을 주장하는" 바로 그 증상). 누락분을 0 으로 세는 합계 위에 커버리지 게이트를
  올릴 땐, 게이트 기준점이 **합계의 모든 날을 덮는지** 확인한다(`testAHalfCoveredPreviousPeriodIsNotAComparison`).
  같은 맥락에서 손편집 가능한 `UserDefaults` 를 원장으로 쓰면 키 검증도 **길이가 아니라 파싱**으로
  한다 — `"0000-00-00"` 처럼 날짜가 아니면서 모든 실제 날짜보다 작게 정렬되는 키는 커버리지를 위조한다.
  그리고 "0 인가, 모르는가"는 행의 유무로 추론하지 말고 **커버리지 시작일을 따로 저장**한다
  (`UsageLedger.coveredSince`) — 행은 사용량이 있는 날에만 생기므로, 첫 행 날짜로 커버리지를 추정하면
  조용했던 기간과 기록 이전 기간이 구별되지 않는다. 오래된 행을 잘라낼 땐 커버리지도 함께 올린다
  (`testPruningForgetsTheCoverageItDrops`).
- **본가 공식의 종 예외 — 껍질몬(#292) HP 는 항상 1.** `PokemonStatCalculator` 는 HP 를 일반 공식
  `((2·base + iv)·level)/100 + level + 10` 으로만 계산해 껍질몬이 Lv50 에 67 HP 로 표시됐다. 토쿠닌
  (#290) 분기에서 선택될 수 있고 Gen V 상한 안이라 실제로 부화 경로에 있다.
  **왜 못 걸렀나:** 스탯 테스트는 일반 종(야돈) 하나로 공식만 확인했다. 공식의 종 예외는 그 종을 넣어야만 보인다.
  **수정:** 종 id 로 HP 1 고정(`shedinjaSpeciesID`). base HP 1 이라는 이유로 판정하지 않는다 — 공식 데이터에
  base HP 1 인 종은 껍질몬뿐이지만 규칙은 "종" 에 걸린 것이다.
  **회귀 가드:** `PokemonProfileLogicTests.testShedinjaAlwaysHasOneHP` — Lv1/50/100 모두 1, 다른 스탯은 일반 공식,
  base HP 1 인 다른 종은 일반 공식. 수정 전 3건 실패 확인.

## 외부 로그·사용량 소스

- **토큰 파일 파서는 외부 도구의 실제 직렬화 구조체(중첩 객체)를 반영해야 한다.** `jetski-standalone-oauth-token`
  파일에서 `json["token"]`은 단순 문자열이 아니라 `{"access_token": "...", "refresh_token": "...", "expiry": "..."}`
  형태의 중첩 객체다. 기존 `readTokenFile`이 `json["token"] as? String`만 처리하여 유효한 토큰 파일이 있어도
  항상 파싱에 실패했다. 백그라운드 자동 폴은 키체인 상호작용을 차단(`allowKeychainPrompt: false`)하므로
  파일 파싱이 실패하면 갱신이 중단되었고, 수동 갱신 시에는 키체인 암호 프롬프트가 발생했다(macOS 키체인은
  Antigravity CLI가 새 토큰을 쓸 때 `security add-generic-password -U`로 ACL을 초기화해 "항상 허용"이 지워짐).
  해결: `readTokenFile`에서 `parseCredential`을 재활용하여 중첩 객체(`access_token`),
  문자열 토큰(`token`), 최상위 `access_token`을 모두 수용하고 `refresh_token`을 통한 자동 갱신을 지원한다.
  Google의 네이티브 앱 OAuth 가이드에서는 `client_secret`이 선택 사항으로 기술되어 있으나, Antigravity
  클라이언트는 갱신 시 `client_secret`을 요구하는 클라이언트 고유 제약(`client-specific requirement`)이 있어
  함께 전송한다(이 포크는 secret 을 저장소에 두지 않고 설치된 바이너리에서 런타임에 읽는다 — 아래 §vendor client_secret). 또한 만료 직전(near-expiry) 계정 전환 시 이전 계정 캐시로 잘못 폴백하지 않도록 동일 출처
  검증(`isSameSourceCredential`)을 통해 같은 계정의 갱신 캐시만 디스크의 만료 토큰보다 우선 유지한다.
  가드: `testAntigravityAutoPollReadsNestedTokenObject`·`testAntigravityAutoPollPicksUpNestedTokenSwitch`·`testNearExpiryAccountSwitchDoesNotFallBackToPreviousCachedAccount`·`testExpiredFileRefreshesAndSubsequentPollRetainsRefreshedToken`.

- **토큰 파일 검색 경로는 지원하는 외부 에디션의 실제 저장 위치를 전수 포함해야 한다.** `LocalAntigravityUsageReader`는
  `antigravity`, `antigravity-cli`, `antigravity-ide` 세 경로를 모두 지원하지만, `AntigravityTokenCache.defaultTokenFileURLs`는
  `jetski-standalone-oauth-token`과 `antigravity/` 하위 경로만 탐색하여 공식 CLI(`agy`)가 기본 저장하는
  `~/.gemini/antigravity-cli/antigravity-oauth-token`을 누락했다. 유효한 토큰 파일이 디스크에 있어도 탐색되지 않아
  백그라운드 자동 폴이 `keychainInteractionNotAllowed`로 매 분 실패했고, 한도가 stale 상태가 되어 사용자가
  "Actualiser(갱신)"를 누를 때마다 macOS 키체인 암호 프롬프트가 강제되었다. 또한 `disableKeychainAccess` 토글 시
  토큰 파일 존재 여부와 무관하게 한도 조회를 중단하던 문제가 있었다.
  해결: `defaultTokenFileURLs`에 `antigravity-cli`, `antigravity-ide`, `antigravity-oauth-token`,
  `ANTIGRAVITY_TOKEN_FILE` 환경변수 및 앱 상태 경로를 전수 등록하고, `hasTokenFile`을 제공하여 키체인이
  비활성화된 상태에서도 토큰 파일 기반 무프롬프트 자동 갱신을 보장한다.
  가드: `testDefaultTokenFileURLsIncludeCLIAndIDEPaths`·`testHasTokenFileReflectsDiskPresence`·`testRegisteredNamesCoverEveryProviderOverride`.

- **append-only SQLite watermark 루프를 프로바이더마다 복사하지 마라.** Cursor 와 Copilot 이
  같은 `didReset` / `highWater == 0` 규칙을 두 벌로 들고 있으면 한쪽만 고친 수정이 다른 쪽에 남는다
  (#157). 루프는 `scanIncrementalStores` 한 곳, 포맷만 콜백. 회귀는 공유 헬퍼 테스트 **그리고**
  Copilot-only / Cursor-only 각 경로(A\|\|B 의 B 단독)를 모두 밟아야 한다.
- **리뷰 라운드가 끝나지 않는 건 리뷰어 탓이 아니라 형제 인프라를 우회한 탓이다.** Aside 프로바이더는
  `LocalAdditionalUsageCache` 를 안 타고 리더를 직접 완결해서 독립 리뷰가 3라운드 이어졌다(2026-09-10):
  1라운드 파서·루트 스냅샷, 2라운드 0토큰 턴·실패를 `[]` 로 접기, 3라운드 세션 삭제 감소·영구 실패
  throw. 뒤의 두 라운드 지적은 앞 라운드 *수정*이 만든 것이고(아래 항목), 캐시를 탔으면 부류 자체가
  없었다. 규칙: 새 소스는 캐시 위에서 시작(`provider-extension.md`), 리뷰가 두 번째 라운드에서도
  medium 을 내면 개별 fix 를 멈추고 "형제와 다른 경로가 어디냐"를 먼저 묻는다.
- **실패 처리를 고칠 때는 소비자(`UsageStore.refresh`)의 세 가지 결과 처리를 먼저 읽는다.** throw →
  `failedIDs`/`lastErrorDescription` + `lastUpdated` 정지(앱 전체), nil → 스냅샷 제거("안 썼음"),
  enrichment OK=false → 이전 값 유지. Aside 에서 스킵을 `[]` 로 접어 BUSY 한 번에 탭이 사라지고
  주/월이 0 으로 덮였고(2라운드), "전부 실패면 throw" 로 고치자 `no such table` 같은 영구 조건이
  매 리프레시 throw 해서 다른 프로바이더 숫자는 갱신되는데 "Updated 5 hours ago" 가 굳었다(3라운드).
  최종 결정: 캐시 위의 로컬 소스 리더는 **throw 하지 않는다** — 못 여는/못 읽는 DB 는 스킵하고,
  전부 실패면 `[]` 를 돌려 `dedupKeepMax(existing + loaded)` 가 이전 값을 유지한다(캐시가 무효화될
  때까지 — Settings 저장·월 경계·재시작). 회귀 테스트는 **소스 텍스트가 아니라 캐시를 실제로
  통과**시킨다: `LocalAdditionalUsageCache(asideRootsOverride:clock:)` + `LocalAsideProvider(cache:)` 로
  30초 엔트리를 clock 으로 넘겨 두 번째 스캔이 정말 `existing` 과 병합하는지 본다(`AsideUsageTests`).
  소스 텍스트 검사로 병합을 "고정"했던 첫 버전은 리뷰에서 걸렸고, 행동 테스트로 바꾸자마자
  세션 삭제를 "DB 재생성"으로 오판하는 `MAX(id)` 리셋 감지 버그를 첫 실행에서 잡았다(2026-09-10).
- **이전 코드의 opt-in 플래그를 옮길 때 형제가 왜 안 켰는지 먼저 본다.** Aside 를 캐시로 옮기며
  원본의 `includeModels: true` 를 그대로 가져갔는데, `sessions.model` 은 세션의 *현재* 모델이라
  캐시가 다시 채워질 때마다(무효화·월 경계·재시작) 이전 턴 전부가 새 모델로 재분류된다. 이 옵션은
  per-turn 모델이 기록되는 Pi 만 켠다. 회귀: provider 경유 `fetchDaily()?.models == nil`.
- **파싱 뒤에 걸린 필터는 출력을 줄이지 일을 줄이지 않는다.** `modifiedSince` 가 호출부에선
  스캔 창처럼 보이지만, 행 watermark 가 있는 리더에서만 창이다. 통문서 저장(Kiro 가 대화 JSON 을
  제자리 재기록)은 창을 파싱 *뒤에* 적용해서 읽기·`jsonObject` 비용이 그대로다(실측 30×80턴:
  리턴 0건도 37ms). watermark 를 못 쓰면 싼 게이트는 파일 자신의 signature 다 — 이미 있는
  `LocalAntigravityUsageReader.signature` 를 재사용한다(`.db`/`.sqlite3` + `-wal`, `-shm` 제외).
  첫 스캔은 기록된 signature 가 없어 건너뛰지 않고, 실패한 open 은 슬롯을 차지하지 않는다.
  `.kiro` 캐시는 `existing + loaded` 를 병합하므로 빈 스캔은 캐시를 지우지 않는다.
  signature 는 process-lifetime 맵이 아니라 `Cached` 의 `kiroSignatures` 로 entries 옆에 둔다 —
  month-key 가 바뀌면 `previous` 가 nil 이라 skip 도 같이 죽는다. skip 이 `existing` 없이
  남으면 `[] + []` 로 주/블록 합계가 0 이 된다(#179). (#178)
- **외부 로그 포맷은 *상위 소스의 writer* 로 검증한다 — 내 픽스처는 증거가 아니다.** 새 프로바이더 파서를
  쓸 때 "이렇게 생겼을 것"으로 픽스처를 만들면 파서와 픽스처가 같은 오해를 공유해 테스트가 전부 통과하면서
  실사용은 0 을 표시한다(#133: 봉투 래퍼 키를 `update` 로 봤으나 실제는 `params`, `timestamp` 는 ISO 문자열이
  아니라 Unix `u64` 초 — 실제 라인은 한 건도 안 잡혔다). 순서: ① 업스트림에서 *쓰는* 코드(직렬화 구조체·serde
  계약 테스트)를 열어 키·타입·의미를 확정 ② 그 계약으로 픽스처 작성 ③ 가능하면 실파일 1건 캡처. 특히
   **같은 스펠링이 표면마다 의미가 다를 수 있다**(Grok `inputTokens`=캐시 포함 durable wire vs `input_tokens`=캐시
   제외 헤드리스 투영) — 별칭으로 합치면 캐시분을 두 번 빼거나 두 번 더한다.
- **외부 도구의 새 저장 테이블은 기존 테이블과 공존할 수 있다 — V2 writer 를 확인한다.** OpenCode V2 는
  assistant 사용량을 `session_message` 에 쓰고, 이전 `message` projection 만 읽던 PokeTokenBar 는 업데이트 뒤
  새 세션 사용량을 놓쳤다. 예전 테스트는 `message` 만 만든 fixture 였기 때문에 파서 회귀로 보이지 않았다.
  V2 에선 indexed `time_created` 로 최근 assistant 행을 읽고, nested `model` 과 분리된 `reasoning` 을 매핑하며,
  두 세대 테이블을 합쳐도 message ID 로 dedup 한다. 외부 도구의 저장 형식이 바뀌면 예전 projection 이 남아
  있다는 이유로 새 writer 도 계속 그 테이블을 채운다고 가정하지 않는다. 가드:
  `testOpenCodeReadsV2SessionMessagesAndMergesLegacyUsage` — 두 테이블 동시 존재, 새 V2 assistant 형식,
  비사용자 데이터 행 제외, reasoning 합산, V1 이력 병합을 함께 고정한다.
- **스토리지 컷오버는 옛 파일명만 보면 커스텀 루트도 0이다.** 업스트림이 `data.sqlite3` 에 쓰기를
  멈추고 `~/.kiro/sessions` JSONL 로 옮겼는데, 리더가 루트마다 sqlite 만 열면 Settings 의
  `~/.kiro` 추가 폴더가 no-op 가 되고 최근 사용량이 0 으로 보인다(#236). 규칙: ① 기본 루트 목록에
  *새* 레이아웃 경로를 넣는다 ② 커스텀 루트는 레이아웃으로 분류해 스캔한다(`data.sqlite3` 존재 여부로
  폴더를 버리지 마라) ③ 옛 스토어는 폴백으로 남긴다 ④ 픽스처는 writer 계약(실파일에서 뽑은
  envelope — tokscale/codeburn 의 Kiro 파서 테스트). 같은 파일에 크레딧 필드가 있어도 달러가 아니면
  `reportsCost` 를 켜지 마라. 가드: `testExtraRootFindsJsonlSessionsWithoutSqlite`·
  `testCliJsonlSessionIsReadFromWriterShapedEvents`·`testV3MessagesJsonlSessionIsRead` —
  JSONL 스캔을 끄면 이 셋이 빨개져야 한다(헬퍼 복사본이 아니라 프로덕션 `kiroEntries`).
- **A valid event envelope does not guarantee complete content-block coverage.** Kiro CLI
  2.25.0 JSONL contains `toolUse.data.input`, `toolResult.data.content` (nested `text`/`json`),
  and `thinking.data.text`, but the reader accepted only `kind=text`. Tool-heavy sessions
  therefore lost both current content and the history resent in later turns. Existing CLI
  fixtures contained only text; the separate v3 tool-call test did not exercise this path.
  Dispatch known block kinds, reusing the existing JSON-value byte estimate for arguments
  and JSON results. Do not traverse the entire event: IDs, thinking signatures/redacted data,
  images, and the duplicate `ToolResults.data.results` bookkeeping are not additional text.
  `KiroContentBlockTests` uses synthetic writer-shaped blocks to cover input/output routing,
  tool-only responses, UTF-8/nested JSON, cross-day history, Clear, late-result rescans and
  keep-max deduplication. Kiro's entries/signatures are memory-only, so no disk-cache version
  changes are needed. This fixes missing content, not the estimator's existing limitations:
  bytes/4 and per-prompt history are not authoritative per-request/billed token counts.

- **Antigravity의 생성 시각은 `gen_metadata` 한 곳에 고정돼 있지 않다.** 구 포맷은
  `chat_start_metadata.created_at`에 시각을 넣지만, 현재 포맷은 그 필드를 비우고 `steps.metadata`에
  타임스탬프를 둔다(`8 finished_at`, 없으면 `1 created_at`). 토큰 필드는 유지되므로 `gen_metadata`만
  읽으면 오늘 사용량이 통째로 `nil`이 된다. 연결은 네 단계다: 구 포맷의 직접 시각 → `response_id`
  1:1(`steps.metadata` 의 `9.11`) → 같은 `execution_id`(`12`) 안에서의 등장 순서 → 스토어 mtime.
  **행 순서(`idx`)로 잇지 마라** — `gen_metadata.idx` 는 자기만의 조밀한 수열이라 같은 대화 안에서도
  `steps.idx` 와 분 단위로 어긋난다. mtime 이 최후수단인 이유는 스토어 하나에 값이 하나뿐이라
  대화의 앞선 날들을 마지막 기록일로 끌어오기 때문이다(실측: 신포맷 스토어 10개에서 11,523,909 토큰이
  하루 뒤로 이동하고 원래 날짜는 0이 됐다).
  **`steps` 는 종류를 가리지 않고 전부 읽는다** — 쿼리에 `step_type` 조건이 없다. `execution_id` 를 가진
  행은 generation 이 아니어도 순서 대응 후보 목록에 들어가므로, 3단계는 그 실행의 다른 step 시각을
  집어갈 수 있다(합성 스토어로 확인). 실제 스토어에서 이 혼입이 얼마나 되는지는 **아직 측정되지 않았다** —
  근거는 `created_at` 이 남아 있는 스토어와 대조해 ~2분 이내라는 것뿐이다. 좁히려면 `step_type` 값을
  실데이터로 먼저 확정하라: 테스트 픽스처의 `steps` 에는 그 컬럼 자체가 없어, 실측 없이 조건만 넣으면
  스토어를 통째로 못 읽는 쪽으로 무너진다. 회귀 가드는
  `testCurrentGenerationFormatUsesStepMetadataTimestamp`·`testTheJoinIsTheExecutionIdAndNotTheRowIndex`·
  `testStepTimesAreHandedOutInOrderWithinAnExecution`·`testStoreMtimeRemainsTheLastResort`.
- **usage 필드 이름만 보고 버킷을 합치지 마라 — 상위 writer/type 계약의 포함 관계를 확인한다.** Pi의
  `reasoning` 은 별도 output이 아니라 `output`의 부분집합인데 Gemini 원본의 별도 `thoughts` 처리와 같은
  방식으로 더하면 실사용량이 두 번 집계된다. 반대로 provider가 `thoughts`를 아직 output에 접지 않았다면
  빼면 안 된다. 회귀 픽스처는 `input + output + cacheRead + cacheWrite == totalTokens` 같은 **writer의
  불변식**을 함께 고정하고, 매핑을 고치면 해당 provider cache parser version을 올려 기존 blob도 재파싱한다.
- **breakdown 이 비고 `total` 만 남은 이벤트는 "무조건 total 신뢰"도 "무조건 0"도 틀리다.** Codex
  `last_token_usage` 가 성분 전부 0 이면서 `total_tokens` 만 채운 턴이 있다(#278, ~2.5%). 그 total 이
  세션 전체와 같거나 cumulative 도 total-only 이거나(또는 직전 대비 cumulative.total 이 증가)하면
  실사용이라 Entry 에 넣어야 하고, fork post-replay 의 zero-context 턴
  (`Fixtures/CodexFork/child.jsonl` L11: cumulative 성분은 채워져 있고 last.total 만 고아)은
  cumulative 성장에 안 들어가므로 0 으로 남겨야 한다. 가드:
  `testCodexTotalOnlyLastUsageCountsWhenItMatchesSessionTotal`·
  `…WhenCumulativeIsAbsent`·`…WhenCumulativeGrew`·
  `testCodexUnchangedCumulativeWithDifferentLastVectorIsPreserved`·
  `testCodexManualForkFixtureKeepsOnlyPostReplayUsage`. 매핑 변경 시 `codexParserVersion` 을 올린다.
- **패밀리 단가 폴백은 "같은 패밀리 = 같은 네 단가"가 깨지는 순간 틀린다.** Fable 5.1 은
  input/output/cache-write 는 Fable 5 와 같고 cache-read 만 $1.00 → $0.25 로 바뀌었는데,
  `contains("fable")` 폴백이 Fable 5 단가를 적용해 캐시 위주 세션 비용을 4× 로 부풀렸다(#277).
  패치·마이너가 단가 한 칸만 바꿀 수 있으면 **정확 매칭 행을 표에 추가**하고, 폴백이 우연히 맞는
  모델(예: `claude-opus-5` → opus 폴백)은 건드리지 않는다. 가드: `testPricingExactAndFallbackAndZero`
  의 `claude-fable-5-1` cache-read $0.25 단언.
  Fable 5.2 (2026-11-10): a new exact model ID had no row, so costs were unavailable.
  Existing tests only enumerated earlier releases. `testFable52StandardRatesAndUsageCost`
  fails without the row and checks all four official rates, normalized IDs, and the daily
  cost text with mixed cache usage. The known-model list now includes `claude-fable-5-2`;
  unknown future Fable IDs still remain unpriced. No family fallback is introduced.
- **폴백을 제거하는 것은 그 폴백이 덮던 *모든 입력*에 대한 동작 변경이다 — 지우기 전에 그 입력을 열거하라.**
  #289 가 `contains("opus")` 류 패밀리 폴백을 없앨 때(그 자체는 #277 때문에 옳다) 폴백으로만
  가격이 매겨지던 `claude-opus-5`·`claude-sonnet-5` 의 정확 매칭 행을 넣지 않아, 현행 세대 Claude
  사용량 전체가 `estimatedCost == nil` → `CostCoverage.unavailable` → 비용란이 "계산 불가" 로
  비었다(#303, v2.5.4 로 출시됨). 바로 위 항목이 "폴백이 우연히 맞는 모델은 건드리지 말라" 고
  경고해 뒀는데도 폴백만 지워졌다. 규칙: 폴백 삭제 PR 은 **삭제 전 그 폴백에 걸리던 모델 식별자를
  실제 로그에서 grep 해 열거하고**, 각각에 정확 매칭 행을 같은 커밋에 추가한다.
- **"미지 입력 → nil" 을 단언하는 테스트는 신규 현행 모델이 미지로 떨어지는 순간 결함을 *정답으로
  고정한다*.** #289 는 `XCTAssertEqual(ModelPricing.rate(for: "claude-opus-5"), .zero)` 를 남겼고
  (`testPricingExactAndFallbackAndZero`), 그래서 스위트는 #303 을 잡기는커녕 초록으로 보증했다.
  line coverage 도 무력하다 — `.unavailable` 분기는 기존 테스트가 이미 실행하므로 게이트를 통과한다.
  대칭 가드가 필요하다: 미지 이름이 값을 빌리지 않는지(`testUnknownNamesNeverBorrowFamilyPrices`)
  **와** 실제로 로그에서 읽히는 현행 식별자가 전부 가격을 갖는지
  (`testModelsReadFromProviderLogsAreAllPriced`) 를 둘 다 단언한다. 미지로 남겨 두는 단언에는
  **아직 출시되지 않은** 이름만 쓴다(`claude-opus-6`), 현행 세대 이름은 절대 쓰지 않는다.
- **`testModelsReadFromProviderLogsAreAllPriced` 는 손으로 채우는 목록이라 *새로 등장한* 모델은 못 잡는다.**
  `claude-opus-5-5` 가 출시돼 로그에 찍히자 그날 Claude 비용이 전부 "Unavailable" 이 됐다(2026-09-25,
  주/월은 과거 모델분이 있어 금액이 떠서 부분 결함으로 보였다). 테이블 결함이 아니라 **감지 공백**이다 —
  정확 매칭만 쓰는 설계(#289)상 새 모델은 행을 추가하기 전까지 반드시 미가격이고, 그걸 알려 주는 신호가
  UI 의 "Unavailable" 뿐이었다. 이제 `Bucket.add` 가 미가격 모델을 만나면 `ModelPricing.noteUnpriced` 가
  프로세스당 식별자별 1회 `Unpriced model: <id>` 를 로그에 남긴다. 비용이 비면 먼저
  `grep "Unpriced model" ~/Library/Logs/PokeTokenBar.log` → 가격 페이지 확인 → 정확 행 + 위 테스트 목록에 추가.
  스윕 시 `"model":"…[1m]"` 같은 변형은 attachment 메타데이터(usage 없음)라 가격 대상이 아니다.
- **새 provider를 추가할 때 reader/cache만 연결하면 Settings의 custom-root contract가 조용히 빠진다.** `CustomScanRoots`는
  provider별 `curatedRoots(for:)`와 실제 reader의 `CustomScanRoots.storedValue(for:)` 조회를 모두 registry로
  취급한다. Pi 추가 때 reader/cache/provider는 등록했지만 이 두 지점을 빠뜨려 CI의
  `testEveryRegisteredProviderConsultsItsOwnCustomScanRootsKey`가 `pi`만 잡았다. 회귀는 provider id 전체를
  소스 스캔하는 테스트를 유지하고, 새 provider마다 curated default와 runtime union을 함께 추가한다.
- **사용량 소스의 "복사·재기록" 경로를 먼저 찾아라 (이중집계·재날짜화).** 세션 fork·재생·서브에이전트는 같은
  지출을 여러 파일에 남기거나 시각을 다시 찍는다. 규칙: ① dedup 키는 *턴 자체* 의 전역 유일 id(파일·세션 경로를
  섞지 마라 — 복사본이 별건이 된다) ② 시각은 *기록* 시각이 아니라 *턴* 시각(fork 는 봉투 timestamp 를 새로
  찍는다 → 주/월 합계가 포크 시점으로 몰린다) ③ 부모에 접혀 들어오는 자식(서브에이전트) 세션은 제외.
  다중 계정 귀속에서는 dedup 된 턴이 발견된 **모든 세션 id를 보존**하고, 턴 시각 이전의 프롬프트가 있는
  원본 세션을 우선한다. 분기 세션의 미래 프롬프트로 과거 턴을 귀속하지 않는다. 회귀 가드는 같은 턴의
  원본·분기 복사본을 양쪽 입력 순서로 넣어 합계 1회와 동일한 원본 계정 귀속을 함께 단언한다.
- **로그 루트는 한 곳이 아니다.** Claude 사용 로그는 CLI 기본 위치 말고도 `CLAUDE_CONFIG_DIR`(콤마 다중),
  XDG 스타일 `~/.config/claude/projects`, 그리고 Claude Desktop 임베디드 세션(`local-agent-mode-sessions`/
  `claude-code-sessions` 아래 세션마다 자체 `.claude/projects`)에 남는다. 루트 추가는
  `LocalUsageReader.claudeProjectRoots` 한 곳에서만 한다. 임베디드 루트 탐색은 `.claude` 가 **hidden** 이라
  `skipsHiddenFiles` 를 켜면 조용히 0건이 된다 — 회귀 가드
  `testEmbeddedRootsFindHiddenClaudeProjectsDirs` 가 그 브랜치를 밟는다.
- **커스텀 스캔 루트는 기본 루트에 더하기만 한다.** 사용자가 지정한 조상 경로(`~`, 홈 폴더)를
  `normalizedRoots` 에 넣으면 짧은 쪽이 이기고 기본 `~/.claude/projects` 가 접혀 사라진다.
  `jsonlFiles` 는 `skipsHiddenFiles` 를 쓰므로 살아남은 `~` 은 `.claude` 아래로 내려가지 않고
  합계가 조용히 0 이 된다(#162-B). 가드: `testAncestorCustomRootDoesNotEvictCuratedDefault`.
  `skipsHiddenFiles` 자체는 건드리지 않는다. 저장 키는 `customScanRoots.<providerID>` —
  공용 키에 Claude 전용 값을 넣으면 일반화할 때 마이그레이션이 생긴다(#162-C, #177).
  조상 판정은 `extra + "/"` 접두사만으로 부족하다 — 커스텀이 `/` 이면 접두사가 `"//"` 가 되어
  기본 루트를 안 접는 대신 **디스크 전체를 스캔**한다. `/` 는 모든 경로의 조상으로 취급하고 버린다.
  Codex 세션-id 인덱스는 **모든 루트를 모은 뒤에** 한 번만 prune 하고, parent-closure 도
  루트 합집합 위에서 한 번만 확장한다. 루트마다 확장하면 커스텀 폴더의 fork 가
  `~/.codex/sessions` 의 부모를 못 보고 replay 를 이중 집계한다.
  OpenCode/Hermes/Cursor/Copilot/Kiro 의 30초 엔트리 캐시는 저장 시 `invalidateScanCache` 로
  비운다 — Claude 의 300초 루트 캐시만 비우면 추가 폴더가 TTL 동안 안 보인다.
- **GUI 앱은 셸 환경을 상속하지 않는다 — 환경변수로 설정되는 경로는 셸에 물어봐야 한다.** Finder/launchd 로
  뜬 `.app` 의 `ProcessInfo.processInfo.environment` 에는 `~/.zshrc` 의 export 가 없다. 그래서
  `CLAUDE_CONFIG_DIR` 같은 값을 프로세스 환경에서만 읽으면 **CLI·`swift test` 에서는 통과하고 배포된 앱에서만
  0 을 표시**해 재현이 안 된다. 레포에 이미 같은 부류의 해법이 있다(`BinaryLocator.shellResolve` 가 PATH 때문에
  `zsh -ilc` 를 띄운다) — 새 환경변수도 `BinaryLocator.shellEnvironmentValue` 로 조회한다. 단 셸 spawn 은
  실측 ~0.44s 라 **프로세스 생애 1회만**(`static let` lazy) 캐시하고, 주기적으로 갱신되는 캐시(TTL)에 묶지 마라 —
  그 값을 안 쓰는 대다수 사용자까지 갱신마다 비용을 문다.
- **위 규칙이 문서에만 있으면 다음 프로바이더가 그대로 어긴다 — 조회 지점을 하나로 모으고 테스트로 막아라.**
  실제로 그렇게 됐다: 규칙을 적어 둔 뒤 추가된 `OPENCODE_DATA_DIR`·`HERMES_HOME`·`COPILOT_HOME`·`GROK_HOME`
  네 개가 전부 `ProcessInfo.processInfo.environment` 직독으로 들어왔고, 해당 사용자는 배포된 앱에서만 조용히
  적은 숫자를 봤다. 원인은 구현이 아니라 **강제 수단의 부재**다 — 산문 규칙은 새 파일을 리뷰할 때만 작동한다.
  이제 조회는 `UsageEnvironment` 한 곳이고(이름은 `UsageEnvironment.names` 에 추가),
  `testNoProviderReadsUsageLocationEnvDirectly` 가 `Sources/` 를 스캔해 직독 지점을 실패시킨다(허용 목록은
  사용자 override 가 아닌 것만 — `SHELL`·`PTB_STATE_DIR` 등). 조회는 **이름 수와 무관하게 spawn 1회**로 묶는다
  (`shellEnvironmentValues`) — 이름마다 띄우면 프로바이더가 늘수록 기동이 그만큼 느려진다.
  프로세스 환경에 전부 있으면 셸을 아예 안 띄우는 분기도 함께 가드한다(`…SkipsShellLookup`).
  `export FOO=` 처럼 **빈 값은 미설정으로** 취급한다 — 값으로 받으면 없는 경로를 스캔하고 조용히 0 이 된다.
  **`UsageEnvironment.value("X")` 만 있고 `names` 에 `X` 가 없으면 영원히 nil 이다.** Kiro 는
  `environmentPaths("KIRO_CLI_HOME")` 로 읽고 있었는데 이름이 레지스트리에 없어, 셸에 export 해 둔
  값이 GUI 앱은 물론 프로세스 환경에서도 안 보였다. 같은 스윕에서 `CURSOR_DATA_DIR` 도 같은 구멍.
  가드: `testSourceLiteralEnvKeysAreAllRegistered` 가 Sources 의 `environmentPaths("X")` /
  `UsageEnvironment.value("X")` 리터럴을 `names` 와 대조한다(#236).
- **디렉터리 탐색은 깊이만 막으면 폭이 안 막히지만, 이름 기반 가지치기는 더 위험하다.** 깊이 가지치기는
  `> maxDepth` 가 아니라 `>= maxDepth` 에서 걸어야 한 단계 더 내려가지 않는다(전자는 상한+1 까지 방문).
  깊이 상한은 **실제 레이아웃 깊이를 테스트로 고정**하고 여유를 둔다 — 경계에 붙여 두면 상위 소스가 한 단계
  중첩하는 순간 조용히 0건이 된다(`testEmbeddedRootsDepthBoundaryMatchesRealLayoutWithHeadroom`).
  **이름으로 가지치는 목록에는 사용자 작업 트리가 될 수 있는 이름을 절대 넣지 마라** — 이름 하나가 *조상*
  으로 걸리면 그 아래 전부가 사라진다. 실측 회귀: 폭을 줄이려고 `uploads`·`outputs`·`build`·`target` 을
  넣었는데, `uploads`·`outputs` 는 실제 세션 레이아웃에 존재하는 디렉터리고 그 안에서 돌린 Claude 세션은
  정당한 루트다 → 원래 고치려던 "조용한 0건"을 그대로 재생산했다. 목록은 패키지·VCS 내부처럼 사용자 코드가
  아닌 것만(`node_modules`·`.git`·`venv`·`.venv`) 두고, 폭 제어의 주 수단은 깊이 상한으로 둔다.
- **가지치기·필터 테스트는 양방향으로 단언하라.** "제외돼야 할 것이 제외됐나"만 보면 "포함돼야 할 것이 함께
  잘렸나"를 못 잡는다. 위 회귀가 정확히 그렇게 통과했다 — `testEmbeddedRootsDoNotDescendIntoBulkDirectories`
  는 `node_modules` 가 잘리는 것만 확인했고, 같은 목록이 정당한 루트를 자르는 건 아무도 안 봤다. 짝이 되는
  가드가 `testEmbeddedRootsFindRootsUnderWorkDirectoryNames` 다.
- **락을 쥔 채 외부 프로세스를 기다리지 마라.** 캐시 갱신 락 안에서 로그인 셸 spawn(최대 8초 대기)이나
  파일시스템 전체 탐색을 하면, `UsageStore` 가 taskGroup 으로 병렬 fetch 하는 다른 프로바이더까지 그 뒤에
  줄 선다. 결과가 idempotent 하면 **계산은 락 밖에서** 하고 락은 필드 대입에만 쥔다(경합 시 중복 계산이
  블로킹보다 낫다).
- **자식 프로세스 출력은 드레인하되, 드레인에 별도의 짧은 상한을 두지 마라.** 파이프 버퍼(64KB) 데드락을
  막으려 백그라운드 드레인으로 바꾸면서 세마포어에 2초 상한을 걸었더니, **종료를 무한정 기다리던 이전 동작에서
  값을 얻던 경우가 nil 이 됐다**(실측 회귀). 셸이 exit 해도 rc 가 띄운 백그라운드 잡(zsh-async·zinit turbo 등)이
  stdout write end 를 쥐고 있으면 EOF 가 늦게 온다 — 드레인은 **전체 타임아웃의 남은 예산**을 줘야 한다
  (실측: 고정 2초 → nil / 남은 예산 → 4.03초에 값). 그리고 포기할 땐 `handle.close()` 로 리더를 깨워라 —
  안 닫으면 `readDataToEndOfFile` 에 박힌 워커 스레드가 호출마다 하나씩 영구히 쌓인다(재시도가 타이머로
  반복되는 상주 앱에서는 하루 수백 개).
- **두 개의 완화책을 동시에 바꾸면 각각은 옳아도 조합이 회귀가 된다.** 이름 가지치기 목록을 줄이면서(정확성)
  깊이 상한을 함께 올렸더니(여유) 열거량이 수백 배로 뛰었다 — 각 변경은 단독으로는 무해했고, 폭을 잡던 것이
  이름 목록이었는데 그걸 줄이는 순간 깊이가 유일한 제어가 됐기 때문이다. 완화책을 조정할 땐 **어느 쪽이 실제로
  비용을 잡고 있었는지 측정**하고 한 번에 하나씩 바꾼다. 최종값은 측정으로 정한다(실측: 깊이 6=놓침,
  7=전부 찾음·방문 100, 8·9=방문 그대로 → 7 이 "놓치지 않는 최소값이면서 비용이 안 느는 지점").
- **`precondition` 은 릴리스 빌드에서도 앱을 죽인다 — 테스트 전용 시임을 지키는 데 쓰지 마라.** 잘못 써도
  결과가 "테스트가 엉뚱한 대상을 본다"에 그치는 실수를 SIGTRAP 으로 키운다(`-Ounchecked` 아니면 안 사라짐).
  도달 불가한 곳이면 더더욱 값이 없다. 우선순위를 주석으로 적거나, 애초에 잘못 쓸 수 없는 시그니처로 바꿔라.
- **하위 레이어 호출이 비싼 초기화를 트리거하지 않는지 보라.** 안내 문구 하나를 고르려고 부른 함수가
  `static let` 첫 접근 → 로그인 셸 spawn 을 유발해, 자동 폴링 경로의 actor 를 수백 ms~수 초 막을 수 있다.
  값이 필요한 쪽(그 값을 실제로 쓰는 경로)에서 초기화를 트리거하고, 부수적 분기에서는 싼 소스
  (`ProcessInfo.environment`)만 본다.
- **유닛 테스트가 로그인 셸을 띄우면 hermetic 하지 않다.** 프로덕션 진입점(`claudeProjectRoots`)을 테스트에서
  직접 부르면 개발자의 `.zshrc` 가 실행되고, 그 기기에 `CLAUDE_CONFIG_DIR` 이 export 돼 있으면 결과가 달라진다.
  주입 시임(`computeClaudeProjectRoots(configDirValue:home:)`)으로 판정하고, 실환경 확인은 일회성 프로브로
  분리한다.
  **개발 기기에 설치된 앱도 같은 부류다.** `testAntigravityAutoPollRenewsExpiredTokenUsingRefreshTokenWithoutKeychain`
  은 `clientSecretSource` 를 주입하지 않아 기본값(설치된 Antigravity 앱에서 client secret 추출)을 탔다 —
  Antigravity 가 깔린 Mac 에서만 통과하고, 포크 CI 가 처음 돈 날(2026-09-28, PR #75) CI 러너에서 실패했다.
  테스트가 못 거른 이유: 작성·실행한 모든 기기에 앱이 있었다. `AntigravityTokenCache` 를 refresher 와 함께 만드는
  테스트는 `clientSecretSource` 도 주입한다(부류 스윕: 이 한 곳뿐). 주입 `{ [] }` 로 CI 오류 재현 확인.
- **경로 dedup 은 심볼릭 링크를 풀고 대소문자를 무시해야 한다.** `standardizedFileURL` 은 `..`·`.` 만 정리하고
  링크는 그대로 둔다. `~/.config/claude` → `~/.claude` 링크 같은 구성에서 같은 트리를 두 번 열거·파싱하게 된다
  (합계는 전역 dedup 이 지키지만 스캔 비용과 캐시 blob 은 두 배). `resolvingSymlinksInPath()` 로 풀고
  비교 키는 소문자로 — macOS 기본 APFS 는 대소문자를 구분하지 않는다.
- **테스트 시임이 프로덕션 브랜치를 단락시키지 않는지 확인하라.** 다중 루트 순회를 넣고 시임은 단일 루트만
  받게 두면(`claudeRoot.map { [$0] }`) 기존 테스트 전부가 루프를 1회로 단락시켜, 실제로 도는 코드는 무테스트로
  남는다. 새 브랜치를 만들면 **그 브랜치를 밟는 시임**을 같이 만든다(`LocalUsageCache(claudeRoots:)` +
  `testMultipleRootsAreScannedAndDedupedAcrossRoots`, 단일 루트 대조군 포함).
- **파일 밖 상태에 의존하는 판정을 파싱 캐시 안에서 하지 마라.** `LocalUsageCache` blob 은 그 파일의
  `(path, mtime, size)` 로만 무효화된다. 옆 파일(예: Grok `summary.json` 의 `session_kind`)로 결정되는
  포함·제외를 파서 안에서 하면, 근거가 나중에 바뀌어도 파일이 안 바뀌어 판정이 영구히 굳는다. 그런 판정은
  파일 선택 단계(`collect(include:)`)에 둬 매 새로고침 재평가되게 한다.
- **캐시를 붙이는 순간 "다음 새로고침이 다시 읽는다"가 공짜가 아니다.** 부분 읽기(SQLITE_BUSY·손상 페이지)를
  버리는 가드는 **재시도가 실제로 오는 경우에만** 가드다. TTL 시절엔 만료가 재시도를 보장했지만
  `(path, mtime, size)` 키로 바꾸는 순간 그 보장이 사라진다 — 실패 결과를 *현재* signature 아래 blob 으로
  넣으면 파일이 가만히 있는 한 그 소스는 영구히 "사용량 없음"으로 읽힌다. 규칙: ① 읽기 결과를 `[]`·`nil` 로
  접지 말고 **실패와 빈 값을 구분하는 값**으로 돌려라(`LocalAntigravityUsageReader.ConversationRead`)
  ② 일시적 실패는 캐시에 **쓰지 말고** 이전 blob 을 *옛 signature 그대로* 이어받아 다음 스캔이 다시 읽게
  하라 ③ 영구적 사실(기대 테이블이 아예 없는 파일)만 빈 값으로 캐시한다 — 안 그러면 대화가 아닌 DB 를 매
  새로고침 재오픈한다. 같은 이유로 **창(window) 필터를 캐시 단위 안에 굽지 마라**: blob 은 그 창보다 오래
  살아서 다음 날 조용히 행이 빈다. 캐시는 무필터로 담고 조립 시점에 좁힌다(`assemble(_:since:)`).
  회귀 가드: `testIncompleteScanKeepsThePreviousRowsUnderTheirOldSignature`·
  `testUnreadableStoreIsNotCachedAsAnEmptyConversation`·`testDatabaseWithoutTheExpectedTableIsCachedAsEmpty`.
- **캐시 무효화 키에 *내 읽기가 건드리는 파일*을 넣지 마라.** WAL 의 `-shm` 은 읽기 전용 커넥션도 read mark 를
  쓴다. 키에 넣으면 스캔이 방금 쓴 blob 을 그 스캔 자신이 무효화해 **히트율이 영구히 0** 이 된다 — 교체하려던
  TTL 보다 나쁘다. 커밋은 `.db`(체크포인트)나 `-wal`(append) 에 반드시 남으므로 키는 그 둘의 최신 mtime +
  크기 합이면 충분하고, 같은 이유로 창 판정에도 `-shm` 은 무의미하다(그것만 새롭다 = 누가 *읽었다*).
  그리고 **stat 은 읽기 앞에서** 한다 — 뒤에서 하면 읽는 중에 들어온 커밋이 이미 최신처럼 보이는 signature 에
  굳어 영영 안 읽힌다. 회귀 가드: `testShmChurnDoesNotInvalidateTheBlob`·`testWalCommitInvalidatesTheBlob`.
- **실패가 흔적을 안 남기면 "안 썼음"과 구분되지 않는다.** 외부 소스 리더가 실패를 `[]`/`nil` 로 접으면 사용량
  0 과 같은 값이 된다. 프로바이더별 탭이 붙은 뒤엔 숫자가 조금 낮은 정도가 아니라 **탭이 통째로 사라진다**
  (`UsageStore` 는 `today != nil` 이거나 활성 블록이 있을 때만 스냅샷을 만든다). 로그를 남기되 세 가지를 지켜라:
  ① **판정은 순수 함수로 분리** — `AppLog.write` 는 `AppEnv.isBundledApp` 가드로 xctest 에서 조기 return 하므로
  로그 파일을 보는 테스트는 아무것도 커버하지 못한다(§알림의 같은 규칙). ② **양을 묶어라** — 읽을 수 없는
  소스는 매 새로고침 다시 읽히므로(기본 2분 = 720회/일) 대상마다 한 줄이면 2MB 로그가 하루에도 여러 번
  회전해 크래시 이력을 밀어낸다. 스캔당 상위 N개만 이름을 남기고 나머지는 개수로 접는다. ③ **영구적 사실은
  로그하지 마라** — "이 파일엔 그 테이블이 없다"는 바뀌지 않으므로 영원히 반복된다.
  회귀 가드: `testIncompleteScanDropsTheConversationAndNamesTheReason`·`testLossLogNamesAFewStoresAndCountsTheRest`·
  `testDatabaseWithoutTheExpectedTableIsNotReportedAsALoss`.
- **크기 상한이 없는 사용자 파일을 통째로 읽지 마라.** `String(contentsOf:)` 가 파일 크기만큼, 뒤따르는
  `split` 이 다시 그만큼 저장소를 만든다. 라인 단위 `autoreleasepool`(#94)은 `JSONSerialization` 객체는
  배출해도 **원본 문자열과 split 저장소는 못 놓는다** — 실사용에서 21 GiB Codex rollout 하나가 앱 풋프린트를
  20 GiB 까지 밀어올렸다. 전환은 `FileHandle` 청크 스트림(`forEachCodexLine`)이고 두 가지가 핵심이다:
  ① **개행 분할은 바이트 `0x0A` 로** — UTF-8 연속 바이트는 모두 ≥`0x80` 이라 개행이 멀티바이트 시퀀스
  안에 들어갈 수 없어 청크 경계에서 문자가 깨지지 않는다. ② **청크마다 `autoreleasepool` 경계를 둔다** —
  `FileHandle` 이 bridge 한 `Data` backing 이 바깥 풀까지 살아남아, 청크가 작아도 파일 전체를 읽을 때까지
  RSS 가 누적된다. #94 에서 "스트리밍이 오히려 메모리를 악화시켰다"고 판정한 원인이 이 경계 부재였다 —
  **그 판정을 근거로 스트리밍 자체를 배제하지 마라.** 실측(실기기 rollout 59개·201MB·최대 103MB, release):
  peak RSS 416→66 MiB, 파싱 14.25→2.16s, 엔트리 출력은 바이트 동일. **prefilter 는 표현에 달렸다** —
  `String.contains` 는 grapheme 스캔이라 넣으면 느려지고, 같은 판정을 `Data.range` 바이트 탐색으로 하면
  이득이다("파싱 줄 수를 줄이면 빨라진다"가 표현에 따라 참·거짓이 갈리는 자리). 아직 통째로 읽는 곳:
  `parseClaudeFile`·`parseGrokFile`(`String(contentsOf:)`), `parseGeminiFile`(`Data(contentsOf:)`).
  **의도적 보류다** — 근거 없는 일괄 전환은 #94 를 반복하므로 프로바이더별 실측 뒤에 바꾼다. 도달 가능한
  부류이긴 하다(실기기 Claude jsonl 863개, 최대 90MB). 회귀 가드: `CodexLargeRolloutPerformanceTests` —
  **opt-in(`POKETOKENBAR_RUN_LARGE_PERF=1` / `scripts/perf-codex-large-rollout.sh`)이라 CI 는 돌리지 않는다.**
  자동으로 막히지 않으므로 이 부류를 건드리면 직접 돌린다. (#184)

- **2단계 갱신에서 파생 상태는 그 값을 *채우는* 단계 뒤에 기록한다.** 사용량 요약의 일별 원장을
  `snapshots = newSnapshots`(phase 1) 직후에 저장했더니, `monthDaily` 는 `fetchEnrichment`(phase 2)
  에서만 채워져 **설치 후 첫 갱신이 통째로 빈 요약**을 만들었다. 두 번째 갱신부터는 phase 1 이 이전
  스냅샷의 `prevMonthDaily` 를 이어받아 우연히 채워지므로, 단위 테스트도 손으로 앱을 열어보는 확인도
  통과한다 — 틀리는 건 첫 갱신 한 번뿐이라 눈에 띄지 않는다(개발 앱 defaults 에 키가 안 생긴 걸 보고
  발견). refresh 파이프라인에 새 파생 상태를 붙일 땐 그 입력이 phase 1/2 중 어디서 채워지는지 먼저
  확인하고, 회귀 가드는 **첫 refresh 한 번**으로 검증한다(`testTheFirstRefreshAlreadyFillsTheLedger`).
- **"없음"을 0 으로 접는 파서는 옵셔널 폴백을 죽인다 — Cursor 페이지네이션.** `hasNextPage(totalCount: Int?)`
  는 총계가 없으면 "꽉 찬 페이지면 계속" 으로 폴백하도록 짜였지만, 호출부가 `intValue(object["totalUsageEventsCount"])`
  를 넘겨 키가 없을 때 `nil` 이 아니라 `0` 이 들어갔다 → `page * 100 < 0` 이 거짓이라 1페이지(100건)에서
  멈추고 나머지 이벤트를 조용히 버렸다. 응답 키 자체를 세 가지(`usageEventsDisplay`/`usageEvents`/`events`)로
  받는 코드라 메타데이터 부재는 설계상 가정된 입력이다.
  **왜 못 걸렀나:** 폴백 테스트(`testHasNextPageWithoutMetadataKeepsPaginatingWhileFull`)가 `hasNextPage` 를
  직접 `totalCount` 생략으로 불러 통과했다 — 실제 루프는 그 인자를 항상 채워 넘기므로 *다른 경로*로 통과한
  false confidence.
  **수정:** `optionalIntValue` — 키 부재·NSNull·파싱 불가면 `nil`.
  **회귀 가드:** `testFetchFilteredEventsWithoutAnyPaginationMetadataKeepsPaginatingWhileFull` 가
  `fetchFilteredEventsForTesting` 으로 루프 전체를 돈다(총계 없음/있음 둘 다). 수정 전 `[1]`·100건으로 실패 확인.
  **스윕:** 이 파일의 다른 `intValue` 호출은 토큰 수라 0 이 올바른 기본값이다.

- **한도 창 구성은 플랜마다 다르다. 특정 창이 항상 온다고 가정하지 않는다.** Ultra 플랜은 5시간 세션 한도를
  없앴고, `oauth/usage` 는 `five_hour: null` 과 주간 창(`seven_day`, `limits[].weekly_all`)만 보낸다
  (2026-10-31 관측). 메뉴바는 Claude 대표 %를 `status.fiveHour` 로 고정해, 주간 66%가 있는데도 Claude 항목이
  통째로 사라졌다. Codex 는 창 길이와 무관하게 `primary` 를 써서 주간 창 하나뿐인 Pro 계정도 정상 표시됐다.
  **왜 못 걸렀나:** 메뉴바 테스트 픽스처가 전부 5h 창을 넣었고, #327 의 다중 계정 테스트는 "주간만 있으면 메뉴바에
  Claude 없음"을 오히려 기대값으로 고정했다. → 좁은 표면의 대표 창 선택은 `LimitStatus.headlineWindow`
  (5h 우선, 없으면 주간) 한 곳에서 하고 메뉴바는 그것만 읽는다. 팝오버 행·알림·캔디·경고는 이미 창별로
  nil 을 견딘다(스윕 완료). 회귀 가드: `UsageStoreTests.testMenuShowsTheWeeklyLimitWhenThePlanHasNoSessionLimit`·
  `testMenuPrefersTheSessionLimitOverTheWeeklyOne`·`testHeadlineWindowPicksTheSessionThenTheWeeklyWindow`,
  `AdditionalClaudeAccountsTests.testTheMenuToolTipOnlyNamesAnAccountBehindAShownPercentage`.

## 외부 동기화 (iCloud·CloudKit)

- **CloudKit 의 "첫 쓰기에 레코드 타입 자동 생성"은 앱 쓰기에만 해당한다 — server-to-server 키 쓰기는 아니다.**
  클라우드 세션 릴레이(`scripts/cloud-session-sync/relay/`)가 Web Services 로 `CloudUsage` 를 쓰자
  `NOT_FOUND could not find record_type with name 'CloudUsage'` 로 매번 실패했다(2026-09-29 실측). 같은 날
  Mac 앱이 쓴 `UsageLedgerChunk`·`CloudSessionKey` 는 자동 생성됐다. 근본원인: 핸드오프가 이 동작을
  "미검증"으로 적어 뒀는데 셋업 문서가 그걸 사실처럼 옮겼다. 테스트가 못 거른 이유: 릴레이 테스트는
  CloudKit 을 스텁으로 대신하므로 스키마 존재를 확인할 수 없다 — 이런 전제는 테스트가 아니라 **첫 실기기
  셋업**에서만 확인된다. 규칙: 외부 서비스 동작에 기댄 셋업 단계는 실측 전엔 "미검증"으로 남기고, 실패 시의
  오류 문구를 문서에 같이 적는다(`cloud-session-sync.md` 6단계). 같은 셋업의 진단 공백도 하나: 훅이 **오류일
  때만** 로그를 써서 "정상 / 미실행 / 미설정"이 구분되지 않았다 → 매 실행 한 줄 `status` 파일로 고침
  (`run()` 테스트가 각 결과를 고정).

- **CloudKit 쓰기를 'fetch → 수정 → save'로 만들지 마라 — last-write-wins면 `.allKeys` 덮어쓰기 한 방이다.**
  fetch가 일시적 오류로 실패하면 `try?`가 삼키고 "레코드 없음"으로 재해석해 같은 recordName의 *새*
  CKRecord를 insert한다. 레코드가 이미 서버에 있으면 `serverRecordChanged`("record to insert already
  exists")가 매 폴링마다 **결정적으로** 실패한다(2026-08-20 실측: 21연속, 별도 etag 경합 "client oplock
  error"까지 발생). etag 협상을 요구하는 `CKDatabase.save` 편의 API 대신
  `CKModifyRecordsOperation` + `savePolicy = .allKeys` — fetch도 etag도 없이 서버 레코드를 통째로
  덮는다(`CloudKitSync.makeRecord`/`makeSaveOperation`). 회귀 가드:
  `saveOperationIsForceOverwriteWithoutPrefetch`(결함 주입 — `.allKeys` 제거 시 실패 확인) +
  `recordPayloadRoundTripsThroughJSONField`(iPhone이 복호화하는 json 필드의 인코딩 계약).
  CKContainer는 호출마다 새로 만들지 않고 프로세스 수명 static으로 둔다.
- **실행 중인 프로세스의 .app 번들이 지워지거나 교체되면 CloudKit는 그 프로세스를 영구히 파기한다.**
  "Client went away before operation could be validated"(CKError 1/2005)는 cloudd가 *작업 단위로* 클라이언트
  코드서명을 검증한다는 뜻이다 — Xcode rebuild/clean이 실행 중 앱의 번들을 대체·삭제하면 그 검증이
  이후 모든 작업에서 실패한다(실측: 같은 PID로 19:46–20:16 저장 성공 → 번들 교체 후 20:18부터 48연속
  실패, 재시작 전까지 자가회복 없음). **메뉴바 앱을 Xcode Debug 빌드(DerivedData)로 상시 운용하지
  마라** — DerivedData는 Xcode가 지운다. 동기화가 필요한 상시 실행은 안정 경로(/Applications)의
  자동 서명 빌드로 한다. 실패는 AppLog에만 남고 앱 UI는 멀쩡하므로(**조용한 부실**) iPhone의
  "Updated N ago"가 유일한 신호다 — 의심되면 `grep "CloudKit sync failed" ~/Library/Logs/PokeTokenBar.log`.
- **`build-app.sh` 산출물에는 iCloud 자격증명이 없다 — 크래시 루프다.** 스크립트의 codesign은
  `--entitlements`를 주지 않는데, 자격증명 없는 프로세스에서는 `CloudKitSync.save()`의
  `CKContainer(identifier:)` 초기화 자체가 SIGTRAP으로 프로세스를 죽인다(2026-08-20 오후 실측 —
  같은 날 오전의 "iCloud 동기화만 조용히 죽는다" 진단은 과소평가였다). launchd KeepAlive 에이전트가
  재실행을 반복해 **~8초 주기 크래시 루프**가 되고, 루프 사이 잠깐 폰 서버(HTTP)가 살아 있어
  "서버는 되는데 동기화만 죽는다"로 오진하기 쉽다. iCloud 동기화가 필요한 설치본은 xcodebuild
  (자동 서명, entitlements 포함) 산출물로 대체한다 — 실행 절차는 `dev-deploy.md`. **릴리스 빚**:
  `release.sh`가 이 스크립트로 배포하므로 CloudKit 시대 릴리스가 나가면 전 사용자 크래시 루프가
  된다. 다음 릴리스 전에 entitlements 서명 추가 필수.
  **이후(2026-09-25): 크래시 → 조용한 비활성으로 바뀜.** Mac 의 CloudKit 진입점(`save`·`delete`)은
  모두 `CloudSyncGate` 를 거치고, 게이트는 실행 중인 프로세스의 서명(`SecTaskCopyValueForEntitlement`)에
  iCloud container 가 없으면 `CloudKitSync` 에 닿지 않고 돌아온다(번들 실행이면 로그 1줄:
  `CloudKit sync disabled: process lacks the iCloud entitlement`). `AppEnv.isBundledApp` 게이트로는
  안 된다 — build-app.sh 산출물도 번들이다. 테스트가 못 거른 이유: 테스트 러너도 자격증명이 없어
  CloudKit 경로에 닿는 테스트는 스위트 전체를 죽이므로, 그 경로엔 테스트가 *구조적으로* 없었다.
  지금은 그 성질을 역이용한다 — `CloudSyncGateTests`·`UsageStoreTests.testTurningPhoneServerOff…` 는
  러너에서 게이트를 지나 호출하므로, 게이트를 빼거나 Mac 코드가 `CloudKitSync.*` 를 직접 부르면 스위트가
  signal 5 로 죽는다(주입 확인함). **릴리스 빚은 그대로이고 더 조용해졌다**: 자격증명 없는 릴리스는
  이제 크래시 대신 *동기화만 조용히 잃는다* — 폰의 "Updated N ago"가 멈추는 것 말고는 신호가 없다.
- **에너지 절약 게이트는 화면 뒤의 사람만 고려한다 — 소비자가 기기 밖에 생기면 그 전제가 죽는다.**
  `UsageStore` 는 `screensDidSleepNotification` 에 폴링 타이머를 invalidate 했다(ccusage 서브프로세스
  spawn 절약). 화면이 유일한 소비자일 땐 옳았지만, iCloud 페이로드가 **refresh 완료 훅에서만** 나가면서
  (`onStoreRefreshed` → `buildAndPublishPayload` → `CloudKitSync.save`) 폴링 정지가 곧 **동기화 정지**가
  됐다 — Mac 이 깨어서 토큰을 쓰는 중에도 화면만 꺼져 있으면 iPhone 이 옛 숫자에 굳는다. 실측
  2026-08-29: `pmset -g log` 의 display off/on 구간과 `~/Library/Logs/PokeTokenBar.log` 의 `refresh done`
  공백이 초 단위로 일치(4h24m·32m, 그 사이 refresh 0건), 폰은 30분 기준으로 stale 표시.
  **테스트가 못 걸른 이유**: 폴링 정책에 테스트가 아예 없었고, 있었더라도 "화면 꺼짐 → 타이머 없음"을
  *스펙으로* 굳혔을 것이다 — 게이트를 넣은 PR 과 CloudKit 을 넣은 PR 이 달라 둘을 같이 보는 테스트가
  생길 자리가 없었다. 규칙: **절전 게이트를 넣거나 새 소비자(폰·위젯·외부 동기화)를 붙일 때,
  그 게이트가 멈추는 것이 화면 픽셀뿐인지 데이터 생산까지인지 확인한다.** 멈추면 안 되는 생산이면
  정지가 아니라 **감속**(`UsageStore.displayAsleepMinimumInterval` = 300s, 폰 stale 기준 30분보다
  넉넉히 짧게)이고, 감속 하한은 `max` 여야 한다(사용자가 더 느리게 잡았으면 빨라지면 안 된다).
  회귀 가드: `testDisplaySleepSlowsPollingInsteadOfStoppingIt`(타이머 **생존**이 핵심 단언 — 결함 주입
  확인 완료) · `testSlowPollWhileAsleepStaysAheadOfThePhoneStaleThreshold`(상수를 폰 기준에 기계로 건다) ·
  `testScreensDidSleepNotificationReachesTheStore`(정책이 옳아도 배선이 끊기면 무의미) ·
  `testManualModeStaysManualWhileTheDisplaySleeps`. **부류 스윕**: 같은 `screensDidSleep` 게이트가
  `AppDelegate.setDisplayAwake`(메뉴바 애니메이션)와 `FloatingPetPanel`(펫 호스팅 트리)에도 있으나
  둘 다 순수 표시라 그대로 둔다 — 기기 밖 소비자를 굶기는 건 `UsageStore` 하나뿐이었다.
  **같은 부류가 OS 쪽에서 재발(2026-10-02).** 우리 코드의 게이트가 아니라 CloudKit 기본 QoS(`.utility`)가
  범인이었다 — 앱이 "사용 중"이 아니면 `.utility` 요청은 discretionary 라 배터리 전원에서 시스템이 전송을
  미룬다. 메뉴바 앱은 사실상 항상 "미사용"이라, MacBook 이 배터리로 도는 동안 폰 원장(`UsageLedgerChunk`)과
  폰 페이로드가 iCloud 에 닿지 않았다(실측: Mac 은 오늘 2천만 토큰을 셌는데 원장 마지막 게시가 14시간 전).
  게다가 리소스 타임아웃 기본값이 7일이라 미뤄진 업로드가 끝나지도 실패하지도 않아, 한 번에 하나만 올리는
  `PhoneLedgerPublisher` 가 그 뒤에 조용히 멈췄다(로그 0줄 — 실패가 아니라 미완료). 테스트가 못 거른 이유:
  CloudKit 은 테스트에서 스텁이고, 9-29 실기기 검증은 전원 연결 상태였다. 고침: 모든 CloudKit 호출이
  `UsageCloudKit.operationConfiguration()` 하나를 쓴다(`.userInitiated` + 리소스 120초). 회귀 가드:
  `everyCloudKitOperationIsNonDiscretionaryAndTimeBounded`(QoS·타임아웃 각각 주입해 실패 확인).
  규칙: 기기 밖 소비자를 위한 네트워크 작업은 OS 의 절전 지연 대상이 아닌지(QoS·discretionary)도 본다.

- **폰이 Mac 의 규칙을 "복사"하면 업스트림 동기화 때 조용히 갈라진다 — 규칙은 한 곳에 두고 양쪽이 호출한다.**
  `PhoneLedgerOverlay` 는 프로바이더 탭 노출 규칙을 "Same rule as the Mac's snapshot list" 라는 주석과 함께
  *다시 써* 두었다(오늘 사용 또는 활성 5h 블록). 업스트림 #377·#402 가 Mac 쪽 규칙을 "이번 주·이번 달 사용,
  또는 7일 쿼타 윈도우 안의 마지막 사용" 으로 바꿨는데(`ProviderSnapshot.hasDisplayableUsage`), 동기화 PR(#80)
  은 Mac 파일만 합쳤고 폰 복사본은 그대로 남았다 — 월요일 아침 Mac 은 Codex 탭과 한도를 보여주는데 폰은
  탭을 지웠다(2026-10-11 발견). 테스트가 못 거른 이유: 폰 오버레이 테스트는 "오늘 0 이면 숨김" 을 **정답으로
  고정**하고 있었고(`macAsleepSinceYesterday…` 의 "codex has nothing current, so no tab"), Mac 테스트는 Mac
  규칙만 본다 — 두 규칙이 같다는 단언은 어디에도 없었다. 동기화 PR 리뷰도 "Mac 의 어떤 규칙이 폰에
  복사돼 있나" 를 묻지 않았다. 고침: 규칙을 `PhoneProviderSnapshot.hasDisplayableUsage(now:)` 하나로 두고
  오버레이의 두 분기(재집계·Mac 유지)가 모두 그것을 호출한다. 날짜형 `lastUsage` 를 페이로드에 더해
  Mac 의 주·월이 넘어간 뒤에도 판정이 가능하게 했다(옵셔널 — 구 Mac 페이로드는 nil 로 디코드). 회귀
  가드: `aRecountedProviderIdleTodayKeepsItsTabWhileThisMonthHasUsage` · `…SurvivesAMonthRollover`(6일 전은
  유지, 11일 전은 숨김 — 경계 양쪽) · `aMacOnlyProviderKeepsItsTabFromLastUsageAfterTheMacPeriodRolledOver`.
  **부류 스윕**: 공유 패키지·iOS·위젯에서 "same rule as the Mac" 류 주석을 전수 확인했다 —
  `PhoneUsageSync`(미러 재읽기)·`PhoneClaudeLimits`(utilization 유무)·`SpriteCache`(Gen-V GIF 범위)·
  `TokenFormatter`(반올림 경계, 같은 동기화에서 함께 갈라져 있었고 이 PR 에서 Mac 과 맞췄다). 규칙:
  **업스트림 동기화 PR 은 Mac 변경 파일마다 "폰·위젯·공유 패키지에 이 규칙의 복사본이 있나" 를 grep 한다**
  (`PokeTokenBarShared/`·`PokeTokenBariOS/`·`PokeTokenBarWidget/` 에서 같은 상수·같은 조건식·"Mac" 을 언급하는
  주석). 복사본이 있으면 동기화 PR 에서 함께 고치거나, 공유 패키지의 한 함수로 끌어올린다.

- **When upstream lands a feature the fork already has, a clean textual merge still ships both.**
  The v2.5.7 sync brought upstream's OpenCode Go limits (#459) and tracked-provider toggles (#460).
  The fork had both already (#12, #50), under different names (`opencodeGoLimits` vs `openCodeGoLimits`,
  `hiddenProviders` vs `disabledProviderIDs`), so most of it merged without conflicts and compiled into
  two pollers of the same endpoint, two limit sections in the OpenCode tab and two provider lists in
  Settings. Only the shared protocol name `OpenCodeGoLimitsProviding` collided. Resolution: keep
  upstream's implementation (fewer future conflicts), point the fork's extra consumers (phone payload,
  candies, warnings) at it, carry over what the fork had learned (explicit User-Agent, the 5-minute
  `LimitsPollCadence` on remote limits) and migrate the stored setting once
  (`testLegacyHiddenProvidersMigrateIntoDisabledProviders`). Rule: **before resolving a sync, list
  upstream's feature commits and grep the fork for the same endpoint, settings key and UI surface**,
  not just the conflicted files.

- **서브 패키지 테스트가 깨진 채 PR이 머지됐다.** `PokeTokenBarSharedTests`의 `PhoneLimitStatus`
  초기화가 위젯 PR(#3)에서 추가된 파라미터를 못 따라갔는데 아무도 서브 패키지의 `swift test`를
  돌리지 않아 컴파일 조차 안 되는 상태로 지나갔다. 루트 패키지 게이트만 돌리면 잡히지 않는다 —
  `PokeTokenBarShared` 테스트도 게이트에 묶는다.

## 빌드·도구체인

- **새 SDK에서 통과해도 CI의 AppKit Sendable 선언을 가정하지 마라.** 동시 캐시 로드 테스트가
  `Task { await SpriteLoader.image(...) }` 로 `NSImage?` 를 반환해 로컬 Swift 6.3.3에서는 통과했지만,
  CI의 Xcode 16.4/Swift 6.1.2에서는 `NSImage: Sendable` 이 unavailable이라 테스트 컴파일이 실패했다.
  **왜 못 걸렀나:** 로컬 최신 도구체인으로 전체 테스트와 경고 검증을 해도 CI SDK 호환성을 검증한 것은 아니다.
  → 포켓몬·아이템 두 동시 로드 테스트 모두 `Task<Void, Never>` 를 사용하고 이미지 결과는 `@MainActor`
  안에 보관한다. 객체 동일성 검증과 동시 요청은 유지하며, Sendable 우회 선언을 추가하지 않는다.
  회귀 가드: `SpriteImageCacheTests` 의 두 동시 로드 테스트와 `macos-15` CI의 테스트 컴파일.
  (CI 실패: 2026-09-10.)
- **격리 경계를 넘는 제네릭 결과에는 `Sendable` 제약을 명시한다.** `SpriteRetry.load(isolation: #isolation)`
  가 nonisolated `attempt` 클로저의 `SpriteFetchResult<Value>` 를 받는데, 로컬 Swift 6.3 은 region 분석으로
  통과시켰고 CI Swift 6.1.2 는 "non-sendable result type cannot be sent" 로 거부했다(#84, 2026-10-24).
  **왜 못 걸렀나:** 위 항목과 같은 부류 — 로컬엔 6.1 도구체인이 없어 CI 가 유일한 검증이다. 6.3 이 받아들인
  격리 추론을 6.1 도 받아들인다고 가정하지 않는다. → 결과 타입을 `SpriteFetchResult<Value: Sendable>: Sendable`,
  `load<Value: Sendable>` 로 선언해 추론에 기대지 않는다(`Data`·`UIImage` 는 Sendable). 회귀 가드: CI 컴파일.
- **SwiftUI `View`/`App` 경계는 `@MainActor` 를 명시한다.** Swift 6.3 은 `body` 밖의 `@ViewBuilder` helper·
  동기 클로저를 nonisolated 로 검사해, `@MainActor` `@Observable` store 접근이 수십 개의 오류로 연쇄된다.
  개별 프로퍼티에 `MainActor.assumeIsolated` 를 흩뿌리지 말고 UI 타입 선언 한 곳에 격리를 둔다.
  `SwiftUIIsolationTests.testEverySwiftUIViewAndAppIsMainActorIsolated` 가 새 View/App 선언 누락을 소스 스캔으로 막는다.
- **coverage profile producer와 consumer는 같은 LLVM toolchain이어야 한다.** Homebrew Swift 6.3 이 만든
  `default.profdata` 를 구형 Xcode의 `xcrun llvm-cov` 로 읽으면 `unsupported instrumentation profile format
  version` 으로 테스트 성공 뒤 게이트만 실패한다. `test-gate.sh` 는 현재 `swift` 실경로 옆의 `llvm-cov` 를
  우선하고, sibling이 없는 Apple toolchain에서만 `xcrun --find llvm-cov` 로 폴백한다.
- **배포 바이너리는 빌드 호스트 아키텍처를 따라가지 않게 명시적으로 universal 로 만든다.** v2.5.4 는
  `build-app.sh` 의 아키텍처 미지정 `swift build -c release` 가 Apple Silicon 호스트의 arm64 만 패키징해,
  README 가 지원한다고 적은 Intel Mac 에서 `bad CPU type in executable` 로 실행조차 안 됐다(#358).
  **왜 못 걸렀나:** CI·로컬 테스트·release.sh 게이트 모두 arm64 호스트에서만 돌아 결과 바이너리의 아키텍처를
  확인하는 단계가 없었다. `swift build --arch arm64 --arch x86_64` 는 xcbuild(Xcode)가 필요해 CLT 환경에서
  실패하므로, 아키텍처별 빌드 + `lipo -create` 로 합친다. 회귀 가드: `build-app.sh` 의 `lipo -verify_arch`
  와 release.sh 4/8 의 `lipo -verify_arch arm64 x86_64` 하드 게이트(릴리스는 `PTB_NATIVE_ARCH_ONLY` 금지).

## 자격증명·Keychain

- **앱 소유 keychain 항목 금지.** 앱이 만든 keychain 항목은 코드서명(cdhash)이 바뀔 때마다(로컬 재빌드·
  실사용자 매 업그레이드) 항목 ACL 이 안 맞아 접근 허용 프롬프트를 유발한다 — **no-UI 쿼리로도 이 ACL
  프롬프트는 억제 안 됨**(#58). 토큰류는 인메모리 캐시 + 파일(`~/.claude/.credentials.json`) 재취득으로
  처리하고, 앱 전용 keychain 캐시 항목을 새로 만들지 말 것.
- **자동 폴링은 Claude 키체인을 절대 읽지 마라(키체인 읽기는 사용자 동작 전용).** no-UI 쿼리
  (`kSecUseAuthenticationUIFail`/`LAContext`)는 '인증' 프롬프트만 억제할 뿐 **잠긴·미승인 login 키체인의
  '암호 입력' 다이얼로그는 못 막는다** — 실측: 캐시 만료 폴 도중 `SecItemCopyMatching` 이 13초간 블록하며
  팝업(토큰 만료 시점마다 하루 몇 회, 아침 등). self-signed 앱은 '항상 허용' 승인도 불안정. → 타이머 경로
  `fetch(allowKeychainPrompt: false)` 는 캐시+파일만 쓰고 키체인은 건드리지 않는다(`OAuthLimitsProvider`
  의 `guard allowKeychainPrompt` 가 키체인 읽기 앞에 위치). 키체인 읽기는 명시적 사용자 버튼
  (설정 갱신·팝오버 `claudeLimitsRefreshRow`, `refreshLimitTokenFromKeychain`)에서만. 파일이 유효
  토큰을 들고 있으면 매 자동 폴이 그걸 다시 읽고, 파일이 없을 때만 캐시가 버티다가 만료 후 stale.
  회귀 가드: `testAutoRefreshUsesNoPromptPathManualUsesPromptPath`. (완전 근절은 Developer ID
  notarization 으로 '항상 허용' 승인을 안정화하는 것뿐 — 신뢰된 서명 신원이라야 ACL 승인이 지속된다.
  미도입.)
- **OAuth 갱신은 "성공했다"가 아니라 "우리 요청이 규격에 맞다"로 검증해야 한다 — 스텁은 그걸 못 본다.**
  #44 가 넣은 antigravity 자동 갱신은 **단 한 번도 성공한 적이 없다.** Antigravity 의 Google 클라이언트는
  confidential client 라 refresh_token 그랜트에 `client_secret` 이 필수인데 그게 빠져 있었고, Google 은
  매번 `400 {"error":"invalid_request","error_description":"client_secret is missing."}` 로 답했다.
  `refreshGoogleToken` 은 non-200 을 전부 `nil` 로 접었고 호출부는 `try?` 로 삼켜서, 증상은 **매시간
  (= 액세스 토큰 수명 3600s) Keychain 프롬프트** 로만 드러났다. 실측 로그의 실패 간격이 정확히
  00:19 → 01:25 → 02:26 → 03:31 이었다.
  *테스트가 왜 못 걸렀나*: `testAntigravityAutoPollRenewsExpiredTokenUsingRefreshTokenWithoutKeychain`
  이 `tokenRefresher` 스텁을 주입해 **성공을 흉내냈다.** 프로덕션이 실제로 조립하는 요청 바디는
  단언 대상이 아니었다 — 스텁 테스트는 "갱신 결과를 우리가 잘 다루는가"만 답하지 "우리가 보내는 요청이
  통하는가"에는 답하지 않는다. 외부 API 호출은 **바디 조립을 순수 함수로 떼어 단언하고**
  (`makeRefreshRequest` + `testRefreshRequestCarriesClientSecret`), 실계정 parity 테스트로 한 번은
  진짜로 통과시켜 본다(`AntigravityRefreshParityTests`, `PTB_PARITY=1` 에서만).
- **갱신 실패를 한 종류로 뭉치면 네트워크 블립이 Keychain 프롬프트로 승격된다.** `Credential?` 하나로는
  "refresh token 이 죽었다(`invalid_grant`)" 와 "지금 5xx/타임아웃이다" 가 구분되지 않아, 후자에서도
  캐시를 버리고 사용자를 프롬프트 경로로 몰았다. → `AntigravityRefreshOutcome` 으로
  `credentialRejected`(재취득 필요) / `clientRejected`(secret 이 틀림 — 다음 후보) / `transient`
  (캐시 유지, 다음 폴 재시도) 를 나눈다. 회귀 가드:
  `testTransientFailureKeepsCredentialForNextPoll` (결함 주입 확인 완료).
- **프롬프트를 없애려고 만든 갱신 버튼이 매 탭마다 프롬프트를 내면 안 된다.** antigravity 사용자 동작
  경로는 유효한 refresh token 이 디스크에 있어도 곧장 Keychain 을 읽었다. 순서를 **무프롬프트 Keychain
  읽기 → 보관된 refresh token 으로 갱신 → (마지막) 프롬프트 동반 읽기** 로 둔다. 무프롬프트 읽기를
  맨 앞에 남기는 이유는 계정 전환 반영이다(#227 부류 — CLI 가 항목을 새 계정으로 덮어쓴다).
  회귀 가드: `testUserTapRefreshesBeforeReachingTheKeychain`.
- **vendor client_secret 은 저장소에 넣지 않는다 — 평문 자격증명 파일의 가치를 낮게 유지한다.**
  `antigravity-credential.json`(0600)의 refresh token 은 **회전하지 않고** 스코프에
  `https://www.googleapis.com/auth/cloud-platform` 이 들어 있다(실측). secret 이 없는 동안 그 파일은
  단독으로는 아무것도 못 하지만, 공개 레포에 secret 을 올리면 **파일 유출 = 갱신 가능한 GCP 액세스**
  가 된다. → secret 은 이미 설치된 Antigravity 바이너리에서 런타임에 읽는다
  (`AntigravityClientSecret`). 로컬 공격자에게는 보안 경계가 아니며(같은 바이너리를 읽으면 된다)
  **유출된 파일 하나의 가치**만 낮추는 조치다 — 그 이상을 주장하지 않는다.
  바이너리 안에서 secret 두 개가 **구분자 없이 맞닿아** 있어 탐욕적 매칭은 둘을 한 덩어리로 삼킨다 →
  접두사마다 고정 28바이트로 끊는다(`testExtractsBothAdjacentSecrets`, 결함 주입 확인 완료).
  어느 쪽이 우리 client_id 의 짝인지는 **Google 의 `invalid_client` 응답으로 고른다** — 바이너리 내
  인접 문자열로 추정하면 다음 릴리스에서 조용히 깨진다.
- **form 바디 값에 `.urlQueryAllowed` 를 쓰면 안 된다 — 구분자를 통과시킨다.** 그 집합은
  `+`·`=`·`&`·`/` 를 이스케이프하지 않는다. 쿼리 문자열에서는 합법이지만
  `application/x-www-form-urlencoded` 바디에서는 `+` 가 공백으로 디코드되고 `=`·`&` 는 필드
  구분자다 — 그런 문자가 든 값은 **조용히 다른 값으로** 전달된다. Google 의 refresh token·
  client_secret 이 base64url 계열이라 지금은 실제로 안 깨지지만, 값의 문자 집합에 기대는 인코딩은
  계약이 아니라 우연이다. → `FormURLEncoding.value` 하나로 모으고 unreserved(RFC 3986)만 남긴다.
  발견 경로가 시사적이다: 폐기 요청의 *요청 조립* 을 순수 함수로 떼어 단언을 쓰다가 드러났다.
  게이트 뒤 네트워크 코드는 스위트가 한 줄도 실행하지 않으므로, 조립을 꺼내지 않았으면 갱신 경로에
  1년을 더 있었을 결함이다. 회귀 가드: `testRefreshBodyEscapesFormDelimiters`·
  `testRevokeRequestMatchesGoogleRevokeSpec`(둘 다 결함 주입 확인 완료).
- **폐기는 서버가 확인한 뒤에만 로컬을 지운다.** 순서를 뒤집으면(먼저 지우고 호출) 실패 시 사용자는
  재시도 수단을 잃고, 서버의 토큰은 살아 있는 채로 "정리됐다" 고 오해한다 — 보안 기능이 정확히
  반대 결과를 만든다. 회귀 가드: `testServerRejectedRevokeKeepsLocalCredential`.
- **모르는 나이를 지어내지 않는다.** `obtainedAt` 이 없던 기존 자격증명에 갱신 시점의 날짜를 찍으면
  몇 달 된 토큰이 "0일째" 로 보인다 — 그 숫자를 보고 폐기 주기를 정하려던 사용자에게 **폐기를
  미루는 방향** 으로 틀린 정보다. nil 은 nil 로 두고 "시작일 미기록" 으로 표시하며, 첫 재로그인
  때 정확해진다. 회귀 가드: `testLegacyCredentialAgeStaysUnknownRatherThanFabricated`.
- **평문 자격증명은 백업·디렉터리 권한까지가 노출면이다.** 앱 소유 Keychain 항목 금지(위 항목) 때문에
  자격증명은 Application Support 평문 0600 으로 산다. 그 결정은 유지하되 `~/Library/Application
  Support` 가 **TCC 게이트가 없고 Time Machine 기본 대상**이라는 점은 따로 막는다 —
  자격증명 파일만 `isExcludedFromBackup`, 상태 디렉터리는 0700(`CredentialFileProtection`).
  디렉터리를 통째로 백업 제외하면 안 된다 — companion 상태·한도 히스토리는 복원돼야 할 사용자 데이터다.
- **Claude Keychain '항상 허용'은 ACL 리셋으로 유지되지 않는다 — 비간섭 상시 `(?)` 도움말로 세션 키 등록을 유도.**
  macOS 의 `security add-generic-password -U` 동작상 Claude CLI 가 토큰을 갱신할 때마다 기존 항목의 ACL(항상 허용)이
  날아간다. 사용자가 시스템 창에서 '항상 허용'을 눌렀음에도 다음 번에 또 암호를 묻는 것은 앱 버그가 아닌 macOS+CLI 한계이므로,
  시끄러운 팝업 배너 대신 `한도 (공식)` 헤더 옆의 은은한 `(?)` 팝오버 및 설정 세션 키 입력란으로의 원클릭 바운스(#275)를 통해
  키체인 사용자에게는 0% 노이즈를 유지하면서도 세션 키 우회로를 친절히 안내한다.
- **Claude 의 `refreshToken` 은 보이지만 우리가 쓰면 안 된다 — 갱신 시 회전되어 Claude Code 를 깨뜨린다.**
  키체인 항목(`claudeAiOauth`)에는 `accessToken`(수명 ~5h) 옆에 `refreshToken`·`refreshTokenExpiresAt`
  (~15일)이 함께 들어 있다. "그걸로 갱신하면 키체인 접근이 5시간마다 → 15일마다로 줄겠다"는 발상이
  자연스럽게 나오는데, **하면 안 된다.** Claude Code 바이너리 확인: 갱신은
  `POST {baseURL}/v1/oauth/token`(`grant_type=refresh_token`, `client_id`)이고 응답 처리 함수가
  `ltu(e,t) → { refreshToken: t.refreshToken, … }` 로 **저장된 refreshToken 을 응답의 새 값으로 교체**한다.
  즉 회전한다. 외부 앱이 대신 갱신하면 Claude Code 의 키체인 사본이 죽은 토큰이 되어 **재로그인**을 요구한다.
  피하려면 남의 자격증명 저장소에 write 해야 하는데 그건 위 '앱 소유 keychain 항목 금지' 가 막는 영역이다.
  **Antigravity 와 다른 이유가 여기 있다** — Google 은 회전하지 않아서 `AntigravityTokenCache` 가
  `refreshToken: refreshToken` 으로 기존 값을 그대로 재사용한다(`refreshGoogleToken`). 두 프로바이더의
  토큰 규약이 다른 것이지 Claude 쪽 구현 누락이 아니다.
  반대로 Antigravity 는 이 갱신을 **자동 경로에서도** 써야 한다 — 토큰 파일 없이 수동 갱신으로 키체인에서
  받은 자격증명은 메모리에 refresh token 을 들고 있는데, 자동 폴이 만료만 보고 `keychainInteractionNotAllowed`
  를 던져 한도가 ~1시간 뒤부터 수동 클릭 전까지 stale 이었다(#415). 회귀:
  `testAutoPollRefreshesAnExpiredKeychainCredentialWithoutKeychain`.
  **확실도:** 회전은 "Claude Code 가 응답의 토큰으로 교체 저장한다"에서 추론한 것이고 실제로 갱신을
  걸어 확인하지는 않았다 — 틀렸을 때의 대가가 사용자의 주 도구 로그인 파손이라 시험 자체를 하지 않았다.
  판단 근거는 확률이 아니라 비대칭이다: **잘 돼야 #241 세션 키가 이미 더 완전하게 주는 것(간격 축소 vs
  프롬프트 제거)의 열화판이고, 잘못되면 Claude Code 가 깨진다.**
  같은 맥락에서 기각된 것: **사용자 경로에 무프롬프트 선시도를 덧대는 것**(Antigravity 방식). ACL 이
  승인돼 있으면 프롬프트 쿼리도 조용히 통과하고, 미승인이면 무프롬프트는 실패해 결국 프롬프트를 띄운다 —
  두 경로의 결과가 같아 얻는 게 없다. 패턴이 다른 프로바이더에 있다는 것만으로 이식하지 마라.
- **Antigravity 자격증명이 지속되지 않던 결함 — 영속 저장과 `refreshToken` 자동 갱신으로 해결.**
  Antigravity 공식 한도는 최초 갱신 후 1시간이 지나면 stale 로 떨어지고, 앱을 재시작하면 한도가 사라져
  매번 수동 갱신을 눌러야 했다("creds do not stick").
  **원인 (4가지 누적):**
  1. `AntigravityTokenCache` 가 인메모리에만 토큰을 보관해 앱 재시작마다 자격증명이 증발.
  2. Google OAuth 액세스 토큰은 약 1시간 후 만료되는데, 자동 폴(`allowKeychainPrompt: false`)이
     `refreshToken` 이 메모리에 있어도 사용하지 않고 `keychainInteractionNotAllowed` 를 던짐.
     Google `refresh_token` 은 키체인을 전혀 건드리지 않고 `https://oauth2.googleapis.com/token` HTTPS
     호출만 수행하므로 자동 폴에서도 안전하며, 회전하지 않는 장기 토큰이다.
  3. `fetch()` 에러 처리에서 403까지 `invalidate()` 로 보내 캐시와 `refreshToken` 을 통째로 지움
     (403 은 자격증명 만료가 아니라 계정 티어 문제임에도 파기).
  4. `readTokenFile` 이 토큰 객체 포맷을 파싱하지 못함.
  → **해결:**
  1. `SessionKeyStore` 와 동일하게 `AppStatePaths.directory().appendingPathComponent("antigravity-credential.json")`
     에 0600(소유자 전용) 평문 JSON 으로 자격증명(`accessToken`, `refreshToken`, `expiresAt`)을 영속.
  2. 자동 폴(`allowKeychainPrompt: false`)에서 토큰 만료 시 `refreshToken` 이 있으면 네트워크로
     자동 갱신하여 키체인 접근 없이(`KeychainReader.queryCount == 0`) 최신 상태를 유지.
  3. 사용자 동작 경로(`allowKeychainPrompt: true`)에서는 키체인을 읽어 새 자격증명을 캐시 및 파일에 갱신.
  4. 401 에서만 토큰 갱신을 시도하고 403 은 자격증명을 파기하지 않음.
  가드: `testAntigravityAutoPollRenewsExpiredTokenUsingRefreshTokenWithoutKeychain`,
  `testAntigravityRestoresPersistedCredentialOnLaunch`,
  `testAntigravityExpiredTokenWithoutRefreshTokenFailsSilentlyOnAutoPoll`,
  `testAntigravityInvalidateClearsPersistentStore`,
  `testAutomaticPathNeverQueriesTheKeychain`, `testManualPathDoesQueryTheKeychain`.
- **인메모리 토큰 캐시는 만료만 보면 안 된다 — 원본 파일이 다른 유효 토큰으로 바뀌었는지도 본다.**
  `/login` 으로 계정을 갈아타면 `~/.claude/.credentials.json` 이 새 토큰으로 덮이지만, 캐시가 옛
  토큰의 `expiresAt` 까지 그걸 무시하면 공식 5h/주 바가 이전 계정에 붙고 컴패니언 EXP 만 로컬
  jsonl 로 계속 오른다(#227). 자동 폴은 키체인을 안 읽으므로 **파일 peek 를 캐시 히트보다 앞에**
  둔다. 파일이 없거나 `"claudeAiOauth": null` 이면 캐시를 유지(로그아웃·`CLAUDE_CONFIG_DIR` 잔여
  파일 — 기존 `credentialsFileIsAccountOAuthMissing` 과 같은 이유). 같은 부류: Antigravity
  `jetski-standalone-oauth-token` 은 파일 로드 시 `expiresAt=nil` 이라 캐시가 만료로 풀리지 않는다.
  회귀: `testClaudeAutoPollPicksUpInPlaceAccountSwitch`·`testAntigravityAutoPollPicksUpTokenFileSwitch`.
  캐시-우선 early return 을 되돌리면 이 두 테스트가 실패해야 한다.
- **파일이 없는 Keychain-only 설치는 사용자 갱신도 만료만 보면 이전 계정에 붙는다.** #227 은
  파일이 새 유효 토큰으로 덮이는 경우를 고쳤다. 파일이 없으면 같은 메모리 캐시가 남고, 같은 Team 의
  다른 메일은 401 을 안 주므로 invalidate 경로에 안 들어간다. Refresh 를 눌러도 Keychain 을 안 읽고
  로그는 "keychain"이라고 남긴다(#300). 사용자 동작(`allowKeychainPrompt: true`)만
  `bypassCache: true`. 자동 폴은 그대로 캐시 — 키체인 다이얼로그를 되살리면 #210 이 돌아온다.
  같은 한 줄: `AntigravityRateLimitsProvider.fetch`. 회귀:
  `testManualRefreshRereadsKeychainWhenCachedTokenIsStillValid`. `bypassCache` 를 빼면
  Authorization 이 `token-account-a` 로 남고 Keychain 조회가 0 이다.
- **`kSecMatchLimitAll` 과 `kSecReturnData` 는 같이 못 쓴다 — macOS 가 errSecParam(-50) 으로 거절한다.**
  "서비스에 항목이 여럿일 수 있으니 전부 받아서 유효한 걸 고르자"는 발상 자체는 옳지만(#229), 한 번의
  `SecItemCopyMatching` 으로 *모든 항목의 데이터*를 받는 쿼리는 **파라미터 단계에서** 거절된다. 항목이
  없어서가 아니라 조합이 무효라서라, ACL 승인·항목 존재·재로그인 어느 것으로도 우회되지 않는다.
  결과는 조용한 전면 실패였다 — Keychain 에만 자격증명이 있는 사용자(파일 `~/.claude/.credentials.json`
  없음)는 수동 갱신을 눌러도 `keychainUnavailable(-50)` 만 나고 공식 한도가 **영구히** 안 떴다.
  → 두 단계로 나눈다: ① `kSecMatchLimitAll` + `kSecReturnAttributes` 로 `acct` 목록만 열거
  ② 계정마다 `kSecMatchLimitOne` + `kSecReturnData` 로 단건 조회. 계정 속성을 못 얻으면 스코프 없는
  단건 읽기로 폴백한다(항목이 하나뿐인 흔한 경우).
  **5-whys(왜 못 걸렀나):** 테스트가 `extractDataItems(from:)` 라는 순수 파서만 합성 배열로 검증했다.
  결함은 그 함수가 아니라 **그 함수에 값을 넘겨주는 쿼리**에 있었고, `SecItemCopyMatching` 은 테스트
  경로에 아예 없었다 — 결함 트리거와 다른 경로로 통과하는 전형이다. 딕셔너리 모양만 단정하는 테스트도
  같은 이유로 부족하다: 어떤 키 조합이 무효인지는 **Security 프레임워크만 안다.**
  가드: `testKeychainQueriesAreAcceptedBySecurityFramework` — 존재하지 않는 서비스명(매칭 0건이라
  ACL·프롬프트에 안 닿음)으로 프로덕션 쿼리를 실제 API 에 던져 `errSecParam` 이 아님을 단정한다.
  기대값이 "성공"이 아니라 **"파라미터가 유효하다"(`errSecItemNotFound`)** 인 게 요점이다.
  `kSecMatchLimitAll` 을 데이터 쿼리에 되돌리면 이 테스트가 빨개진다(주입 확인 완료).
- **앱 소유 keychain 항목 — 대안 4가지가 모두 막혀 있다(2026-08-30 스파이크). 다시 제안하기 전에 여기부터 읽을 것.**
  위 #58 항목의 근거는 "cdhash 가 바뀌어서"인데, **그 전제 자체는 틀렸다**: 인증서로 서명된 빌드의
  지정요구(DR)는 `identifier … and certificate leaf[subject.CN] = …` 라 cdhash 를 포함하지 않는다
  (Apple Development·자체서명 `PokeTokenBar Local` 둘 다 실측 확인). 그런데도 **결론은 그대로 유지된다** —
  이유가 다를 뿐이다. 넷 다 확인했다:
  1. **데이터보호 키체인(프롬프트 자체가 없는 경로)은 릴리스 빌드가 못 쓴다.** `build-app.sh` 의
     codesign 에 `--entitlements` 가 없어(의도된 것 — `dev-deploy.md` 의 CloudKit 크래시 항목) 릴리스
     번들에는 자격증명이 전혀 없다. application-identifier 없이 `kSecUseDataProtectionKeychain` 는
     `errSecMissingEntitlement`.
  2. **외부 도구가 만든 레거시 항목을 앱이 조용히 읽을 수 없다.** 실측: 앱과 같은 신원으로 서명한
     바이너리를 `-T` 로 지정해
     `security add-generic-password -s … -T <서명된 바이너리>` 로 항목을 만든 뒤 그 바이너리가
     no-UI 로 조회하자 **120초+ 블록하며 SecurityAgent 다이얼로그**가 떴다
     (`kSecUseAuthenticationUI=fail` + `LAContext.interactionNotAllowed` 를 다 걸고도). 즉 `-T` 로 추가한
     항목은 사용자가 직접 누른 '항상 허용' 과 **동등하지 않다**. 자동 폴 경로에서 이 블록은 허용 불가다.
  3. **앱이 자기 항목에 토큰을 복사해 둬도 문제가 안 풀린다.** 복사본도 16시간 뒤 만료되고, 새 토큰은
     Claude 항목에서만 오는데 그 읽기는 사용자 동작 전용이다 — 만료 트레드밀이 옮겨갈 뿐이다.
  4. 그래서 **파일 미러가 현재로선 최선의 절충**이다(0600 · Time Machine 제외 · refreshToken 미포함).
     파일 미러가 동작하는 이유는 `/usr/bin/security` 가 **사용자가 '항상 허용' 을 누른** 신뢰 항목으로
     Claude 자격증명을 조용히 읽기 때문이다 — (2)의 `-T` 항목과 결정적으로 다른 지점.
- **세션 키로 갈아타지 않고 파일 미러를 유지한다 (2026-08-31 결정 — 다시 제안하기 전에 읽을 것).**
  업스트림 #241 의 claude.ai 세션 키 경로는 Keychain 을 아예 안 건드리고 자동 폴링으로 갱신된다 —
  외부 미러가 하던 일을 퍼스트파티로 해준다. 그래서 "미러를 지우자"가 자연스러워 보이는데,
  **보관 형태가 같다**: `SessionKeyStore` 도 Application Support 평문 JSON(0600)이고, 앱 소유 Keychain
  항목 금지(#58)를 같은 이유로 따른다. 평문 자격증명 파일이 *사라지는* 게 아니라 *바뀌는* 것이다.
  - 미러가 든 것: Claude Code **액세스 토큰** — 약 16시간 만료, refreshToken 미포함. 유출돼도 자연 소멸.
  - 세션 키가 든 것: **claude.ai 세션 쿠키** — 수개월 유효, 웹앱 전체 권한. 유출 시 훨씬 넓고 오래간다.
  → 맞바꾸는 축은 *단순함*(launchd 에이전트·스크립트·`security` ACL 승인 제거) 대 *비밀의 수명·범위*다.
  이 기기에서는 **수명이 짧고 범위가 좁은 쪽**(미러 유지)을 골랐다. 세션 키 경로 자체는 정상이니,
  미러 운영이 부담이 되면 그때 다시 저울질하면 된다 — 다만 "더 안전해진다"는 전제로는 하지 말 것.

- **자격증명 "없음"과 "계정 로그인 없음"은 다른 안내다.** Claude Code 2.1.x 의 `Claude Code-credentials`
  항목이 MCP 서버 OAuth(`mcpOAuth`) 상태만 담고 계정 토큰(`claudeAiOauth`)은 안 담는 경우가 있다. 이때
  파싱 실패를 형식 오류로 뭉뚱그리면 "재로그인하면 된다"를 안내 못 해 한도 섹션이 원인 불명으로 사라진다.
  → `LimitsError.credentialMissingAccountOAuth` 로 구분해 재로그인 안내를 띄운다
  (`OAuthCredentialData.isAccountOAuthMissing`).
- **한도 프로바이더의 라이브 조회는 실행환경 게이트로 막는다 — 테스트의 스텁 주입에 기대지 마라.**
  `UsageStore.init` 의 프로바이더 기본값이 *실물*이라, 스텁을 주입하지 않은 테스트 구성은 진짜
  프로바이더를 쓴다(`AntigravityRateLimitsProviderTests` 는 antigravity 만 주입하고 claude 는 기본값).
  무프롬프트 경로가 키체인을 안 읽어 무해해 보이지만 그건 자격증명이 *파일*로 없을 때 얘기다 —
  `~/.claude/.credentials.json` 이 있는 기기(리눅스 Claude Code, 키체인을 파일로 미러링한 맥)에선
  그 경로가 성공해 **스위트가 사용자 실계정 토큰으로 usage·profile endpoint 를 친다**. 파일 없는
  기기에선 조용히 실패해 오래 안 보였다(스위트는 계속 초록 — 전형적 false confidence).
  → 게이트는 **네트워크 경계**에 둔다(`fetchStatus`, 그리고 Antigravity 의 `refreshGoogleToken` —
  토큰 재발급도 별개의 외부 호출이다): `guard AppEnv.isBundledApp || AppEnv.isParityRun`.
  `OpenCodeGoLimitsProvider` 에만 있던 게이트를 claude·antigravity 로 확장한 것이고, 새 한도
  프로바이더도 같은 규약을 따른다.
  **`fetch` 진입부(토큰 취득 앞)에 두면 안 된다** — 처음에 그렇게 넣었다가
  `KeychainAutoPathTests.testManualPathDoesQueryTheKeychain` 이 깨졌다. 사용자 경로의 키체인 조회가
  0 이 되면 짝인 자동경로 단언이 "아무도 키체인을 안 읽는다"로도 만족돼 #210 가드가 공허해진다.
  즉 **막을 것은 자격증명 읽기가 아니라 나가는 호출**이다. 두 계약이 충돌하는 것처럼 보이면
  경계를 옮겨서 둘 다 만족시킨다.
  회귀 가드: `LiveCredentialCallGateTests` — 프로바이더별 2건 + 소스 스캔
  (`testEveryNetworkingLimitsProviderIsGated`)으로 *다음* 프로바이더의 누락까지 막는다.
  스캔은 **주석 줄을 제외**한다 — 주석 처리된 guard 를 통과시키면 그 스캔은 아무것도 지키지 않는다
  (결함 주입 검증에서 실제로 통과시켰다).

- **⌘, 가 빈 창을 띄웠다 — 설정 화면이 팝오버 안에만 있는데 `Settings` 씬이 단축키를 가져간다.**
  SwiftUI `App` 은 Scene 을 최소 하나 요구해서 `Settings { EmptyView() }` 를 뒀는데, macOS 가 거기에
  ⌘, 를 고정 연결한다. 눌러도 아무것도 없는 창이 떴다(사용자 보고 2026-09-02). 씬을 없앨 수는 없다 —
  다른 최소 씬은 *실제* 창을 띄워 더 나쁘다. → 앱 메뉴의 그 항목을 우리 액션으로 돌려 팝오버의 설정
  화면을 연다(`SettingsMenuItem.retarget`).
  함정 둘, 둘 다 실측으로 드러났다:
  ① **셀렉터로만 찾으면 못 찾는다.** SwiftUI 가 만든 항목은 `showSettingsWindow:` 도
  `showPreferencesWindow:` 도 아니었다. 항목이 눈앞에 있는데 조용히 폴백으로 떨어졌다.
  → 셀렉터 우선, 실패 시 **⌘, 키 조합** 으로 찾는다. 우리가 가로채려는 계약이 곧 그 키다.
  (제목 매칭은 애초에 답이 아니다 — "설정…"으로 번역돼 한국어 시스템에서만 실패한다.)
  ② **리타깃 시점은 첫 활성화다.** `.accessory` 앱의 메인 메뉴는 앱이 처음 활성화될 때 만들어져
  `applicationDidFinishLaunching` 과 그 다음 런루프에는 아직 없다 →
  `applicationDidBecomeActive` 에서 돌린다.
  회귀 가드: `SettingsMenuItemTests`(결함 주입 확인 완료).
  **후속(upstream #448 동기화):** upstream 은 `Settings` 씬을 `_EmptyScene()` 으로 바꿔 실행·재실행
  때 프레임워크가 여는 빈 창까지 없앴다. 그러면 시스템 ⌘, 항목도 사라지므로 포크는 리타깃 대신
  `SettingsMenuItem.install` 로 앱 메뉴에 자기 ⌘, 항목을 넣는다(있으면 리타깃). 창을 닫고 팝오버를
  열던 폴백 브리지는 씬이 없어져 도달 불가라 제거했다.

## 로그 잡음

- **폴마다 반복되는 상태 줄은 회전으로 진단 이력을 밀어낸다.** 실측 2026-08-30: 로그 9,093줄 중
  미설치 프로바이더의 `phase1 recv id=<id> today=nil err=none`·`codex limits skipped`·
  `antigravity limits unavailable` 류가 507회씩 반복돼 약 60%를 차지했다. `AppLog` 는 2MB 에서
  1세대 회전이라(`maxBytes`), 이 잡음이 정작 필요한 "장애 직전 컨텍스트"를 밀어낸다 — 회전이 잦아
  이력이 사라지던 것은 이미 알려진 문제였는데 원인의 다수가 이 반복 줄이었다.
  → `AppLog.writeIfChanged(key:_:repeatAfter:)`. 판정은 `LogRepeatSuppressor`(순수)에 두고
  `AppLog` 는 잠금만 책임진다 — `AppLog.write` 는 `swift test` 에서 no-op 이라 파일로 검증할 수 없다.
- **억제는 상태 *전이* 를 절대 삼키면 안 된다.** 메시지가 달라지면 즉시 기록한다. 같은 상태가
  길게 이어져도 `repeatAfter`(기본 1시간)마다 한 번은 남긴다 — 그게 없으면 로그가 조용한 건지
  앱이 멈춘 건지 구분할 수 없다. 회귀 가드: `LogRepeatSuppressorTests`.
- **키는 프로바이더별로 나눈다.** 한 키로 묶으면 한 프로바이더의 변화가 다른 프로바이더의 억제를
  풀어 잡음이 그대로 돌아온다(`testKeysAreIndependent`).
- **값이 매 틱 변하는 줄에는 쓰지 마라**(토큰 수·합계). 억제가 걸리지 않아 이득 없이 잠금만 든다.

## 외부 API 가정

- **Antigravity 공식 한도 403 은 "계정 요금제" 문제다 — 무료 tier 면 안 나오고, AI Pro 로 올리면 나온다
  (2026-08-31 실측). 이 항목은 세 번 틀린 끝에 확정된 것이라, 다시 파기 전에 끝까지 읽을 것.**
  - `v1internal:retrieveUserQuotaSummary` 가 403 + "You do not have a valid license of this product"
    를 돌려주면 **말 그대로 그 계정에 라이선스(유료 tier)가 없다는 뜻**이다. 사용자가 free tier 에서
    **AI Pro 로 업그레이드하자 즉시 정상 동작**했다:
    `antigravity limits refreshed [Gemini Models: gemini-weekly=0.0%, gemini-5h=0.0% | Claude and GPT models: …]`.
  - **틀렸던 해석들**(같은 길로 다시 가지 말 것): ① "CLI 자격증명이라 안 된다" — CLI 가
    `retrieveUserQuotaSummary` 를 호출하지 않는 건 사실이지만 **권한과는 무관**했다. ② "IDE 를 깔면
    된다" — IDE 설치만으로는 안 됐다. ③ "소비자 계정용 quota API 가 없다" — 있다. 요금제 문제였다.
  - **가장 뼈아픈 지점: 답은 이미 수집한 진단 출력 안에 있었다.** 프로브가
    `currentTier(id=free-tier …)` 와 `allowedTiers …(id=standard-tier, description=Unlimited …)` 를
    그대로 찍어 줬는데, "quota 수치가 없다"만 보고 티어 필드를 '마케팅 문구'로 치부했다.
    → **프로브가 "찾던 값이 없다"고 나오면, 같은 응답의 *식별자* 필드가 질문 자체를 다시 정의하는지
    본다.** 없는 것만 보고 있는 것을 지나치기 쉽다.

- **모르는 응답의 스키마는 값이 아니라 키만 로그로 확인한다.** 이 조사의 두 단계 모두 진단 로그로
  풀렸다(403 본문 → 라이선스 문구, 키 구조 → quota 필드 부재). 값을 통째로 남기면 계정·프로젝트
  식별자가 함께 남으므로, 포함 필드는 **화이트리스트**로 고정한다(제외 목록은 새 필드가 생기면 샌다).
  진단 코드는 답이 나오면 **제거한다** — 이 두 프로브(#34·#35)는 그렇게 들어왔다 나갔다.

## HTTP 상태 해석

- **401 과 403 을 같이 묶지 마라 — 안내가 달라진다.** 401 은 "인증 안 됨"(재로그인이 답), 403 은
  "인증은 됐고 이 메서드를 쓸 권한이 없음"(재로그인으로 안 풀림)이다. 둘을 `authExpired` 하나로
  묶으면 고쳐지지 않는 조치를 사용자가 반복한다. 실측 2026-08-31: Antigravity **CLI** 자격증명으로
  `v1internal:retrieveUserQuotaSummary` 를 부르면 403 이고(CLI 는 이 메서드를 아예 호출하지 않는다 —
  IDE 전용), 그 결과 "세션 만료, 재로그인" 안내가 영구 표시됐다.
  → `updateAuthExpired`·antigravity catch 모두 **401 에서만** 만료로 판정.
  회귀 가드: `testLimitsAuthExpiredNotSetOn403`, `testAntigravityAuthExpiredSetOn401ButNotOn403`.
  **Upstream diverges here (#502, synced 2026-12):** upstream refreshes the token and drops the stored
  credential on a quota 403 that survives the project retry. The fork keeps refreshing on 401 only — a
  403 here is the licence answer above, and wiping the credential for it forces a Keychain re-read for
  nothing. `testQuota403AfterFallbackSurfacesWithoutTokenRefresh` replaces upstream's refresh-on-403
  test (a refresh on 403 fails it, checked by injecting it). Re-check this on every upstream sync that
  touches `AntigravityRateLimitsProvider.fetch`.
- **만료 안내가 재시도 수단을 가리면 막다른 길이 된다.** `PopoverView` 는 `authExpired` 일 때
  갱신 행 **대신** 안내를 그린다. 플래그는 성공해야만 풀리는데 CLI 사용자는 성공할 수 없어,
  사용자가 스스로 빠져나올 방법이 없었다. 상태 플래그를 세울 땐 "이 상태에서 사용자가 할 수 있는
  행동이 남아 있나"를 함께 본다.
- **실패 원인은 상태코드가 아니라 본문에 있다.** 401/403 본문을 잘라서라도 남긴다
  (`antigravity limits http 403: …`). 안 남기면 원인 추적이 남의 로그 고고학이 된다 — 이 건도
  `~/.gemini/antigravity-cli/log` 를 뒤져 "CLI 는 그 메서드를 호출하지 않는다"를 알아냈다.
  자격증명은 요청 헤더에 있지 응답 본문에 없으므로 본문 기록은 안전하다.

## 폴링 주기

- **사용자 설정 주기로 외부 endpoint 를 두드리지 마라.** `refreshInterval`(1~15분)은 *로컬 파일 스캔*
  주기인데 한도 조회가 같은 틱에 묶여 있어, 2분으로 두면 비공식 endpoint 를 2분마다 호출해 429 가
  반복됐다(실측 2026-08-30: `rate-limited: backing off 300s` 연속). 사용자는 "사용량을 자주 갱신"을
  고른 것이지 "endpoint 를 자주 호출"을 고른 게 아니다 — **설정의 의미와 부작용을 분리**한다.
  → `LimitsPollCadence`(5분) 게이트를 원격 한도 프로바이더에 공통 적용.
- **429 백오프는 이 게이트를 대체하지 못한다.** 백오프는 이미 맞고 나서 물러나는 *사후* 대응이라,
  매번 한 번은 맞고 시작한다. 사전 간격 게이트와 겹쳐서 쓴다.
- **간격은 시도(성공·실패 무관) 기준으로 센다.** rate limit 은 요청 수를 세지 성공 수를 세지 않는다.
  성공 기준으로 재면 실패가 이어질 때 무제한으로 재시도한다.
- **같은 판정을 프로바이더마다 새로 만들지 마라.** OpenCode Go 에만 있던 `opencodeGoPollInterval`
  (동일한 5분·시도 기준)을 claude·antigravity 가 공유하지 않아 두 프로바이더가 그대로 노출돼 있었다.
  공용 `LimitsPollCadence` 로 합쳤다 — 한쪽만 고쳐지고 다른 쪽이 남는 게 이 부류의 재발 경로다.
- **사용자 동작 경로는 간격을 우회하되 시도 시각은 기록한다.** 우회만 하고 기록을 빼면 누른 직후의
  자동 폴이 같은 endpoint 를 즉시 다시 호출한다.
- **업스트림 동기화로 들어온 원격 한도 fetch 는 이 게이트를 모른다 — 동기화 때마다 전수 확인한다.**
  업스트림 #327(Claude 다중 계정)·#273(Cursor 한도)을 머지하자, 기본 계정은 5분 게이트를 지나는데
  추가 계정 폴더와 Cursor 는 매 스캔마다 endpoint 를 호출했다(2026-09-25 동기화). 텍스트 충돌이 없어
  머지는 조용했고, 드러난 신호는 업스트림 테스트가 **포크의 게이트에 막혀** 실패한 것뿐이었다(연속
  `refresh()` 가 기본 계정을 1회만 조회). 같은 동기화에서 Cursor 프로바이더는 `AppEnv.isBundledApp`
  게이트도 없이 `swift test` 에서 사용자 Cursor 로그인으로 `api2.cursor.sh` 를 칠 수 있었는데, 그쪽은
  `LiveCredentialCallGateTests` 소스 스캔이 잡았다. 간격 게이트엔 그런 스캔이 없다. 규칙: 동기화 후
  `grep -n "func refresh.*Limits" UsageStore.swift` 로 원격 fetch 를 열거해 각각 `LimitsPollCadence`
  (계정·폴더별 키)를 지나는지 확인한다. 업스트림 테스트가 "연속 폴링 = 매번 조회"를 가정하면 테스트 쪽에
  `remoteLimitsPollInterval: 0` 을 넣는다 — 게이트를 빼지 않는다. 가드:
  `testAutomaticPollsRespectTheCadenceForEveryFolder`·`testAutomaticCursorPollsRespectTheCadence`.

## 네트워크 서비스 노출

- **LAN 에 여는 서비스는 "로컬 바인딩"이 아니라 인증으로 막는다.** `PhonePayloadServer` 는
  `NWListener(using: .tcp)` 라 **모든 인터페이스**(`*:7845`)에 바인딩되고 Bonjour(`_poketokenbar._tcp.`)로
  광고까지 해, 같은 네트워크(카페·호텔·컨퍼런스)의 누구나 발견해서 사용량·한도·플랜·도감을 읽을 수 있었다.
  루프백 바인딩은 해법이 아니다 — 폰이 LAN 에서 붙는 것이 이 기능의 존재 이유다. → 페어링 코드
  (`PhonePairingCode`, 32^8) + `Authorization: Bearer`. 판정은 `PhoneRequestRouter` 로 **순수 함수 분리**:
  `NWConnection` 에 묶인 `handleRequest` 안에 두면 인증 분기를 테스트할 방법이 없다.
- **빈 비밀은 모든 요청을 통과시킨다.** 코드가 아직 생성되지 않았거나 저장소에서 빈 문자열로 읽히면
  `"" == ""` 로 인증이 열린다. `isAuthorized` 는 `pairingCode.isEmpty` 를 **먼저** 거절한다.
  회귀 가드: `testEmptyPairingCodeRejectsEverything`.
- **비밀은 init 에서 생성했으면 그 자리에서 영속화한다.** Swift 의 `didSet` 은 init 대입에 안 돈다 —
  `UsageStore.init` 에서 생성만 하고 `defaults.set` 을 빼면 매 기동마다 코드가 바뀌어 폰이 영구히 401 이 된다.
- **`Access-Control-Allow-Origin: *` 를 습관적으로 붙이지 마라.** 붙이는 순간 위협이 "같은 LAN 의 기기"에서
  "사용자가 방문하는 아무 웹사이트의 스크립트"로 넓어진다. 폰 클라이언트는 브라우저가 아니라 CORS 가 필요 없다.

- **다중 Keychain 항목 순회 시 사용자 계정을 최우선으로 정렬하라 — 안 그러면 항목마다 시스템 암호 프롬프트가 연쇄된다.**
  #243 에서 `errSecParam(-50)` 회피를 위해 속성 열거 후 단건 데이터 조회 루프로 바꿨는데,
  Claude Code 가 MCP OAuth 를 쓰면 `acct="unknown"` 항목이 생겨 서비스 내 항목이 2개 이상이 된다.
  macOS 의 ACL 승인은 항목(Item) 단위라 `unknown` 에 암호를 입력해도 `justinjeong` 에서 또 암호를 묻는다.
  속성 목록에서 `NSUserName()` 을 1순위, 이메일(`@`)을 2순위, 일반 계정을 3순위, `unknown` 을 최하위로 정렬해
  진짜 계정을 먼저 찌르면, 첫 조회에서 바로 유효 토큰(`claudeAiOauth`)을 찾아 루프를 끝내므로 2회차 암호 창이 원천 소멸한다.
  가드: `testPrioritizedAccountNamesPlacesCurrentUserNameFirstAndUnknownLast`·`testPrioritizedAccountNamesFullHierarchy`.

## 동시성

- **비동기 완료가 "그 사이 교체된 대상"에 착지하지 않게 하라 — 상태를 통째로 바꾸는 경로를 새로 만들면
  진행 중인 await 를 전수 점검한다.** 이 레포가 세 번 겪은 부류다(#136·#138 스프라이트, 그리고 세이브
  불러오기 중 부화). `isHatching` 같은 중복 실행 락은 *같은 작업의 재진입*만 막을 뿐, await 창에서 상태가
  **다른 주체로 교체되는 것**은 못 막는다. 방어는 두 형태 중 하나로 통일한다: ① `activeGeneration` 을
  진입 시 캡처하고 mutation 직전 재검사(`hatchCore`·`revealDitto`·`loadCurrentLine`) ② 대상을 id 로 다시
  찾아 없으면 무시(`dexChainNames` 의 `firstIndex(where: id)`). 회귀 가드는 sleep 이 아니라 신호(actor +
  continuation)로 await 지점을 정확히 잡아 재현한다 — `testImportDuringHatchDiscardsTheHatch`.
  **세대는 호출 체인에서 *가장 이른* await 앞에서 캡처하라 — 안쪽 함수에서 캡처하면 가드가 자동 통과한다.**
  딥리뷰 실측: `hatchCore` 에만 가드를 넣었더니 `hatchIfNeeded` 의 `chooseBase()` 창에 들어온 교체를 못
  막았다. `hatchCore` 는 *교체 이후*의 세대를 캡처하므로 `activeGeneration == generation` 이 항상 참이 된다
  (출발할 때 봐야 할 시계를 도착해서 보는 격). 가드를 넣을 땐 그 함수 위의 await 까지 거슬러 확인하고,
  회귀 테스트도 **그 await 를 실제로 지나는 진입점**으로 써라 — `hatch(baseID:)` 경로 테스트는
  `chooseBase()` 를 안 지나 통과하면서 아무것도 지키지 않았다(`testImportDuringSpeciesRollDiscardsTheHatch`).

## 프로세스·인스턴스

- **LaunchAgent의 등록 성공과 실행 성공은 별개다.** macOS 26.5에서 PokeTokenBar 2.5.7 자체 서명
  배포본은 `SMAppService.agent.status == .enabled`였지만, launchd가 직접 실행하면 AMFI가
  `Launch Constraint Violation`으로 프로세스를 종료했다. 수동 실행과 기존 E2E의 `open`은
  LaunchServices 경로여서 이 실패를 검증하지 못했다. 설정은 `SMAppService.mainApp`으로 등록하고
  승인이 필요할 때 로그인 항목 설정을 연다. 기존 에이전트는 새 항목이 활성화된 뒤 제거한다.
  기존 에이전트가 현재 앱을 실행했다면 앱이 갑자기 종료되지 않도록 다음 일반 실행까지 제거를 미룬다.
  새 로그인 항목은 기존 KeepAlive의 크래시 후 자동 재실행을 제공하지 않는다.
  업데이트 후에는 `open`으로 재실행한다. 기존 `kickstart`의 성공은 작업 제출 성공만 뜻해서 앱이
  뜨지 않아도 재실행 루프를 끝냈다. `LoginItemTests`와 `UpdateCheckerTests`에서 각각 마이그레이션과
  기존 작업 제출이 성공하더라도 앱 번들을 여는 경로를 검증한다.

- **로그인 실행을 LaunchAgent 로 등록하면 "등록하는 순간" 앱이 한 번 더 뜬다.** plist 의 `RunAtLoad` 는
  로그인 때만이 아니라 **에이전트가 로드되는 시점**의 실행을 뜻하고, `SMAppService.agent.register()` 가
  곧 그 로드다. 이전 구현에서는 설정 토글과 구 로그인아이템 사용자의 업데이트 첫 기동이 모두
  에이전트를 등록했다. 후자는 **사용자가 아무것도 누르지 않아도** 일어났다.
  **LaunchServices 의 중복 실행 방지를 믿지 마라** — GUI 로 여는 경로(Finder·`open`)에만 걸리고
  launchd 는 `Contents/MacOS/…` 를 직접 exec 한다. **피해는 아이콘이 아니라 상태다**: 두 인스턴스가
  `CompanionStore`·`UsageStore` 를 같은 파일에 각자 써서 저장이 last-writer-wins 가 되고, 진화·사용량이
  조용히 덮인다. 방어는 기동 지점 한 곳에서 판정하고
  (`SingleInstance` — 나중에 뜬 쪽이 물러난다) **메뉴바 항목을 만들기 전**에 둔다. 위치는
  `CrashReporter.install` **앞**이어야 한다: 뒤면 물러나는 인스턴스가 running 마커를 덮어쓰고 종료 시
  `markClean()` 이 발화해, 살아남은 쪽이 나중에 크래시해도 다음 실행이 정상 종료로 읽는다.
  물러나기 직전 로그는 `AppLog.writeAndFlush` 로 밀어낸다 — `write` 가 async 라 `terminate` 이 `exit(0)` 에
  닿으면 사라지고(실측 100회 중 42회), 그 줄이 없으면 가드 오작동("앱이 안 뜬다")과 크래시를 구별할
  단서가 없다. **대가를 함께 적어둔다: 물러나는 쪽이 launchd 소유라 살아남는 인스턴스는 워치독 밖이고,
  크래시 자동 재실행은 다음 로그인까지 꺼진다** — 메뉴바 앱은 로그아웃 없이 몇 주를 돌아 공백이 길다.
  반대 방향(먼저 뜬 쪽이 물러남)은 워치독을 즉시 지키지만 토글 직후 창이 사라져 크래시처럼 읽힌다.
- **프로세스 나이를 `NSRunningApplication.launchDate` 로 재지 마라 — launchd 가 exec 한 프로세스에선 nil 이다.**
  그 값은 LaunchServices 가 띄운 프로세스에만 기록된다. 하필 물러나야 할 쪽이 launchd 가 띄운
  인스턴스라, launchDate 로 판정하면 **가드가 통째로 무효인데 테스트는 전부 통과한다**(실측: 로그인
  에이전트가 띄운 인스턴스는 `launchDate == nil`, 같은 pid 의 `p_starttime` 은 정상). 커널
  `p_starttime`(`sysctl` `KERN_PROC_PID`)은 두 경로 모두에 남고 프로세스 간 비교도 성립한다.
  일반화: **판정을 순수 함수로 뺐어도 그 함수에 들어가는 입력이 무테스트면 결함은 입력 쪽에 산다** —
  입력을 읽어내는 층에도 가드를 따로 둔다. 회귀 가드: `SingleInstanceTests` 의 판정 8건 + 입력 3건
  (`testProcessStartTimeIsReadableForTheCurrentProcess`·`…IsPlausible`·`…IsNilForAnUnknownProcess`).
  시작 시각을 못 읽거나 같으면 아무도 물러나지 않는다 — 아이콘 하나 더 뜨는 것보다 둘 다 사라지는 쪽이 나쁘다.
- **async logger 는 exit 경로의 로거가 아니다.** `AppLog.write` 는 백그라운드 큐에 넣고 바로 돌아온다.
  같은 턴에 호출자가 `exit()` 에 닿으면 그 줄은 자주 사라진다(실측 100회 중 42회). 마커 파일처럼
  동기인 반쪽만 남으면 로그는 세션이 항상 비정상 종료된 것처럼 읽히고, **줄이 없다고 분기가 안 돈
  증거로 쓰면 안 된다**. `willTerminate` 의 `CrashReporter.markClean`(`clean shutdown`)과 중복 인스턴스
  yield 가 그 자리 — 둘 다 `writeAndFlush`(`queue.sync {}`). 판정은 주입된 sink 로 고정한다
  (`AppLogTests`) — `write` 는 `AppEnv.isBundledApp` 가드라 프로덕션 로그를 여는 테스트는 수정
  여부와 무관하게 통과한다. 부류 스윕: `write` 직후 `terminate`/`exit` 하는 자리를 전수하고
  `writeAndFlush` 로 묶는다. `AppLog.writeAndFlush` 는 테스트된 `backend.writeAndFlush` 를
  타야 한다 — `write()`+`flush()` 두 번째 쌍은 가드가 안 되고, `flush()` 만 빼면 스위트가
  초록인데 #174 가 다시 산다. (#174)

## 표시·UI

- **A platform control's intrinsic width can widen the whole popover column.** On macOS 27.2 the
  popover's segmented tab bar is laid out at its intrinsic width (equal segments × the widest
  label), not the proposed 332pt. Japanese tabs measured 386pt: the picker widened the column,
  `PopoverView`'s fixed 360pt frame centred it, and after switching tabs every row (tab bar,
  companion card, totals, footer) sat 27pt to the left with both edges clipped. English, Spanish,
  French, German and Russian overflowed by 6–36pt; Korean and Portuguese shrank against the
  leading edge instead (upstream #476 reports only that half). **Why it was missed:** the
  rendering tests use Korean, where the bar is too narrow to overflow; CI runs macOS 15, which
  still compresses segmented pickers; and the shift depends on layout timing (it reproduced in an
  off-screen hosting window and after tab switches in the installed app, not in every on-screen
  render), so screenshots alone gave false confidence. `.frame(width:)`, `.frame(maxWidth:)` and
  `.buttonSizing(.fitted)` do not help: the control keeps its intrinsic width inside any frame, and
  SwiftUI's segmented control always uses equal segments. `.buttonSizing(.flexible)` alone (#476)
  fixes the narrow case but leaves Japanese at 386pt.
  → `fitsPopoverColumn()` (macOS 26+: `.controlSize(.small)` + `.buttonSizing(.flexible)`) on the
  tab bar and the Pokédex / catch-log switch. Small labels fit every language (Japanese 324pt).
  Swept the other segmented pickers: Settings and Recap use `.fixedSize()` inside rows and fit.
  **Regression guard:** `PopoverSegmentedPickerWidthTests` mounts Home, Collection, Settings and
  Recap in all languages. On macOS 26+ it requires every segmented control's intrinsic width to
  fit its frame and the two full-width pickers to fit and span the column; on every OS it
  requires all segmented controls to stay inside the popover. The intrinsic check is the
  deterministic one, because the frame only shows the overflow when layout adopts it. Removing
  `.small` fails Japanese/English/Russian; removing the Collection call fails every language.
  A new language whose tab labels exceed the column fails this test before it ships.
  Compare the control's alignment rect, not its view frame: macOS 15 pads a segmented control's
  frame by 2pt per side (x=12, width 336 for the 332pt column) while macOS 27 does not, so the
  first version passed locally on 27.2 and failed every language on CI's macOS 15.

- **Floating-pet features share one click route and one bubble reservation.** Agent activity (#457)
  and pet interactions (#466) both changed the controller, hosting callbacks and sprite composition.
  Keeping either side of their conflict alone discards egg prayers or agent acknowledgement, or
  clips agent-only speech by reserving headroom only for limit alerts/hearts. Their original tests
  exercised each feature separately. Resolve the shared surface together: limit > agent done >
  agent waiting > hearts > hover/event; a plain click acknowledges agents before egg prayer or
  hatched-pet Open, while context-menu Open always opens. Keep the heart/particles attached to
  the sprite's bob modifier. `FloatingPetAgentTests` checks combined speech/headroom/event gates;
  `FloatingPetAgentWiringTests` invokes the production hosting callbacks for eggs and hatched pets.

- **초기 설정 이동은 애니메이션 완료에 의존하지 않는다.** 세션 키 만료·등록 안내에서
  `startExpanded`로 연 고급 섹션의 animated `scrollTo`가 비활성·non-key native 호스트에서
  반영되지 않았다. 원래 500ms 검사 시 clip Y는 0, 입력란의 host Y는 1483이었고, 입력 포커스만
  `NSSecureTextView`로 이동했다. 기준 버전과 최종 전체 게이트에서 재현됐지만 단독·선별 실행은
  통과해 원인을 좁히지 못했다. 호스트 크기 지정·명시적 표시·bitmap 렌더·화면 안 배치로는
  해결되지 않았고, 원래 테스트에서 애니메이션만 끈 대조 실험은 통과했다.
  → 초기 `proxy.scrollTo`는 바로 적용한다. 80ms 대기·대상 ID·상단 anchor·포커스·1회 진입 가드는
  유지하고, 사용자가 누르는 고급 섹션의 펼침 애니메이션은 바꾸지 않는다. 스윕한 컬렉션 로그의
  위치 복원은 이미 직접 스크롤하므로 대상이 아니다. 원래 `SessionKeySettingsRenderingTests`의
  500ms·viewport·슬라이더·navigation 검사를 유지한 focused 실행은 1건, 실패 0건으로 통과했다
  (1.266초). 실제 clip Y는 1312, 입력란의 host Y는 171로 화면 안에 들어왔다. `scrollTo` 한 줄만
  제거한 대조 실행은 같은 테스트의 기존 viewport 검사만 실패했다(1건, 실패 1건, 1.524초).
  재현 범위는 native 호스팅 테스트이며 설치 앱의 활성·key 팝오버에서 같은 실패를 확인한 것은 아니다.

- **화면을 if/else로 갈아 끼우면 내려간 쪽의 `@State`는 Back에서 돌아오지 않는다.** 도감 상세는
  `CollectionView`에서 격자와 포획 로그를 대신 차지한다. 그래서 Back을 누르면 `DexGridView`가 새로 만들어지고
  `page`가 0으로 돌아갔다. 3페이지에서 연 포켓몬도 Back 하면 1페이지였다. 포획 로그도 같은 분기라 스크롤이
  맨 위로 갔다. 필터는 `CollectionView`에 있어서 멀쩡했고, 페이지만 내려가는 쪽에 있었다.
  **왜 못 걸렀나:** 휠 페이징(#393)과 스프라이트→상세(#394) 테스트는 페이지 이동과 상세 진입을 따로 봤다.
  상세에서 Back으로 돌아오는 왕복 경로를 밟은 테스트가 없었다.
  → `CollectionView`가 방금 본 종(`dexReturnAnchor`)과 로그 행(`logReturnAnchor`)을 기억한다. 다시 만들어진
  격자는 그 종이 있는 페이지에서 시작한다(`DexScrollPager.page(containing:)`).
  로그는 그 행을 가운데로 스크롤한다. 앵커는 한 번만 쓴다. `LazyVStack`의 첫 `scrollTo`는 아직 안 잰 행
  높이를 추정치로 써서, 드러난 행이 측정되면 대상이 밀려 한 행 못 미친다. 그래서 측정이 끝난 뒤 한 번 더
  스크롤한다. 처음엔 한 턴(`Task.yield`) 미뤄 한 번만 스크롤했는데, 로컬은 타이밍이 맞아 통과했고 CI
  (macOS 15)에서 한 행 못 미쳐 실패했다. 스크롤을 한 번만 하도록 되돌리면 로컬에서도 실패한다.
  `scrollPosition(id:)`도 시도했지만 macOS 14 API(`anchor:` 없음)는 마지막 행을 맨 위로 올리려다 목록 끝을
  넘겨 빈 화면을 보였다.
  격자 앵커는 처음에 Back마다 썼다. 그런데 지우는 곳은 격자의 `onAppear`뿐이라, 로그로 돌아가는 Back
  (로그 행에서 열었거나 로그 세그먼트에서 Home 스프라이트로 열었을 때)에서는 남았다가 다음에 도감으로
  전환할 때 소비됐다. 그래서 Back이 격자로 돌아갈 때만 쓴다. 일회성 앵커는 소비할 화면이 확실할 때만 쓴다.
  또 처음엔 앵커를 격자의 `selectedID` 초기값으로 넣어 페이지를 계산했다. 그러자 #264 이후 화면에서 볼 수
  없던 선택 테두리와 하단 정보 줄이 Back마다 되살아났고, 스크롤만 돌려놓는 로그와도 달라졌다. 테스트가 이
  부수 효과를 "선택 유지"라는 의도된 동작으로 단언해서 리뷰에서도 못 걸렀다. 위치 복원용 값은 선택과 다른
  상태(`DexGridView.returnAnchor`)로 둔다.
  **부류 스윕:** 팝오버에서 목록→상세→Back 구조는 컬렉션 탭뿐이다. 설정과 리캡은 화면 전체를 덮고 닫으면
  Home 맨 위로 돌아오는 게 의도한 동작이라 대상이 아니다.
  **회귀 가드:** `DexBackNavigationTests`는 실제 `CollectionView`를 창에 띄우고 상세→Back 왕복 후 렌더된
  글자를 Vision으로 읽는다. 앵커 저장, 1회 소비, 로그 앵커를 각각 지우면 실패한다. 격자 앵커를 무조건 쓰게
  되돌리면 `testBackToTheLogLeavesTheGridOnItsFirstPage`가 실패한다. 앵커로 종을 다시 선택하게 하면
  `testBackFromDetailReturnsToThePageOfThatSpecies`가 하단 줄의 종 이름을 읽고 실패한다. 접근성 트리는 AX 클라이언트
  없이는 비어 있어 쓸 수 없다. Back은 AppKit `NSButton`이라 합성 마우스 다운을 보내면 추적 루프가 마우스 업을
  기다리며 멈추니 `performClick`으로 누른다. 화면 전환 직후엔 뷰 트리가 이전 화면을 히트 테스트해 누름이
  빠질 수 있어(CI), 화면이 바뀔 때까지 다시 누른다.

- **"재인증하라" 플래그는 성공뿐 아니라 "조회할 로그인이 없음"(nil) 에서도 내린다.** Cursor 401 뒤
  로그아웃·`CURSOR_USAGE_API=0` 이면 `fetch()` 가 던지지 않고 nil 을 주는데, 플래그 해제가
  `if let status` 안에만 있어 재로그인 안내가 재시작까지 남았다. 회귀:
  `testCursorAuthExpiredClearsWhenThereIsNoCursorLoginAnymore`. (#411)
- **겹치는 두 슬라이더는 서로의 순서를 지켜야 한다.** 경고(50…95)·위험(80…100) 임계가 겹쳐 경고 95 /
  위험 80 이 가능했고, 85% 창이 경고선 아래에서 "위험" 알림을 띄우며 경고 단계는 영영 발화하지 않았다.
  한쪽을 넘기면 다른 쪽을 한 칸(5) 밀고, 저장값도 로드 시 정렬한다. 회귀:
  `testWarningStaysBelowCritical`, `testStoredThresholdsLoadInOrder`. (#409)
- **한도 막대는 `LimitProgressBar`·`PaceTier.gauge` 한 경로로만 그린다.** Cursor 행이 자체
  `ProgressView(value: utilization)` 와 절대 임계색을 써서, 잔량 모드에서 라벨은 "80% 남음"인데 막대는
  20% 만 차고 색도 메뉴바·다른 탭과 달랐다. 새 행을 추가할 때 `quotaRow` 를 거치지 않으면 같은 부류가
  재발한다. 회귀: `LimitPaceTests.testEveryPopoverLimitBarFollowsTheDisplayMode`. (#407)
- **`L.t` 는 위치 인자라 옆 칸 문구를 붙여도 컴파일·자리표시자 검사를 통과한다.** 포르투갈어 칸에
  스페인어 "evolución" 이 두 곳 들어가 홈 카드에 그대로 노출됐다(#405). 같은 문구를 옆 언어에서
  복사할 때 생기는 부류라 소스 전체의 `t(` 호출을 스캔해 es/pt 전용 표지를 교차 검사한다.
  회귀: `LocalizationColumnTests`.
- **외부 응답 배열의 원소 하나가 전체 디코드를 죽이지 않게 한다.** Antigravity 쿼터의 `remaining` 은
  protobuf oneof 라 `remainingFraction` 이 빠진 bucket 이 온다. 필드가 non-optional 이라 한 bucket 때문에
  응답 전체가 throw → 모든 Antigravity 막대가 직전 값에 얼어붙었다. 빠진 bucket 은 "소진"이 아니라
  "알 수 없음"이므로 버리고 나머지는 디코드한다. 회귀:
  `testBucketWithoutRemainingFractionDoesNotDropTheResponse`. (#413)
- **Antigravity 그룹 표시명은 한 헬퍼로.** API 의 `displayName`("Gemini Models" 등)을 알림·사탕·
  펫 버블에 그대로 넣으면 앱 언어가 한국어여도 본문에 영어가 섞인다. 팝오버만 `L` 로 바꾸던
  분기를 `L.antigravityGroupTitle` 로 끌어올려 candy / `buildLimitWindows` / 팝오버가 공유한다.
  판정 축은 `gemini` · `claude|gpt|3p`(status 의 gemini/thirdParty 헬퍼와 동일). 회귀:
  `AntigravityGroupLocalizationTests`.

- **계속 쌓이는 로그는 정렬이 아니라 실제 화면 생성 비용을 검증하라.** 포획 로그의
  `ScrollView` + `VStack` 이 화면 밖까지 모든 행을 만들고, 각 `SpriteView.init` 이 동기
  `cachedImage` 를 호출했다. 268개 기록(진화 단계 이미지 579개)으로 초기 레이아웃을 재면
  이미지 조회 1,160회, 783~953ms였다. 디스크 캐시가 있어도 파일 읽기와 `NSImage` 생성은
  메인 스레드에서 반복됐다. **왜 못 걸렀나:** `testLargeDexSortPerformanceAndCorrectness` 는
  1,000개 기록의 정렬만 측정했다. 실제 데이터의 정렬·집계는 약 0.18ms라 결함 경로와 달랐다.
  → 로그만 `LazyVStack` 으로 바꾸고, `SpriteLoader` 의 동기·async 경로가 `NSImage` 객체 캐시를
  공유한다(`NSCache`, `countLimit = 64`). 키는 파일 경로로 종·일반/이로치·PNG/GIF·디렉터리를
  구분한다. 이미지 생성 실패는 이 캐시에 넣지 않고, 일반색 폴백은 일반색 키에만 둬 이로치를 가리지 않는다.
  `countLimit` 은 엄격한 메모리 상한이 아니며, 실제 프로세스 메모리 사용량은 별도로 측정해야 한다.
  **부류 스윕:** 같은 동기 로딩을 하는 아이템 아이콘에도 공유 캐시를 적용했다. 도감은 24칸 페이지,
  상점·가방은 고정된 아이템 종류별 행이라 같은 무한 증가 조건이 없고, 알 이미지는 이미 메모이즈한다.
  **회귀 가드:** `CatchLogRenderingTests` 는 실제 `CollectionView` 를 300개 기록으로 세 번 생성하고
  스프라이트 레이아웃 작업 수와 고정 높이를 검사한다. `VStack` 재주입 시 매번 1,200회로 실패했다.
  `SpriteImageCacheTests` 는 임시 파일의 생성 이미지로 객체 재사용·동시 로드·폴백·재시도를 검증하며,
  동기 캐시 히트를 제거하면 포켓몬과 아이템 테스트가 모두 실패한다. 외부 이미지나 실제 세이브는
  테스트에 포함하지 않는다. SwiftUI 워밍업 후 같은 268개 데이터/520pt 높이의 release 프로브는 초기 4행,
  22~25ms, 재진입 디스크 읽기 0회였다(클릭부터 화면 표시까지의 전체 시간과는 별도 측정).
  끝까지 스크롤 → 희귀도 필터 → 필터 해제 → 도감 전환·로그 재진입도 격리된 앱에서 확인했다.
  (사용자 리포트: 200개 이상 포획 로그 진입 지연, 2026-09-10.)
- **앱 언어와 시스템 로케일은 다른 축이다 — SwiftUI 가 스스로 만드는 문장은 로케일을 따른다.**
  `L` 문구는 `AppLanguage` 를 따르는데 `Text(_, style: .relative)` 는 `Locale.current` 를 따라, 한국어
  Mac 에서 앱을 영어로 쓰면 "Catch log" 옆에 "3시간 46분" 이 붙는 한 화면 두 언어가 된다. 팝오버 루트
  (`PopoverView.body`)에서 `.environment(\.locale, companion.language.displayLocale)` 로 내려 8곳
  (한도 7 · 포획 로그 1)을 한 번에 맞춘다. **`body` 안에서 줘야 한다** — `rootView` 조립 시점에 주면
  설정에서 언어를 바꿔도 팝오버를 다시 열기까지 안 바뀐다. 경계: 이 환경값은 SwiftUI 가 생성하는
  문장에만 걸리고 `TokenFormatter` 처럼 포매터를 직접 만드는 코드는 여전히 시스템 로케일을 쓴다
  (ko/en/ja 는 천 단위 구분자가 같아 차이가 안 보인다). 회귀 가드 `DisplayLocaleTests` 는 코드 비교로
  끝내지 않고 **그 로케일이 실제로 해당 언어의 상대 시각을 만드는지**까지 본다 — 코드만 비교하면
  `.current` 로 잘못 매핑해도 통과한다.
- **`.task(id:)` 키와 그 안의 재로드 가드는 같은 축 집합을 써야 한다.** 두 곳이 어긋나면 태스크는
  재실행되는데 안의 작업만 조용히 건너뛴다 — 실패가 화면에만 남고 로그엔 안 남는다. `SpriteView` 는
  `.task(id:)` 에 `종+shiny` 를 담고 내부 가드는 `loadedID`(종)만 비교해, 도감의 이로치 토글
  (종 고정·shiny 만 뒤집힘)에서 색이 바뀌지 않았다 — 재렌더 플래시를 막던 가드가 토글을 삼킨 것.
  판정은 순수 함수로 빼고(`SpriteView.needsReload` — `frameDelay` 와 같은 이유) 축마다 회귀 테스트를
  둔다(`SpriteShinyReloadTests`, 양방향 토글). 부류 스윕 확인분: `menuSpriteKey`("id-shiny" 포함)·
  `SpriteStore.cacheKey`(3축)·`DexEntryRow`(항목+언어) 안전 — `SpriteView` 만 결함이었다.
  같은 상태를 두 곳에 나눠 들면 재발하므로, 축을 늘릴 땐 `SpriteSubject` 처럼 주체 하나로 모으는 쪽이
  낫다(현재는 `loadedShiny` 가 subject 밖에 있어 반영 시점을 손으로 맞춘다).
- **지연 백필로 채워지는 데이터는 화면마다 트리거가 필요하다 — 새 화면은 그 트리거를 물려받지 않는다.**
  `DexEntry.names` 는 나중에 생긴 필드라 그 전 졸업분은 `nil` 이고, 포획 로그가 행이 뜰 때
  `dexResolveChainNames` 로 채워 왔다. 종 격자는 저장분만 읽어서 구버전 저장분이 `#41` 로 남았고,
  하필 격자가 기본 화면이라 로그를 눌러야 고쳐지는 상태가 됐다 — 자가치유가 *다른 화면*에 달려 있으면
  그 화면을 안 여는 사용자에게는 치유가 없다. 파생 화면을 새로 만들 땐 원본 화면이 하던 **조회·백필까지**
  같이 옮겼는지 본다(`DexGridView.task` → `backfillMissingDexNames`). 폴백(`#id`)은 저장하지 말 것 —
  저장하면 이름이 영구히 번호로 굳는다(`testBackfillRetriesAfterAnOfflineAttempt`).
  부류 스윕 확인분: 저장분을 읽는 소비자는 `DexEntryRow`(자체 백필 보유)와 격자뿐이고,
  `activeDexEntry`·`graduate()` 의 `line.names` 는 소비가 아니라 생성 지점이라 무관.
- **상태 뱃지의 문구와 판정은 같은 의미여야 한다.** 현재 개체에서 파생된 도감 칸은 알을 새로 사거나
  (`buyEgg` 는 `active` 만 버리고 `dex` 는 안 건드린다) 메타몽이 리빌하면(`pathIDs` 가 통째로 교체)
  사라질 수 있다. 이를 설명하려고 졸업 기록이 없는 모든 도달 단계에 `키우는 중`을 달면, 진화 뒤 이전
  형태까지 동시에 키우는 포켓몬처럼 읽힌다. `키우는 중`은 저장 안정성이 아니라 현재 상태를 뜻하므로
  `id == active.currentID` 인 현재 형태 한 칸에만 표시하고, 지나온 형태에는 아무 뱃지도 표시하지 않는다.
  이전 형태의 휘발성을 안내해야 한다면 `키우는 중`을 재사용하지 말고 별도 개념으로 설계한다. 회귀는
  2단계 도달 상태의 `[false, true]`, 졸업한 라인을 다시 키우는 상태의 `[false, true, false]`, 현재 개체가
  없는 졸업 기록의 전부 `false`를 함께 고정한다.
- **뱃지로 설명하려던 휘발성은 애초에 없애는 게 답이었다.** 위 항목이 남긴 숙제 — "이전 형태의 휘발성을
  안내해야 한다면 별도 개념으로" — 의 결론은 새 뱃지가 아니라 **휘발 자체를 제거**하는 것이다. `buyEgg` 가
  `active` 만 버리고 `dex` 를 안 건드린 탓에, 현재 개체에서만 오던 종이 통째로 도감에서 빠져 종 수가 줄었다.
  수집 화면이 "쌓이기만 한다"는 약속을 주는데 이게 그 약속을 깨는 유일한 경로였다. 이제 놓아준 개체를
  `releasedAt` 을 단 `DexEntry` 로 `state.dex` 에 남긴다 — 도감(`dexSpecies`)이 `state.dex` 를 접으므로 종
  보존은 자동으로 따라오고, 포획 로그만 `놓아줌` 뱃지로 졸업분과 구분한다. 규칙 셋: ① **도달분만 기록**
  (`pathIDs.prefix(stageIndex + 1)` — `plannedPathIDs` 를 쓰면 알을 사서 포기하는 게 도감을 채우는 지름길이
  된다) ② 이로치는 `currentIsShiny`(위장 메타몽은 리빌 전까지 숨김 — 놓아주기가 리빌 수단이 되면 안 된다)
  ③ `collectedFinals` 는 그대로 — 끝까지 키운 게 아니므로 최종체 완성·분기 가중에 넣지 않는다.
  `releasedAt == nil` 이 곧 "졸업분"이라 구버전 저장분에 마이그레이션이 필요 없다. 부수 효과로, 놓아준 종을
  가리키던 **대표 선택이 이제 유지된다**(예전엔 종이 사라져 `reconcileRepresentativeSelection` 이 해제했다).
  가드: `testReleasedSpeciesStaysInTheDex`·`testReleasingMidChainCreditsOnlyReachedForms`·
  `testReleasingDisguisedDittoKeepsShinyHidden` — 기록을 빼거나 `plannedPathIDs` 로 바꾸면 실패한다(주입 확인).

- **위장 메타몽 이로치 숨김은 표시 경로 전부가 같은 판정을 써야 한다 — `MonState.displaysShiny`.**
  규칙은 `currentIsShiny`·`ownsShinySpecies` 에 손으로 두 번 적혀 있었고, 세이브 스냅샷(`SaveSnapshotManager`
  의 생성·목록·구버전 파일 경로 3곳)은 원값 `active.isShiny` 를 읽었다. 설정 → 스냅샷 행이
  `SpriteView(shiny: snapshot.currentIsShiny)` 로 위장 종을 이로치로 그려 리빌을 미리 누설했다.
  **왜 못 걸렀나:** 숨김 테스트는 `CompanionStore` 경로(홈·놓아주기·도감)만 봤고, 스냅샷은 `CompanionState` 를
  직접 받아 store 를 거치지 않는다 — 새 표시 경로가 규칙을 재구현하지 않고 원값을 읽어도 막을 장치가 없었다.
  **수정:** 판정을 `MonState.displaysShiny` 하나로 모으고 store·도감·스냅샷이 모두 그것을 쓴다.
  `graduate` 의 `DexEntry(isShiny: a.isShiny)` 는 저장값(표시 아님)이라 원값이 맞다.
  **회귀 가드:** `SaveSnapshotTests.testSnapshotDoesNotRevealShinyOfDisguisedDitto` — 생성·목록·구버전 파일
  3경로와 리빌 후 공개를 확인. 수정 전 4건 실패 확인.

- **컴팩트 표시는 오늘 사용한 프로바이더만.** 메뉴바(`menuLines`) 등 좁은 표시에서 한도·상태를 보일 땐
  `snapshots` 의 오늘 토큰>0 으로 게이트한다 — 설치만 되고 오늘 안 쓴 프로바이더(Codex 등)를 노출하지
  마라(#56 "미사용 프로바이더 탭" 계열의 표시 버전). 팝오버 상세 뷰는 전체 노출 유지(의도된 상세). 함정:
  Claude 한도(OAuth)·Codex 한도(프로세스)는 *설치/인증만 돼 있으면 오늘 사용과 무관하게 값이 존재*하므로
  `limits != nil`/`codexLimits != nil` 만으로 표시하면 미사용 프로바이더가 샌다.
- **다중 토글 UI 레이아웃은 조합표 전수로.** 토글/입력이 여러 개인 표시 레이아웃을 바꿀 때, 사용자
  지시가 여러 메시지에 걸쳐 진화하면 각 지시를 **전체 대체가 아니라 특정 조합(행)에 대한 제약**으로
  누적한다. 구현 전 **모든 토글 조합 → 기대 출력 표**를 만들어 누적 지시와 대조·확인하고, 각 조합을
  테스트로 고정한다(`testMenuLinesAllCombinations` 처럼). — 회귀: "토큰+비용 세로로"(2개 활성 케이스
  지시)를 전역 규칙으로 오해해 "3줄 금지"(3개 활성 케이스 제약)를 깨고 3줄을 만든 사례. 두 지시는 서로
  다른 조합에 관한 것이라 **둘 다 성립**해야 했다(2개→세로, 3개→토큰·비용 한 줄+한도 아랫줄). 최신
  지시가 이전 제약과 충돌해 보이면 조합별로 재조정하고, 못 풀면 조합표로 되물어라.
- **수동 관찰(withObservationTracking) 표면은 companion 직접 변이 경로까지 추적해야 한다.** SwiftUI
  표면(팝오버·플로팅 펫)은 읽는 속성을 자동 추적하지만, AppKit 수동 관찰(`AppDelegate`)은 *등록한 속성만*
  본다. 메뉴바 스프라이트 갱신이 `observeStore`(=`store.menuTitle`)에만 걸려 있으면 store 틱 없이
  companion 만 바뀌는 경로 — 사탕 진화·졸업(`useRareCandy`), 세이브 가져오기(`applySave`),
  `hatchIfNeeded`·`revealDitto` 의 async 완료 — 는 다음 사용량 폴링(기본 120s)까지 이전 포켓몬이
  메뉴바에 남는다(사탕 졸업 직후 잔상 리포트). 같은 부류의 선례가 `UsageStore.onRefresh` 주석(한도
  변경이 menuTitle 미변경으로 companion 에 안 전달)이다. 표시가 파생되는 원천(`currentSpeciesID`·
  `currentIsShiny`)을 직접 추적하는 관찰 루프를 별도로 건다(`AppDelegate.observeCompanionSprite`).
  회귀 가드: `testCandyGraduationFiresSpriteIdentityObservation` — AppDelegate 쪽 배선은 AppKit
  (NSStatusBar)이라 헤드리스 테스트 불가, 관찰 계약(변이가 발화하는지)을 CompanionStore 쪽에서 고정.
- **메뉴바(상태아이템) stale dim 금지.** 시간 기반 stale(=`isStale`)로 `appearsDisabled` 를 켜면
  슬립/런치 직후 refresh 완료 전 몇 초간 메뉴바가 회색이 돼 '고장/비활성'으로 오인된다(사용자 반복 지적,
  `&& lastUpdated != nil` 로 런치만 막는 건 슬립-후 stale 을 못 막음). '오래됨' 신호는 팝오버에서만.
- **UI 변경 → 스크린샷 stale** 은 `release.sh` 가 자동 경고(`CLAUDE.md` §릴리스) — 통과의례화 방지.
- **첫 화면 선택을 비동기 판정 *전*의 동기 상태로 갈라 놓지 마라 — 완료가 그 화면을 교체한다.** iOS 루트
  화면이 `host.isEmpty && payload == nil` 같은 동기 상태만으로 갈리면 기동 직후엔 언제나 Setup(IP 입력)
  화면이 떴다가 ~1초 뒤 CloudKit fetch 완료가 대시보드로 교체했다 — 설정 화면이 1초짜리 플래시로 보인다는
  사용자 리포트. "아직 결정 안 됨"을 스토어 상태(`hasCompletedInitialFetch`)로 두고 첫 fetch 가 끝나기
  (성공·실패 무관, `defer`) 전엔 엔트리 화면만 보이게 한다. 부팅 게이트는 조건 분기 맨 앞이어야 하고,
  화면 자체의 `.task` fetch 로 완료를 기다리는 패턴이 바로 플래시의 원인이었다 — *완료가 자기를 렌더한
  조건을 무효화해 화면을 통째로 교체*한다. 부류 스윕: 동기 상태로 화면을 고르고 async 완료가 교체하는
  지점은 Setup 분기 하나뿐(호스트 설정 사용자의 `else` 진행 표시는 이미 ProgressView 라 무해). 회귀 가드는
  미포함 — iOS 앱 타깃에 테스트 타깃이 없어 xctest 불가하다(도입 시 이 플래그의 첫-방문 분기를 먼저
  검증할 것).
- **번역 가드는 "이미 표에 있는 문구"만 본다 — 표에 *못 들어간* 문구는 구조상 안 보인다.**
  `LocalizationInterpolationTests` 는 `L(lang)` 을 거친 문자열의 `\(...)` 보간이 언어마다 살아남는지
  검사한다. 그래서 `Text("Antigravity 세션 갱신 필요")` 처럼 애초에 `L` 을 안 거친 리터럴은 통과한다 —
  #210 이 이 경로로 한국어 3줄(`PopoverView` 세션만료 안내)을 넣어 전 언어 사용자에게 한국어가 보일
  뻔했다. 가드가 답하는 질문("번역이 인자를 지켰나")과 결함의 질문("이 문구가 번역 대상이긴 한가")이
  다른 층이다. 그래서 표를 검사하지 말고 **소스를 스캔**한다(`LocalizedUILiteralTests`):
  `Sources/PokeTokenBar/UI/**` 의 문자열 리터럴에 한글이 있으면 실패. 한국어 *주석*은 하우스 스타일이라
  허용해야 해서 정규식이 아니라 문자 순회로 문자열/주석 상태를 추적한다 — `"https://x//경로"` 처럼
  리터럴 안의 `//` 를 주석으로 오인하면 진짜 결함을 놓친다(역검증에서 이 케이스로 반증함).
  새 프로바이더 UI 를 붙일 땐 같은 부류의 형제 문구(여기선 `claudeAuthExpiredTitle/Hint`)를 먼저 찾아
  문안 구조까지 맞춘다 — 문구만 새로 지으면 같은 화면에서 두 안내가 다른 말투로 갈린다.
- **폰 미러 페이로드의 필드는 그 이름이 약속한 것만 담는다 — 합성 게이트를 넣으면 폰이 이유를 못 고른다.**
  `PhoneShopEntry.canAfford`("지갑이 가격을 덮나")에 `canBuyEgg`(= `hasActive && 잔액`)를 그대로
  실었더니, 상점 알 카드가 알 상태에서 목록에 남게 된 업스트림 변경(#261) 뒤에 폰이 잔액이 충분한데도
  "Not enough tokens" 로 그렸다. 게이트가 합성돼 있으면 폰엔 false 만 도착해서 **"왜 못 사는지"를
  고를 정보가 없다.** 축을 나눠 보낸다: 잔액은 `canAfford`, 상태 차단은 미리 현지화한 `lockedReason`
  한 줄(nil = 차단 없음), 표시 우선순위는 Mac 과 같게 상태 > 잔액. 폰이 표시만 하는 미러라 해도
  **판정 이유는 Mac 이 쪼개서 보내야** 한다 — 폰은 게임 규칙을 재현하지 않는다.
  선례상 이 결함은 매핑을 쓸 때가 아니라 *업스트림이 화면 규약을 바꿀 때* 드러난다. 업스트림 동기화가
  Mac UI 의 표시 규약(무엇이 목록에 남나·무엇이 비활성으로 보이나)을 건드리면 `phoneShopEntries`
  같은 미러 매핑과 iOS 뷰까지 같은 커밋에서 따라가는지 본다 — 미러는 컴파일로 깨지지 않아서
  테스트가 없으면 조용히 어긋난다. 부류 스윕 확인분: 아이템 쪽 `canAfford: canBuy(kind)` 도 보유형
  중복구매 금지를 합성해 담지만, `isOwned` 가 별도 축으로 같이 가고 iOS 뷰가 그 축을 먼저 분기해
  잘못된 라벨이 나오지 않는다 — 축이 하나 더 붙으면 같은 결함이 된다.
- **폰 페이로드에 필드를 더할 땐 옵셔널 + 구 페이로드 디코드 테스트가 짝이다.** `PhonePayload` 는 구버전
  Mac 을 위해 섹션 단위로 `decodeIfPresent` 하는데, 그 안의 원소 타입이 새 **비옵셔널** 필드를 요구하면
  원소 디코드가 던지고 섹션이 통째로 `[]` 이 된다 — 새 폰 + 구 Mac 조합에서 화면 하나가 빈다.
  새 필드는 옵셔널(합성 Codable 이 `decodeIfPresent` 로 읽는다)로 넣고, 그 필드가 없는 JSON 을 직접
  디코드하는 테스트를 같이 넣는다(`testShopEntryDecodesLegacyPayloadWithoutLockedReason`).

- **`localizedCaseInsensitiveContains` ignores case, not diacritics.** Pokédex and Catch Log search
  promised accent-insensitive names but each screen had its own matcher built on it, so "flabebe"
  missed Flabébé; the tests only searched ASCII names. Name search goes through the one shared
  `CompanionStore.DexSearchMatcher` (`.caseInsensitive` + `.diacriticInsensitive`), and any new
  searchable list reuses it instead of adding a matcher. Guard:
  `testNameSearchIgnoresCaseAndDiacriticsInPokedexAndCatchLog` queries both screens.

- **팝오버 세로 `ScrollView` 는 콘텐츠 안쪽에 스크롤러 레인을 비운다 — `.reservesScrollerLane()`.**
  홈 탭을 `ScrollView` + 고정 520pt 로 감싸자(상점·가방·도감과 같은 높이), 오른쪽 끝에 붙은 수치(오늘 비용·Peak·추이 막대
  "오늘" 칸)를 스크롤러가 가렸다. 두 경로가 있다: ① 얇은 오버레이 스크롤러(기본)는 스크롤 중 콘텐츠
  위에 뜬다 — 상점·가방·도감 카드의 "구매" 버튼 끝도 같다. ② "스크롤 막대 항상 표시"에선 SwiftUI 가
  **넘칠 때만** legacy 거터(~15pt)를 예약하는데, 홈 콘텐츠가 520pt 보다 짧으면(실측 477.5pt) 거터 없이
  332pt 전폭으로 깔리고 빈 트랙이 그 위에 그려진다.
  **왜 못 걸렀나:** 고정 높이 변경은 "팝오버가 화면 밖으로 넘친다"만 검증했고, 스크롤러와 콘텐츠의 겹침은 어떤
  테스트도 보지 않았다. 오버레이 스크롤러는 스크롤할 때만 보여 정지 스크린샷에도 안 잡힌다.
  **수정:** 스크롤바를 숨기지 않는다(`.scrollIndicators(.never)` 는 스크롤 위치 단서를 없애고,
  사용자가 고른 "항상 표시" 설정을 무시한다). 대신 스크롤 콘텐츠에 trailing 12pt 를 항상 비운다
  (`PopoverMetrics.scrollerInset`) — 스크롤 여부와 무관하게 비워 탭 간 폭이 같다. 설정은 자체 16pt
  패딩이 있어 제외.
  **함정:** `.contentMargins(.trailing, _, for: .scrollContent)` 는 안 된다 — AppKit 이 오버레이
  스크롤러를 콘텐츠 인셋만큼 안쪽으로 옮겨 여전히 텍스트 위에 뜬다(렌더로 확인). 반드시 콘텐츠 **안쪽**
  패딩이어야 한다. 또 스크롤 안에서 폭을 고정하는 자식은 `scrollContentWidth` 를 써야 한다 — 제안 폭보다
  넓은 자식 하나가 열 전체를 다시 전폭으로 넓힌다(`frame(width:)`·`minWidth` 332 자식으로 재현).
  진화 라인의 현재 셀 폭(홈 310pt·도감 302pt)으로는 이 범위에 안 들어 실제 오버플로는 없지만, 페이징
  폭·페이드가 실제 보이는 폭과 맞도록 `scrollContentWidth` 로 바꿨다.
  **회귀 가드:** `ScrollerLaneTests` 가 `Sources/PokeTokenBar/UI` 의 모든 세로 `ScrollView` 가 자기
  클로저 안에서 `.reservesScrollerLane()` 을 쓰는지 괄호 매칭으로 검사한다(주석·문자열 제외, 바깥에 붙인
  패딩은 스크롤러까지 밀어 불인정). 다섯 곳 각각을 빼면 해당 `파일:줄` 로 실패하는 것을 확인했다.
- **A view that sets the cursor must reset it when it disappears, not only when hover ends.** Dex
  links (#394) used `.pointerStyle(.link)`. Clicking one navigates the link away while the pointer is
  still on it, so no hover-ended event arrives and the hand cursor stuck on the next screen. Nothing
  caught it: hover can't be synthesized in tests (offscreen `mouseMoved` events don't drive SwiftUI
  hover), and the PR screenshots were offscreen renders with no cursor. `DexEntryLink` now sets the
  cursor from `onContinuousHover` and resets it in `onDisappear` (only if it set it), via the pure
  `DexEntryLink.cursor(after:wasHovered:)`. **Regression guard:** `DexEntryLinkCursorTests`; with the
  disappear reset removed, it fails.
  **Test trap:** in the test process `NSCursor.arrow` compares equal to `nil` (`nil == .arrow` is
  true), so an `XCTAssertEqual` on `NSCursor?` passes no matter what. Decide with a plain enum and map
  to `NSCursor` only at the call site.

- **숫자 표기 구간은 원값이 아니라 반올림된 문자열로 판정한다.**
  `TokenFormatter.percent` 는 `value == value.rounded()` 로 정수 여부를 보고 아니면 `%.1f` 를 찍었다 —
  79.96 은 정수가 아니라 `%.1f` 로 가서 "80.0%" 가 됐다(88% 는 "88%" 인데 80% 만 소수점). `costCompact` 도
  `usd < 100` 을 원값으로 판정해 99.96 → "$100.0", 9 999.6 → "$10000"(K 구간 대신 5자리)이 나왔다.
  Cursor `usedPercent`·잔여 모드 `100 − x`·리캡 증감 `abs(delta)*100`·토큰 단가 기반 비용은 전부 임의의
  소수라 메뉴바·팝오버·알림에 실제로 나온다.
  **왜 못 걸렀나:** `testFormatterEdges` 는 구간 한가운데 값(88, 88.35, 9.54, 311.4)만 넣었다. 반올림이
  구간 경계를 넘는 값(x.95 이상)이 없으면 "판정 후 반올림" 순서 결함은 보이지 않는다.
  **수정:** 먼저 그 구간의 정밀도로 포맷하고, 그 문자열(파싱값)로 구간을 고른다.
  **회귀 가드:** `testFormatterRoundingBoundaries` — 경계 직전·직후 쌍(79.96/79.94, 99.96/99.94,
  9 999.6/9 999.4). 수정 전 코드로 5건 실패 확인. 스윕: `L.difficultyValue` 도 같은 모양이지만
  `snapDifficulty` 가 유효숫자 2자리로 스냅해 경계 넘는 입력이 존재하지 않아 손대지 않았다.

- **아이콘만 있는 `.plain` 버튼은 히트 영역을 명시한다(#379).** `.plain` 버튼은 라벨 프레임만 클릭되므로
  `Image(systemName:)` 하나를 라벨로 쓰면 글리프 크기(도감 셰브론은 약 7×12pt)가 곧 클릭 영역이라 자주
  빗나갔다. 라벨에 `.frame(width:height:)` + `.contentShape(Rectangle())` 로 최소 24~28pt 를 준다 —
  시각 위치를 지켜야 하면 바깥 음수 패딩으로 레이아웃 폭을 되돌린다(`DexPageButton`). 기존 렌더 테스트는
  픽셀·텍스트만 봤지 클릭 도달 여부는 안 봐서 못 걸렀다. **회귀:** `DexPageButtonHitAreaTests` 가 글리프
  밖·히트 영역 안 지점에 합성 마우스 이벤트를 보내 액션 발화를 확인한다. 스윕: 같은 형태의 나머지
  (`questionmark.circle` 키체인 도움말, 검색 지우기 `xmark.circle.fill`)는 채워진 원형 글리프라 라벨
  프레임이 이미 아이콘 전체라 제외.

## 에너지 (상시 표시 애니메이션)

- **절전용 정지 상태는 짝 알림 하나에만 복구를 맡기지 마라.** `screensDidSleep` 이 폴링 타이머를 끄고
  `screensDidWake` 만 되살렸다. wake 알림을 놓치면 폴링이 영영 멈추고, 자정 `NSCalendarDayChanged` 갱신이
  남긴 빈 스냅샷(menuTitle "0", providers [])이 재시작 전까지 굳었다(#350, `lastError` 도 비어 무증상).
  **왜 못 걸렀나:** 정지/재개 경로에 테스트가 하나도 없었고, 실기기에서는 알림이 대개 짝지어 와서 재현이
  안 됐다. → 정지 중엔 5분 점검 타이머가 실제 디스플레이 상태(`CGDisplayIsAsleep`)를 보고 복구하고,
  `didWake`·모든 `refresh()` 진입도 같은 검사를 한다. 회귀 가드: `UsageStoreTests` 의
  `testSuspendedPollingProbe*`·`testSystemWakeResumes*`·`testRefreshWhileDisplays*`.

- **메뉴바 상태아이템 = idle CPU 저격수 (두 규칙 필수).** 실측: 라이브 앱 idle ~14% CPU → 수정 후 ~2%.
  ① **`statusItem.button.image` 대입은 반드시 `setDisableActions` 트랜잭션 안에서** (`AppDelegate.setStatusImage`).
  레이어 백드 `NSStatusBarButton` 은 이미지 대입마다 `NSStatusItemScene` 암묵적 전환 애니메이션
  (`updateSettings:transition:` → `NSAnimationContext runAnimationGroup:`)을 돌려 상태바를 재합성한다 —
  5fps 스프라이트 루프면 이 전환이 CPU를 먹는다. `CATransaction.begin()/setDisableActions(true)/commit()` 로
  즉시 반영해 전환을 없앤다(애니메이션은 유지). ② **`.transient` NSPopover 는 `contentViewController` 를
  평생 보유**해 닫혀도 `NSHostingView` 트리가 상주하며 매 디스플레이 사이클 재레이아웃된다(특히
  `Text(_, style:.relative)` 가 `requestUpdate` 로 self-invalidation → `StackLayout.placeChildren` 폭주). 위
  전환 CA 커밋이 이 레이아웃을 flush해 둘이 곱해진다. → `NSPopoverDelegate.popoverDidClose` 에서
  `contentViewController = nil`, 열 때 재생성(`buildPopoverContent`). ③ 메뉴 애니는 팝오버 열림 중 정지
  (`menuShouldAnimate` 에 `!popover.isShown`) — 팝오버 SpriteView가 이미 애니메이션하고, 트래킹 중 상태아이콘
  리드로우는 WindowServer 부하(데스크톱 비컨볼) 위험. **status-item 전용 앱은 occlusion 이 실제로 잘 안
  떠서**(앱이 status item 표시 중엔 occluded 안 됨) occlusion 게이팅은 보조 — 슬립/열림 게이팅이 실질 방어.
  검증 함정: bare/`open -n` 보조 인스턴스는 애니메이션이 안 돌아 14%를 **재현 못 함** → 실측은 설치된
  primary 앱 교체로만. **배터리(idle wakeup) 차원:** CPU% 낮아도 button.image 대입마다 레이어 dirty →
  CA 커밋 → WindowServer 디스플레이 사이클 왕복이 wakeup을 증폭한다(실측 ~47 wakeup/s). `setStatusImage`
  diff-gate(동일 프레임 객체 재대입 스킵 — 애니 프레임은 서로 다른 객체라 정상 통과) + GIF fps 하한
  (`AppDelegate.menuFrameFloor`, 당시 0.4s≈2.5fps) + `Timer.tolerance` 0.5(코얼레싱)로 ~5 wakeup/s(−89%),
  애니메이션 유지. **캡 값 자체는 튜닝 가능하고 0 만 금지**다 — 세 대책 중 CPU 14%의 주범은 CA 전환·팝오버
  상주였고 fps 캡의 몫은 wakeup 을 프레임 수에 비례해 줄이는 것뿐이다(22px 에서도 2.5fps 는 느리다는
  지적이 있어 값을 사용자 선택으로 열었다 — `UsageStore.AnimationQuality` 의 0.4/0.2/0.1. CA 전환이
  제거된 뒤라 14% 당시와 같은 조건이 아니다. 단 **fps 를 올리면 CPU 는 실제로 오른다**: 실측 idle
  0.2s/tol 0.5 = 1.8% → 0.1s/tol 0.1 = 5.1%(2.8배). "CA 전환이 주범이었으니 fps 는 공짜"가 아니라,
  주범이 사라진 만큼의 여유가 생긴 것뿐이다. 그래서 **기본값은 이 설정 이전과 같은 0.4s(powerSaver)**
  이고, 더 부드러운 쪽은 opt-in 이다).
  배터리-vs-AC/thermal 적응·CADisplayLink
  전환은 1인 로컬 노트북 기준 수확체감으로 판정, 미도입(필요 시 Agent Team 계획 참조). (Agent Team 조사 + 실측, 2026-07-22.)
- **프레임 교체는 `button.image` 대입이 아니라 `spriteLayer.contents` 로 한다 — 전환 억제와 다른 축이다.**
  `setDisableActions` 는 NSStatusItemScene *전환 애니메이션* 을 없앨 뿐, 대입 자체가 유발하는 **버튼
  재드로잉**(`NSViewBackingLayer display` → `_NSViewDrawRect`)은 그대로 남는다. 그 재드로잉에는 스프라이트
  22px 뿐 아니라 **2줄 attributedTitle 텍스트 렌더**가 통째로 포함돼, 5fps 루프에서 상시로 깔린다.
  프레임 픽셀을 전용 서브레이어(`AppDelegate.spriteLayer`)의 `contents` 로 넣으면 이미 업로드된 비트맵을
  바꿔 끼우는 것뿐이라 드로잉 경로를 아예 타지 않는다. `button.image` 는 폭 확보용 **투명 자리표시자**만
  두고(크기가 바뀔 때만 재대입) `imagePosition`·텍스트 배치·상태아이템 폭 계산은 AppKit 에 그대로 맡긴다.
  **실측** — ① A/B 프로브(같은 타이머·5fps·2줄 타이틀·60초×2라운드, `/tmp/ptb-probe.swift` 형태):
  `button.image`+CATransaction 2.00ms/프레임 · CATransaction 없이 3.51ms · **`layer.contents` 0.27ms**.
  ② 라이브 앱 `sample` 전후(메인스레드 샘플 비중): 타이머 경로 235/17212(1.37%) → 33/16581(0.20%),
  `CA::Transaction::commit` 163 → 14, `_NSViewDrawRect` 105 → **0**. 타이틀을 끄고 재면 2.00 → 1.43ms 라
  텍스트 렌더는 기여분의 일부일 뿐이고 나머지는 뷰 드로잉 왕복 자체다(= 텍스트만 손봐선 안 없어진다).
  `contentsScale` 은 화면이 아니라 **비트맵 자신의 픽셀/포인트 비율**을 따라야 한다 — 프레임은 `lockFocus`
  합성 시점의 백킹 스케일로 픽셀이 굳으므로, 화면에서 읽으면 1x 외부 모니터에서 스프라이트가 2배가 된다.
  **5-whys(왜 여태 안 보였나):** ① 14%→2% 를 만든 주범(CA 전환·팝오버 상주)이 워낙 커서, 남은 2% 는
  "프레임 수에 비례하는 어쩔 수 없는 비용"으로 읽혔다 — 실제로는 성격이 다른 축이 하나 더 있었다.
  ② 판정을 CPU% 로만 해서 "2% 면 충분히 낮다"에서 멈췄다. 콜스택을 뜨자 그 2% 안에서 드로잉 경로가
  단일 최대 항목으로 드러났다(추정이 아니라 `sample` 로 봐야 보이는 층). ③ fps·tolerance 처럼 *얼마나
  자주* 축만 튜닝 대상으로 보고, *한 번에 얼마나 비싼가* 축은 손댈 수 없는 상수로 취급했다.
  **회귀 방지:** 변환이 실패하면 `setStatusImage` 가 조용히 `button.image` 폴백으로 떨어져 애니메이션은
  멀쩡해 보이는 채로 절감만 사라진다(무성 실패) → `testMenuBarFramesConvertToLayerBitmaps` 가 전 스프라이트
  형태·bob 위상에서 변환을 못 박고, 빈 이미지로 **nil 이 실제 도달 가능함**까지 함께 단언한다(주입 검증).
  스케일은 `testSpriteContentsScaleFollowsTheBitmapNotTheScreen`. (실측 2026-09-01.)
- **fps 캡은 hold 가 아니라 decimate 다 — `max(floor, delay)` 는 애니메이션을 슬로모션으로 만든다.**
  프레임 delay 에 하한을 걸면(`max(floor, delay)`) 프레임 *수* 는 그대로라 각 프레임이 늘어나고, 결과적으로
  **루프 전체가 느려진다.** Gen-V 스프라이트는 55프레임×0.05s(=2.75s, 20fps)라 floor 0.4s 에서 22s 루프
  = **1/8 속도**가 됐다(메뉴바·플로팅 펫 둘 다). 올바른 적용은 누적 delay 가 floor 를 넘을 때만 프레임을
  내보내 **루프 길이를 보존**하는 것(`GIFDecoder.capFrameRate`) — 같은 wakeup 예산에서 속도가 원본이 되고,
  floor 0.4s 면 합성할 프레임이 55→6개로 줄어 오히려 가볍다.
  **5-whys(왜 안 걸렸나):** ① 원 근거가 "22px 에선 2.5fps 와 5fps 가 구분 안 된다"였는데 이는 *프레임
  레이트* 에만 맞는 말이고 *재생 속도* 8배 지연은 시야에 없었다. ② 테스트(`frameDelay(base:floor:)`)가
  **프레임 1개 단위**로만 검증해 — `max(0.1,0.4)==0.4` — 프레임이 55개 쌓였을 때 루프가 8배가 되는 걸
  구조적으로 볼 수 없었다(결함 트리거와 다른 경로로 통과하는 전형). ③ 2프레임 bob 은 늘리기와 솎아내기가
  같은 결과라 이 결함이 드러나지 않았고, bob 과 GIF 를 같은 하한으로 다룬 게 착시를 굳혔다.
  **영구 캡처:** 단일 프레임이 아니라 **루프 총 길이**를 단정한다(`testCapPreservesPlaybackSpeed` —
  옛 hold 방식 주입 시 11.0s/22.0s 를 잡고 실패 확인). 오용된 API `SpriteView.frameDelay` 는 제거했다.
  (사용자 리포트 "툴바 포켓몬이 팝오버보다 느리다", 2026-08-20.)
- **`Timer.tolerance`(및 `Task.sleep(tolerance:)`)는 곧 재생 지연의 상한이다.** tolerance 는 **늦게만**
  발화시킨다(Apple: "fire the timer later than the scheduled time, up to the tolerance"). 배수 0.5 는
  코얼레싱 강도가 아니라 "루프가 최대 1.5배까지 늘어져도 좋다"는 선언이었다 — 2.75s 루프가 최대 4.13s 가
  되어, `tolerance: .zero` 로 정확히 도는 팝오버와 나란히 보면 메뉴바만 느려 보였다(같은 리포트의 두 번째
  원인). 상시 애니메이션 표면에서 이 배수를 정할 땐 **wakeup 절약과 재생 지연을 같이 적어라** — 현재 0.1
  (지연 ≤10%). 가드: `testToleranceDoesNotVisiblyStretchPlayback`(>0 로 코얼레싱 유지 + 최악 지연 ≤15%).
- **항상 뜬 애니메이션 표면은 메뉴바와 같은 idle 규율을 공유한다.** 플로팅 펫(`FloatingPetPanel`)처럼 상시
  표시되는 두 번째 GIF 표면을 더할 땐 메뉴바 규율을 그대로 상속해야 회귀(#102 후속)를 안 만든다. **규율 =
  "캡이 존재한다(>0)"이며 값의 일치가 아니다** — 표면이 크면 같은 fps 에서도 끊김이 더 보여 값은 갈릴 수
  있다(현재는 두 표면이 사용자 설정 `UsageStore.AnimationQuality` 하나를 공유한다 — 표면별로 값을
  갈라야 할 근거가 생기면 그때 프리셋에서 표면별 값을 뽑아라): ① GIF fps 하한
  (`SpriteView(minFrameDelay:)` — 펫은 `store.animationQuality.frameFloor`, 메뉴바는
  `AppDelegate.menuFrameFloor`, 팝오버 등 *일시적* 표시는 0=네이티브) + `Task.sleep(for:tolerance:)` 코얼레싱, ② 저전력 모드 정적화(`FloatingPetController.shouldAnimate(lowPower:)`
  — `NSProcessInfoPowerStateDidChange` 관찰 후 콘텐츠 재구성), ③ 숨김/슬립 시 `contentView=nil` 로 프레임 루프 정지
  (팝오버 `popoverDidClose` 패턴). 회귀 가드: `FloatingPetEnergyTests`(fps 하한 clamp·`frameFloor>0`·팝오버 불변·
  low-power 정적화 순수 판정 — SwiftUI `.task` 타이밍 자체는 호스트 없이 xctest 불가라 순수 경로만 잠금).
  **가드 비대칭 주의:** 펫 캡만 상수로 잠겨 있었고 메뉴바 캡은 인라인 리터럴 `max(0.4, delay)` 여서
  *캡이 통째로 사라져도 테스트가 못 잡았다*. 지금은 두 표면이 같은 프리셋 값을 읽어 비대칭 자체가
  구조적으로 불가능하고, 가드는 프리셋 계약에 걸린다(`testNoAnimationQualityPresetDisablesTheCap`,
  `testTransientSurfaceIsTheOnlyUncappedOne` — 캡=0 주입으로 실패 확인). 상시 표시 표면을 더할 땐
  캡을 반드시 **이름 있는 값**으로 두고 `>0` 를 단정한다. occlusion 게이팅은
  all-spaces/`.floating` 펫이 실제로 거의 안 가려져 메뉴바와 동일 수확체감으로 미도입. (#102 리뷰 지적 반영, 2026-07-22.)

## 알림

- **Codex 사탕은 사용률 하락을 관측해야 다시 지급한다.** Codex는 구독 한도를 다 써도 credits로
  같은 세션을 계속 사용한다. 실제 로그에서도 credits 잔액이 감소하는 동안 주간 사용률은 100%,
  `resets_at`은 같은 값으로 유지됐다. 사용자는 이 상태에서 매 새로고침마다 사탕을 받았다고 보고했다.
  같은 epoch 반복 조회와 ±1초 지터는 #375의 `isNewEpoch`가 이미 막으므로, 보고된 반복 지급의 직접
  원인은 아직 확정하지 못했다. 다만 `evaluateCandyGrants`에는 리셋 시각이 창 규모(세션 30분, 주간
  24시간) 이상 전진하면 100%가 유지돼도 지급 기록을 지우는 경로가 남아 있다. #375 테스트도 Codex 키로
  큰 epoch 전진 시 재지급을 기대했고, credits 사용 중에도 그 기대가 맞는지는 검증하지 않았다.
  새 기준은 Codex primary와 secondary 창에 `epoch`를 넘기지 않아, epoch 변화만으로 지급 기록을 지우지
  않는 것이다. 판정 함수의 기존 계약(`epoch == nil`이면 사용률 하락으로만 재무장)을 그대로 쓰므로 별도
  플래그를 두지 않는다. 기존 세이브에 남은 Codex `candyWindowEpoch`는 더 읽히지 않는다.
  100% 미만을 관측한 뒤 다시 100%에 도달하면 지급한다. credits 보유 여부와 잔액은 지급 조건이 아니다. 앱 종료나 슬립 중 리셋과 재소진이 끝나 중간 사용률을 못 봤으면
  재지급하지 않는다. 최초 시드와 기존 지급 원장은 유지하고, 이미 지급한 사탕은 회수하지 않는다.
  스윕 결과 지급 기록 해제는 `CompanionStore`의 epoch 변경과 사용률 하락 두 경로에만 있고,
  `SaveTransfer`는 원장을 병합해 유지한다. Claude와 Antigravity는 기존 epoch 재무장을 유지한다.
  회귀 가드: `testCodexCreditsAtFullLimitDoNotRegrantWithoutUtilizationDrop`은 app-server 응답을 디코딩해
  `UsageStore → candyEligibleWindows → grantCandies`를 검증한다. primary가 주간인 실제 형태와
  primary=세션, secondary=주간 형태를 모두 다룬다. 잔액 감소, 동일 시각, 지터 왕복, 다음 epoch에서도
  추가 지급이 없고, 99%→100%에만 재지급한다. `testEligibleWindowsCodexOmitsResetEpoch`는 `resetsAt`이
  있는 응답에서도 Codex 창의 `epoch`가 비어 있는지 확인한다. 최초 시드, 재시작, 한도 조회 누락,
  재무장 영속과 Claude, Antigravity epoch 재지급도 별도 테스트로 검증한다. Codex 창에 `epoch`를
  되살리는 결함을 주입해 회귀 테스트가 실패하는 것을 확인했다.

- **사탕 재무장도 util dip 만 믿지 마라 — 창 epoch 를 같이 보되, 휘발성 지터에 재무장되지 않게 하라.**
  Codex는 위 사용률 관측 기준을 따른다. 지급 key 는 안정
  (`claude.fiveHour`)이어야 알림 dedup 과 같은 이유로 `resets_at` 을 key 에 넣으면 안 된다. 그런데
  재무장을 *오직* utilization&lt;100 관측에만 걸면, Mac 이 리셋 구간을 잠자거나 앱이 꺼져 있는 동안
  창이 바뀌고 다음 poll 이 다시 100%면 `candyGrantTier` 가 영원히 1 로 남아 "한도를 여러 번
  찍었는데 사탕이 안 온다"가 된다(#326). 해결: `candyWindowEpoch[key]=resets_at` 을 영속하고, 같은
  key 에서 epoch 가 바뀌면 util 과 무관하게 tier 를 비운 뒤 100%면 재지급. nil→첫 epoch 는 재무장이
  아니다(구세이브 업그레이드 폭탄 방지).
  **그러나 날 것의 epoch 문자열을 단순 `!=` 로 비교하면 안 된다**: Anthropic API 가 매 응답 새로 매기는
  마이크로초(`...00.928794` vs `...00.935515`)나 Codex app-server 의 ±1s 지터, 롤링 5h 창의 분 단위 드리프트로
  인해 매 poll(60초)마다 새 epoch 로 오판되어 100% 상태에서 사탕이 매분 무한 지급되는 결함이 터졌다.
  방지: ① `UsageStore` 에서 ISO8601 초 단위 정규화로 마이크로초 휘발성 제거, ② `CompanionStore.isNewEpoch` 에서
  타임스탬프 차이를 파싱해 창 규모(세션 ≥30분, 주간 ≥24시간) 이상 전진했을 때만 실제 리셋으로 인정(지터·1분 드리프트 차단).
  회귀 가드: `testRearmWhenWindowEpochAdvancesWhileStillAt100`·`testGrantAfterSeedWhenEpochAdvancesWithoutUtilDip`·
  `testLearningEpochForFirstTimeDoesNotRegrant`·`testVolatileMicrosecondEpochDoesNotRegrant`·
  `testCodexJitterEpochDoesNotRegrant`·`testRollingWindowMinorDriftDoesNotRegrant`·`testSessionFullResetWhileStillAt100Regrants`.

- **휘발성 필드를 dedup/identity 키에 쓰지 마라.** 매 fetch/refresh 마다 값이 변하는 필드(예: rolling
  한도 창의 `resets_at`)를 알림 중복방지 키에 넣으면 매번 새 키가 되어 dedup 이 무력화된다 — 주간 한도
  알림이 80·81·84…갱신마다 반복되던 회귀. 임계값 알림은 **엣지 트리거**(직전 tier 보다 높아진 순간만
  발화, 경고선 아래로 내려가면 재무장)로 구현하고, 판정은 부수효과(실 알림 전송·`.app` 번들 가드)와
  분리한 **순수 함수**(`UsageStore.evaluateLimitAlerts`)로 테스트한다 — 번들 가드 때문에 실 발화 경로는
  xctest 에서 조기 return 되어 커버 불가였던 게 무테스트의 원인.

## 상태 파일 이전·병합

- **상태 파일을 옮기거나 합칠 땐 "진행"과 "이 기기 장부"를 먼저 분류하라.** 같은 파일에 살아도 성격이
  다르다 — `usedSinceInstall`·`dex`·`inventory`·`candyGrantTier` 는 어느 기기에서든 참인 **진행**이고,
  `claimedTodayTokens`·`lastDate`·`installBaselineSet` 은 *그 기기가* 어디까지 적립했나를 적은 **로컬
  장부**다. 장부를 그대로 들여오면 옛 기기의 오늘 최고치가 문턱이 되어 `update` 의
  `todayTokens > claimedTodayTokens` 게이트가 이전 당일 내내 거짓 → 새 기기 사용분이 조용히 안 잡힌다
  (자정에 저절로 낫기 때문에 버그로 안 보인다). 반대로 계정 전역 근거로 만들어진 원장(`candyGrantTier`
  — 한도 창 key)은 **버리면** 같은 창에서 재지급된다. 이전·병합 경로를 만들 땐 필드를 전수로 이 두 부류에
  넣어 보고, 로컬 장부만 새 기기 기준으로 다시 잡는다(`SaveTransfer.rebasedForThisDevice`). 회귀 가드:
  `testTransferDayTokensStillCountAfterRebase` — 재정렬 없는 대조군을 같이 돌려 결함 조건이 살아 있는지도
  함께 확인한다(테스트가 트리거 브랜치를 실제로 밟는지 보증).
- **Read a rotated file into memory before any write that can prune it.** Snapshot restore took
  the pre-restore safety snapshot first; at exactly `maxSnapshotsToKeep` files that 11th snapshot
  pruned the oldest one, so restoring the oldest entry read a deleted file. The restore test only
  used two snapshots, below the retention limit where pruning never runs. Load and validate the
  selected snapshot first, then write the safety snapshot and apply the in-memory data; an
  unreadable selection must fail before anything is written or pruned.
  Guards: `testRestoreOldestSnapshotAtRetentionLimit`,
  `testRestoreUnreadableSnapshotLeavesStateAndSnapshotsUntouched`.
- **정규화는 "디코드 가능한데 쓰면 트랩인 값"까지 — 체인 내 중복 종 id.** `DexEntry.chainOrder`·
  `MonState.pathIDs` 에 같은 종이 두 번 들어간 세이브(손편집·외부 불러오기)는 디코드에 성공하지만,
  도감 이름 조회(`dexResolveChainNames` 오프라인·온라인 양쪽)·놓아주기·졸업이 그 배열로
  `Dictionary(uniqueKeysWithValues:)` 를 만들어 `Duplicate values for key` 로 앱이 죽는다. 디코드 성공이라
  `.corrupt` 복구도 안 걸린다.
  **왜 못 걸렀나:** `sanitized` 는 수치 트랩(토큰 상한·`totalForms`)만 다뤘고, 컬렉션 불변식(중복 없음)은
  "정상 플레이로는 안 생긴다"는 이유로 검사 대상이 아니었다 — 그러나 이 함수의 존재 이유가 손편집 입력이다.
  **수정:** `sanitized` 에서 `chainOrder`·`pathIDs`·`plannedPathIDs` 의 첫 등장만 남기고, `stageIndex` 는
  dedupe 전의 현재 종 위치로 다시 맞춘다. 디스크 로드·스냅샷 복구·불러오기가 모두 이 함수를 지난다.
  **회귀 가드:** `SaveTransferTests.testDuplicateSpeciesInSavedChainsAreRemovedOnLoad` — 수정 전엔
  `Fatal error: Duplicate values for key: '1'` 로 프로세스가 죽는 것을 확인.
  **스윕:** `CompanionStore` 의 나머지(`claimedTodayTokensByProvider` 키)는 딕셔너리 키라 유일하다. 세이브
  밖의 사용처(로그 스캔·PokéAPI 스탯)는 이 입력 경로가 아니라 범위 밖.

## 렌더 기하 (스프라이트·이미지)

- **`.resizable()` + `.frame(w:h:)` 는 "맞춤"이 아니라 "늘여 채움"이다.** 대조 없이 정사각 프레임에 넣으면
  비정사각 원본은 그대로 왜곡된다. 이 부류가 오래 안 잡힌 이유가 핵심이다 — **정적 자산이 전부 정사각이라
  증상이 안 났다**(종 PNG 96×96, 아이템 30×30). 왜곡은 캔버스가 종마다 크롭된 **Gen-V 움직이는 GIF**
  에서만 드러났다(잭키 #325 는 36×66 → 가로 1.83배 뚱뚱, 피카츄 #25 50×46, 팬텀 #143 74×75). 즉 정적
  경로만 검증한 테스트는 통과하면서 GIF 경로를 통째로 비워 둔다. 규율은 셋이다:
  ① 원본 비율은 한 곳(`SpriteFit.size`)에서만 계산하고 **모든 렌더 경로가 그걸 공유한다** — SwiftUI
  (`SpriteView`·`ItemIconView`)든 AppKit `draw(in:)`(메뉴바 `menuBarLayout`)든.
  ② **바깥 슬롯은 정사각으로 유지하고 안쪽 이미지만 줄인다** — 진화 라인·도감 그리드의 폭 계산
  (`EvoLineView.rowWidth`)이 칸을 정사각으로 전제하므로 바깥을 건드리면 레이아웃이 흔들린다.
  (메뉴바는 예외: 세로 22 고정 + 가로는 맞춘 폭 — 정사각 고정이면 세로로 긴 종 좌우에 죽은 여백이 생겨
  사용량 숫자와 벌어진다.)
  ③ **크기가 0 인 원본**(디코드 실패)은 0 나눗셈이 되므로 정사각 폴백으로 막는다.
  회귀 가드(`SpriteAspectRatioTests`)는 실제 PokeAPI 캔버스 치수를 넣고, **"비정사각이 정사각으로 나오지
  않는다"는 트리거 명제를 따로 둔다** — 이게 없으면 원본이 애초에 정사각인 케이스로도 전부 통과한다.
- **In a fixed-height slot, fit the height, not a square.** The menu bar still fitted a 20pt
  square after the fix above, so a wide canvas was sized by its width: Swanna #581 (137×69) came out
  10pt tall, Tynamo #602 (57×19) under 7pt, and 345 of the 649 species missed the full 20pt height.
  The tests missed it because their widest fixture was Pikachu (50×46), where width and height
  barely differ, and the wide case asserted the square rule ("fills the 20pt content box" on the
  width). `menuBarLayout` now fits 20pt tall up to `menuBarSpriteMaxWidth` (36pt, 645/649 at full
  height). Measure a new cap against every canvas in the dex, not the cached few; the guard is
  `testWideSpriteFillsMenuBarHeightUntilTheWidthCap` with the real Swanna and Tynamo canvases.

## 프로세스 제어·업데이트

- **"나중에"는 이 버전을 다시 안 보여 주는 스킵이지, 다음에 또 물어보기가 아니다.** `skipCurrent()` 가
  `skippedUpdateVersion` 에 한 번 쓰면 `check()` 는 그 태그를 `available` 에서 빼고, Settings 의
  `else` 는 `available == nil` 을 "최신"으로 읽는다. 배너를 숨기는 것과 최신임을 선언하는 것은 다른
  상태다. 스킵한 릴리스는 `skipped` 로 남기고 Settings 는 "건너뜀" + 업데이트/다시 알리기를 보여 준다.
  더 새 태그는 배너로 돌아온다. 회귀: `testSkippedReleaseStaysVisibleAndANewerOneReturnsToTheBanner`,
  `testShowAgainRestoresTheBannerAndUpdateUsesTheSkippedRelease`.

- **쿨다운 스탬프는 *검증까지 통과한* 조회에만 찍는다.** `UpdateChecker.check` 가 GitHub 호출 *전에*
  `lastChecked` 를 쓰면 네트워크·파싱 실패도 30분 쿨다운을 시작해, 팝오버를 다시 열어도(`minInterval`
  디바운스) 재시도가 막히고 배너가 조용히 안 뜬다. "응답을 받았다"도 성공이 아니다 — 태그가 `MAJOR.MINOR.PATCH`
  가 아니면(`v2.6.0-beta.1`·`latest`·`v2.5`) `isNewer` 가 숫자 아닌 부분을 0 으로 읽어 prerelease 가 정식과
  같게, 쓰레기가 `0.0.0` 으로 비교된다. 실패·불안전 URL·지원하지 않는 태그는 스탬프하지 않고, 정규화
  (`normalizedReleaseVersion`)까지 통과한 릴리스만 스탬프한다. 조기 스탬프가 없어지면 겹친 `check()` 가
  동시에 나갈 수 있으므로 in-flight 가드도 둔다. 회귀(세 가드 각각 결함 주입으로 실패 확인):
  `testFailedCheckDoesNotStartTheCooldown`, `testRejectedReleaseUrlDoesNotStartTheCooldown`,
  `testMalformedOrPrereleaseTagIsAFailedCheckAndDoesNotBlockTheNextOne`, `testOverlappingChecksShareOneFetch`.

- **`pgrep -x <name>` 은 실행 파일의 정체성 검사이지, 기다리는 특정 프로세스에 대한 검사가 아니다.**
  중복 인스턴스가 떠 있는 동안 실행될 수 있는 모든 wait-for-exit 루프는 PID를 받아야 한다. `UpdateChecker`가
  자동 업데이트 시 앱 종료를 기다릴 때 `pgrep -x PokeTokenBar`를 쓰면, 중복 인스턴스가 살아있는 동안 루프를
  결코 빠져나오지 못하고 20초 타임아웃을 온전히 소모한다(#175). `ProcessInfo.processInfo.processIdentifier`로
  종료 대상 프로세스 PID를 전달하고 `kill -0 "$3"`로 특정 프로세스의 종료를 대기한다.

## 빌드·패키징 (xcodegen·자산 카탈로그)

- **xcodegen 의 `resources:` 키는 리소스 빌드 페이즈를 만들지 않는다 — 그런데 빌드는 성공한다.**
  `resources: - PokeTokenBariOS/Resources` 로 자산 카탈로그를 선언해도 xcodegen 2.46.0 은
  `PBXResourcesBuildPhase` 를 아예 생성하지 않는다(생성된 pbxproj 에 `.xcassets` 참조가 0건).
  결과는 `Assets.car` 가 번들에 없는 앱이고, **`xcodebuild` 는 경고 하나 없이 BUILD SUCCEEDED 를 낸다.**
  자산 카탈로그는 `sources:` 에 타입을 명시해야 한다:
  `- path: <...>/Assets.xcassets` + `type: folder.assetCatalog`.
  **이 부류가 오래 안 잡힌 이유가 핵심이다 — 빌드 성공은 리소스가 실렸다는 증거가 아니다.**
  컴파일·서명·설치가 전부 통과하므로 유일한 신호가 육안 확인인데, 그마저 "iOS 아이콘 캐시" 로 오귀인하기
  쉽다(재설치·재부팅·SpringBoard 를 여러 라운드 헛돌았다). 검증은 산출물을 직접 본다:
  `ls <build>/*.app/Assets.car` 와 `grep -c PBXResourcesBuildPhase *.xcodeproj/project.pbxproj`.
  **부류 스윕에서 위젯 타깃도 같은 패턴이었다** — 카탈로그가 비어 있어 증상만 없었을 뿐, 자산을 넣는
  순간 조용히 누락됐을 잠복 결함이라 함께 고쳤다.

- **iOS 18 앱 아이콘은 외형 변형 3개(light/dark/tinted)를 각각 이미지로 줘야 한다.**
  `AppIcon.appiconset/Contents.json` 에 이미지 하나만 두면, 사용자가 홈 화면을 **틴트 모드**로 쓸 때
  iOS 가 라이트 아이콘을 평탄화해 tinted 렌디션을 자동 생성하고 **투명 영역을 흰색으로 채운다** → 타일이
  흰 사각형이 된다. 소스 이미지를 어떻게 바꿔도(투명 배경, 검정 배경, 심지어 단색 빨강 테스트) 결과가
  똑같아서 **"iOS 가 아이콘을 아예 안 읽는다"는 오진을 유발한다** — 실제로는 읽고 나서 평탄화하는 것이다.
  각 변형은 `appearances: [{appearance: luminosity, value: dark|tinted}]` 로 선언한다.
  **tinted 변형은 투명도를 보존한다** — 흑백(투명 배경 + 흰 글리프)으로 만들면 iOS 가 사용자의 틴트
  색으로 매핑한다. 검증은 컴파일된 카탈로그에서 렌디션 수를 센다(1개가 아니라 3개여야 한다):
  `xcrun assetutil --info <...>/Assets.car` → `AssetType == "Icon Image"` 가 3건
  (RGB/opaque=true, RGB/opaque=false, Monochrome/opaque=false).

- **macOS 타깃의 `GENERATE_INFOPLIST_FILE: YES` 는 `LSUIElement` 와 `CFBundleIconFile` 을 누락하고, 리소스 부재로 Dock 에 빈 와이어프레임 아이콘이 뜬다.**
  macOS 앱(`PokeTokenBar`)은 메뉴바 전용(`LSUIElement = true`)으로 설계되었으나, `project.yml` 에서 `GENERATE_INFOPLIST_FILE: YES` 로 두고 리소스/자산 카탈로그를 `sources:` 에 선언하지 않았다.
  그 결과: (1) `LSUIElement` 가 없어 Xcode 빌드/실행 시 Dock 에 일반 전면 앱으로 노출되고, (2) `AppIcon.icns` 와 `Assets.xcassets` 가 번들 `Contents/Resources` 에 포함되지 않아 macOS 기본 격자 와이어프레임 플레이스홀더 아이콘이 노출되었으며, (3) 런타임의 `Bundle.main.url(forResource: "AppIcon", withExtension: "icns")` 가 `nil` 을 반환했다.
  해결: `Sources/PokeTokenBar/Resources/Info.plist` 를 명시(`LSUIElement: true`, `CFBundleIconFile: AppIcon`)하고 `GENERATE_INFOPLIST_FILE: false`, `Assets.xcassets`(folder.assetCatalog) 및 `AppIcon.icns` 를 `sources:` 에 추가. SPM 패키지 충돌 방지를 위해 `Package.swift` 의 target exclude 에 `PokeTokenBar.entitlements`, `Resources` 추가.
  검증: `xcodebuild` 산출물의 `Contents/Info.plist` 내 `LSUIElement`/`CFBundleIconFile` 확인, `Contents/Resources/AppIcon.icns` 존재 확인, `swift build` 무경고 및 `swift test` 전수 통과.


## 테스트

- **시간대 의존 단언 — UTC 시각의 local-day 를 기대하면 UTC 보다 느린 시간대에서 실패한다.**
  `testHermesAcceptsMillisecondStartedAt`(LocalAdditionalUsageTests)은 epoch `1767312000000`
  (2026-01-02T00:00:00Z)의 `localDay`가 `"2026-01-02"`라고 단언한다. UTC-7 로컬에서는 이 시각이
  1월 1일 저녁이라 `"2026-01-01"`이 나와 실패 — **`main`에서도 실패하는 기지 결함**(CI macos-15는
  UTC라 통과하고 로컬만 실패한다). 시간대가 스레드에 관여하는 순간 단언값도 시간대를 고정해야 한다:
  테스트에서 locale/TimeZone을 주입하거나, 파서가 UTC로 정규화하는지를 검증하는 형태로 바꾼다.
  이 판별법을 매번 반복하지 않도록 `dev-deploy.md` §기지의 선례에 목록으로 유지한다.

- **Application Support 기본 경로를 쓰는 싱글턴 스토어는 `swift test` 에서 실사용자 파일을 건드린다.**
  테스트가 `fileURL` 을 주입하면 안전하다고 착각하기 쉬운데, 주입은 *그 테스트*만 덮는다. 스토어를
  기본값으로 소유하는 상위 객체(`UsageStore` 의 `limitHistory: .shared`)를 만드는 다른 테스트가
  하나라도 있으면 그 경로로 실파일이 열리고 **쓰인다**. 실측(2026-08-30): `LimitHistoryStore` 를
  게이트 없이 넣었더니 전체 스위트 1회 실행이 `~/Library/Application Support/PokeTokenBar/
  limit-history.json` 에 사용자의 실제 한도(97·100%)를 기록했다 — 테스트가 실 endpoint 를 때린
  것이다. 같은 부류가 `LocalUsageCache`(`usage-cache.json`)에도 있었고 아래에서 함께 닫혔다.
  방어는 "테스트가 주입하기"가 아니라 **스토어 자신이 실앱에서만 디스크를 만지는 것**이다 —
  판정은 `AppEnv.persistsToUserLocation(injectedFileURL:isBundledApp:)` 한 곳에만 두고
  (`LimitHistoryStore`·`LocalUsageCache` 가 공유) 주입 경로면 항상 live, 아니면 `isBundledApp` 에만 live.
  **읽기도 함께 막는다** — 쓰기만 막으면 테스트가 사용자의 실제 캐시를 읽어 픽스처와 섞인 상태로
  단언하게 된다(격리는 양방향이라야 성립).

  - **`LocalUsageCache` 도 같은 결함이었고 2026-08-30 에 닫혔다.** 발화 경로가 두 갈래였는데 **둘 다
    개별 테스트의 잘못이 아니다**: (a) `testScreensDidSleepNotificationReachesTheStore` 가 `NSWorkspace`
    알림을 **브로드캐스트**하면 그 순간 살아 있는 *모든* `UsageStore` 가 받는다 — `UsageStore(autoRefresh:
    defaults:)` 는 `providers` 기본값이 **실물 프로바이더**라, 레지스트리만 확인하려고 만든 스토어까지
    `restoreFullPolling()` → `Task { refresh() }` 로 진짜 스캔을 돈다. (b) `setCustomScanRoots` 가 띄우는
    detached `Task` 는 테스트보다 오래 살아서, **클래스 단독 실행에선 프로세스가 먼저 끝나 안 보이고
    전체 실행에서만** 발화한다. → 클래스 단위 bisect 로 "재현 안 됨" 이 나와도 무결을 뜻하지 않는다.
  - **왜 기존 테스트가 못 걸렀나.** `LocalUsageCache` 를 쓰는 테스트는 **전부** `fileURL` 을 주입한다.
    주입은 *그 테스트*를 덮을 뿐 **프로세스**를 덮지 못하고, 기본 경로 분기는 그래서 구조적으로
    안 보인다. 커버리지도 무력하다 — 기본 경로 초기화가 1회만 실행돼도 라인은 covered 다.
  - **확인 방법(측정이 곧 증거).** `HOME` 을 바꿔 격리하려는 시도는 **무효다** — macOS 의
    `FileManager.urls(for: .applicationSupportDirectory)` 는 `$HOME` 이 아니라 사용자 DB 로 홈을 정한다
    (실측: `HOME=/tmp/x` 로 실행해도 `/Users/<me>/Library/...` 를 그대로 쓴다 → 거짓 음성).
    앱이 떠 있으면 mtime 비교도 오염된다(앱 자신이 같은 파일을 쓴다). 확실한 방법은 **쓰기·읽기 지점에
    임시 probe 를 심고 스위트를 돌리는 것**이다.
  - **회귀 가드의 함정 두 가지**(둘 다 결함 주입으로 실제로 드러났다):
    ① mtime 은 **첫 스캔 전에** 찍어야 한다 — 두 번째 호출은 `dirty == false` 라 throttle 이전에 조기
    반환하므로, 첫 호출 뒤에 찍으면 게이트를 없애도 창 안에 쓰기가 없어 통과한다.
    ② 읽기 게이트는 엔트리 수로 검증되지 않는다 — 사용자 blob 은 픽스처 루트 밖 절대경로 키라 결과에
    안 섞인다. 로드된 blob 수(`cachedBlobCount`) 같은 **직접 관측점**이 필요하다.

- **An empty SwiftUI `Settings` scene is still a real window.** The menu bar app registered
  `Settings { EmptyView() }` solely to satisfy its SwiftUI `App` entry point, although actual
  settings are hosted inside `PopoverView`. This leaves an unnecessary standalone Settings
  window available to framework launch/reopen behavior; the declaration predates the reported
  update. Keep the SwiftUI `App` and delegate adapter, and use `_EmptyScene()` instead of
  registering a window. The public underscored empty scene is present in macOS 14's SwiftUI;
  a bare empty `SceneBuilder` body does not compile with the macOS 14.5 SDK. Existing navigation
  tests only exercised
  the popover's settings flag and missed the separate framework-owned scene. Compare actual
  SwiftUI cold launch and status-item popover placement: changing startup to manual AppKit
  introduced clipped first-show geometry and was removed rather than adding placement code.

- **OCR output is an interpretation of rendered pixels.** `ZeroUsageHomeRenderingTests`
  failed on CI because Vision ranked `이번 달 일벌` before the correct `이번 달 일별`
  at the same maximum confidence. The saved fixture visibly contained the correct caption
  and chart; fixed-2× capture and lexical hints did not change the candidate ordering.
  Match the exact localized chart caption within one candidate from one observation's
  maximum-confidence tie, identically in both history states. Do not combine candidates,
  accept lower-confidence alternatives, or seed recognition with the expected vocabulary.
  Period summaries retain their top-1 text assertions. Hiding `MonthDailyTrend` must still
  fail the historical-chart assertion. Keep explicit pixel density, candidate diagnostics,
  and both CI fixture PNGs so recognition failures can be checked against rendered pixels.
  Other OCR harnesses passed the same CI runs; this repair is limited to the failing fixture.

- **A native coordinate test must hit the requested glyphs and await the whole transition.**
  CI run `41867694174` failed only the new region-chip test: Kanto's Maple card remained
  visible after one Johto click, although the local full gate passed. The test clicked the
  midpoint of Vision's whole observation and bypassed the existing navigation helper's
  bounded transition retry. Vision can combine adjacent chip labels into one observation,
  and native SwiftUI hit testing can lag the first rendered pixels. The original test saved
  neither click bounds nor pixels, so the CI log could not distinguish those two paths.
  Resolve the label's substring range against the same `VNRecognizedText` candidate and use
  its glyph bounds; do not fall back to the merged row's midpoint. Check the complete target
  state from one OCR snapshot before and after each bounded attempt, stopping immediately
  on success so a late first click is not blindly toggled back off. The class sweep found
  existing Back-navigation transitions already used a bounded retry; keep this repair on
  the new region interaction. Preserve exact both-visible → Johto-only → both-visible checks,
  log selected candidates/bounds, and save before/filtered/restored/failure PNGs into CI's
  existing native-render artifact. `testClickBoundsFocusOnTheRequestedTextInsideAMergedObservation`
  fails when glyph bounds are replaced by the full observation. The real CollectionView
  interaction must still fail if the production region selection is disconnected, even after
  all retry attempts. No production UI behavior or CI gate is changed for this harness repair.

- **Retrying a toggle is only safe when the screen settles between attempts.**
  `testRegionChipFiltersMountedCollectionAndTogglesBack` kept failing on unrelated PRs (CI runs
  `41991406830`, `42189590277`, `42297809746`, `42685395324`) while `main` passed. The chip
  runs its selection inside `withAnimation`, and the offscreen CI window did not finish that
  0.15 s fade within the 1 s attempt window: the saved `dex-region-failed.png` shows one card
  with Maple and `#152` cross-faded. The bounded retry from the entry above then pressed the
  chip again, which toggles the selection back, so the five attempts alternated between two
  states and none of them rendered completely. The local gate could not catch it because
  animations tick normally on a developer display. `host(_:_:)` now clears the transaction
  animation for the hosted `CollectionView`, so each press renders its final state on the next
  update. Stretching the chip animation to 30 s reproduces the CI failure locally without this
  change (five clicks, both phases stuck) and passes with it (one click per phase). The class
  sweep found the other native-click harnesses do not retry a toggling control, and none of
  them failed in those runs, so they are unchanged. Production animation is untouched.

- **Use unambiguous fixture words for exact OCR navigation assertions.**
  `DexBackNavigationTests.testBackFromDetailReturnsTheLogToWhereItWas` failed in CI run
  `39184274574`: after Back, Vision read the artificial oldest-catch label `Mon1` as
  `Mont`/`Monl` even though the rendered log had reached its bottom rows. Retrying the same
  pixels could not recover a candidate that was absent. A subsequent successful feature-branch
  run used `Oldest`, but that fixture repair had not reached `main`. Name only the first catch
  `Oldest` and keep the exact OCR match, rendered-row click, Back round trip, and segment-switch
  reset assertions. The production `CollectionView` and OCR candidate acceptance stay unchanged.
  This keeps the guard focused on restoring the viewed catch row rather than reading an
  ambiguous digit in a synthetic name.

- **A wider navigation label must not squeeze numeric period summaries.** Adding the localized
  recap capsule to the home's fixed-width summary row left too little space for its week/month
  labels and costs: the real English and German popovers split `$31.64` and `$121.30` across
  lines. The existing production render used Korean with costs disabled, so it never exercised
  that combination. Preserve the period totals' intrinsic width and let `ViewThatFits` move
  the recap button to a trailing row when the inline arrangement does not fit. If the two period
  groups alone exceed the content width (German `Nicht verfügbar`), stack those groups too;
  forcing their combined intrinsic width expands and clips the entire popover. The sibling
  Claude account period row has no recap control and does not share this trigger.
  `testRecapLabelKeepsPeriodCostsOnOneLine` renders the full production popover in English
  and German with costs enabled and requires each complete amount in one top-ranked OCR
  observation. Restoring the previous inline row makes both languages fail; joining OCR
  observations would conceal the broken digits. `testUnavailablePeriodCostsKeepGermanHomeWithinPopover`
  also requires the full leading home captions and both unavailable labels, so a clipped
  popover cannot pass merely because its trailing recap button remains visible.
  Match OCR recognition languages to each fixture: inheriting Korean for English made CI
  read `This` as `Thls` despite correct pixels. The period-cost fixtures retain strict labels
  and complete amounts; the original Korean quiet-day fixtures own the strict chart assertion.
  On the same CI image, English-only recognition corrected the period label but still read
  the unrelated chart caption `Daily` as `Dally`; do not teach OCR that misspelling or relax
  the original chart guard to make a period-row regression pass.
