import AppKit
import Foundation
import Observation
import PokeTokenBarShared
import UserNotifications

/// burn rate 단계 — companion 표시 상태(작업/집중) 판정에 사용.
enum BurnTier: Sendable {
    case idle, normal, fast, blazing
}

@MainActor
@Observable
final class UsageStore {
    // MARK: 상태

    private(set) var snapshots: [ProviderSnapshot] = []
    private(set) var limits: LimitStatus?
    /// Official limits of the additional Claude config folders (Settings → Advanced), one entry per
    /// account, in Settings order. The default account stays in `limits`; `claudeAccounts` merges both.
    private(set) var additionalLimits: [AdditionalClaudeLimits] = []
    /// A folder has no fresh limits and a manual (Keychain) refresh can fix it: the popover offers it.
    /// Expired folders do not count, a refresh cannot renew their token.
    private(set) var additionalLimitsPending = false
    private(set) var codexLimits: CodexRateLimitStatus?
    private(set) var codexLimitsUpdatedAt: Date?
    private(set) var antigravityLimits: AntigravityRateLimitStatus?
    private(set) var antigravityLimitsUpdatedAt: Date?
    private(set) var antigravityLimitsAuthExpired = false
    private(set) var cursorLimits: CursorRateLimitStatus?
    private(set) var cursorLimitsUpdatedAt: Date?
    private(set) var cursorLimitsAuthExpired = false
    private(set) var openCodeGoLimits: OpenCodeGoRateLimitStatus?
    private(set) var openCodeGoLimitsUpdatedAt: Date?
    private(set) var openCodeGoLimitsAuthExpired = false
    private(set) var grokLimits: GrokCreditStatus?
    private(set) var grokLimitsUpdatedAt: Date?
    private(set) var grokLimitsAuthExpired = false
    private(set) var limitsUpdatedAt: Date?
    private(set) var limitsAvailable = true
    /// Claude 한도 인증이 만료된 **출처**. nil = 만료 아님. 성공 시 해제.
    /// 출처를 남기는 이유는 처방이 다르기 때문이다 — 자세한 근거는 `updateAuthExpired` 주석.
    enum LimitsAuthExpiry: Equatable { case oauth, sessionKey }
    private(set) var limitsAuthExpiry: LimitsAuthExpiry?
    /// Claude 한도 조회가 만료로 실패한 상태 — UI 에서 명확한 안내+재시도 노출용.
    /// 성공 시 해제. 자동 폴링은 무프롬프트라 만료 토큰을 스스로 못 고치므로 사용자 액션 유도가 필요.
    /// **출처와 따로 저장하지 않는다** — 두 필드를 각자 갱신하면 한쪽만 지워져 배너가 남는다.
    var limitsAuthExpired: Bool { limitsAuthExpiry != nil }
    /// providerID → 프로바이더 상태 페이지 인시던트 지표(표시 전용). 조회 실패 시 이전 값 유지.
    private(set) var statuses: [String: ProviderStatus] = [:]
    private(set) var lastUpdated: Date?
    private(set) var isRefreshing = false
    private var refreshPending = false          // 진행 중 refresh 에 겹친 요청을 1회 코얼레싱(드롭 방지)
    private(set) var isRefreshingLimitToken = false
    private(set) var isRefreshingAntigravityLimits = false

    // MARK: Antigravity 자격증명 보관 상태 (설정 화면)
    /// 보관 중인 refresh token 의 나이. 설정 화면이 "언제부터 이 자격증명을 들고 있나" 를 보여준다 —
    /// 폐기 주기를 스스로 판단할 근거이자, 회전하지 않는 토큰의 유일한 관측 가능한 신호다.
    private(set) var antigravityCredentialSummary = AntigravityCredentialSummary(exists: false, obtainedAt: nil)
    private(set) var isRevokingAntigravityCredential = false
    private(set) var antigravityRevokeMessage: String?
    private(set) var lastErrorDescription: String?
    private var limitTokenRefreshFailure: (any Error)?
    var limitTokenRefreshError: String? {
        limitTokenRefreshFailure.map { Self.friendlyLimitError($0, L(localizationLanguage)) }
    }
    /// The popover shows the failure above the account tabs, where it would read as everyone's:
    /// next to other accounts it names the default one, the only account this error is about.
    var limitTokenRefreshMessage: String? {
        guard let error = limitTokenRefreshError else { return nil }
        let accounts = claudeAccounts
        guard accounts.count > 1, let account = accounts.first(where: \.isDefault) else { return error }
        return "\(account.title) · \(error)"
    }

    /// Antigravity 갱신 실패 문구. 없으면 사용자가 버튼을 눌러도 **아무 일도 안 일어난 것처럼 보인다**
    /// (실사용자 리포트 2026-08-31) — 로그에만 남고 화면에는 흔적이 없었다. Claude 쪽과 같은 계약:
    /// 사용자 동작 경로에서만 세우고, 성공하면 지운다(자동 폴 실패로 문구를 띄우면 상시 노이즈가 된다).
    private var antigravityLimitRefreshFailure: (any Error)?
    var antigravityLimitRefreshError: String? {
        antigravityLimitRefreshFailure.map { Self.friendlyLimitError($0, L(localizationLanguage)) }
    }

    func lastErrorMessage(_ l: L) -> String? {
        lastErrorDescription.map { l.usageRefreshError + "\n" + $0 }
    }

    // MARK: Bubble Alert State
    /// Transient speech-bubble payload for the floating pet. Cleared after the TTL.
    private(set) var currentBubbleAlert: LimitAlert?
    private var currentBubbleDate: Date = .distantPast

    // MARK: 설정 (UserDefaults)

    /// 0 = manual
    var refreshInterval: TimeInterval {
        didSet {
            defaults.set(refreshInterval, forKey: "refreshInterval")
            reschedule()
        }
    }
    /// The Settings sliders overlap (warn 50…95, crit 80…100), so moving one past the other pushes
    /// the other along by one slider step. Otherwise a window between them raises a critical
    /// alert below the warning line and the warning tier never fires.
    static let thresholdGap: Double = 5
    var warnThreshold: Double {
        didSet {
            defaults.set(warnThreshold, forKey: "warnThreshold")
            if critThreshold <= warnThreshold { critThreshold = warnThreshold + Self.thresholdGap }
        }
    }
    var critThreshold: Double {
        didSet {
            defaults.set(critThreshold, forKey: "critThreshold")
            if warnThreshold >= critThreshold { warnThreshold = critThreshold - Self.thresholdGap }
        }
    }
    // 메뉴바 표시 항목 (복수 선택 가능)
    var showTokensInMenu: Bool {
        didSet { defaults.set(showTokensInMenu, forKey: "showTokensInMenu") }
    }
    var showCostInMenu: Bool {
        didSet { defaults.set(showCostInMenu, forKey: "showCostInMenu") }
    }
    var showLimitInMenu: Bool {
        didSet { defaults.set(showLimitInMenu, forKey: "showLimitInMenu") }
    }
    var showGrowthInMenu: Bool {
        didSet { defaults.set(showGrowthInMenu, forKey: "showGrowthInMenu") }
    }
    /// 한도 % 표시 방식 — 사용한 양(기본) 또는 남은 양. 숫자 표시에만 적용되고
    /// 경고/위험 판정·게이지 채움·알림은 사용률 원값 기준을 유지한다(경고 의미론 분리).
    enum LimitDisplayMode: String, CaseIterable {
        case used, remaining
    }
    var limitDisplayMode: LimitDisplayMode {
        didSet { defaults.set(limitDisplayMode.rawValue, forKey: "limitDisplayMode") }
    }
    var dailyTrendWindow: DailyTrendWindow {
        didSet { defaults.set(dailyTrendWindow.rawValue, forKey: "dailyTrendWindow") }
    }
    /// 상시 표시 애니메이션(메뉴바 스프라이트 + 플로팅 펫)의 부드러움 ↔ 배터리 절충.
    ///
    /// 값은 GIF 프레임 지속의 **하한**(초)으로, `GIFDecoder.capFrameRate` 가 프레임을 솎아내
    /// 적용한다 — 재생 속도는 어느 프리셋에서도 원본과 같고 초당 프레임 수만 달라진다.
    /// 왜 사용자 선택인가: 프레임당 비용이 상태바 재합성(FrontBoardServices IPC + 렌더 fence)이라
    /// 기기·스프라이트에 따라 체감과 배터리 영향이 갈린다 — 하나의 값으로 모두를 만족시킬 수 없다.
    enum AnimationQuality: String, CaseIterable {
        case powerSaver, balanced, smooth

        /// 프레임 지속 하한(초) = fps 상한. **0 인 케이스를 만들지 마라** — 네이티브 fps 는
        /// idle wakeup 회귀다(근거는 defect-log '에너지' 절). 가드: `testNoAnimationQualityPresetDisablesTheCap`.
        var frameFloor: TimeInterval {
            switch self {
            case .powerSaver: 0.4   // ≈2.5fps
            case .balanced:   0.2   // ≈5fps
            case .smooth:     0.1   // ≈10fps
            }
        }

        /// macOS 저전력 모드를 반영한 유효 하한 — **저장된 선택은 건드리지 않는 파생값**이다.
        /// 저전력이면 powerSaver 하한까지 늦추고(이미 더 느린 선택은 그대로), 해제되면 선택값으로
        /// 돌아온다. "복원"이 계산 자체라 이전 값을 저장·복구할 상태가 없다 — 저전력 중 앱이
        /// 종료되거나 사용자가 설정을 바꿔도 충돌할 복원 로직이 존재하지 않는다.
        func effectiveFrameFloor(lowPower: Bool) -> TimeInterval {
            lowPower ? max(frameFloor, Self.powerSaver.frameFloor) : frameFloor
        }
    }
    var animationQuality: AnimationQuality {
        didSet { defaults.set(animationQuality.rawValue, forKey: "animationQuality") }
    }
    /// 팝오버가 그릴 활동 시각화. 저장된 rawValue 를 모르면 기본값으로 내려앉으므로, 시각화를
    /// 덜어낸 빌드로 되돌아가거나 `defaults write` 로 아무 값이나 들어와도 팝오버가 비지 않는다
    /// (`LimitDisplayMode` 와 같은 관대 복원).
    var activityVisualization: ActivityVisualization {
        didSet { defaults.set(activityVisualization.rawValue, forKey: "activityVisualization") }
    }
    // 알림(독립 토글)
    var limitNotifications: Bool {
        didSet { defaults.set(limitNotifications, forKey: "limitNotifications") }
    }
    var companionNotifications: Bool {
        didSet { defaults.set(companionNotifications, forKey: "companionNotifications") }
    }
    /// 새 버전 알림(팝오버 업데이트 배너) 표시 여부 — 기본 켬. 끄면 배너 숨김(수동 확인은 설정에서 가능).
    var updateNotificationsEnabled: Bool {
        didSet { defaults.set(updateNotificationsEnabled, forKey: "updateNotificationsEnabled") }
    }
    /// 프로바이더 상태(인시던트) 조회 — 기본 켬. 표시 전용(알림 아님). Claude/OpenAI statuspage.io.
    var statusChecksEnabled: Bool {
        didSet { defaults.set(statusChecksEnabled, forKey: "statusChecksEnabled") }
    }
    // 플로팅 펫 (데스크톱 위 고정 오버레이 — 스스로 이동하지 않음, 드래그로만 위치 변경)
    var floatingPetEnabled: Bool {
        didSet { defaults.set(floatingPetEnabled, forKey: "floatingPetEnabled") }
    }
    /// Always show the companion's back sprite, regardless of usage. A display preference only. Default off.
    var alwaysFacesBack: Bool {
        didSet { defaults.set(alwaysFacesBack, forKey: "alwaysFacesBack") }
    }
    /// 플로팅 펫 스프라이트 한 변 크기(pt).
    var floatingPetSize: Double {
        didSet { defaults.set(floatingPetSize, forKey: "floatingPetSize") }
    }
    /// Show limit alerts as speech bubbles on the floating pet. Default on; independent of Notification Center.
    var floatingPetBubbleAlerts: Bool {
        didSet { defaults.set(floatingPetBubbleAlerts, forKey: "floatingPetBubbleAlerts") }
    }
    /// Let coding agents drive the floating pet through `poketokenbar://agent` URLs. Default on —
    /// nothing happens until the user wires an agent hook.
    var floatingPetAgentActivity: Bool {
        didSet { defaults.set(floatingPetAgentActivity, forKey: "floatingPetAgentActivity") }
    }
    var disableKeychainAccess: Bool {
        didSet {
            defaults.set(disableKeychainAccess, forKey: "disableKeychainAccess")   // 저장 누락이던 기존 버그 — 재시작 후 풀렸음
            KeychainAccessGate.isDisabled = disableKeychainAccess
            // A folder's own session key needs no Keychain either, like the default key below.
            if disableKeychainAccess { clearAdditionalClaudeAccounts(keeping: accountSessionKeyPaths) }
            // 세션 키/토큰 파일이 있으면 Keychain 없이도 한도를 조회할 수 있으므로 섹션을 지우지 않는다.
            if disableKeychainAccess && !sessionKeyConfigured {
                limits = nil
                limitsAvailable = false
            }
            if disableKeychainAccess && !antigravityLimitsProvider.hasTokenFile {
                antigravityLimits = nil
                antigravityLimitsAuthExpired = false
            }
            if !disableKeychainAccess || sessionKeyConfigured || !accountSessionKeyPaths.isEmpty
                || antigravityLimitsProvider.hasTokenFile {
                Task { await refresh() }
            }
        }
    }
    /// iPhone companion HTTP server — 기본 꺼짐. 켜면 port 7845 에 NWListener 를 열어
    /// PhonePayloadServer 가 /stats 엔드포인트로 JSON 을 서빙한다.
    var phoneServerEnabled: Bool {
        didSet {
            defaults.set(phoneServerEnabled, forKey: "phoneServerEnabled")
            if !phoneServerEnabled {
                Task { try? await CloudSyncGate.delete() }
            }
        }
    }
    /// 폰이 `/stats` 를 가져올 때 제시하는 페어링 코드 — 서버는 `*:7845` 로 LAN 전체에 열리고
    /// Bonjour 로 광고까지 하므로 이 코드가 인증의 유일한 근거다. 최초 1회 생성해 보관한다.
    private(set) var phoneServerPairingCode: String {
        didSet { defaults.set(phoneServerPairingCode, forKey: "phoneServerPairingCode") }
    }

    /// 코드가 노출됐을 때(스크린샷·화면공유) 재발급. 폰은 새 코드를 다시 입력해야 한다.
    func regeneratePhoneServerPairingCode() {
        phoneServerPairingCode = PhonePairingCode.generate()
    }

    static let intervalPresets: [(label: String, value: TimeInterval)] = [
        ("수동", 0), ("1분", 60), ("2분", 120), ("5분", 300), ("15분", 900),
    ]

    /// 앱 언어 미러(알림 현지화용). 단일 소스는 CompanionStore.language —
    /// 설정 변경/기동 시 동기화한다.
    var localizationLanguage: AppLanguage = .systemDefault   // companion.language 로 재시드 전까지의 기본(실행순서 무관 안전)

    private let providers: [any UsageProvider]

    /// Registered usage sources — Settings lists these so extra scan folders
    /// stay provider-tagged (#177). Do not grow one text field per provider.
    var registeredProviders: [(id: String, displayName: String)] {
        providers.map { (id: $0.id, displayName: $0.displayName) }
    }

    /// 등록된 프로바이더 id 목록 — 확장 규약 레지스트리 무결성 테스트용.
    var registeredProviderIDs: [String] { registeredProviders.map(\.id) }

    /// Providers the user switched off in Settings. Stored as an opt-out list so a newly added
    /// provider is tracked by default. A disabled provider is not read at all: no tab, no totals,
    /// no companion XP, no official limits.
    private(set) var disabledProviderIDs: Set<String> = []
    static let disabledProvidersKey = "disabledProviderIDs"
    static let legacyHiddenProvidersKey = "hiddenProviders"

    func isProviderEnabled(_ id: String) -> Bool { !disabledProviderIDs.contains(id) }

    func setProviderEnabled(_ id: String, _ enabled: Bool) {
        guard enabled != isProviderEnabled(id) else { return }
        if enabled { disabledProviderIDs.remove(id) } else { disabledProviderIDs.insert(id) }
        defaults.set(disabledProviderIDs.sorted(), forKey: Self.disabledProvidersKey)
        // Drop the tab now instead of waiting for the next poll.
        if !enabled { snapshots.removeAll { $0.providerID == id } }
        Task { await refresh() }
    }

    private var activeProviders: [any UsageProvider] {
        providers.filter { isProviderEnabled($0.id) }
    }

    func customScanRoots(for providerID: String) -> String {
        defaults.string(forKey: CustomScanRoots.defaultsKey(for: providerID)) ?? ""
    }

    func setCustomScanRoots(_ value: String, for providerID: String) {
        let key = CustomScanRoots.defaultsKey(for: providerID)
        let previous = defaults.string(forKey: key) ?? ""
        guard value != previous else { return }
        defaults.set(value, forKey: key)
        LocalUsageReader.invalidateProjectRootsCache()
        Task {
            await LocalAdditionalUsageReader.invalidateScanCache()
            await refresh()
        }
    }
    private let limitsProvider: any ClaudeLimitsProviding
    private let additionalClaudeLimitsProvider: @Sendable (URL) -> any ClaudeLimitsProviding
    private let discoverClaudeConfigDirs: @Sendable () -> [URL]
    private let readDefaultIdentity: @Sendable () -> AccountIdentity?
    private let readLastPrompt: @Sendable (URL) -> Date?
    private let claudeUsageEntries: @Sendable (Date) async -> [LocalUsageReader.Entry]
    /// Pulls cloud-session records into the mirror folder; true when a transcript file changed.
    private let pullCloudSessions: @Sendable () async -> Bool
    /// Uploads opted-in providers' entries for the iPhone's own count.
    private let publishPhoneLedger: @Sendable ([PhoneLedgerPublisher.Source]) async -> Void
    private var cloudSessionPullInFlight = false
    /// Shares the claude.ai session key with the iPhone (nil deletes it).
    private let shareClaudeSessionKey: @Sendable (SharedClaudeSessionKey?) async -> Bool
    /// What the iPhone last received. `.none` until this launch has shared once, so a key removed
    /// while the app was closed is still deleted from iCloud.
    private var sharedClaudeSessionKey: SharedClaudeSessionKey?? = .none
    private let readPromptHistory: @Sendable (URL) -> ClaudeAccountUsageAttribution.Prompts
    /// Rate limits apply per account: one folder's 429 pauses that folder only, never the default
    /// account (which keeps its own backoff) nor the other folders.
    private var additionalBackoff: [String: (until: Date, interval: TimeInterval)] = [:]
    /// One provider per folder, kept across polls: each owns the in-memory token the automatic path relies on.
    private var additionalProviders: [String: any ClaudeLimitsProviding] = [:]
    /// 세션 키 저장·조직 조회. 조회 체인과 같은 인스턴스를 공유한다(기본값은 `.shared`).
    private let sessionKeys: any SessionKeyManaging
    /// Each additional folder's own session key, for Settings. The limits chain of that folder reads
    /// the same file (`ChainedLimitsProvider.forConfigRoot`).
    private let accountSessionKeys: @Sendable (URL) -> any SessionKeyManaging
    private let codexLimitsProvider: any CodexLimitsProviding
    private let antigravityLimitsProvider: any AntigravityLimitsProviding
    private let cursorLimitsProvider: any CursorLimitsProviding
    private let openCodeGoLimitsProvider: any OpenCodeGoLimitsProviding
    private let grokLimitsProvider: any GrokLimitsProviding
    private let statusProvider: any ProviderStatusProviding
    /// Local limit-utilization time series. Injected so tests get a temp file instead of the
    /// user's real Application Support history.
    let limitHistory: LimitHistoryStore
    /// 설정 저장소 — 테스트는 suite 를 주입해 실제 사용자 설정을 오염시키지 않는다.
    private let defaults: UserDefaults
    private var timer: Timer?
    private var networkMonitor: NetworkReachabilityMonitor?
    private var displayAsleep = false      // 디스플레이 꺼짐 동안 폴링을 늦춘다 (배터리 — 정지가 아니다)
    /// Missing screensDidWake left polling stuck at the display-sleep floor (#350 upstream: there it
    /// stopped polling outright). Each refresh and system wake re-checks the real display state.
    private let displaysAsleep: @MainActor () -> Bool
    private var emptyUsageRetryTask: Task<Void, Never>?
    /// 한도 알림 상태(엣지 트리거) — 창 이름 → 이미 알린 최고 tier(0=없음, 1=경고, 2=위험).
    /// utilization 이 경고선 아래로 내려가면 맵에서 제거해 재무장. resets_at 같은 매 fetch 변하는
    /// 휘발성 필드를 키에 쓰지 않는다(rolling 주간 창 resets_at 가 매번 달라져 80·81·84…
    /// 갱신마다 재알림되던 회귀 원인 제거).
    private var notifiedTier: [String: Int] = [:]

    /// 매 refresh 완료(한도 로드 후) 시 호출 — companion 갱신·사탕 지급을 한도가 신선한 시점에 묶는다.
    /// observeStore(menuTitle)만으론 showLimitInMenu=false 일 때 한도 변경이 companion 에 전달 안 됨
    /// (menuTitle 미변경) → 지급은 이 훅으로 확실히 트리거한다. AppDelegate 가 설정.
    var onRefresh: (@MainActor () -> Void)?

    // MARK: 파생값

    var todayTotalTokens: Int {
        // 날짜 가드: 스냅샷의 일자가 현재 로컬 날짜와 다르면 (자정 직후 등) 합계에서 제외
        let todayKey = LocalUsageReader.todayKey()
        return snapshots.reduce(0) { $0 + ($1.today?.date == todayKey ? $1.todayTotalTokens : 0) }
    }

    /// 오늘 사용량을 프로바이더 고유 ID별로 제공한다.
    ///
    /// companion 적립 장부는 전체 합계가 아니라 이 map을 기준으로 한다. `today == nil`인
    /// carrier snapshot이나 오늘이 아닌 snapshot은 map에서 제외한다. 그러면 프로바이더가
    /// 이번 refresh에서 보고하지 않은 경우에는 해당 프로바이더의 기존 장부를 건드리지 않고,
    /// 실제 오늘 수치가 있는 프로바이더만 증분 계산에 참여한다.
    /// 키는 `UsageProvider.id`를 그대로 사용하며, 프로바이더 등록/식별자 정책은
    /// `docs/reference/provider-extension.md`를 따른다.
    var todayTokensByProvider: [String: Int] {
        let todayKey = LocalUsageReader.todayKey()
        return snapshots.reduce(into: [:]) { result, snapshot in
            guard let today = snapshot.today, today.date == todayKey else { return }
            result[snapshot.providerID] = today.totalTokens
        }
    }

    /// 사용량 데이터(스냅샷)가 하나라도 있는가 — companion sleep 판정용
    var hasUsageData: Bool { !snapshots.isEmpty }

    /// Up to two items stack vertically. With more items, combine non-limit items to keep two lines;
    /// available limits always get their own bottom line. An empty array shows only the sprite.
    var menuLines: [String] {
        menuLines(growthText: nil)
    }

    func menuLines(growthText: String?) -> [String] {
        // Saved growth is available even before the first usage refresh finishes.
        guard lastUpdated != nil else { return growthText.map { [$0] } ?? ["—"] }
        var usage: [String] = []
        if showTokensInMenu { usage.append(TokenFormatter.compact(todayTotalTokens)) }
        if showCostInMenu, showsCost { usage.append(todayUsageCost.text(L(localizationLanguage), compact: true)) }
        if let growthText { usage.append(growthText) }
        let limit = menuLimitLine   // nil = 한도 미표시/미가용

        if let limit, usage.count >= 2 {
            return [usage.joined(separator: " · "), limit]
        }
        if usage.count > 2 {
            return [usage.dropLast().joined(separator: " · "), usage[usage.count - 1]]
        }
        // 그 외(2개 이하) → 각 항목 개별 세로 줄
        var lines = usage
        if let limit { lines.append(limit) }
        return lines
    }

    /// 메뉴바 한도 줄 — **오늘 실제 사용한 프로바이더만** 한 줄에 나란히(미사용/미가용이면 nil).
    /// 한도 소스는 프로바이더 고유(Claude=OAuth·Codex=프로세스·Antigravity=OAuth)라 providerID 로 명시 분기(확장 규약).
    /// %는 limitDisplayMode 를 따르되 접미사 없음 — 좁은 표면이고 방향은 사용자가 고른 설정이 말해 준다
    /// (배터리 메뉴바 % 관례). 자기설명 접미사("남음")는 팝오버 행에서만.
    private var menuLimitLine: String? {
        let parts = menuLimitParts()
        return parts.isEmpty ? nil : parts.map(\.text).joined(separator: " · ")
    }

    /// One menu bar limit item: its text plus what its color is judged from.
    struct MenuLimitPart: Equatable {
        var text: String
        var utilization: Double
        /// Elapsed fraction of the window; nil when its reset time or length is unknown.
        var pace: Double?
    }

    func menuLimitParts(now: Date = Date()) -> [MenuLimitPart] {
        guard showLimitInMenu else { return [] }
        let usedToday = Set(snapshots.filter { $0.todayTotalTokens > 0 }.map(\.providerID))
        var parts: [MenuLimitPart] = []
        func add(_ label: String, _ utilization: Double, reset: Date? = nil, span: TimeInterval? = nil) {
            let pace = reset.flatMap { reset in span.flatMap { Self.paceFraction(resetsAt: reset, span: $0, now: now) } }
            parts.append(MenuLimitPart(text: "\(label) \(TokenFormatter.percent(limitDisplayPercent(utilization)))",
                                       utilization: utilization, pace: pace))
        }
        if let (window, span) = menuClaudeAccount?.status.headlineWindow, let utilization = window.utilization {
            add("Claude", utilization, reset: window.resetDate, span: span)
        }
        if usedToday.contains("codex"), let usedPercent = codexLimits?.maxPrimaryUsedPercent {
            // The window the percentage came from, so the pace belongs to the same bucket.
            let window = codexLimits?.visibleSnapshots.compactMap(\.primary).first { $0.usedPercent == usedPercent }
            add("Codex", Double(usedPercent), reset: window?.resetDate, span: window?.windowSpan)
        }
        if usedToday.contains("antigravity"), let usedPercent = antigravityLimits?.maxPrimaryUsedPercent {
            add("AGY", usedPercent)
        }
        if usedToday.contains("cursor"), let usedPercent = cursorLimits?.planUsage?.usedPercent {
            add("Cursor", usedPercent)
        }
        if usedToday.contains("opencode"), let window = openCodeGoLimits?.rolling,
           let utilization = window.utilization(now: now) {
            add("OpenCode", utilization, reset: window.activeReset(now: now), span: LimitWindowSpan.fiveHour)
        }
        if usedToday.contains("grok"), let status = grokLimits, let utilization = status.utilization(now: now) {
            add("Grok", utilization, reset: status.activeReset(now: now), span: status.periodSpan)
        }
        return parts
    }

    /// Which menu bar limit items are drawn in their gauge color.
    enum MenuLimitColorMode: String, CaseIterable {
        /// Every item, in all six tiers (the default).
        case gauge
        /// Only items running faster than pace; calm items keep the system text color.
        case attention
        /// None — the system text color, as before.
        case off
    }
    var menuLimitColorMode: MenuLimitColorMode {
        didSet { defaults.set(menuLimitColorMode.rawValue, forKey: "menuLimitColorMode") }
    }

    /// A menu bar limit item and the tier its whole text is colored in.
    struct MenuLimitColorRun: Equatable {
        var text: String
        var tier: PaceTier
    }

    /// The colored items, left to right. Separators and the token/cost line are never included.
    func menuLimitColorRuns(now: Date = Date()) -> [MenuLimitColorRun] {
        guard menuLimitColorMode != .off else { return [] }
        return menuLimitParts(now: now).compactMap { part in
            let tier = PaceTier.gauge(utilization: part.utilization, pace: part.pace,
                                      warnThreshold: warnThreshold, critThreshold: critThreshold)
            if menuLimitColorMode == .attention && tier.isCalm { return nil }
            return MenuLimitColorRun(text: part.text, tier: tier)
        }
    }

    /// The account whose headline percentage (5h, else weekly) the menu bar shows, nil when it shows none.
    private var menuClaudeAccount: ClaudeAccountLimits? {
        guard showLimitInMenu,
              snapshots.contains(where: { $0.providerID == "claude_code" && $0.todayTotalTokens > 0 }),
              let account = trackedClaudeAccount, account.status.headlineWindow != nil
        else { return nil }
        return account
    }

    /// With several accounts the menu bar percentage can switch account on its own: the tooltip names it.
    var menuToolTip: String? {
        guard claudeAccounts.count > 1, let account = menuClaudeAccount else { return nil }
        return L(localizationLanguage).trackedAccountToolTip(account.title)
    }

    /// 표시용 한도 % 변환 — remaining 모드면 100−사용률(0 하한: 사용률이 100 을 넘어도 음수 금지).
    /// 숫자와 게이지 채움에 함께 사용한다. 경고색·알림 판정은 원래 사용률을 유지한다.
    nonisolated static func displayPercent(_ utilization: Double, mode: LimitDisplayMode) -> Double {
        mode == .remaining ? max(0, 100 - utilization) : utilization
    }

    func limitDisplayPercent(_ utilization: Double) -> Double {
        Self.displayPercent(utilization, mode: limitDisplayMode)
    }

    /// 페이스(균등 소진) 기준선 — 창이 얼마나 지났는지(0…1). 시간 기반이라 burn 데이터가 없어도,
    /// 어느 프로바이더든 리셋 시각과 창 길이만 있으면 나온다(`fiveHourForecast` 의 burn 외삽과 보완 관계).
    /// 0…1 밖이면 **clamp 하지 않고 nil** — 5시간 창은 첫 요청 때 시작하므로 유휴 상태에 낡은
    /// resets_at 이 남을 수 있고, 그걸 양 끝으로 붙여 그리면 "막 시작/끝났다"는 거짓말이 된다.
    /// 잘못된 위치의 선은 선이 없는 것보다 나쁘다.
    nonisolated static func paceFraction(resetsAt: Date, span: TimeInterval, now: Date) -> Double? {
        guard span > 0 else { return nil }
        let fraction = (span - resetsAt.timeIntervalSince(now)) / span
        guard fraction.isFinite, (0...1).contains(fraction) else { return nil }
        return fraction
    }

    /// 단일 줄 표현 — 관찰(observeStore)·접근성·1줄 렌더 폴백용. 세로 렌더는 menuLines 사용.
    var menuTitle: String { menuLines.joined(separator: " · ") }

    /// Snapshots that participate in cost aggregates / cost UI.
    var costingSnapshots: [ProviderSnapshot] { snapshots.filter(\.reportsCost) }

    /// Whether a connected provider participates in cost reporting, including unavailable amounts.
    var showsCost: Bool { !costingSnapshots.isEmpty }

    var todayUsageCost: UsageCost {
        let todayKey = LocalUsageReader.todayKey()
        return costingSnapshots.reduce(into: UsageCost()) { total, snapshot in
            if let day = snapshot.today, day.date == todayKey { total.add(day.usageCost) }
        }
    }
    var todayCostTotal: Double { todayUsageCost.amount }
    var weekUsageCost: UsageCost {
        costingSnapshots.reduce(into: UsageCost()) { total, snapshot in
            if let period = snapshot.weekTotal { total.add(period.usageCost) }
        }
    }
    var monthUsageCost: UsageCost {
        costingSnapshots.reduce(into: UsageCost()) { total, snapshot in
            if let period = snapshot.monthTotal { total.add(period.usageCost) }
        }
    }

    /// 프로바이더 탭 선택 해석 — 선호 id 가 연결돼 있으면 그것, 아니면(첫 실행/연결 해제) 첫 번째.
    func snapshot(preferring id: String?) -> ProviderSnapshot? {
        if let id, let s = snapshots.first(where: { $0.providerID == id }) { return s }
        return snapshots.first
    }

    var weekTotalTokens: Int { snapshots.reduce(0) { $0 + ($1.weekTotal?.totalTokens ?? 0) } }
    var weekCostTotal: Double { weekUsageCost.amount }
    var monthTotalTokens: Int { snapshots.reduce(0) { $0 + ($1.monthTotal?.totalTokens ?? 0) } }
    var monthCostTotal: Double { monthUsageCost.amount }

    /// This month's day-by-day totals summed across providers, in date order.
    ///
    /// A provider that reports no series is simply absent from the sum — the remaining providers
    /// still add up, which is how a `nil` degrades. Cost follows `monthCostTotal`: tokens from
    /// every provider, with source/estimate/unknown coverage preserved for partial totals.
    ///
    /// The date axis is the union of the providers' own axes. In practice they agree (all built
    /// from the same `startOfMonth(now)`), but taking the union rather than one provider's array
    /// means a provider whose scan straddled midnight cannot truncate everyone else's last day.
    var monthDailyTotals: [DailyUsage] {
        var byDay: [String: DailyUsage] = [:]
        for snapshot in snapshots {
            guard let series = snapshot.monthDaily else { continue }
            let countsCost = snapshot.reportsCost
            for day in series {
                var merged = byDay[day.date] ?? DailyUsage(
                    date: day.date, inputTokens: 0, outputTokens: 0,
                    cacheCreationTokens: 0, cacheReadTokens: 0, totalTokens: 0, totalCost: 0, costCoverage: .empty)
                merged.inputTokens += day.inputTokens
                merged.outputTokens += day.outputTokens
                merged.cacheCreationTokens += day.cacheCreationTokens
                merged.cacheReadTokens += day.cacheReadTokens
                merged.totalTokens += day.totalTokens
                if countsCost {
                    merged.totalCost += day.totalCost
                    merged.costCoverage.merge(day.costCoverage)
                }
                byDay[day.date] = merged
            }
        }
        // "yyyy-MM-dd" sorts lexicographically the same way it sorts chronologically.
        return byDay.values.sorted { $0.date < $1.date }
    }

    var dailyTrendTotals: [DailyUsage] {
        dailyTrendTotals(for: dailyTrendWindow)
    }

    var hasDailyTrendHistory: Bool {
        snapshots.contains { snapshot in
            snapshot.monthDaily?.contains(where: { $0.totalTokens > 0 }) == true
                || snapshot.recentDaily?.contains(where: { $0.totalTokens > 0 }) == true
        }
    }

    func dailyTrendTotals(for window: DailyTrendWindow) -> [DailyUsage] {
        switch window {
        case .month:
            return monthDailyTotals
        case .d7, .d14, .d21:
            guard let days = window.dayCount else { return monthDailyTotals }
            return rollingDailyTotals(days: days)
        }
    }

    func rollingDailyTotals(days: Int) -> [DailyUsage] {
        var byDay: [String: DailyUsage] = [:]
        for snapshot in snapshots {
            guard let fullSeries = snapshot.recentDaily ?? snapshot.monthDaily else { continue }
            let countsCost = snapshot.reportsCost
            let series = fullSeries.suffix(days)
            for day in series {
                var merged = byDay[day.date] ?? DailyUsage(
                    date: day.date, inputTokens: 0, outputTokens: 0,
                    cacheCreationTokens: 0, cacheReadTokens: 0, totalTokens: 0, totalCost: 0, costCoverage: .empty)
                merged.inputTokens += day.inputTokens
                merged.outputTokens += day.outputTokens
                merged.cacheCreationTokens += day.cacheCreationTokens
                merged.cacheReadTokens += day.cacheReadTokens
                merged.totalTokens += day.totalTokens
                if countsCost {
                    merged.totalCost += day.totalCost
                    merged.costCoverage.merge(day.costCoverage)
                }
                byDay[day.date] = merged
            }
        }
        return byDay.values.sorted { $0.date < $1.date }
    }

    var trendProviders: [DailyTrendStack.ProviderSeries] {
        trendProviders(for: dailyTrendWindow)
    }

    func trendProviders(for window: DailyTrendWindow) -> [DailyTrendStack.ProviderSeries] {
        snapshots.compactMap { snap in
            let series: [DailyUsage]? = {
                switch window {
                case .month:
                    return snap.monthDaily
                case .d7, .d14, .d21:
                    guard let days = window.dayCount else { return snap.monthDaily }
                    if let recent = snap.recentDaily {
                        return Array(recent.suffix(days))
                    }
                    return snap.monthDaily.map { Array($0.suffix(days)) }
                }
            }()
            return series.map {
                DailyTrendStack.ProviderSeries(
                    id: snap.providerID, name: snap.displayName,
                    days: $0, reportsCost: snap.reportsCost)
            }
        }
    }

    /// Day-by-day history behind the usage recap. Providers only report the current month, so the
    /// numbers are copied into a rolling ledger at every refresh — see `UsageLedger`.
    private(set) var dailyLedger = UsageLedger()
    /// The first refresh of this session has finished its enrichment scan. Until then `lastUsage` may be a
    /// restored or carried-over value, so nothing is known yet.
    private(set) var lastUsageKnown = false
    /// Providers whose latest enrichment scan failed. Their `lastUsage` is a carried-over value.
    private var failedEnrichmentIDs: Set<String> = []

    /// How long ago the newest token usage happened (`ProviderSnapshot.lastUsage`, the same value that
    /// keeps a recently used provider's tab visible). nil only before the first complete refresh, which
    /// must never be treated as idle. After that a provider that cannot be read does not veto: it is
    /// ignored, and if no provider reports any usage time the answer is "at least the scan window".
    func timeSinceLastUsage(now: Date = Date()) -> TimeInterval? {
        guard lastUsageKnown else { return nil }
        let reported = snapshots.filter { !failedEnrichmentIDs.contains($0.providerID) }.compactMap(\.lastUsage)
        guard let last = reported.max() else { return LocalUsageReader.recentUseWindow }
        return max(0, now.timeIntervalSince(last))
    }

    /// The run of days with usage that is still going, read from the same ledger as the recap.
    var currentStreak: UsageStreak {
        dailyLedger.currentStreak(now: Date(), calendar: RecapPeriod.calendar())
    }

    private func recordDailyLedger() {
        var ledger = dailyLedger
        ledger.merge(monthDailyTotals)
        // This year and the one before it: the year view compares against last year, and nothing
        // reaches further back.
        let calendar = RecapPeriod.calendar()
        let lastYear = RecapPeriod(scope: .year, containing: Date(), calendar: calendar)
            .shifted(by: -1, calendar: calendar)
        ledger.prune(before: LocalUsageReader.localDayFormatter().string(from: lastYear.start))
        guard ledger != dailyLedger else { return }
        dailyLedger = ledger
        ledger.save(to: defaults)
    }

    /// Claude 의 활성 5h 블록 — 5h forecast·"현재 블록" 행은 Claude 공식 한도와 짝이므로
    /// providerID 로 명시 조회한다 (전 프로바이더가 블록을 갖게 된 후 first-with-block 은 오매칭).
    private var claudeActiveBlock: BlockUsage? {
        snapshots.first { $0.providerID == "claude_code" }?.activeBlock
    }

    /// 전 프로바이더 활성 블록의 합산 burn (tokens/min) — companion 리듬 판정용.
    private var combinedBurnPerMinute: Double {
        snapshots.compactMap { $0.activeBlock?.tokensPerMinute }.reduce(0, +)
    }

    /// iPhone companion burn rate — public accessor for PhonePayloadServer.
    var combinedBurnPerMinuteForPhone: Double { combinedBurnPerMinute }

    // MARK: 한도 소진 예측

    struct FiveHourForecast {
        var depletionDate: Date
        var beforeReset: Bool
    }

    var fiveHourForecast: FiveHourForecast? {
        guard let account = trackedClaudeAccount, let window = account.status.fiveHour,
              let utilization = window.utilization, let reset = window.resetDate else { return nil }
        if utilization >= 100 { return FiveHourForecast(depletionDate: Date(), beforeReset: true) }
        guard let block = claudeCurrentBlock(for: account), let burn = block.tokensPerMinute,
              let depletion = Self.forecastDepletion(
                  blockTokens: block.totalTokens, tokensPerMinute: burn,
                  utilization: utilization, now: Date())
        else { return nil }
        return FiveHourForecast(depletionDate: depletion, beforeReset: depletion < reset)
    }

    /// The local 5h block behind an account's tab and forecast. With several accounts the
    /// machine-wide block mixes their usage and ends at neither account's reset: use the account's own.
    func claudeCurrentBlock(for account: ClaudeAccountLimits) -> BlockUsage? {
        claudeAccounts.count > 1 ? claudeAccountBlocks[account.id] : claudeActiveBlock
    }

    /// 5h 한도의 토큰량을 (현재 블록 토큰 ÷ 공식 utilization%) 로 추정하고 100% 도달 시각을 외삽.
    /// utilization 5% 미만이거나 burn 1만 토큰/분 미만이면 추정이 불안정해 nil.
    nonisolated static func forecastDepletion(
        blockTokens: Int, tokensPerMinute: Double, utilization: Double, now: Date
    ) -> Date? {
        // Shared with the iPhone's own count (`ClaudeLimitForecast`).
        ClaudeLimitForecast.depletion(blockTokens: blockTokens, tokensPerMinute: tokensPerMinute,
                                      utilization: utilization, now: now)
    }

    /// 메뉴바 경고 상태 — 임계 초과 또는 리셋 전 한도 도달 예측.
    /// Claude 는 5h 만이 아니라 팝오버가 표시하는 모든 한도 창(주간·모델별 주간 포함)의 위험선을
    /// 검사한다 — 5h 는 여유롭지만 주간이 100% 인 경우에도 경고/‘지침’ 상태가 뜨도록(누락 수정).
    var isLimitWarning: Bool {
        for u in trackedClaudeAccount?.status.allUtilizations ?? [] where u >= critThreshold { return true }
        for bucket in codexLimits?.visibleSnapshots ?? [] {
            if let utilization = bucket.primary?.usedPercent,
               Double(utilization) >= critThreshold { return true }
            if let utilization = bucket.secondary?.usedPercent,
               Double(utilization) >= critThreshold { return true }
            if let utilization = bucket.individualLimit?.usedPercent,
               Double(utilization) >= critThreshold { return true }
        }
        for u in [openCodeGoLimits?.rolling?.utilization(now: Date()), openCodeGoLimits?.weekly?.utilization(now: Date()),
                  openCodeGoLimits?.monthly?.utilization(now: Date())] {
            if let u, u >= critThreshold { return true }
        }
        for group in antigravityLimits?.groups ?? [] {
            for bucket in group.buckets {
                if bucket.usedPercent >= critThreshold { return true }
            }
        }
        if let forecast = fiveHourForecast, forecast.beforeReset { return true }
        return false
    }

    /// Highest official-limit utilization across providers **used today** (compact surfaces only).
    /// Excludes Codex personal/spend limits (dollars). Renamed from `highestBurnPercent` —
    /// `burn` means token rate elsewhere in this codebase.
    var highestLimitUtilization: Double? {
        let usedToday = Set(snapshots.filter { $0.todayTotalTokens > 0 }.map(\.providerID))
        var utils: [Double] = []
        if usedToday.contains("claude_code") {
            utils.append(contentsOf: trackedClaudeAccount?.status.allUtilizations ?? [])
        }
        if usedToday.contains("codex") {
            for bucket in codexLimits?.visibleSnapshots ?? [] {
                if let u = bucket.primary?.usedPercent { utils.append(Double(u)) }
                if let u = bucket.secondary?.usedPercent { utils.append(Double(u)) }
                // individualLimit is a $ spend cap — intentionally omitted (candyEligibleWindows parity).
            }
        }
        if usedToday.contains("opencode") {
            for u in [openCodeGoLimits?.rolling?.utilization(now: Date()), openCodeGoLimits?.weekly?.utilization(now: Date()),
                      openCodeGoLimits?.monthly?.utilization(now: Date())] {
                if let u { utils.append(u) }
            }
        }
        if usedToday.contains("antigravity") {
            for group in antigravityLimits?.groups ?? [] {
                for bucket in group.buckets {
                    utils.append(bucket.usedPercent)
                }
            }
        }
        return utils.max()
    }

    /// 사탕 지급 대상 한도 창 — 세션급(≈5h)=1개, 주간급=5개, 전 프로바이더. 공식 한도 신호가 없는
    /// 프로바이더(Gemini·Hermes·Cursor·Grok)는 자연히 빠진다(창 목록에 없음).
    /// 지급 제외: Opus/Sonnet 주간·scoped·Codex 개인 spend
    /// limit(헤드라인 창의 하위/중복 → 이중지급 방지). 알림(checkLimitAlerts)보다 좁은 지급 전용.
    var candyEligibleWindows: [CandyWindow] {
        let l = L(localizationLanguage)
        var windows: [CandyWindow] = []
        let accounts = claudeAccounts
        for account in accounts {
            windows += claudeCandyWindows(account, named: accounts.count > 1, l)
                .filter { account.isDefault || armedCandyWindows.contains($0.key) }
        }
        // Codex 는 한도를 다 써도 credits 로 계속 쓴다 — epoch 를 넘기지 않아 100% 미만 관측으로만 재무장한다.
        for bucket in codexLimits?.visibleSnapshots ?? [] {
            let bucketKey = bucket.limitId ?? bucket.limitName ?? "codex"
            let bucketName = bucket.bucketDisplayName
            if let primary = bucket.primary {
                windows.append(CandyWindow(
                    key: "codex.\(bucketKey).primary",
                    name: "\(bucketName) \(l.codexWindow(primary.windowDurationMins))",
                    kind: Self.windowClass(minutes: primary.windowDurationMins),
                    utilization: Double(primary.usedPercent)))
            }
            if let secondary = bucket.secondary {
                windows.append(CandyWindow(
                    key: "codex.\(bucketKey).secondary",
                    name: "\(bucketName) \(l.codexWindow(secondary.windowDurationMins))",
                    kind: Self.windowClass(minutes: secondary.windowDurationMins),
                    utilization: Double(secondary.usedPercent)))
            }
        }
        if let u = openCodeGoLimits?.rolling?.utilization(now: Date()) {
            windows.append(CandyWindow(key: "opencodeGo.rolling", name: l.opencodeGoFiveHour,
                                       kind: .session, utilization: u))
        }
        if let u = openCodeGoLimits?.weekly?.utilization(now: Date()) {
            windows.append(CandyWindow(key: "opencodeGo.weekly", name: l.opencodeGoWeekly,
                                       kind: .weekly, utilization: u))
        }
        // 월간은 주간급보다 긴 창이지만 지급 등급은 주간과 동일하게 취급한다(별도 등급 없음).
        if let u = openCodeGoLimits?.monthly?.utilization(now: Date()) {
            windows.append(CandyWindow(key: "opencodeGo.monthly", name: l.opencodeGoMonthly,
                                       kind: .weekly, utilization: u))
        }
        for group in antigravityLimits?.groups ?? [] {
            let groupKey = group.displayName.localizedCaseInsensitiveContains("gemini") ? "gemini" : "3p"
            let groupTitle = l.antigravityGroupTitle(group.displayName)
            if let fiveHour = group.fiveHourBucket {
                let epoch = fiveHour.resetDate.map { ISO8601DateFormatter().string(from: $0) } ?? fiveHour.resetTime
                windows.append(CandyWindow(
                    key: "antigravity.\(groupKey).5h",
                    name: "\(groupTitle) \(l.fiveHourSession)",
                    kind: .session,
                    utilization: fiveHour.usedPercent,
                    epoch: epoch))
            }
            if let weekly = group.weeklyBucket {
                let epoch = weekly.resetDate.map { ISO8601DateFormatter().string(from: $0) } ?? weekly.resetTime
                windows.append(CandyWindow(
                    key: "antigravity.\(groupKey).weekly",
                    name: "\(groupTitle) \(l.weekly)",
                    kind: .weekly,
                    utilization: weekly.usedPercent,
                    epoch: epoch))
            }
        }
        return windows
    }

    /// `named`: next to other accounts, the notification says whose limit it is.
    private func claudeCandyWindows(_ account: ClaudeAccountLimits, named: Bool, _ l: L) -> [CandyWindow] {
        let suffix = named ? " (\(account.title))" : ""
        var windows: [CandyWindow] = []
        if let fiveHour = account.status.fiveHour, let u = fiveHour.utilization {
            let epoch = fiveHour.resetDate.map { ISO8601DateFormatter().string(from: $0) } ?? fiveHour.resetsAt
            windows.append(CandyWindow(key: "\(account.windowKeyPrefix).fiveHour",
                                       name: l.claudeFiveHour + suffix, kind: .session,
                                       utilization: u, epoch: epoch))
        }
        if let sevenDay = account.status.sevenDay, let u = sevenDay.utilization {
            let epoch = sevenDay.resetDate.map { ISO8601DateFormatter().string(from: $0) } ?? sevenDay.resetsAt
            windows.append(CandyWindow(key: "\(account.windowKeyPrefix).sevenDay",
                                       name: l.claudeWeekly + suffix, kind: .weekly,
                                       utilization: u, epoch: epoch))
        }
        return windows
    }

    /// Candy keys of additional accounts once seen below 100%. The first-run seed only covers the
    /// windows known at first launch: an account found later, already at its limit, would otherwise
    /// earn candy for a limit reached before the app knew about it.
    private var armedCandyWindows: Set<String>
    static let armedCandyWindowsKey = "claudeAccountCandyArmed"

    private func armCandyWindows() {
        let l = L(localizationLanguage)
        let before = armedCandyWindows
        for account in claudeAccounts where !account.isDefault {
            for window in claudeCandyWindows(account, named: false, l) where window.utilization < 100 {
                armedCandyWindows.insert(window.key)
            }
        }
        if armedCandyWindows != before { defaults.set(armedCandyWindows.sorted(), forKey: Self.armedCandyWindowsKey) }
    }

    /// Codex 창 분류 — ≤24h(1440분)=세션, 초과=주간. 미상(nil)은 세션으로 간주(보수적).
    nonisolated static func windowClass(minutes: Int?) -> WindowClass {
        if let m = minutes, m > 1440 { return .weekly }
        return .session
    }

    /// 한도 데이터가 최소 1개 프로바이더 로드됐는가 — 사탕 첫 실행 시드 게이트(미로딩 중 시드 방지).
    var limitsReady: Bool {
        limits != nil || !additionalLimits.isEmpty || codexLimits != nil || antigravityLimits != nil || cursorLimits != nil
            || openCodeGoLimits != nil || grokLimits != nil
    }

    /// burn rate 티어 — companion 표시 상태(idle/working/focus) 판정에 사용.
    /// 전 프로바이더 합산 — Codex/Gemini 전용 사용자도 코딩 리듬이 반영된다.
    var burnTier: BurnTier {
        let burn = combinedBurnPerMinute
        guard burn > 1_000 else { return .idle }
        if burn < 100_000 { return .normal }
        if burn < 400_000 { return .fast }
        return .blazing
    }

    var isStale: Bool {
        guard let lastUpdated else { return true }
        let allowance = refreshInterval > 0 ? refreshInterval * 2 : 1800
        return Date().timeIntervalSince(lastUpdated) > allowance
    }

    // MARK: 생명주기

    init(providers: [any UsageProvider] = [
        LocalClaudeProvider(), LocalCodexProvider(), LocalGeminiProvider(),
        LocalAntigravityProvider(), LocalOpenCodeProvider(), LocalHermesProvider(),
        LocalCursorProvider(), LocalGrokProvider(), LocalCopilotProvider(), LocalKiroProvider(),
        LocalPiProvider(),
        LocalOmpProvider(), LocalOmoProvider(), LocalAsideProvider(), LocalKimiCodeProvider(),
        LocalDevinProvider(),
    ],
         // 세션 키 우선, 없거나 죽었으면 기존 Keychain/파일 OAuth 경로. 두 인자는 같은
         // SessionKeyLimitsProvider 인스턴스를 봐야 한다 — 설정 화면이 고른 조직을 조회 경로가 써야 하므로.
         claudeLimitsProvider: any ClaudeLimitsProviding = ChainedLimitsProvider(
            primary: SessionKeyLimitsProvider.shared, fallback: OAuthLimitsProvider()),
         additionalClaudeLimitsProvider: @escaping @Sendable (URL) -> any ClaudeLimitsProviding = {
            ChainedLimitsProvider.forConfigRoot($0)
         },
         discoverClaudeConfigDirs: @escaping @Sendable () -> [URL] = { ClaudeAccountRoots.installedDiscovery() },
         readDefaultIdentity: @escaping @Sendable () -> AccountIdentity? = { ClaudeAccountRoots.installedDefaultIdentity() },
         readLastPrompt: @escaping @Sendable (URL) -> Date? = { ClaudeAccountRoots.installedLastPromptDate(configDir: $0) },
         claudeUsageEntries: @escaping @Sendable (Date) async -> [LocalUsageReader.Entry] = {
            await UsageStore.installedClaudeUsageEntries(modifiedSince: $0)
         },
         readPromptHistory: @escaping @Sendable (URL) -> ClaudeAccountUsageAttribution.Prompts = {
            ClaudePromptHistory.installedPrompts(configDir: $0)
         },
         pullCloudSessions: @escaping @Sendable () async -> Bool = { await UsageStore.installedCloudSessionPull() },
         publishPhoneLedger: @escaping @Sendable ([PhoneLedgerPublisher.Source]) async -> Void = {
            await UsageStore.installedPhoneLedgerPublish($0)
         },
         shareClaudeSessionKey: @escaping @Sendable (SharedClaudeSessionKey?) async -> Bool = {
            await UsageStore.installedShareClaudeSessionKey($0)
         },
         codexLimitsProvider: any CodexLimitsProviding = CodexRateLimitsProvider(),
         antigravityLimitsProvider: any AntigravityLimitsProviding = AntigravityRateLimitsProvider(),
         cursorLimitsProvider: any CursorLimitsProviding = CursorRateLimitsProvider(),
         openCodeGoLimitsProvider: any OpenCodeGoLimitsProviding = OpenCodeGoRateLimitsProvider(),
         grokLimitsProvider: any GrokLimitsProviding = GrokRateLimitsProvider(),
         statusProvider: any ProviderStatusProviding = StatuspageStatusProvider(),
         limitHistory: LimitHistoryStore = .shared,
         sessionKeys: any SessionKeyManaging = SessionKeyLimitsProvider.shared,
         accountSessionKeys: @escaping @Sendable (URL) -> any SessionKeyManaging = {
            SessionKeyLimitsProvider(store: .forConfigRoot($0))
         },
         autoRefresh: Bool = true,
         remoteLimitsPollInterval: TimeInterval = LimitsPollCadence.minimumInterval,
         defaults: UserDefaults = .standard,
         displaysAsleep: @escaping @MainActor () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }) {
        self.remoteLimitsPollInterval = remoteLimitsPollInterval
        self.providers = providers
        self.displaysAsleep = displaysAsleep
        self.limitsProvider = claudeLimitsProvider
        self.additionalClaudeLimitsProvider = additionalClaudeLimitsProvider
        self.discoverClaudeConfigDirs = discoverClaudeConfigDirs
        self.readDefaultIdentity = readDefaultIdentity
        self.readLastPrompt = readLastPrompt
        self.claudeUsageEntries = claudeUsageEntries
        self.readPromptHistory = readPromptHistory
        self.pullCloudSessions = pullCloudSessions
        self.publishPhoneLedger = publishPhoneLedger
        self.shareClaudeSessionKey = shareClaudeSessionKey
        self.sessionKeys = sessionKeys
        self.accountSessionKeys = accountSessionKeys
        self.codexLimitsProvider = codexLimitsProvider
        self.antigravityLimitsProvider = antigravityLimitsProvider
        self.cursorLimitsProvider = cursorLimitsProvider
        self.openCodeGoLimitsProvider = openCodeGoLimitsProvider
        self.grokLimitsProvider = grokLimitsProvider
        self.statusProvider = statusProvider
        self.limitHistory = limitHistory
        self.defaults = defaults
        let d = defaults
        var disabled = Set(d.stringArray(forKey: Self.disabledProvidersKey) ?? [])
        // The fork's Mac "hide provider" setting (#50) meant the same as upstream's tracked-provider
        // toggle (#460): a hidden provider was not scanned at all. Fold it in once and drop the old key.
        if let legacyHidden = d.stringArray(forKey: Self.legacyHiddenProvidersKey) {
            disabled.formUnion(legacyHidden)
            d.set(disabled.sorted(), forKey: Self.disabledProvidersKey)
            d.removeObject(forKey: Self.legacyHiddenProvidersKey)
        }
        disabledProviderIDs = disabled
        refreshInterval = d.object(forKey: "refreshInterval") as? TimeInterval ?? 120
        let storedCrit = d.object(forKey: "critThreshold") as? Double ?? 95
        critThreshold = storedCrit
        warnThreshold = min(d.object(forKey: "warnThreshold") as? Double ?? 80, storedCrit - Self.thresholdGap)
        showTokensInMenu = d.object(forKey: "showTokensInMenu") as? Bool ?? true
        showCostInMenu = d.object(forKey: "showCostInMenu") as? Bool ?? false
        showLimitInMenu = d.object(forKey: "showLimitInMenu") as? Bool ?? false
        showGrowthInMenu = d.object(forKey: "showGrowthInMenu") as? Bool ?? false
        limitDisplayMode = LimitDisplayMode(rawValue: d.string(forKey: "limitDisplayMode") ?? "") ?? .used
        dailyTrendWindow = DailyTrendWindow(rawValue: d.string(forKey: "dailyTrendWindow") ?? "") ?? .d14
        menuLimitColorMode = MenuLimitColorMode(rawValue: d.string(forKey: "menuLimitColorMode") ?? "") ?? .gauge
        activityVisualization = ActivityVisualization(
            rawValue: d.string(forKey: "activityVisualization") ?? "") ?? .default
        limitNotifications = d.object(forKey: "limitNotifications") as? Bool ?? true
        companionNotifications = d.object(forKey: "companionNotifications") as? Bool ?? true
        updateNotificationsEnabled = d.object(forKey: "updateNotificationsEnabled") as? Bool ?? true
        statusChecksEnabled = d.object(forKey: "statusChecksEnabled") as? Bool ?? true
        floatingPetEnabled = d.object(forKey: "floatingPetEnabled") as? Bool ?? false
        alwaysFacesBack = d.object(forKey: "alwaysFacesBack") as? Bool ?? false
        floatingPetSize = d.object(forKey: "floatingPetSize") as? Double ?? 96
        floatingPetBubbleAlerts = d.object(forKey: "floatingPetBubbleAlerts") as? Bool ?? true
        floatingPetAgentActivity = d.object(forKey: "floatingPetAgentActivity") as? Bool ?? true
        // 기본 powerSaver — 이 설정이 생기기 전의 고정 캡(0.4s)과 같은 프레임 레이트라, 기존
        // 사용자의 배터리 프로파일은 그대로다. 더 부드러운 쪽은 opt-in(실측 idle CPU 1.8%/5.1%).
        animationQuality = AnimationQuality(rawValue: d.string(forKey: "animationQuality") ?? "") ?? .powerSaver
        disableKeychainAccess = d.object(forKey: "disableKeychainAccess") as? Bool ?? false
        additionalClaudeConfigDirs = d.string(forKey: ClaudeAccountRoots.defaultsKey) ?? ""
        claudeTrackedAccountMode = ClaudeTrackedAccountMode(storedValue: d.string(forKey: ClaudeTrackedAccountMode.defaultsKey))
        armedCandyWindows = Set(d.stringArray(forKey: Self.armedCandyWindowsKey) ?? [])
        dailyLedger = UsageLedger.load(from: d)
        phoneServerEnabled = d.object(forKey: "phoneServerEnabled") as? Bool ?? false
        // 저장된 코드가 없으면(최초 실행·기존 사용자 업그레이드) 지금 발급한다. didSet 은 init 에서
        // 돌지 않으므로 영속화를 여기서 명시적으로 한다 — 안 하면 매 기동마다 코드가 바뀌어
        // 폰이 계속 페어링을 다시 요구받는다.
        let storedPairingCode = d.string(forKey: "phoneServerPairingCode") ?? ""
        phoneServerPairingCode = storedPairingCode.isEmpty
            ? PhonePairingCode.generate()
            : storedPairingCode
        if storedPairingCode.isEmpty {
            d.set(phoneServerPairingCode, forKey: "phoneServerPairingCode")
        }

        if let credential = sessionKeys.credential() {
            sessionKeyConfigured = true
            sessionKeySelectedOrgID = credential.organizationID
        }

        reschedule()

        // 자정 경계: 날짜가 바뀌면 "오늘" 버킷 즉시 갱신
        NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        // 슬립 복귀 시 즉시 갱신
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.handleSystemWake() }
        }
        // 디스플레이 꺼짐 → 폴링(로그 파싱 + 한도 조회 + codex 서브프로세스) 감속, 켜짐 → 원래 주기 복귀 + 즉시 갱신 (배터리)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.slowPollingForDisplaySleep() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.restoreFullPolling() }
        }

        // 네트워크 재연결 시 즉시 갱신 (오프라인/슬립 복귀/와이파이 전환 후 주기 타이머 대기 없이 한도·부화 갱신)
        if AppEnv.isBundledApp {
            let net = NetworkReachabilityMonitor()
            net.onReconnected = { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.refresh()
                }
            }
            net.start()
            self.networkMonitor = net
        }

        // 알림 권한은 기동 즉시 묻지 않는다 — 앱을 이해하기 전 콜드 프롬프트는 거부율이 높고
        // 거부 시 재요청 경로가 없다. 팝오버 첫 오픈(사용자 의도)에 requestNotificationAuthorizationIfNeeded 로 1회 요청.
        if autoRefresh { Task { await refresh() } }
    }

    /// 디스플레이가 꺼져 있는 동안의 폴링 주기 **하한**.
    ///
    /// 화면이 꺼졌다고 폴링을 *멈추면* 안 된다. iCloud 페이로드는 refresh 완료 훅에서만 나가므로
    /// (`AppDelegate.onStoreRefreshed` → `buildAndPublishPayload` → `CloudKitSync.save`) 폴링이 멈추면
    /// **iPhone 앱이 그대로 굳는다** — Mac 이 깨어서 토큰을 쓰는 중이어도 화면만 꺼져 있으면 폰은 영영
    /// 옛 숫자를 본다(실측 2026-08-29: 화면 꺼짐 4h24m·32m 동안 refresh 0건, 폰은 stale 표시).
    /// 화면 뒤에 사람이 없다는 전제 자체는 여전히 맞으므로 *늦추되*, 폰의 stale 기준
    /// (`DashboardView.isStale` 의 30분)보다 넉넉히 짧게 유지한다.
    static let displayAsleepMinimumInterval: TimeInterval = 300

    /// 실제 타이머 주기 — 화면 상태를 반영한 순수 함수(테스트 시임).
    /// `base == 0`(수동 모드)은 화면 상태와 무관하게 0 이다 — 수동은 사용자가 고른 것이라 뒤집지 않는다.
    static func effectiveRefreshInterval(base: TimeInterval, displayAsleep: Bool) -> TimeInterval {
        guard base > 0 else { return 0 }
        return displayAsleep ? max(base, displayAsleepMinimumInterval) : base
    }

    /// 현재 스케줄된 폴링 주기(타이머 없으면 nil) — 화면 슬립 회귀 가드가 "타이머가 살아 있는가"를 본다.
    var scheduledPollingInterval: TimeInterval? { timer?.timeInterval }

    private func reschedule() {
        timer?.invalidate()
        timer = nil
        let interval = Self.effectiveRefreshInterval(base: refreshInterval, displayAsleep: displayAsleep)
        guard interval > 0 else { return }
        let t = Timer(timeInterval: interval, repeats: true) { _ in
            Task { @MainActor [weak self] in await self?.refresh() }
        }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 디스플레이 꺼짐 → 폴링을 멈추지 않고 늦춘다(`displayAsleepMinimumInterval` 하한).
    /// internal 인 이유는 회귀 가드가 이 정책 지점을 직접 부르기 때문 — 알림 배달은 별도 배선 테스트가 본다.
    func slowPollingForDisplaySleep() {
        displayAsleep = true
        reschedule()
    }

    /// 디스플레이 켜짐 → 원래 주기 복귀 + 즉시 1회 갱신(켜졌을 때 메뉴 숫자 최신화).
    func restoreFullPolling() {
        guard displayAsleep else { return }
        displayAsleep = false
        reschedule()
        Task { await refresh() }
    }

    /// Restores the configured interval when the slowdown outlived the display sleep. The slowed
    /// timer keeps calling `refresh`, so it doubles as the probe — no separate timer is needed.
    private func clearStaleDisplaySlowdown(reason: String) {
        guard displayAsleep, !displaysAsleep() else { return }
        AppLog.write("full polling restored without screensDidWake (\(reason))")
        displayAsleep = false
        reschedule()
    }

    func handleSystemWake() async {
        clearStaleDisplaySlowdown(reason: "didWake")
        await refresh()
    }

    // MARK: 갱신

    func refresh(scheduleEmptyRetry: Bool = true) async {
        // 진행 중이면 드롭하지 말고 예약 — 완료 후 1회 재실행(코얼레싱). 수동모드(interval 0)에서 키체인
        // 재활성(disableKeychainAccess didSet)의 refresh 가 in-flight 폴에 묻혀, 자동폴이 없는 탓에
        // Claude 한도가 다음 수동 액션까지 빈 채로 남던 회귀 방지.
        if isRefreshing { refreshPending = true; return }
        isRefreshing = true
        clearStaleDisplaySlowdown(reason: "refresh")
        // App Nap 방지 — 백그라운드 스로틀로 로그 파싱·codex 조회가 타임아웃되는 것을 막는다 (시스템 슬립은 허용)
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "PokeTokenBar usage refresh")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            isRefreshing = false
            // 진행 중 겹쳐 들어온 요청을 1회 반영. 요청 도착률이 유한하므로 무한 재실행 없음.
            if refreshPending {
                refreshPending = false
                Task { await self.refresh(scheduleEmptyRetry: scheduleEmptyRetry) }
            }
        }

        let todayKey = LocalUsageReader.todayKey()
        let providers = activeProviders
        startCloudSessionPull()

        // ── Phase 1: daily (critical) — 메뉴바 숫자와 stale 판정은 여기서 확정.
        // 블록/주월 상세가 느리거나 멈춰도 메뉴바 숫자는 영향받지 않는다.
        var dailyByID: [String: DailyUsage] = [:]
        var failedIDs: Set<String> = []
        var errors: [String] = []

        // NOTE: (String, Result<DailyUsage?, any Error>) 튜플을 child task 결과로 쓰면
        // release 빌드에서 for-await 가 0건을 수신하는 문제가 있어, 평탄한 Sendable 구조체로 반환한다.
        struct DailyOutcome: Sendable {
            let id: String
            let today: DailyUsage?
            let errorDescription: String?
        }
        await withTaskGroup(of: DailyOutcome.self) { group in
            for provider in providers {
                group.addTask {
                    do {
                        let today = try await provider.fetchDaily()
                        return DailyOutcome(id: provider.id, today: today, errorDescription: nil)
                    } catch {
                        return DailyOutcome(id: provider.id, today: nil, errorDescription: "\(error)")
                    }
                }
            }
            for await outcome in group {
                AppLog.writeIfChanged("phase1-recv-\(outcome.id)", "phase1 recv id=\(outcome.id) today=\(outcome.today?.totalTokens.description ?? "nil") err=\(outcome.errorDescription ?? "none")")
                if let today = outcome.today { dailyByID[outcome.id] = today }
                if let err = outcome.errorDescription {
                    failedIDs.insert(outcome.id)
                    errors.append("\(outcome.id): \(err)")
                }
            }
        }

        var newSnapshots: [ProviderSnapshot] = []
        for provider in providers {
            // 날짜 가드: 이전 스냅샷의 어제 데이터는 유지하지 않는다 (자정 동결 방지)
            var prevToday: DailyUsage?
            var prevBlock: BlockUsage?
            var prevWeek: PeriodUsage?
            var prevMonth: PeriodUsage?
            var prevMonthDaily: [DailyUsage]?
            var prevRecentDaily: [DailyUsage]?
            var prevLastUsage: Date?
            if let previous = snapshots.first(where: { $0.providerID == provider.id }) {
                prevLastUsage = previous.lastUsage
                if previous.today?.date == todayKey { prevToday = previous.today }
                prevBlock = previous.activeBlock
                // 주/월 누적도 이어받는다 — phase 2 가 다시 채우기 전까지 nil 로 비면
                // 팝오버의 "이번 주/이번 달" 행이 사라졌다 나타나 깜빡인다.
                prevWeek = previous.weekTotal
                prevMonth = previous.monthTotal
                prevMonthDaily = previous.monthDaily
                prevRecentDaily = previous.recentDaily
            }

            let today: DailyUsage?
            if let fetched = dailyByID[provider.id] {
                if let previous = prevToday, fetched.totalTokens < previous.totalTokens {
                    AppLog.write("usage regression provider=\(provider.id) date=\(fetched.date) previous=\(previous.totalTokens) current=\(fetched.totalTokens) drop=\(previous.totalTokens - fetched.totalTokens) — provider returned lower daily snapshot")
                }
                today = fetched
            } else if failedIDs.contains(provider.id) {
                today = prevToday   // 실패 → 오늘자 이전 값 유지
            } else {
                today = nil         // 성공했지만 오늘 데이터 없음 (예: Codex 미사용)
            }

            let snapshot = ProviderSnapshot(
                providerID: provider.id,
                displayName: provider.displayName,
                today: today,
                activeBlock: prevBlock,
                weekTotal: prevWeek,
                monthTotal: prevMonth,
                monthDaily: prevMonthDaily,
                recentDaily: prevRecentDaily,
                fetchedAt: Date(),
                reportsCost: provider.reportsCost,
                lastUsage: prevLastUsage)
            // Keep history visible while phase 2 refreshes it, including on idle days.
            if snapshot.hasDisplayableUsage { newSnapshots.append(snapshot) }
        }
        snapshots = newSnapshots

        if errors.isEmpty {
            lastUpdated = Date()
            lastErrorDescription = nil
        } else {
            lastErrorDescription = errors.joined(separator: " / ")
            if lastUpdated == nil && !snapshots.isEmpty { lastUpdated = Date() }
        }
        writeParitySnapshot()
        AppLog.write("phase1 done total=\(todayTotalTokens) errors=\(errors.isEmpty ? "none" : errors.joined(separator: " | "))")
        // Nothing to wait for when every provider is switched off.
        handleEmptyUsageRetry(schedule: scheduleEmptyRetry && !providers.isEmpty, hasErrors: !errors.isEmpty)

        // ── Phase 2: 블록/주월 누적 상세 (best effort) — 실패 시 이전 값 유지
        var failedEnrichment: Set<String> = []
        await withTaskGroup(of: (String, ProviderEnrichment).self) { group in
            for provider in providers {
                group.addTask { (provider.id, await provider.fetchEnrichment()) }
            }
            for await (id, enrichment) in group {
                if !enrichment.periodsOK { failedEnrichment.insert(id) }
                guard let index = snapshots.firstIndex(where: { $0.providerID == id }) else {
                    // An idle day still has useful history. Require positive usage, not merely
                    // non-nil periods: local providers also return all-zero period summaries.
                    if let provider = providers.first(where: { $0.id == id }) {
                        let snapshot = ProviderSnapshot(
                            providerID: id, displayName: provider.displayName, today: nil,
                            activeBlock: enrichment.blocksOK ? enrichment.activeBlock : nil,
                            weekTotal: enrichment.periodsOK ? enrichment.weekTotal : nil,
                            monthTotal: enrichment.periodsOK ? enrichment.monthTotal : nil,
                            monthDaily: enrichment.periodsOK ? enrichment.monthDaily : nil,
                            recentDaily: enrichment.periodsOK ? enrichment.recentDaily : nil,
                            fetchedAt: Date(),
                            reportsCost: provider.reportsCost,
                            lastUsage: enrichment.periodsOK ? enrichment.lastUsage : nil)
                        if snapshot.hasDisplayableUsage { snapshots.append(snapshot) }
                    }
                    continue
                }
                if enrichment.blocksOK { snapshots[index].activeBlock = enrichment.activeBlock }
                if enrichment.periodsOK {
                    snapshots[index].weekTotal = enrichment.weekTotal
                    snapshots[index].monthTotal = enrichment.monthTotal
                    snapshots[index].monthDaily = enrichment.monthDaily
                    snapshots[index].recentDaily = enrichment.recentDaily
                    snapshots[index].lastUsage = enrichment.lastUsage
                }
            }
        }
        failedEnrichmentIDs = failedEnrichment
        lastUsageKnown = true
        // Successful empty enrichment removes obsolete carriers; failed reads retain history.
        snapshots.removeAll { !$0.hasDisplayableUsage }
        // Carriers arrive in task-completion order; keep tabs in provider registration order.
        let order = Dictionary(providers.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        snapshots.sort { (order[$0.providerID] ?? .max) < (order[$1.providerID] ?? .max) }
        // 일별 원장은 여기서 갱신한다 — monthDaily 는 phase 2 에서만 채워지므로, phase 1 직후에
        // 기록하면 설치 후 첫 갱신에서 사용량 요약이 통째로 빈다.
        recordDailyLedger()
        await publishPhoneLedger(for: providers)

        // ── 한도 조회 (Keychain 프롬프트로 블로킹될 수 있어 마지막)
        // 세션 키 경로는 Keychain 을 안 읽으므로 이 토글과 무관하게 조회한다 — 토글을 켠 이유(팝업)가
        // 세션 키에는 없는데도 같이 막으면, 키를 넣은 사용자가 한도를 영영 못 본다.
        if !isProviderEnabled("claude_code") {
            // Limit alerts and candies read `limits` directly, so a disabled provider's value is cleared.
            limits = nil
            limitsAvailable = false
            limitsAuthExpiry = nil
        } else if disableKeychainAccess && !sessionKeyConfigured {
            limits = nil
            limitsAvailable = false
            limitsAuthExpiry = nil   // 조회 자체를 안 하므로 "세션 만료" 안내는 무의미 → 해제
            AppLog.writeIfChanged("claude-limits", "claude limits skipped: keychain access disabled")
        } else if let until = claudeLimitsBackoffUntil, Date() < until {
            // 429 백오프 중 — 폴링을 쉬어 rate limit 악화 방지 (버그 리포트 실측: 매분 429 재시도)
            AppLog.write("claude limits backoff: skipping (\(Int(until.timeIntervalSinceNow))s left)")
        } else if !LimitsPollCadence.shouldFetch(lastAttemptAt: lastRemoteLimitsAttempt["claude_code"],
                                                        minimumInterval: remoteLimitsPollInterval) {
            // 사용량 스캔 주기와 분리 — 자세한 이유는 LimitsPollCadence.
        } else {
            do {
                lastRemoteLimitsAttempt["claude_code"] = Date()
                limits = try await limitsProvider.fetch(allowKeychainPrompt: false)
                limitsAvailable = true
                limitsUpdatedAt = Date()
                limitsAuthExpiry = nil
                limitTokenRefreshFailure = nil   // the values loaded: a manual failure is no longer news
                resetLimitsBackoff()
                recordLimitHistory()
                AppLog.write("limits refreshed fiveHour=\(limits?.fiveHour?.utilization?.description ?? "nil") sevenDay=\(limits?.sevenDay?.utilization?.description ?? "nil")")
            } catch {
                // 비공식 endpoint 실패 → 섹션 숨김, 토큰 표시는 무영향
                if limits == nil { limitsAvailable = false }
                updateAuthExpired(from: error)
                applyLimitsBackoffIfRateLimited(error)
                AppLog.writeIfChanged("claude-limits", "limits unavailable: \(error)")
            }
        }
        await shareSessionKeyIfChanged()
        await refreshAdditionalClaudeLimits(allowKeychainPrompt: false)
        await refreshCodexLimits()
        await refreshAntigravityLimits(allowKeychainPrompt: false)
        await refreshCursorLimits()
        await refreshOpenCodeGoLimits()
        await refreshGrokLimits()
        await refreshProviderStatuses()

        checkLimitAlerts()
        writeParitySnapshot()
        let summary = snapshots.map { "\($0.providerID):\($0.today?.date ?? "nil")=\($0.todayTotalTokens)" }
            .joined(separator: ", ")
        AppLog.write("refresh done [\(summary)]")
        onRefresh?()   // 한도 로드 후 companion 갱신·사탕 지급(신선한 한도 시점)
    }

    private func handleEmptyUsageRetry(schedule: Bool, hasErrors: Bool) {
        emptyUsageRetryTask?.cancel()
        emptyUsageRetryTask = nil
        guard schedule, !hasErrors, snapshots.isEmpty else { return }

        AppLog.write("empty usage retry scheduled")
        emptyUsageRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            self?.emptyUsageRetryTask = nil
            await self?.refresh(scheduleEmptyRetry: false)
        }
    }

    /// Append the freshly fetched limit windows to the local history series.
    ///
    /// Both fetch paths call this rather than only the timer one: the automatic poll never touches
    /// the Keychain, so on machines where the token only ever arrives via the manual refresh button
    /// the timer path succeeds zero times and history would stay permanently empty.
    private func recordLimitHistory() {
        guard let limits else { return }
        limitHistory.record(providerID: "claude_code",
                            windows: LimitHistoryStore.claudeWindows(from: limits))
    }

    private func recordAntigravityLimitHistory() {
        guard let antigravityLimits else { return }
        limitHistory.record(providerID: "antigravity",
                            windows: LimitHistoryStore.antigravityWindows(from: antigravityLimits))
    }

    func refreshLimitTokenFromKeychain() async {
        guard !isRefreshingLimitToken else { return }
        isRefreshingLimitToken = true
        defer { isRefreshingLimitToken = false }

        do {
            // 명시적 사용자 액션은 백오프를 우회해 1회 시도 — 성공하면 백오프 해제.
            // 간격 게이트도 우회하지만 시도 시각은 남긴다(직후 자동 폴의 중복 호출 방지).
            lastRemoteLimitsAttempt["claude_code"] = Date()
            limits = try await limitsProvider.fetch(allowKeychainPrompt: true)
            limitsAvailable = true
            limitsUpdatedAt = Date()
            limitsAuthExpiry = nil
            limitTokenRefreshFailure = nil
            resetLimitsBackoff()
            recordLimitHistory()
            AppLog.write("limits refreshed by user action fiveHour=\(limits?.fiveHour?.utilization?.description ?? "nil") sevenDay=\(limits?.sevenDay?.utilization?.description ?? "nil")")
            AppLog.write("limits refreshed from keychain by user action")
        } catch {
            limitTokenRefreshFailure = error
            if limits == nil { limitsAvailable = false }
            updateAuthExpired(from: error)
            applyLimitsBackoffIfRateLimited(error)
            AppLog.write("limits user refresh failed: \(error)")
        }
        // A declined prompt on the primary item stops the other prompts too (#280).
        let declined = limitTokenRefreshFailure.map(Self.isKeychainPromptDeclined) ?? false
        await refreshAdditionalClaudeLimits(allowKeychainPrompt: !declined)
    }

    // MARK: Additional Claude accounts

    /// Every Claude account with official limits: the default login, then the additional folders.
    /// Tabs, threshold alerts and candy iterate this list. Single-account surfaces (menu bar line,
    /// warning state, highest utilization, 5h forecast) follow `trackedClaudeAccount`.
    var claudeAccounts: [ClaudeAccountLimits] {
        let additional = additionalLimits.map(ClaudeAccountLimits.additional)
        if let limits {
            return [.defaultAccount(limits, isExpired: limitsAuthExpired, updatedAt: limitsUpdatedAt)] + additional
        }
        // Next to other accounts, the default login keeps its tab while its limits are not loaded,
        // so the tabs do not come and go and the refresh row has an obvious owner. Only when that
        // login exists: someone using `CLAUDE_CONFIG_DIR` folders alone would get a tab that never fills.
        guard !additional.isEmpty, let identity = defaultSavedIdentity else { return additional }
        var placeholder = LimitStatus()
        placeholder.accountEmail = identity.email
        placeholder.accountOrganizationName = identity.organizationName
        return [.defaultAccount(placeholder, isExpired: limitsAuthExpired)] + additional
    }

    /// Login saved for the default folder, read at each refresh (see `claudeAccounts`).
    private(set) var defaultSavedIdentity: AccountIdentity?

    /// Settings: which account the single-account surfaces follow (see `ClaudeTrackedAccountMode`).
    var claudeTrackedAccountMode: ClaudeTrackedAccountMode {
        didSet {
            defaults.set(claudeTrackedAccountMode.storedValue, forKey: ClaudeTrackedAccountMode.defaultsKey)
            onRefresh?()   // the companion mood follows the tracked account's warning state
        }
    }

    /// Last prompt per account id, read at each refresh while several accounts are shown.
    private(set) var claudeAccountActivity: [String: Date] = [:]

    /// Local tokens and cost per account id, while several accounts are shown
    /// (see `ClaudeAccountUsageAttribution`). The header totals stay machine-wide.
    private(set) var claudeAccountUsage: [String: ClaudeAccountUsage] = [:]
    /// Usage no login's history explains (print mode, SDK runs, sessions older than the history).
    private(set) var unattributedClaudeUsage = ClaudeAccountUsage()
    /// Each account's own active 5h block, for its tab and forecast.
    private var claudeAccountBlocks: [String: BlockUsage] = [:]

    /// The account behind the menu bar percentage, warning state, companion mood, floating pet hover
    /// and 5h forecast. With a single account this is that account, whatever the mode.
    var trackedClaudeAccount: ClaudeAccountLimits? {
        Self.trackedAccount(among: claudeAccounts, mode: claudeTrackedAccountMode, activity: claudeAccountActivity)
    }

    /// Only accounts with values can be followed. A pinned account that disappeared falls back to automatic.
    nonisolated static func trackedAccount(
        among accounts: [ClaudeAccountLimits], mode: ClaudeTrackedAccountMode, activity: [String: Date]
    ) -> ClaudeAccountLimits? {
        let loaded = accounts.filter(\.hasLimits)
        switch mode {
        case .defaultAccount:
            return loaded.first(where: \.isDefault) ?? lastUsed(loaded, activity: activity)
        case .highest:
            return firstBest(loaded) { $0.status.allUtilizations.max() ?? -1 }
        case .account(let id):
            return loaded.first { $0.id == id } ?? lastUsed(loaded, activity: activity)
        case .automatic:
            return lastUsed(loaded, activity: activity)
        }
    }

    /// Latest prompt wins; an account without a known date never beats a dated one, and ties keep
    /// the list order (default account first).
    private nonisolated static func lastUsed(_ accounts: [ClaudeAccountLimits], activity: [String: Date]) -> ClaudeAccountLimits? {
        firstBest(accounts) { activity[$0.id]?.timeIntervalSinceReferenceDate ?? -.infinity }
    }

    private nonisolated static func firstBest(_ accounts: [ClaudeAccountLimits],
                                              score: (ClaudeAccountLimits) -> Double) -> ClaudeAccountLimits? {
        var best: (account: ClaudeAccountLimits, score: Double)?
        for account in accounts {
            let value = score(account)
            if best == nil || value > best!.score { best = (account, value) }
        }
        return best?.account
    }

    /// The default account has no limits although it should: not when other accounts are shown
    /// without a default login (`CLAUDE_CONFIG_DIR` logins only), there is nothing to load then.
    var claudeLimitsMissing: Bool {
        limits == nil && (additionalLimits.isEmpty || defaultSavedIdentity != nil)
    }

    /// An additional account's values are older than 15 minutes (the default account has its own label).
    var additionalLimitsStale: Bool {
        claudeAccounts.contains { !$0.isDefault && $0.isStale() }
    }

    /// Folders found automatically at the last refresh (Settings lists them).
    private(set) var detectedClaudeConfigDirs: [String] = []

    /// Settings → Advanced: extra Claude config folders, comma or newline separated.
    var additionalClaudeConfigDirs: String {
        didSet {
            guard additionalClaudeConfigDirs != oldValue else { return }
            defaults.set(additionalClaudeConfigDirs, forKey: ClaudeAccountRoots.defaultsKey)
            LocalUsageReader.invalidateProjectRootsCache()   // their `projects/` folders are scanned too
            Task { await refresh() }
        }
    }

    /// Refreshes run one at a time: a manual refresh can start while a poll still waits on the
    /// network, and the later one would otherwise overwrite fresher values and backoff state.
    private var additionalRefresh: Task<Void, Never>?

    private func refreshAdditionalClaudeLimits(allowKeychainPrompt: Bool) async {
        guard isProviderEnabled("claude_code") else {
            additionalLimits = []
            additionalLimitsPending = false
            return
        }
        let previous = additionalRefresh
        let task = Task {
            await previous?.value
            await runAdditionalClaudeLimitsRefresh(allowKeychainPrompt: allowKeychainPrompt)
        }
        additionalRefresh = task
        await task.value
    }

    /// Same Keychain contract as the primary path: automatic polls never read the Keychain, a manual
    /// refresh may prompt once per item, and a declined prompt stops the remaining ones (#280).
    /// With a session key (chosen to avoid prompts), only the folders listed in Settings may prompt.
    /// A 429 pauses the automatic polls of that folder only (`additionalBackoff`).
    /// An account already shown (same email and organization, e.g. the default folder) is listed once.
    /// A rejected token (401/403) marks the folder expired until a fetch succeeds again.
    private func runAdditionalClaudeLimitsRefresh(allowKeychainPrompt: Bool) async {
        // Detection and `.claude.json` reads stay off the main actor (detection may resolve the login shell once).
        let discover = discoverClaudeConfigDirs
        let readIdentity = readDefaultIdentity
        let setting = additionalClaudeConfigDirs
        let sessionKeys = accountSessionKeys
        let found = await Task.detached(priority: .utility) {
            let detected = discover()
            let roots = ClaudeAccountRoots.merged(detected: detected, setting: setting)
            var saved: [String: AccountIdentity] = [:]
            for root in roots { saved[root.path] = ClaudeAccountRoots.savedIdentity(in: root) }
            let listed = Set(ClaudeAccountRoots.roots(from: setting).map(\.path))
            let keyed = Set(roots.filter { sessionKeys($0).credential() != nil }.map(\.path))
            return (detected: detected, roots: roots, listed: listed, keyed: keyed, saved: saved,
                    defaultIdentity: readIdentity())
        }.value
        detectedClaudeConfigDirs = found.detected.map(\.path)
        defaultSavedIdentity = found.defaultIdentity
        additionalClaudeConfigRoots = found.roots.map(\.path)
        accountSessionKeyPaths = found.keyed
        // Same rule as the default account: with the Keychain off, no account reads a token, and only
        // a folder's own session key (no Keychain involved) still loads its limits.
        let roots = disableKeychainAccess ? found.roots.filter { found.keyed.contains($0.path) } : found.roots
        let paths = Set(roots.map(\.path))
        additionalProviders = additionalProviders.filter { paths.contains($0.key) }
        additionalBackoff = additionalBackoff.filter { paths.contains($0.key) }
        guard !roots.isEmpty else {
            clearAdditionalClaudeAccounts()
            return
        }

        // Team and personal plans can share an email, so the organization is part of the account.
        func accountKey(_ status: LimitStatus) -> String? {
            status.accountEmail.map { "\($0)\n\(status.accountOrganizationName ?? "")" }
        }
        var defaultStatus = limits ?? LimitStatus()
        defaultStatus.fillIdentity(from: found.defaultIdentity)
        var owners: [String: String] = [:]
        if let key = accountKey(defaultStatus) { owners[key] = ClaudeAccountLimits.defaultID }
        // Folder id → id of the tab already showing that account.
        var aliases: [String: String] = [:]

        var promptAllowed = allowKeychainPrompt
        var refreshed: [AdditionalClaudeLimits] = []
        var pending = false
        for root in roots {
            let id = ClaudeAccountRoots.pathKey(for: root)
            let previous = additionalLimits.first { $0.rootPath == root.path }
            let mayPrompt = !sessionKeyConfigured || found.listed.contains(root.path)
            func keep(_ account: AdditionalClaudeLimits) {
                if let key = accountKey(account.status) {
                    if let owner = owners[key] {
                        aliases[id] = owner
                        return
                    }
                    owners[key] = id
                }
                refreshed.append(account)
            }
            // A manual refresh bypasses the backoff, as it does for the default account.
            if !allowKeychainPrompt, let backoff = additionalBackoff[root.path], Date() < backoff.until {
                if let previous { keep(previous) }
                continue
            }
            // Same poll cadence as the default account (LimitsPollCadence): the usage-scan interval must
            // not set how often each folder's token hits the limits endpoint. A manual refresh bypasses it.
            let attemptKey = "claude_code:" + root.path
            if !allowKeychainPrompt,
               !LimitsPollCadence.shouldFetch(lastAttemptAt: lastRemoteLimitsAttempt[attemptKey],
                                              minimumInterval: remoteLimitsPollInterval) {
                if let previous { keep(previous) }
                continue
            }
            lastRemoteLimitsAttempt[attemptKey] = Date()
            do {
                var status = try await additionalProvider(for: root)
                    .fetch(allowKeychainPrompt: promptAllowed && mayPrompt)
                additionalBackoff[root.path] = nil
                AppLog.write("additional claude limits refreshed (\(root.lastPathComponent)) fiveHour=\(status.fiveHour?.utilization?.description ?? "nil") sevenDay=\(status.sevenDay?.utilization?.description ?? "nil")")
                status.fillIdentity(from: found.saved[root.path])
                keep(AdditionalClaudeLimits(rootPath: root.path, status: status, updatedAt: Date()))
            } catch {
                if Self.isKeychainPromptDeclined(error) { promptAllowed = false }
                if case LimitsError.rateLimited(let retryAfter) = error {
                    let interval = Self.nextLimitsBackoff(after: additionalBackoff[root.path]?.interval ?? 0)
                    additionalBackoff[root.path] = (Date().addingTimeInterval(retryAfter ?? interval), interval)
                }
                AppLog.write("additional claude limits unavailable (\(root.lastPathComponent)): \(error)")
                // The chain rethrows the folder's session key error when it has one (`ChainedLimitsProvider`).
                let keyRejected = (error as? LimitsError) == .sessionKeyInvalid
                if Self.isAuthRejection(error) || keyRejected || previous?.isExpired == true {
                    // Keep the tab, with the last values when there are some, so the account stays visible.
                    var status = previous?.status ?? LimitStatus()
                    status.fillIdentity(from: found.saved[root.path])
                    // Another failure keeps the known cause; a token rejection replaces it.
                    let sessionKeyExpired = keyRejected
                        || (!Self.isAuthRejection(error) && previous?.sessionKeyExpired == true)
                    keep(AdditionalClaudeLimits(rootPath: root.path, status: status, isExpired: true,
                                                sessionKeyExpired: sessionKeyExpired, updatedAt: previous?.updatedAt))
                } else {
                    // Only a refresh allowed to prompt for this folder can fix it.
                    if mayPrompt { pending = true }
                    // Keep the last known value, as the primary path does, instead of dropping the account.
                    if let previous { keep(previous) }
                }
            }
        }
        additionalLimits = refreshed
        additionalLimitsPending = pending
        armCandyWindows()

        // A folder hidden as a duplicate adds its prompts to the tab showing its account.
        let folders = [(ClaudeAccountLimits.defaultID, ClaudeAccountRoots.defaultConfigDir())]
            + roots.map { root in
                let id = ClaudeAccountRoots.pathKey(for: root)
                return (aliases[id] ?? id, root)
            }
        let lastPrompt = readLastPrompt
        claudeAccountActivity = await Task.detached(priority: .utility) {
            var dates: [String: Date] = [:]
            for (id, folder) in folders {
                guard let date = lastPrompt(folder) else { continue }
                dates[id] = max(dates[id] ?? date, date)
            }
            return dates
        }.value
        await refreshClaudeAccountUsage(folders: folders)
    }

    /// `kept`: folders with their own session key, which still load while the Keychain is off.
    private func clearAdditionalClaudeAccounts(keeping kept: Set<String> = []) {
        additionalLimits.removeAll { !kept.contains($0.rootPath) }
        additionalLimitsPending = false
        guard additionalLimits.isEmpty else { return }   // the next refresh recomputes the rest
        claudeAccountActivity = [:]
        claudeAccountUsage = [:]
        claudeAccountBlocks = [:]
        unattributedClaudeUsage = ClaudeAccountUsage()
    }

    /// Reuses the usage cache (no re-parse) and each login's prompt history, off the main actor.
    /// Folders sharing an id (see `aliases`) count as one account.
    private func refreshClaudeAccountUsage(folders: [(String, URL)]) async {
        let now = Date()
        let fmt = LocalUsageReader.localDayFormatter()
        let todayKey = fmt.string(from: now)
        let monthStart = LocalUsageReader.startOfMonth(now)
        let monthStartKey = fmt.string(from: monthStart)
        let entries = await claudeUsageEntries(Self.claudeUsageScanStart(now: now))
        let readHistory = readPromptHistory
        // Each tab's 5h block follows its account's official window. Expired values are too old for that.
        var windows: [String: ClaudeAccountUsageAttribution.FiveHourWindow] = [:]
        for account in claudeAccounts where !account.isExpired {
            guard let window = account.status.fiveHour else { continue }
            if let reset = window.resetDate {
                windows[account.id] = .running(reset: reset)
            } else if window.hasNotStarted {
                windows[account.id] = .notStarted
            }
        }
        let result = await Task.detached(priority: .utility) {
            var ids: [String] = []
            var prompts: [String: ClaudeAccountUsageAttribution.Prompts] = [:]
            for (id, folder) in folders {
                if prompts[id] == nil { ids.append(id) }
                prompts[id, default: [:]].merge(readHistory(folder)) { ($0 + $1).sorted() }
            }
            let accounts = ids.map { ClaudeAccountUsageAttribution.Account(id: $0, prompts: prompts[$0] ?? [:]) }
            return ClaudeAccountUsageAttribution.usage(
                entries: entries, accounts: accounts, now: now, todayKey: todayKey, monthStartKey: monthStartKey,
                fiveHourWindows: windows)
        }.value
        // An account without a tab (no login, limits not loaded yet) is not shown: its usage is unattributed.
        let shown = Set(claudeAccounts.map(\.id))
        var unattributed = result.unattributed
        for (id, usage) in result.byAccount where !shown.contains(id) { unattributed.add(usage) }
        claudeAccountUsage = result.byAccount.filter { shown.contains($0.key) }
        claudeAccountBlocks = result.activeBlocks.filter { shown.contains($0.key) }
        unattributedClaudeUsage = unattributed
    }

    /// The month, and the whole 5h block when it started last month.
    nonisolated static func claudeUsageScanStart(now: Date) -> Date {
        min(LocalUsageReader.startOfMonth(now), now.addingTimeInterval(-LocalUsageReader.blockWindow))
    }

    /// Local usage for the running app only, like `ClaudeAccountRoots.installedDiscovery`.
    // MARK: Cloud sessions · phone ledger

    /// Never awaited by the refresh: the pull is a network round trip and Phase 1 must not wait on
    /// it. Mirrored files show up in the refresh it triggers when something changed.
    private func startCloudSessionPull() {
        guard !cloudSessionPullInFlight else { return }
        cloudSessionPullInFlight = true
        Task {
            let changed = await pullCloudSessions()
            cloudSessionPullInFlight = false
            if changed { await refresh() }
        }
    }

    /// Entries are collected here (cheap — the scan cache is warm after Phase 2) and uploaded in
    /// the background. A hidden provider publishes nothing, so the phone stops recounting it.
    private func publishPhoneLedger(for activeProviders: [any UsageProvider]) async {
        let now = Date()
        var sources: [PhoneLedgerPublisher.Source] = []
        for provider in activeProviders {
            guard let entries = await provider.phoneLedgerEntries(now: now) else { continue }
            sources.append(PhoneLedgerPublisher.Source(
                provider: PhoneUsageLedgerManifest.Provider(
                    id: provider.id, displayName: provider.displayName, reportsCost: provider.reportsCost),
                entries: entries))
        }
        let publish = publishPhoneLedger
        Task.detached(priority: .utility) { await publish(sources) }
    }

    /// After the limits fetch, which may have just resolved (and saved) the organization. Only a
    /// key with an organization is useful to the phone: it calls one organization's usage, nothing
    /// else. A failed share is retried at the next refresh.
    private func shareSessionKeyIfChanged() async {
        let current = sessionKeys.credential().flatMap { credential in
            credential.organizationID.map { SharedClaudeSessionKey(key: credential.key, organizationID: $0) }
        }
        if case .some(let shared) = sharedClaudeSessionKey, shared == current { return }
        if await shareClaudeSessionKey(current) { sharedClaudeSessionKey = .some(current) }
    }

    nonisolated static func installedShareClaudeSessionKey(
        _ key: SharedClaudeSessionKey?, isBundledApp: Bool = AppEnv.isBundledApp) async -> Bool
    {
        guard isBundledApp else { return true }
        do {
            try await CloudSyncGate.shareClaudeSessionKey(key)
            return true
        } catch {
            AppLog.writeIfChanged("claude-key-share", "session key: sharing with iPhone failed: \(error)")
            return false
        }
    }

    nonisolated static func installedCloudSessionPull(isBundledApp: Bool = AppEnv.isBundledApp) async -> Bool {
        guard isBundledApp, let crypto = CloudSessionKeyStore().load() else { return false }
        return (await CloudSessionMirror.shared.pull(crypto: crypto))?.written ?? 0 > 0
    }

    nonisolated static func installedPhoneLedgerPublish(
        _ sources: [PhoneLedgerPublisher.Source], isBundledApp: Bool = AppEnv.isBundledApp) async
    {
        guard isBundledApp else { return }
        await PhoneLedgerPublisher.shared.publish(sources)
    }

    nonisolated static func installedClaudeUsageEntries(
        modifiedSince since: Date, isBundledApp: Bool = AppEnv.isBundledApp) async -> [LocalUsageReader.Entry]
    {
        guard isBundledApp else { return [] }
        return await LocalUsageCache.shared.claudeEntries(modifiedSince: since)
    }

    private func additionalProvider(for root: URL) -> any ClaudeLimitsProviding {
        if let provider = additionalProviders[root.path] { return provider }
        let provider = additionalClaudeLimitsProvider(root)
        additionalProviders[root.path] = provider
        return provider
    }

    nonisolated static func isAuthRejection(_ error: any Error) -> Bool {
        guard case LimitsError.httpStatus(let status) = error else { return false }
        return status == 401 || status == 403
    }

    nonisolated static func isKeychainPromptDeclined(_ error: any Error) -> Bool {
        guard case LimitsError.keychainUnavailable(let status) = error else { return false }
        return status == errSecUserCanceled || status == errSecAuthFailed
    }

    // MARK: Additional account session keys

    /// Additional folders at the last refresh (detected and listed), each with its own session key row
    /// in Settings. Kept while the Keychain is off, so a key can still be entered then.
    private(set) var additionalClaudeConfigRoots: [String] = []
    /// Folders with a saved session key of their own, read from disk at each refresh.
    private(set) var accountSessionKeyPaths: Set<String> = []
    private var accountSessionKeyFailures: [String: any Error] = [:]
    /// The folder whose pasted key is being checked.
    private(set) var validatingAccountSessionKeyPath: String?

    func accountSessionKeyError(for rootPath: String) -> String? {
        accountSessionKeyFailures[rootPath].map { Self.friendlyLimitError($0, L(localizationLanguage)) }
    }

    /// Same check as the default key (listing the organizations proves the key works), then the refresh
    /// shows the account's limits at once. Picks the organization the folder is logged in to when the
    /// key sees several: Settings has no organization picker per account.
    func saveAccountSessionKey(_ raw: String, for rootPath: String) async {
        guard validatingAccountSessionKeyPath == nil else { return }
        validatingAccountSessionKeyPath = rootPath
        accountSessionKeyFailures[rootPath] = nil
        defer { validatingAccountSessionKeyPath = nil }

        let root = URL(fileURLWithPath: rootPath)
        let keys = accountSessionKeys(root)
        do {
            let key = try SessionKeyStore.normalize(raw)
            let organizations = try await keys.organizations(sessionKey: key)
            guard let picked = Self.accountOrganization(
                organizations, loggedIn: ClaudeAccountRoots.savedOrganizationID(in: root)) else {
                throw LimitsError.sessionKeyNoOrganization
            }
            try keys.save(key: key, organizationID: picked.id)
            accountSessionKeyPaths.insert(rootPath)
            AppLog.write("account session key saved (\(root.lastPathComponent), orgs=\(organizations.count))")
            await refresh()
        } catch {
            accountSessionKeyFailures[rootPath] = error
            AppLog.write("account session key save failed (\(root.lastPathComponent)): \(error)")
        }
    }

    func clearAccountSessionKey(for rootPath: String) {
        let root = URL(fileURLWithPath: rootPath)
        accountSessionKeys(root).clear()
        accountSessionKeyPaths.remove(rootPath)
        accountSessionKeyFailures[rootPath] = nil
        // An expiry that was the key's goes with it: the folder's token decides again at the next refresh.
        if let index = additionalLimits.firstIndex(where: { $0.rootPath == rootPath }),
           additionalLimits[index].sessionKeyExpired {
            additionalLimits[index].isExpired = false
            additionalLimits[index].sessionKeyExpired = false
        }
        AppLog.write("account session key cleared (\(root.lastPathComponent))")
        Task { await refresh() }
    }

    /// The folder's own organization first, then the rule of the default key (one with usage data).
    nonisolated static func accountOrganization(
        _ organizations: [SessionKeyOrganization], loggedIn organizationID: String?) -> SessionKeyOrganization?
    {
        organizations.first { $0.id == organizationID }
            ?? organizations.first(where: \.hasUsageData) ?? organizations.first
    }

    // MARK: claude.ai 세션 키 (Keychain 프롬프트 없는 한도 경로)

    /// 키가 저장돼 있는지. 저장 여부만 노출하고 값은 UI 로 되돌리지 않는다.
    var sessionKeyConfigured = false
    /// 저장된 키가 만료로 거부된 상태. `sessionKeyConfigured` 는 키가 죽어도 true 라(지우는 건
    /// 사용자 몫) 그것만으로 배지를 그리면 만료 후에도 "설정됨"이 남는다 — 설정에 들어온 사용자가
    /// 무엇을 해야 하는지 알 수 없던 지점이다.
    var sessionKeyExpired: Bool { sessionKeyConfigured && limitsAuthExpiry == .sessionKey }
    /// 마지막 검증에서 확인된 후보 조직 — 2개 이상일 때만 설정에 선택 UI 를 띄운다.
    var sessionKeyOrganizations: [SessionKeyOrganization] = []
    var sessionKeySelectedOrgID: String?
    private var sessionKeyFailure: (any Error)?
    var sessionKeyError: String? {
        sessionKeyFailure.map { Self.friendlyLimitError($0, L(localizationLanguage)) }
    }
    var isValidatingSessionKey = false

    /// 붙여넣은 키를 검증하고 저장한다. 검증은 조직 목록 조회 — 성공하면 볼 수 있는 조직이 확정되므로,
    /// 저장 직후 한도가 바로 뜬다(사용자가 "저장됐는데 왜 안 보이나"를 겪지 않게).
    func saveSessionKey(_ raw: String) async {
        guard !isValidatingSessionKey else { return }
        isValidatingSessionKey = true
        sessionKeyFailure = nil
        defer { isValidatingSessionKey = false }

        do {
            let key = try SessionKeyStore.normalize(raw)
            let organizations = try await sessionKeys.organizations(sessionKey: key)
            guard let picked = organizations.first(where: \.hasUsageData) ?? organizations.first else {
                throw LimitsError.sessionKeyNoOrganization
            }
            try sessionKeys.save(key: key, organizationID: picked.id)
            sessionKeyOrganizations = organizations
            sessionKeySelectedOrgID = picked.id
            sessionKeyConfigured = true
            AppLog.write("session key saved (orgs=\(organizations.count) picked=\(picked.id))")
            await refresh()
        } catch {
            sessionKeyFailure = error
            AppLog.write("session key save failed: \(error)")
        }
    }

    /// 저장된 키로 조직 후보를 다시 채운다. 후보 목록은 메모리에만 두므로 재시작하면 비어 있고,
    /// 그러면 자동 선택이 틀렸을 때 바꿀 방법이 사라진다 — 설정을 열 때 한 번 채운다.
    func refreshSessionOrganizations() async {
        guard sessionKeyConfigured, sessionKeyOrganizations.isEmpty, !isValidatingSessionKey,
              let credential = sessionKeys.credential()
        else { return }
        isValidatingSessionKey = true
        defer { isValidatingSessionKey = false }
        do {
            sessionKeyOrganizations = try await sessionKeys.organizations(sessionKey: credential.key)
            sessionKeySelectedOrgID = credential.organizationID
        } catch {
            // 조회 실패는 안내하지 않는다 — 사용자가 요청한 동작이 아니고, 한도 자체는 별도로 갱신된다.
            AppLog.write("session key org list refresh failed: \(error)")
        }
    }

    func clearSessionKey() {
        sessionKeys.clear()
        sessionKeyConfigured = false
        sessionKeyOrganizations = []
        sessionKeySelectedOrgID = nil
        sessionKeyFailure = nil
        AppLog.write("session key cleared")
        Task { await refresh() }   // OAuth 경로로 되돌아간다(또는 한도 섹션을 숨긴다)
    }

    /// 조직 수동 교체 — 자동 선택이 회사/개인 계정을 잘못 고른 경우.
    func selectSessionOrganization(_ id: String) async {
        guard let credential = sessionKeys.credential(), credential.organizationID != id else { return }
        do {
            try sessionKeys.save(key: credential.key, organizationID: id)
            sessionKeySelectedOrgID = id
            AppLog.write("session key org switched to \(id)")
            await refresh()
        } catch {
            sessionKeyFailure = error
        }
    }

    var antigravityHasTokenFile: Bool {
        antigravityLimitsProvider.hasTokenFile
    }

    /// 보관 상태를 다시 읽는다(설정 화면 진입·폐기 직후).
    func refreshAntigravityCredentialSummary() async {
        antigravityCredentialSummary = await AntigravityTokenCache.shared.storedCredentialSummary()
    }

    /// Google 에서 refresh token 을 폐기하고 로컬 보관본을 지운다.
    ///
    /// 되돌릴 수 없고 Antigravity 자신의 로그인까지 끊는다 — 호출 전 확인은 UI 의 책임이다.
    func revokeAntigravityCredential() async {
        guard !isRevokingAntigravityCredential else { return }
        isRevokingAntigravityCredential = true
        defer { isRevokingAntigravityCredential = false }
        antigravityRevokeMessage = nil

        let l = L(localizationLanguage)
        switch await AntigravityTokenCache.shared.revokeStoredCredential() {
        case .revoked:
            antigravityRevokeMessage = l.antigravityRevokeDone
            antigravityLimits = nil
            antigravityLimitsUpdatedAt = nil
            antigravityLimitsAuthExpired = false
        case .nothingStored:
            antigravityRevokeMessage = l.antigravityRevokeNothing
        case .failed(let reason):
            // 실패 사유를 삼키면 사용자는 "폐기됐다" 고 오해한 채 살아 있는 토큰을 남긴다.
            antigravityRevokeMessage = l.antigravityRevokeFailed(reason)
        }
        await refreshAntigravityCredentialSummary()
    }

    func refreshAntigravityLimitsFromKeychain() async {
        guard !isRefreshingAntigravityLimits else { return }
        isRefreshingAntigravityLimits = true
        defer { isRefreshingAntigravityLimits = false }
        antigravityLimitRefreshFailure = nil
        await refreshAntigravityLimits(allowKeychainPrompt: true)
    }

    private func refreshCursorLimits() async {
        guard isProviderEnabled("cursor") else {
            cursorLimits = nil
            cursorLimitsAuthExpired = false
            return
        }
        guard LimitsPollCadence.shouldFetch(lastAttemptAt: lastRemoteLimitsAttempt["cursor"],
                                            minimumInterval: remoteLimitsPollInterval) else { return }
        lastRemoteLimitsAttempt["cursor"] = Date()
        do {
            cursorLimits = try await cursorLimitsProvider.fetch()
            // nil = no Cursor login or the API is switched off: nothing is left to re-authenticate.
            cursorLimitsAuthExpired = false
            if let status = cursorLimits {
                cursorLimitsUpdatedAt = Date()
                let used = status.planUsage?.usedPercent.map { String(format: "%.1f", $0) } ?? "nil"
                let remaining = status.planUsage?.remainingDollars.map { TokenFormatter.cost($0) } ?? "nil"
                AppLog.write("cursor limits refreshed used=\(used)% remaining=\(remaining)")
            }
        } catch {
            if case LimitsError.httpStatus(let code) = error, code == 401 || code == 403 {
                cursorLimitsAuthExpired = true
            }
            AppLog.writeIfChanged("cursor-limits", "cursor limits unavailable: \(error)")
        }
    }

    private func refreshOpenCodeGoLimits() async {
        guard isProviderEnabled("opencode") else {
            openCodeGoLimits = nil
            openCodeGoLimitsAuthExpired = false
            return
        }
        // 원격 한도 공용 스로틀(`LimitsPollCadence`) — 이 엔드포인트가 그 5분 간격의 출처다.
        guard LimitsPollCadence.shouldFetch(lastAttemptAt: lastRemoteLimitsAttempt["opencode_go"],
                                            minimumInterval: remoteLimitsPollInterval) else { return }
        lastRemoteLimitsAttempt["opencode_go"] = Date()
        do {
            openCodeGoLimits = try await openCodeGoLimitsProvider.fetch()
            // nil = no OpenCode Go key: nothing is left to re-authenticate.
            openCodeGoLimitsAuthExpired = false
            if let status = openCodeGoLimits {
                openCodeGoLimitsUpdatedAt = Date()
                let parts = [("5h", status.rolling), ("week", status.weekly), ("month", status.monthly)]
                    .map { "\($0.0)=\($0.1?.percent.map { String(format: "%.1f", $0) } ?? "nil")" }
                AppLog.write("opencode go limits refreshed \(parts.joined(separator: " "))")
            }
        } catch {
            if case LimitsError.httpStatus(let code) = error, code == 401 || code == 403 {
                openCodeGoLimitsAuthExpired = true
            }
            AppLog.writeIfChanged("opencode-go-limits", "opencode go limits unavailable: \(error)")
        }
    }

    /// OpenCode Go 한도 staleness — 15분 경과 시 stale
    var openCodeGoLimitsStale: Bool {
        guard openCodeGoLimits != nil, let openCodeGoLimitsUpdatedAt else { return false }
        return Date().timeIntervalSince(openCodeGoLimitsUpdatedAt) > 15 * 60
    }

    private func refreshGrokLimits() async {
        guard isProviderEnabled("grok") else {
            grokLimits = nil
            grokLimitsAuthExpired = false
            return
        }
        guard LimitsPollCadence.shouldFetch(lastAttemptAt: lastRemoteLimitsAttempt["grok"],
                                            minimumInterval: remoteLimitsPollInterval) else { return }
        lastRemoteLimitsAttempt["grok"] = Date()
        do {
            grokLimits = try await grokLimitsProvider.fetch()
            // nil = no Grok CLI login: nothing is left to re-authenticate.
            grokLimitsAuthExpired = false
            if let status = grokLimits {
                grokLimitsUpdatedAt = Date()
                let used = status.creditUsagePercent.map { String(format: "%.1f", $0) } ?? "nil"
                AppLog.write("grok limits refreshed used=\(used)% period=\(status.currentPeriod?.type ?? "nil")")
            }
        } catch {
            // Keep the last status: the token expires within hours and only the Grok CLI refreshes it.
            if case LimitsError.httpStatus(let code) = error, code == 401 || code == 403 {
                grokLimitsAuthExpired = true
            }
            AppLog.writeIfChanged("grok-limits", "grok limits unavailable: \(error)")
        }
    }

    /// Grok 한도 staleness — 15분 경과 시 stale
    var grokLimitsStale: Bool {
        guard grokLimits != nil, let grokLimitsUpdatedAt else { return false }
        return Date().timeIntervalSince(grokLimitsUpdatedAt) > 15 * 60
    }

    /// Cursor 한도 staleness — 15분 경과 시 stale
    var cursorLimitsStale: Bool {
        guard cursorLimits != nil, let cursorLimitsUpdatedAt else { return false }
        return Date().timeIntervalSince(cursorLimitsUpdatedAt) > 15 * 60
    }

    private func refreshAntigravityLimits(allowKeychainPrompt: Bool) async {
        if !isProviderEnabled("antigravity")
            || (disableKeychainAccess && !antigravityLimitsProvider.hasTokenFile) {
            antigravityLimits = nil
            antigravityLimitsAuthExpired = false
            return
        }
        // 사용자가 갱신을 누른 경로(allowKeychainPrompt)는 간격을 무시한다 — 누른 즉시 답이 나와야 한다.
        // 그래도 시도 시각은 기록해, 직후의 자동 폴이 같은 endpoint 를 곧바로 다시 두드리지 않게 한다.
        if !allowKeychainPrompt,
           !LimitsPollCadence.shouldFetch(lastAttemptAt: lastRemoteLimitsAttempt["antigravity"],
                                          minimumInterval: remoteLimitsPollInterval) {
            return
        }
        lastRemoteLimitsAttempt["antigravity"] = Date()
        do {
            let status = try await antigravityLimitsProvider.fetch(allowKeychainPrompt: allowKeychainPrompt)
            antigravityLimits = status
            antigravityLimitsUpdatedAt = Date()
            antigravityLimitsAuthExpired = false
            antigravityLimitRefreshFailure = nil
            recordAntigravityLimitHistory()
            let groupsDesc = status.groups.map { group in
                "\(group.displayName): " + group.buckets.map { "\($0.bucketId)=\(String(format: "%.1f", $0.usedPercent))%" }.joined(separator: ", ")
            }.joined(separator: " | ")
            AppLog.write("antigravity limits refreshed [\(groupsDesc)]")
        } catch {
            // 401 만 세션 만료 — 근거는 updateAuthExpired 주석 참조.
            if case LimitsError.httpStatus(let code) = error, code == 401 {
                antigravityLimitsAuthExpired = true
            }
            // 사용자가 누른 경우에만 화면에 사유를 남긴다. 자동 폴 실패까지 띄우면 미설치·미구독
            // 사용자에게 지워지지 않는 오류 문구가 상주한다.
            if allowKeychainPrompt {
                antigravityLimitRefreshFailure = error
            }
            AppLog.writeIfChanged("antigravity-limits", "antigravity limits unavailable: \(error)")
        }
    }

    /// 401/403(세션 만료)면 auth-expired 플래그를 세운다. 다른 오류(네트워크·키체인 잠금 등)는
    /// 만료가 아니므로 건드리지 않는다 — 오탐으로 "세션 만료" 안내를 띄우지 않기 위함.
    private func updateAuthExpired(from error: any Error) {
            // 세션 키 만료를 먼저 본다. 둘 다 "다시 인증하라" 지만 **처방이 반대**다 — 세션 키는
            // 브라우저에서 쿠키를 다시 복사해 설정에 붙여넣어야 하고, OAuth 는 Keychain 재조회면 된다.
            // 하나로 합쳐 두면 세션 키 사용자에게 "Claude Code 를 실행하세요"라는 듣지 않는 안내가 뜨고,
            // 재시도 버튼이 Keychain 을 읽어 — 세션 키로 피하려던 그 팝업을 도로 띄운다.
            //
            // ChainedLimitsProvider 는 키를 넣어둔 사용자에게 fallback 오류가 아니라 **세션 키 오류를**
            // 다시 던지므로(그쪽 주석 참조) 여기까지 출처가 보존된 채 온다.
            if case LimitsError.sessionKeyInvalid = error { limitsAuthExpiry = .sessionKey; return }
            // **401 만** 세션 만료다(#32). 403 은 "인증은 됐고 이 메서드를 쓸 권한이 없다"는 뜻이라
            // 재로그인으로 풀리지 않는다 — 실측(2026-08-31): antigravity CLI 자격증명이
            // retrieveUserQuotaSummary 에서 403 을 받자 "세션 만료" 안내가 영구 표시됐고 재시도
            // 버튼까지 가렸다. 업스트림은 아직 401||403 을 묶어 두지만 여기서는 분리를 유지한다.
            if case LimitsError.httpStatus(let status) = error, status == 401 {
                limitsAuthExpiry = .oauth
        }
    }

    // MARK: 원격 한도 조회 간격

    /// 프로바이더별 마지막 **시도** 시각. 사용량 스캔 틱마다 외부 endpoint 를 두드리지 않기 위한
    /// 게이트의 상태다(`LimitsPollCadence`). 로컬 자식 프로세스로 답하는 Codex 는 대상이 아니다 —
    /// rate limit 이 걸릴 원격 endpoint 가 없다.
    private var lastRemoteLimitsAttempt: [String: Date] = [:]

    /// 주입 가능 — 0 을 넘기면 게이트가 사실상 꺼진다. 간격과 무관한 동작(401 해제 등)을 검증하는
    /// 테스트가 "두 번째 refresh 가 실제로 조회한다"를 전제할 수 있어야 한다.
    private let remoteLimitsPollInterval: TimeInterval

    // MARK: Claude 한도 429 백오프

    private var claudeLimitsBackoffUntil: Date?
    private var claudeLimitsBackoffInterval: TimeInterval = 0

    /// 429 시 지수 백오프: 5분 → 10분 → … → 최대 60분. Retry-After 가 오면 그 값 우선.
    private func applyLimitsBackoffIfRateLimited(_ error: any Error) {
        guard case LimitsError.rateLimited(let retryAfter) = error else { return }
        claudeLimitsBackoffInterval = Self.nextLimitsBackoff(after: claudeLimitsBackoffInterval)
        let delay = retryAfter ?? claudeLimitsBackoffInterval
        claudeLimitsBackoffUntil = Date().addingTimeInterval(delay)
        AppLog.write("claude limits rate-limited: backing off \(Int(delay))s")
    }

    private func resetLimitsBackoff() {
        claudeLimitsBackoffUntil = nil
        claudeLimitsBackoffInterval = 0
    }

    nonisolated static func nextLimitsBackoff(after current: TimeInterval) -> TimeInterval {
        current == 0 ? 300 : min(current * 2, 3600)
    }

    /// 한도 갱신 실패를 사용자 친화 메시지로 변환. Codex만 쓰는 사용자는 401 이 정상이라,
    /// raw "httpStatus(401)" 대신 "무시해도 된다"는 안내를 보여준다.
    static func friendlyLimitError(_ error: any Error, _ l: L) -> String {
        guard let limitsError = error as? LimitsError else { return l.limitRefreshGeneric }
        switch limitsError {
        case .rateLimited:
            return l.limitRefreshRateLimited
        case .httpStatus(403):
            // 재로그인 안내로 흘려보내지 않는다 — 403 은 권한 문제라 그 조치로 안 풀린다.
            return l.limitRefreshForbidden
        case .httpStatus(let status):
            return l.limitRefreshHTTPError(status)
        case .keychainUnavailable, .credentialFormat:
            return l.limitRefreshNoCredential
        case .credentialMissingAccountOAuth:
            return l.limitRefreshReauthNeeded
        // liveFetchNotPermitted never reaches the real app (the bundle opens the gate), so it gets the generic text.
        case .keychainInteractionNotAllowed, .keychainAccessDisabled, .liveFetchNotPermitted:
            return l.limitRefreshGeneric
        case .sessionKeyMissing:
            return l.limitRefreshNoCredential
        case .sessionKeyMalformed:
            return l.sessionKeyMalformedError
        case .sessionKeyInvalid:
            return l.sessionKeyExpiredError
        case .sessionKeyNoOrganization:
            return l.sessionKeyNoOrgError
        }
    }

    private func refreshCodexLimits() async {
        guard isProviderEnabled("codex") else {
            codexLimits = nil
            return
        }
        do {
            codexLimits = try await codexLimitsProvider.fetch()
            if let status = codexLimits {
                codexLimitsUpdatedAt = Date()
                let buckets = status.snapshots.map { bucket in
                    "\(bucket.limitId ?? "codex"): primary=\(bucket.primary?.usedPercent.description ?? "nil") secondary=\(bucket.secondary?.usedPercent.description ?? "nil")"
                }.joined(separator: " | ")
                AppLog.write("codex limits refreshed [\(buckets)] plan=\(status.rateLimits.planType ?? "nil")")
            } else {
                AppLog.writeIfChanged("codex-limits", "codex limits skipped: codex binary not found")
            }
        } catch {
            AppLog.write("codex limits unavailable: \(error)")
        }
    }

    /// Antigravity 한도 staleness — 15분 경과 시 stale
    var antigravityLimitsStale: Bool {
        guard antigravityLimits != nil, let antigravityLimitsUpdatedAt else { return false }
        return Date().timeIntervalSince(antigravityLimitsUpdatedAt) > 15 * 60
    }

    /// 프로바이더 상태 페이지(인시던트) 조회 — 표시 전용, 기존 refresh 루프에 편승(별도 타이머 없음).
    /// 조회 실패한 provider 는 결과에서 빠지므로 이전 값 유지(keep-previous — flaky 엔드포인트가 앱을
    /// 흔들지 않게). 껐으면 저장된 상태를 비워 UI 에서 사라지게 한다.
    /// 트레이드오프: keep-previous 는 상한이 없어, 엔드포인트가 영구 폐기되면 마지막 값이 세션 내내
    /// 남는다. statuses 키는 항상 endpoints(claude_code·codex) 뿐이고 배너는 라이브 스냅샷과 co-gate
    /// 되므로 실질 영향은 없다(2개 안정 엔드포인트). 엔드포인트가 늘면 fetchedAt+만료를 재검토.
    private func refreshProviderStatuses() async {
        guard statusChecksEnabled else {
            if !statuses.isEmpty { statuses = [:] }
            return
        }
        let fresh = await statusProvider.fetch()
        for (id, status) in fresh { statuses[id] = status }
        if !fresh.isEmpty {
            AppLog.writeIfChanged("provider-status", "provider status: "
                + fresh.map { "\($0.key)=\($0.value.indicator.rawValue)" }.sorted().joined(separator: " "))
        }
    }

    /// 표시용 프로바이더 상태 — 조회 꺼짐이면 nil. 인시던트 없음(operational)도 반환하므로 호출부가
    /// hasIssue 로 게이트. (꺼짐 가드는 refreshProviderStatuses 의 statuses 비움과 중복이지만, 다음
    /// refresh 전에도 토글이 즉시 반영되게 여기서도 막는다.)
    func providerStatus(for providerID: String) -> ProviderStatus? {
        guard statusChecksEnabled else { return nil }
        return statuses[providerID]
    }

    /// codex 한도 스냅샷 staleness — 갱신 실패가 이어지면 이전 값이 남는다는 사실을 UI에 노출.
    /// 임계 15분은 codex TUI `RATE_LIMIT_STALE_THRESHOLD_MINUTES` 와 동일.
    var codexLimitsStale: Bool {
        guard codexLimits != nil, let codexLimitsUpdatedAt else { return false }
        return Date().timeIntervalSince(codexLimitsUpdatedAt) > 15 * 60
    }

    /// Claude 한도 staleness — Codex 와 동일 임계(15분). 429 백오프(최대 60분)로 폴링이
    /// 쉬는 동안 이전 스냅샷이 남는다는 사실을 노출한다 (프로바이더 간 표시 대칭).
    var claudeLimitsStale: Bool {
        guard limits != nil, let limitsUpdatedAt else { return false }
        return Date().timeIntervalSince(limitsUpdatedAt) > 15 * 60
    }


    // MARK: 한도 알림 (ClaudeBar 임계값 패턴)

    private var notifAuthRequested = false
    /// 팝오버 첫 오픈 등 사용자 의도 시점에 1회만 알림 권한 요청(멱등).
    func requestNotificationAuthorizationIfNeeded() {
        guard !notifAuthRequested else { return }
        guard AppEnv.isBundledApp else { return }
        notifAuthRequested = true
        Task {
            try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    /// 한도 알림 1건의 발화 지시(순수 판정 결과). 부수효과와 분리해 테스트 가능하게.
    struct LimitAlert: Equatable {
        let key: String        // tier 추적·알림 identifier 용 유일 키(창마다 유일, 표시 안 함)
        let window: String     // 표시용 이름(알림 본문에 노출, 창끼리 중복 가능)
        let isCritical: Bool
        let utilization: Double
        /// Claude account title, next to other accounts.
        var account: String? = nil

        /// The account comes last: a bubble cut short loses it, not the percentage.
        func body(_ l: L, withAccount: Bool = true) -> String {
            let text = l.notifBody(window, TokenFormatter.percent(utilization))
            guard withAccount, let account else { return text }
            return "\(text) · \(account)"
        }
    }

    /// 알림 판정(순수·엣지 트리거) — 창별 utilization·임계값·직전 tier 상태로부터
    /// *임계값을 새로 넘어선 순간에만* 발화할 알림을 계산하고 tier 상태를 갱신한다.
    /// - 경고선 통과 1회 + 위험선 통과 1회만. 같은 tier 유지 중엔 재알림 없음(80·81·84… 억제).
    /// - utilization 이 경고선 아래로 내려가면(창 리셋 등) 재무장.
    /// - resets_at 등 매 fetch 변하는 휘발성 필드를 키에 쓰지 않는다(과거 반복-알림 회귀 원인).
    /// - 창 식별은 표시명(중복 가능)이 아니라 `key`(창마다 유일)로 한다 — 다른 두 창이 같은 표시명을
    ///   만들어도(예: Codex 다중 bucket 의 개인 한도, legacy opus 필드 vs weekly_scoped Opus 엔트리)
    ///   서로의 tier 를 덮어써 억제/중복 발화하던 회귀(#61 계열) 차단.
    static func evaluateLimitAlerts(
        windows: [(key: String, name: String, utilization: Double)],
        accounts: [String: String] = [:],
        warn: Double, crit: Double,
        tiers: inout [String: Int]
    ) -> [LimitAlert] {
        var alerts: [LimitAlert] = []
        for (key, name, utilization) in windows {
            let tier = utilization >= crit ? 2 : (utilization >= warn ? 1 : 0)
            // 경고선 아래 → 맵에서 제거해 재무장. 0 을 저장하지 않고 제거하므로 맵은 "현재 상승
            // 중(tier≥1)인 창"만 보유 → 자연히 유한. 상한(removeAll) 을 두지 않는다 — 그 정리가
            // 임계 초과 유지 중인 창의 tier 까지 지워 스스로 재알림을 유발하는 역회귀이기 때문.
            if tier == 0 { tiers[key] = nil; continue }
            let previous = tiers[key] ?? 0
            guard tier > previous else { continue }       // 같은/낮은 tier → 재알림 안 함
            tiers[key] = tier
            alerts.append(LimitAlert(key: key, window: name, isCritical: tier == 2, utilization: utilization,
                                     account: accounts[key]))
        }
        return alerts
    }

    /// Pick the single bubble to show for a refresh: critical > warn, then highest utilization.
    /// Pure — separate from AppKit presentation (issue #109 testing requirement).
    static func bubbleAlert(from alerts: [LimitAlert]) -> LimitAlert? {
        alerts.max { a, b in
            if a.isCritical != b.isCritical { return !a.isCritical && b.isCritical }
            return a.utilization < b.utilization
        }
    }

    /// Whether a bubble shown at `shownAt` should clear by `now` (default TTL 6s). Pure time check.
    static func shouldDismissBubble(shownAt: Date, now: Date, ttl: TimeInterval = 6) -> Bool {
        now.timeIntervalSince(shownAt) >= ttl
    }

    /// Shared limit-alert pipeline: evaluate once, advance tiers once, then fan out to
    /// Notification Center and/or the floating-pet bubble under independent gates.
    private func checkLimitAlerts() {
        let (windows, accounts) = buildLimitWindows()
        let alerts = Self.evaluateLimitAlerts(
            windows: windows, accounts: accounts, warn: warnThreshold, crit: critThreshold, tiers: &notifiedTier)
        guard !alerts.isEmpty else { return }

        if limitNotifications, AppEnv.isBundledApp {
            postLimitNotifications(alerts)
        }
        if floatingPetEnabled, floatingPetBubbleAlerts {
            showBubble(Self.bubbleAlert(from: alerts))
        }
    }

    /// (unique key, display name, utilization) for every window the popover shows as a limit row.
    /// Internal so tests can assert alert copy matches the popover language (#322).
    /// Every Claude account's windows are listed; the default account keeps its historical keys.
    /// `accounts`: next to other accounts, the title of the account behind each Claude window key.
    func buildLimitWindows() -> (windows: [(key: String, name: String, utilization: Double)], accounts: [String: String]) {
        let l = L(localizationLanguage)
        var windows: [(key: String, name: String, utilization: Double)] = []
        var titles: [String: String] = [:]
        let accounts = claudeAccounts
        for account in accounts {
            let limits = account.status
            let prefix = account.windowKeyPrefix
            let first = windows.count
            if let u = limits.fiveHour?.utilization {
                windows.append(("\(prefix).fiveHour", l.claudeFiveHour, u))
            }
            if let u = limits.sevenDay?.utilization {
                windows.append(("\(prefix).sevenDay", l.claudeWeekly, u))
            }
            if let u = limits.sevenDayOpus?.utilization {
                windows.append(("\(prefix).sevenDayOpus", "Claude \(l.weeklyOpus)", u))
            }
            if let u = limits.sevenDaySonnet?.utilization {
                windows.append(("\(prefix).sevenDaySonnet", "Claude \(l.weeklySonnet)", u))
            }
            // 모델별 주간(weekly_scoped) 등 — 팝오버는 표시하나 알림엔 빠져 있던 창(누락 수정).
            // key 에 인덱스를 붙여 동일 kind/model 이 중복돼도 서로 안 덮어쓰게 한다.
            for (i, entry) in limits.scopedLimitEntries.enumerated() {
                guard let u = entry.percent else { continue }
                let model = entry.scope?.model?.displayName
                windows.append(("\(prefix).scoped.\(entry.kind ?? "?").\(model ?? "?").\(i)",
                                "Claude \(l.claudeLimitEntry(kind: entry.kind, model: model))", u))
            }
            if accounts.count > 1 {
                for window in windows[first...] { titles[window.key] = account.title }
            }
        }
        for bucket in codexLimits?.visibleSnapshots ?? [] {
            let bucketKey = bucket.limitId ?? bucket.limitName ?? "codex"   // bucket 유일 식별
            let bucketName = bucket.bucketDisplayName                       // "Codex" / "Codex other" 등
            if let primary = bucket.primary {
                windows.append(("codex.\(bucketKey).primary",
                                "\(bucketName) \(l.codexWindow(primary.windowDurationMins))",
                                Double(primary.usedPercent)))
            }
            if let secondary = bucket.secondary {
                windows.append(("codex.\(bucketKey).secondary",
                                "\(bucketName) \(l.codexWindow(secondary.windowDurationMins))",
                                Double(secondary.usedPercent)))
            }
            if let individual = bucket.individualLimit {
                windows.append(("codex.\(bucketKey).individual",
                                l.codexPersonalLimit, Double(individual.usedPercent)))
            }
        }
        if let goLimits = openCodeGoLimits {
            if let u = goLimits.rolling?.utilization(now: Date()) {
                windows.append(("opencodeGo.rolling", l.opencodeGoFiveHour, u))
            }
            if let u = goLimits.weekly?.utilization(now: Date()) {
                windows.append(("opencodeGo.weekly", l.opencodeGoWeekly, u))
            }
            if let u = goLimits.monthly?.utilization(now: Date()) {
                windows.append(("opencodeGo.monthly", l.opencodeGoMonthly, u))
            }
        }
        for group in antigravityLimits?.groups ?? [] {
            let groupKey = group.displayName.localizedCaseInsensitiveContains("gemini") ? "gemini" : "3p"
            let groupTitle = l.antigravityGroupTitle(group.displayName)
            for bucket in group.buckets {
                let windowName = l.antigravityWindow(window: bucket.window, bucketId: bucket.bucketId)
                windows.append(("antigravity.\(groupKey).\(bucket.bucketId)",
                                "\(groupTitle) \(windowName)",
                                bucket.usedPercent))
            }
        }
        return (windows, titles)
    }

    private func postLimitNotifications(_ alerts: [LimitAlert]) {
        let l = L(localizationLanguage)
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.isCritical ? l.notifCritical : l.notifWarning
            content.body = alert.body(l)
            content.sound = alert.isCritical ? .default : nil
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(
                    identifier: "\(alert.key)-\(alert.isCritical ? "critical" : "warning")",
                    content: content, trigger: nil))
        }
    }

    private func showBubble(_ alert: LimitAlert?) {
        guard let alert else { return }
        let now = Date()
        currentBubbleAlert = alert
        currentBubbleDate = now
        Task {
            try? await Task.sleep(nanoseconds: UInt64(6 * 1_000_000_000))
            if Self.shouldDismissBubble(shownAt: now, now: Date()), self.currentBubbleDate == now {
                self.currentBubbleAlert = nil
            }
        }
    }

    // MARK: parity-check.sh 용 스냅샷 파일

    private func writeParitySnapshot() {
        // .app 번들에서만 기록 — 테스트가 실제 사용자 데이터 디렉토리의 스냅샷을 덮어쓰지 않도록.
        guard AppEnv.isBundledApp else { return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PokeTokenBar")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var providerEntries: [[String: Any]] = []
        for snapshot in snapshots {
            providerEntries.append([
                "id": snapshot.providerID,
                "date": snapshot.today?.date ?? "",
                "totalTokens": snapshot.todayTotalTokens,
            ])
        }
        let payload: [String: Any] = [
            "generatedAt": ISO8601DateFormatter().string(from: Date()),
            "todayTotalTokens": todayTotalTokens,
            "menuTitle": menuTitle,
            "providers": providerEntries,
            "lastError": lastErrorDescription ?? "",
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("last-snapshot.json"), options: .atomic)
        }
    }
}

private extension ProviderSnapshot {
    var hasDisplayableUsage: Bool {
        today != nil
            || (activeBlock?.totalTokens ?? 0) > 0
            || (weekTotal?.totalTokens ?? 0) > 0
            || (monthTotal?.totalTokens ?? 0) > 0
            || monthDaily?.contains(where: { $0.totalTokens > 0 }) == true
            || recentDaily?.contains(where: { $0.totalTokens > 0 }) == true
            || lastUsage.map { Date().timeIntervalSince($0) <= LocalUsageReader.recentUseWindow } == true
    }
}
