//
//  DiveDebugLogger.swift
//  DiveComputer
//
//  현장 디버깅용 CSV 로그 — 수심 파이프라인의 모든 단계를 1줄 CSV로 기록
//  실제 바다 테스트 후 CSV 파일을 뽑아서 문제 분석 가능
//
//  CSV 컬럼:
//    timestamp, cmDepth, hkDepth, rawDepth, effectiveRaw, kalmanOut,
//    displayDepth, internalDepth, isDiveActive, zeroCounter, lastValidDepth,
//    sensorFreshness, depthRate, phase, safetyStopPhase, depthSource,
//    sessionState, emaSmoothed, emaAlpha, spikeRejected, stddev3s, reason
//
//  이벤트 행 (v2.0.1, 출시 게이트 진단):
//    수심 행과 **같은 22칸**을 쓴다. 수치 칸은 전부 비우고, 값은 마지막 reason 칸에
//    `evt=<코드>|키=값|키=값`으로 넣는다. 칸 수가 바뀌지 않으므로 기존 파서가 그대로 읽고,
//    구분자가 `|`라 따옴표가 필요 없다(값에서 , | 개행 " 는 치환한다).
//    코드: cm_meas · cm_begin · cm_end · hk_sample · waterlock · surface_end ·
//          depth_unavail · depth_avail · dive_start · dive_resume
//
//    phase/safetyStopPhase/sessionState 칸은 1 Hz 틱이 setContext로 넣어 둔 문맥으로 채운다.
//    10 Hz 라이터(DiveSensorManager)는 FSM을 모르므로 **두 라이터 모두 그 인자를 준 적이 없고,
//    이 세 칸은 지금까지 모든 다이브의 모든 행에서 비어 있었다** — 헤더는 기록한다고 적어 두고서.
//
//    CSV를 읽을 때의 한계 셋:
//     · tick1s가 presentation.update 앞에서 조기 반환하는 틱(Ready 취소·FSM 종료·수면 자동 종료)에는
//       setContext가 돌지 않아, 그 1초의 10 Hz 행은 직전 초의 문맥을 단다(프리다이브는 tickFreedive가 넣는다). 이벤트 행은
//       각자 자기 시각을 싣고 sessionState가 FSM 페이즈이므로, 판정은 이벤트 행을 기준으로 읽어라.
//     · depth_avail/depth_unavail 전이는 isDiving(또는 프리다이브 세션) 게이트 뒤에 있다. 센서 상실
//       hold와 수중 재부팅 복구 대기는 isDiving == false라 전이 행이 없다 — 그 구간은 문맥 칸의
//       phase=hold / phase=recovery로만 보인다(게이트 8을 읽을 때 유의).
//     · 프리다이브 세션은 세션 시작(beginFreediveSession)에서 열고 세션 끝(finishDiagnosticCapture)에서 닫는다.
//       잠수 사이의 수면 휴식도 한 파일에 쌓이므로, 잠수 경계는 이벤트 행(fd_dip_start / fd_dip_end, 늦은 최대는 fd_late_max)으로
//       가른다. 문맥 칸은 tickFreedive가 넣는다(phase=freedive, sessionState=surface|diving).
//

import Foundation

#if os(watchOS)

/// 다이빙 디버그 CSV 로거 — 10Hz 틱마다 1줄 기록
/// 파일 위치: Documents/dive_debug_YYYYMMDD_HHmmss.csv
/// 메모리 효율: 매 100줄마다 flush
final class DiveDebugLogger {
    static let shared = DiveDebugLogger()

    private var fileHandle: FileHandle?
    private var lineCount: Int = 0
    private var isActive: Bool = false
    private let flushInterval: Int = 100  // 100줄마다 디스크에 flush
    private var currentFilePath: String?

    // MARK: - v2.0.1 (출시 게이트 진단): 문맥 · 이벤트 행 · 고아 파일 회수

    /// 1 Hz 틱이 밀어 넣는 FSM 문맥. 10 Hz 라이터(DiveSensorManager)는 FSM을 모르기 때문에,
    ///   헤더가 '기록한다'고 적어 둔 phase/safetyStopPhase/sessionState 세 칸이 모든 다이브에서
    ///   비어 있었다 — 두 라이터 모두 그 인자를 주지 않아 기본값 ""가 그대로 찍혔다.
    struct Context: Equatable {
        var phase: String = ""
        var safetyStopPhase: String = ""
        var sessionState: String = ""
    }

    private var context = Context()
    /// 이벤트 코드별 마지막 기록 시각 — 하트비트 스로틀. 호출부(뷰·뷰모델)에 저장 프로퍼티를
    ///   만들지 않으려고 여기 둔다. 수집이 꺼져 있으면 이 사전은 손대지도 않는다.
    private var lastEventAt: [String: Date] = [:]

    /// 센서 스트림 행 — 줄마다 fsync하지 않는다.
    private static let sensorStreamCodes: Set<String> = ["cm_meas", "hk_sample", "hk_pump", "cm_begin", "cm_end"]

    /// 이 코드의 행을 줄마다 fsync할 것인가.
    ///   센서 스트림 행(수중 1 Hz의 cm_meas·hk_sample, 물 튐마다 오는 cm_begin/cm_end)은 CM 옵저버와
    ///   tick1s가 모두 @MainActor라, 줄마다 메인스레드 플래시 동기화를 걸면 **바로 이 진단이 재려는
    ///   지연**(게이트 2 DidEnd 지연, 게이트 4 워터락 플립 반응, 게이트 6 적립 곡선)에 지터를 더한다.
    ///   그 넷은 10 Hz 수심 행과 같은 100줄 주기 flush를 탄다. 판정 행은 수중 재부팅에도 직전 결정이
    ///   남아야 하므로 즉시 flush하고, 그 fsync가 앞서 버퍼에 쌓인 스트림 행까지 함께 디스크로 내린다.
    static func flushesImmediately(_ code: String) -> Bool {
        !sensorStreamCodes.contains(code)
    }

    /// 수면 자동 종료 판정 행의 최소 간격(nil이면 기록하지 않는다). 순수 함수 — 표로 고정한다.
    ///   · 판정이 움직인 틱(해제 무장·거부·종료, 물 밖 종료)은 0 s. **절대 버리지 않는다** —
    ///     이 행들이 곧 그 다이브의 자동 종료 판정 기록이다.
    ///   · 상태만 유지되는 틱은 10 s 하트비트. `.deferredForDeco`는 감압 의무가 남은 동안
    ///     수면 간격 내내 매 틱 참이라, 스로틀이 없으면 1 Hz로 행 + fsync가 무한히 쌓인다
    ///     (같은 상태의 기존 addLog도 그래서 30 s 스로틀이다 — DiveMainView의 lastScubaSurfaceEndLogAt).
    ///   · 판정도 물 밖 증거도 없는 평상시 틱은 기록하지 않는다(60분 다이브에 3,600행이 그냥 는다).
    static func surfaceEndInterval(unlock: ScubaSurfaceEndPolicy.UnlockDecision,
                                   outOfWater: ScubaSurfaceEndPolicy.OutOfWaterDecision,
                                   exitEvidence: Bool) -> TimeInterval? {
        if unlock != .none || outOfWater == .end { return 0 }
        if outOfWater != .none || exitEvidence { return 10 }
        return nil
    }

    /// 1 Hz 틱이 호출 — 이후 모든 행(10 Hz 수심 행 포함)의 문맥 세 칸을 채운다.
    func setContext(_ ctx: Context) {
        guard isActive else { return }
        context = ctx
    }

    /// 이벤트 행 한 줄. minInterval > 0이면 같은 코드는 그 간격 안에서 한 번만 쓴다(하트비트).
    func event(_ code: String, minInterval: TimeInterval = 0, _ fields: [(String, String)] = []) {
        guard isActive, let fh = fileHandle else { return }
        let now = Date()
        if minInterval > 0, let last = lastEventAt[code], now.timeIntervalSince(last) < minInterval { return }
        guard let data = Self.eventRow(at: now, code: code, fields: fields, context: context).data(using: .utf8) else { return }
        fh.write(data)
        lineCount += 1
        // 스로틀 시계는 **실제로 쓴 행**에만 찍는다 — minInterval 0인 판정 행도 하트비트를 리셋해,
        //   판정 직후 다음 틱에 같은 코드의 하트비트가 덤으로 한 줄 더 나오지 않게 한다.
        lastEventAt[code] = now
        if Self.flushesImmediately(code) {
            fh.synchronizeFile()
        } else if lineCount % flushInterval == 0 {
            fh.synchronizeFile()
        }
    }

    /// 이벤트 행 렌더링 — 파일 I/O 없는 순수 함수(형식은 DiagnosticEventLogTests가 고정한다).
    ///   수심 행과 **같은 칸 수**여야 한다. csvHeader와 칸 수가 어긋나면 기존 파서가 통째로 깨진다.
    static func eventRow(at now: Date, code: String, fields: [(String, String)], context: Context) -> String {
        let ts = String(format: "%.3f", now.timeIntervalSince1970)
        let body = ([("evt", code)] + fields)
            .map { "\(csvSafe($0.0))=\(csvSafe($0.1))" }
            .joined(separator: "|")
        return "\(ts),,,,,,,,,,,,,\(csvSafe(context.phase)),\(csvSafe(context.safetyStopPhase)),,\(csvSafe(context.sessionState)),,,,,\(body)\n"
    }

    /// 칸·행·값 구분자를 값에서 없앤다 — 따옴표 없이도 칸 수가 유지된다.
    private static func csvSafe(_ s: String) -> String {
        s.replacingOccurrences(of: ",", with: ";")
            .replacingOccurrences(of: "|", with: "/")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\"", with: "'")
    }

    /// 이전 실행이 마감하지 못한 진단 CSV 경로 — 수중 재부팅으로 stop()이 불리지 못한 파일을 되찾는다.
    ///   전송에 성공한 파일은 didFinish가 지우므로 Documents에 남은 것은 미전송분뿐이고,
    ///   아직 WCSession 큐에 떠 있는 파일은 transferDebugCSVFile의 중복 가드가 거른다.
    ///   진행 중인 파일은 제외한다(쓰는 도중에 전송하지 않는다).
    func orphanedLogPaths() -> [String] {
        guard let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let contents = try? FileManager.default.contentsOfDirectory(
                  at: docsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        return contents
            .filter { $0.lastPathComponent.hasPrefix("dive_debug_") && $0.pathExtension == "csv" }
            .map(\.path)
            .filter { $0 != currentFilePath }
            .sorted()
    }

    // 회전 캡 — Watch 디스크가 작아 무한 누적 방지 필수
    private let retentionDays: Int = 30
    private let maxFileCount: Int = 15

    private init() {}

    // MARK: - CSV Header

    /// v2.0.1 (출시 게이트 진단): 테스트가 이벤트 행의 칸 수를 이 헤더와 직접 비교한다 — 둘이 어긋나면
    ///   이벤트 행이 수심 칸을 밀어 넣어 기존 파서가 조용히 잘못된 열을 읽는다.
    static let csvHeader = "timestamp,cmDepth,hkDepth,rawDepth,effectiveRaw,kalmanOut,displayDepth,internalDepth,isDiveActive,zeroCounter,lastValidDepth,sensorFreshness,depthRate,phase,safetyStopPhase,depthSource,sessionState,emaSmoothed,emaAlpha,spikeRejected,stddev3s,reason\n"

    // MARK: - Start / Stop

    /// CSV 로그 시작 — 새 파일 생성
    func start() {
        guard !isActive else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let dateStr = formatter.string(from: Date())
        let filename = "dive_debug_\(dateStr).csv"

        guard let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            diveLog("❌ DiveDebugLogger: Cannot find documents directory")
            return
        }

        pruneOldLogs(in: docsDir)

        let filePath = docsDir.appendingPathComponent(filename)
        currentFilePath = filePath.path

        FileManager.default.createFile(atPath: filePath.path, contents: nil)
        // v1.1.4 (2026-06): FileHandle 열기 실패 시 isActive를 세우지 않는다 — 예전엔 실패해도 isActive=true라
        //   log()가 매 틱 no-op되고 종료 시 0바이트 CSV가 전송됐다. 실패하면 수집 자체를 포기(currentFilePath도 비움).
        guard let fh = FileHandle(forWritingAtPath: filePath.path) else {
            diveError("DiveDebugLogger: FileHandle open failed — logging disabled for this dive")
            currentFilePath = nil
            return
        }
        fileHandle = fh
        fh.seekToEndOfFile()

        // CSV 헤더 쓰기
        if let headerData = Self.csvHeader.data(using: .utf8) {
            fh.write(headerData)
        }

        lineCount = 0
        // v2.0.1 (출시 게이트 진단): 이전 다이브의 문맥과 하트비트 시계가 새 파일 첫 줄에 새지 않게 비운다.
        context = Context()
        lastEventAt.removeAll()
        isActive = true
        diveLog("📝 DiveDebugLogger started: \(filename)")
    }

    /// CSV 로그 중지 — 파일을 닫고, **방금 마감한 파일 경로를 돌려준 뒤 내부 상태를 비운다.**
    ///
    /// v1.1.7 (2026-09, 출시 감사): 종전에는 currentFilePath를 지우지 않아, 개발자 모드를 끈
    ///   다음 다이브의 종료 시점에도 `logFilePath`가 **직전 다이브의 CSV 경로**를 그대로 돌려줬다.
    ///   호출부(DiveMainView)는 그 경로를 그대로 sendDebugCSV에 넘겨, 이전 다이브의 10 Hz
    ///   프로파일이 이번 다이브의 것으로 전송됐다 — 호출부 주석이 "수집이 비활성이었으면
    ///   logFilePath는 nil이라 전송도 안 된다"고 단언하던 바로 그 조건이 첫 다이브 이후 거짓이었다.
    ///   경로를 반환값으로 넘겨 '마감한 파일'과 '남아 있는 상태'를 구조적으로 분리한다.
    @discardableResult
    func stop() -> String? {
        guard isActive else {
            currentFilePath = nil   // 마감할 파일이 없다 — 이전 다이브의 경로가 남아 있으면 안 된다
            return nil
        }
        isActive = false

        fileHandle?.synchronizeFile()
        fileHandle?.closeFile()
        fileHandle = nil

        let finishedPath = currentFilePath
        currentFilePath = nil
        diveLog("📝 DiveDebugLogger stopped (\(lineCount) lines)")
        return finishedPath
    }

    /// 현재 로그 파일 경로 (없으면 nil)
    var logFilePath: String? { currentFilePath }

    /// 로깅 활성 여부
    var isLogging: Bool { isActive }

    // MARK: - Log Entry

    /// 10Hz 틱에서 호출 — CSV 한 줄 기록
    ///
    /// - Parameters:
    ///   - cmDepth: CMWaterSubmersion에서 받은 수심 (없으면 nil)
    ///   - hkDepth: HealthKit에서 받은 수심 (없으면 nil)
    ///   - rawDepth: DiveSensorManager.rawDepth
    ///   - effectiveRaw: stale decay + 0m 보호 적용 후 수심
    ///   - kalmanOut: DepthFilter Kalman 출력
    ///   - displayDepth: 최종 표시 수심
    ///   - internalDepth: 내부 계산용 수심
    ///   - isDiveActive: 다이빙 활성 플래그
    ///   - zeroCounter: 0m 연속 카운터
    ///   - lastValidDepth: 마지막 유효 수심
    ///   - sensorFreshness: 센서 상태 문자열
    ///   - depthRate: 수심 변화율 (m/s)
    ///   - phase: DiveSessionController 상태 (idle/armed/diving/surfacing/ended)
    ///   - safetyStopPhase: 안전정지 상태 (inactive/pending/counting/paused/completed)
    ///   - depthSource: 수심 데이터 소스 (CM/HK/BLEND/DEBUG/NONE)
    ///   - sessionState: DiveStateMachine 현재 페이즈 (surface/dive/ascend/safetyStop/deco/postDive)
    ///   - emaSmoothed: EMA 스무딩된 수심 (Kalman 입력)
    ///   - emaAlpha: 현재 EMA alpha 값
    ///   - spikeRejected: 스파이크 거부 여부
    ///   - stddev3s: 최근 3초 표준편차
    ///   - reason: 이벤트 사유 (상태 변경, 센서 전환 등)
    func log(
        cmDepth: Double?,
        hkDepth: Double?,
        rawDepth: Double,
        effectiveRaw: Double,
        kalmanOut: Double,
        displayDepth: Double,
        internalDepth: Double,
        isDiveActive: Bool,
        zeroCounter: Int,
        lastValidDepth: Double,
        sensorFreshness: String,
        depthRate: Double,
        phase: String = "",
        safetyStopPhase: String = "",
        depthSource: String = "",
        sessionState: String = "",
        emaSmoothed: Double = 0.0,
        emaAlpha: Double = 0.0,
        spikeRejected: Bool = false,
        stddev3s: Double = 0.0,
        reason: String = ""
    ) {
        guard isActive, let fh = fileHandle else { return }

        // ISO 8601 밀리초 정밀도 타임스탬프
        let ts = String(format: "%.3f", Date().timeIntervalSince1970)
        let cm = cmDepth.map { String(format: "%.3f", $0) } ?? ""
        let hk = hkDepth.map { String(format: "%.3f", $0) } ?? ""
        let raw = String(format: "%.3f", rawDepth)
        let eff = String(format: "%.3f", effectiveRaw)
        let kal = String(format: "%.3f", kalmanOut)
        let disp = String(format: "%.1f", displayDepth)
        let intern = String(format: "%.3f", internalDepth)
        let dive = isDiveActive ? "1" : "0"
        let zero = "\(zeroCounter)"
        let last = String(format: "%.3f", lastValidDepth)
        let fresh = sensorFreshness
        let rate = String(format: "%.3f", depthRate)
        let ema = String(format: "%.3f", emaSmoothed)
        let alpha = String(format: "%.2f", emaAlpha)
        let spike = spikeRejected ? "1" : "0"
        let std = String(format: "%.3f", stddev3s)
        // CSV-safe: reason에 쉼표가 있으면 따옴표로 감싸기
        let safeReason = reason.contains(",") ? "\"\(reason)\"" : reason
        // v2.0.1 (출시 게이트 진단, 핵심 결함 수정): 호출부가 이 세 인자를 주지 않으면 1 Hz 틱이
        //   setContext로 넣어 둔 문맥으로 채운다. 10 Hz 라이터 두 곳 모두 준 적이 없어서
        //   헤더가 기록한다고 적어 둔 세 칸이 모든 다이브에서 비어 있었다.
        //   **명시 인자는 그대로 우선한다** — 기존 호출 규약은 한 글자도 바뀌지 않는다.
        let phaseOut = phase.isEmpty ? context.phase : phase
        let stopPhaseOut = safetyStopPhase.isEmpty ? context.safetyStopPhase : safetyStopPhase
        let sessionStateOut = sessionState.isEmpty ? context.sessionState : sessionState

        let line = "\(ts),\(cm),\(hk),\(raw),\(eff),\(kal),\(disp),\(intern),\(dive),\(zero),\(last),\(fresh),\(rate),\(phaseOut),\(stopPhaseOut),\(depthSource),\(sessionStateOut),\(ema),\(alpha),\(spike),\(std),\(safeReason)\n"

        if let data = line.data(using: .utf8) {
            fh.write(data)
        }

        lineCount += 1

        // 주기적 flush (메모리→디스크)
        if lineCount % flushInterval == 0 {
            fh.synchronizeFile()
        }
    }

    // MARK: - Rotation

    /// 30일 이상 된 dive_debug_*.csv 삭제 + 15개 초과면 오래된 것부터 삭제
    private func pruneOldLogs(in docsDir: URL) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: docsDir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let csvFiles = contents.filter {
            $0.lastPathComponent.hasPrefix("dive_debug_") &&
            $0.pathExtension == "csv"
        }

        let cutoff = Date().addingTimeInterval(-Double(retentionDays * 86_400))
        var survivors: [(url: URL, created: Date)] = []

        for url in csvFiles {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
            if created < cutoff {
                try? fm.removeItem(at: url)
            } else {
                survivors.append((url, created))
            }
        }

        if survivors.count > maxFileCount {
            let sorted = survivors.sorted { $0.created < $1.created }
            for entry in sorted.prefix(survivors.count - maxFileCount) {
                try? fm.removeItem(at: entry.url)
            }
        }
    }
}

#endif
