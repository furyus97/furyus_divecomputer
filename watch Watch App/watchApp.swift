//
//  watchApp.swift
//  watch Watch App
//
//  Created by 김주성 on 2/6/26.
//

import SwiftUI
import SwiftData
import HealthKit
import WatchKit

@main
struct watch_Watch_AppApp: App {
    private let modelContainer: ModelContainer
    /// v2.1.2: 시스템이 남은 워크아웃과 함께 앱을 다시 실행할 때(`handleActiveWorkoutRecovery`) 정리한다.
    @WKApplicationDelegateAdaptor(DiveCoreAppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
        // 진단(2026-07): 미처리 ObjC 예외(예: -[__NSArrayM insertObject:atIndex:]: object cannot be nil)의
        //   전체 콜스택을 콘솔에 남긴다. Xcode 백트레이스가 시스템 프레임(__pthread_kill/__exceptionPreprocess)만
        //   보일 때, 이 로그의 '첫 앱(watch_Watch_App) 프레임'이 nil을 프레임워크 배열에 넘긴 범인 줄이다.
        //   (디버거가 예외에서 먼저 멈추면 lldb 콘솔에 'bt' 입력으로도 동일 스택 확인 가능.) Release 제외.
        //   핸들러 클로저는 외부 컨텍스트를 캡처하지 않으므로 C 함수 포인터로 변환 가능.
        NSSetUncaughtExceptionHandler { exception in
            NSLog("🛑 UNCAUGHT EXCEPTION: %@ — %@", exception.name.rawValue, exception.reason ?? "(no reason)")
            NSLog("🛑 CALL STACK:\n%@", exception.callStackSymbols.joined(separator: "\n"))
        }

        // V5DevPreview flag는 sign-in 우회용 휘발 도구 — 매 launch마다 reset해서
        // 다음 세션에 우연히 leak되지 않도록.
        UserDefaults.standard.removeObject(forKey: "V5DevPreview")
        #endif

        // H9: SwiftData 컨테이너를 명시적으로 try/catch로 연다. 무가드 .modelContainer(for:)는
        //   스토어 손상/마이그레이션 실패 시 Scene을 trap → 실행 즉시 크래시(과거 로그 접근 불가).
        //   1) 정상 오픈 → 실패 시 2) 손상 스토어를 default.corrupt.store로 격리(보존) 후 빈 스토어 재생성
        //   → 3) 그래도 실패면 인메모리 폴백으로 앱은 최소한 실행(다이브 기능 가용).
        // v1.2 (2026-06 실사용 잔여): 격리는 '일시 미표시'가 아니다 — 재생성된 스토어는 비어 있고 과거 로그는
        //   corrupt.store 백업에만 남는다. 격리 시 UserDefaults 플래그를 남겨 워치 로그북에서 1회 고지한다
        //   (quarantineCorruptStore / WatchLogbookView 참조).
        // v2.2 lane E (2026-09) ⚠️ 스토어 위치를 앱 전용 컨테이너로 **고정**한다(groupContainer: .none).
        //   SwiftData의 기본 구성은 groupContainer: .automatic — entitlements에 App Group이 하나라도 있으면 그 그룹
        //   컨테이너에 스토어를 연다. 컴플리케이션용 App Group을 추가하는 순간 기본 구성은 기존 로그가 있는
        //   Application Support/default.store 대신 빈 그룹 스토어를 열고(업데이트 직후 로그북이 비어 보임),
        //   그룹 경로가 열리지 않으면 아래 catch가 **진짜 스토어를 corrupt로 격리**한다 — 시뮬레이터에서 실제로
        //   'Sandbox access to file-write-create denied' → 격리 경로를 탔다. 로그는 그룹에 둘 이유가 없다
        //   (컴플리케이션은 SurfaceWidgetStore의 작은 스냅샷만 읽는다). SwiftDataStoreLocationTests가 고정.
        let onDisk = ModelConfiguration(groupContainer: .none)
        do {
            modelContainer = try ModelContainer(for: DiveLogRecord.self, configurations: onDisk)
        } catch {
            Self.quarantineCorruptStore()
            if let recovered = try? ModelContainer(for: DiveLogRecord.self, configurations: onDisk) {
                modelContainer = recovered
            } else {
                // 최후 폴백 — 인메모리(크래시보다 낫다). 신규 로그는 UserDefaults 백업이 보완.
                // v1.1.4 (2026-07, 실사용 감사 MED): 인메모리 여부를 전역 플래그로 알린다 — DiveLogStore가
                //   이를 모르면 RAM 저장 '성공' 후 UserDefaults 백업(pending)을 지워, 재실행 시 로그가
                //   영구 유실된다(주석의 '백업이 보완'이 실제로는 깨져 있었음). 플래그가 서면 백업을 보존해
                //   이후 정상 스토어로 열린 실행에서 재플러시된다.
                SwiftDataStoreHealth.isEphemeral = true
                modelContainer = try! ModelContainer(
                    for: DiveLogRecord.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                // v2.2 lane E: 비행금지 최소 대기·수면 휴식 컴플리케이션 스냅샷(App Group) 유지.
                .modifier(WatchSurfaceWidgetSyncModifier())
                // v2.2 (2026-09-27, §14): 워치가 스스로 권한을 확인한다(StoreKit 2 + 필요 시 폰 재확인 요청).
                .modifier(WatchEntitlementRefreshModifier())
        }
        .modelContainer(modelContainer)
    }

    /// 손상된 SwiftData 스토어 파일(default.store [+ -wal/-shm])을 백업 경로로 격리 → 다음 오픈에서 새 스토어 생성.
    /// v1.2 (2026-06 실사용 잔여): 실제로 파일을 격리했을 때만 UserDefaults에 고지 플래그+시각을 기록 —
    ///   WatchLogbookView가 감지해 1회 안내 후 플래그 해제. default.corrupt.store 백업은 삭제하지 않고 보존.
    ///   [복구 자동화 설계 노트 — 이번 릴리스 범위 외] 별도 ModelConfiguration(url: corrupt.store)으로 읽기 전용
    ///   오픈 시도 → fetch 성공 레코드를 활성 스토어에 insert → 전건 대조 검증(verify-before-delete) 후에만 백업 제거.
    private static func quarantineCorruptStore() {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        var quarantinedAny = false
        for suffix in ["", "-wal", "-shm"] {
            let url = appSupport.appendingPathComponent("default.store\(suffix)")
            guard fm.fileExists(atPath: url.path) else { continue }
            let backup = appSupport.appendingPathComponent("default.corrupt.store\(suffix)")
            try? fm.removeItem(at: backup)
            do {
                try fm.moveItem(at: url, to: backup)
                quarantinedAny = true
            } catch {
                // 이동 실패 시 원본이 남아 재생성 오픈도 실패할 수 있으나 인메모리 폴백이 받아준다(기존 동작 동일).
            }
        }
        // v1.2: 파일을 실제로 옮겼을 때만 플래그 기록 — 스토어 파일이 없던 실패에 거짓 고지 방지.
        if quarantinedAny {
            let defaults = UserDefaults.standard
            defaults.set(true, forKey: SwiftDataQuarantineNotice.flagKey)
            defaults.set(Date().timeIntervalSince1970, forKey: SwiftDataQuarantineNotice.dateKey)
        }
    }
}

// v1.2 (2026-06 실사용 잔여): SwiftData 스토어 격리 사실을 로그북에서 1회 고지하기 위한 UserDefaults 키.
//   라이프사이클: 격리 시 flagKey set → WatchLogbookView 첫 표시(onAppear)에서 remove(1회 고지).
//   dateKey는 격리 시각 — 표시 후에도 보존(진단/향후 복구 도구가 corrupt.store 백업과 대조용).
enum SwiftDataQuarantineNotice {
    nonisolated static let flagKey = "SwiftDataQuarantine.pendingNotice"
    nonisolated static let dateKey = "SwiftDataQuarantine.quarantinedAt"
}

// v1.1.4 (2026-07, 실사용 감사 MED): SwiftData 스토어가 인메모리 폴백으로 열렸는지 여부.
//   watchApp.init(앱 시작, 단일 스레드)에서 1회 기록 → DiveLogStore가 저장 '성공' 시 UserDefaults
//   백업(pending) 삭제를 건너뛰는 데 사용(RAM 스토어 성공은 영속이 아님 — 백업이 유일한 내구 사본).
enum SwiftDataStoreHealth {
    nonisolated(unsafe) static var isEphemeral = false
}

// 📸 프로모 스크린샷/영상 캡처 모드 — DEBUG 빌드 + `-promoDepth`/`-promoFreedive` 런치 인자일 때만 true.
//   시뮬레이터 위치/HK 권한 시트가 다이브 화면을 가리지 않도록, 캡처 시 위치 요청 등을 건너뛰는 데 쓴다.
//   Release 빌드에서는 항상 false(#if DEBUG로 인자 검사 자체가 컴파일 제외) → 실사용 흐름 무영향.
enum PromoCapture {
    static var isActive: Bool {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        return a.contains("-promoDepth") || a.contains("-promoFreedive")
        #else
        return false
        #endif
    }

    /// v2.2 (2026-09-28): `-promoProductionChrome` — 캡처가 켠 디버그 모드의 **화면 표시만** 끈다.
    ///   `-promoDepth`는 수심 주입을 위해 디버그 모드를 켜고, 클래식(Datum) 머리줄은 그 상태를 주황 제목으로 표시한다
    ///   (출시 화면은 Datum 파랑). 스토어·웹사이트 캡처가 출시 화면과 같게 찍히도록 그 표시만 끈다 —
    ///   엔진 입력(StateEngineInput.isDebugMode)과 수심 주입은 그대로이고, 인자가 없으면 종전과 같다(헤더 탭 디버그 패널 포함).
    static var hidesDebugChrome: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-promoProductionChrome")
        #else
        return false
        #endif
    }
}

/// v2.1.2 (2026-09-26, 오너 실기기 보고 '화면 진입 때 워크아웃 시작 실패 알림'): 워크아웃이 살아 있는 채 앱이 끝나면
///   시스템은 앱을 다시 실행하며 이 메서드를 부른다. 이 앱은 그동안 구현하지 않아, 남은 세션이 다음 다이브의 워크아웃 시작을
///   막을 수 있었다. 진행 중인 다이브(diving/surfacing)나 프리다이브 세션이 영속돼 있으면 DiveMainView의 복구·재개 경로가
///   startDiveWorkout에서 회수·채택하므로 여기서는 건드리지 않는다(LingeringWorkoutPolicy.appDelegateShouldEnd).
///   그 밖에는 저장하고 끝낸다 — 끝난 다이브의 워크아웃만 남은 경우다.
final class DiveCoreAppDelegate: NSObject, WKApplicationDelegate {
    private let healthStore = HKHealthStore()

    func handleActiveWorkoutRecovery() {
        let defaults = UserDefaults.standard
        guard LingeringWorkoutPolicy.appDelegateShouldEnd(
            persistedDiveState: defaults.string(forKey: "diveSession.state"),
            freediveSessionActive: defaults.bool(forKey: "freediveSessionActive_v1")) else {
            // 남은 워크아웃이 있다 — 다이브 화면의 회수가 그것을 이어 쓸 때까지 길게 기다리게 한다.
            DiveSensorManager.noteSystemReportedLingeringWorkout()
            diveLog("♻️ Active workout recovery — a dive/freedive session is persisted; the dive view will adopt it")
            return
        }
        healthStore.recoverActiveWorkoutSession { session, _ in
            Task { @MainActor in
                guard let session else { return }
                let builder = session.associatedWorkoutBuilder()
                session.end()
                builder.endCollection(withEnd: Date()) { _, _ in
                    builder.finishWorkout { _, _ in }
                }
                diveLog("🧹 Active workout recovery — no dive in progress; ended and saved the lingering workout")
            }
        }
    }
}
