//
//  VideoExportKeepAlive.swift
//  DiveComputer
//
//  DiveCore Studio — 긴 영상 내보내기를 화면 자동 잠금·앱 전환으로부터 지킨다.
//
//  v2.1 (2026-09-22, 전체 점검): 앱 전체에 isIdleTimerDisabled도 beginBackgroundTask도 없었다
//  (iPhoneDiveViewModel sanitize 주석이 이미 인정). 1–3분 4K 클립은 CIContext 렌더 + H.264 인코딩으로 몇 분이
//  걸리는데, 진행 막대를 보며 손대지 않으면 기본 30초 자동 잠금이 먼저 온다. 잠기면 iOS가 앱을 멈추고,
//  GPU(Metal) 명령과 하드웨어 인코더는 백그라운드에서 이어지지 않는다 — 돌아오면 원시 영어 오류 카드나 멈춘
//  진행 막대만 남고 몇 분의 처리가 사라졌다.
//
//  · 내보내는 동안 화면 자동 잠금을 끈다(끝나면 이전 값으로 되돌린다) — 가장 흔한 경우(지켜보다 잠김)를 없앤다.
//  · 그래도 앱이 백그라운드로 가면(측면 버튼·앱 전환) **정직하게 멈춘다.** 백그라운드에서는 GPU 작업이
//    허용되지 않아 계속 돌리면 손상된 프레임을 쓰거나 실패한다. 짧은 백그라운드 작업 시간을 받아 두어,
//    그 사이 취소가 프레임 루프에 닿아 AVAssetWriter를 정리하고 프로젝트 상태를 저장한 뒤 끝낸다.
//    사용자는 원시 오류 대신 'DiveCore가 화면을 벗어나 중단됐다'는 번역 문장을 본다.
//

#if os(iOS)

import UIKit

@MainActor
final class VideoExportKeepAlive {
    private let readIdleTimerDisabled: @MainActor () -> Bool
    private let setIdleTimerDisabled: @MainActor (Bool) -> Void
    private let beginBackgroundTask: @MainActor (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    private let endBackgroundTask: @MainActor (UIBackgroundTaskIdentifier) -> Void
    private let notificationCenter: NotificationCenter

    private var previousIdleTimerDisabled: Bool?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundObserver: NSObjectProtocol?
    private var onBackground: (() -> Void)?

    /// begin() 이후 end() 전까지 true.
    private(set) var isActive = false

    init(
        readIdleTimerDisabled: @escaping @MainActor () -> Bool = { UIApplication.shared.isIdleTimerDisabled },
        setIdleTimerDisabled: @escaping @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 },
        beginBackgroundTask: @escaping @MainActor (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier = { expiration in
            UIApplication.shared.beginBackgroundTask(withName: "DiveCore.VideoExport", expirationHandler: expiration)
        },
        endBackgroundTask: @escaping @MainActor (UIBackgroundTaskIdentifier) -> Void = { UIApplication.shared.endBackgroundTask($0) },
        notificationCenter: NotificationCenter = .default
    ) {
        self.readIdleTimerDisabled = readIdleTimerDisabled
        self.setIdleTimerDisabled = setIdleTimerDisabled
        self.beginBackgroundTask = beginBackgroundTask
        self.endBackgroundTask = endBackgroundTask
        self.notificationCenter = notificationCenter
    }

    /// 내보내기 시작 시 호출. `onBackground`는 앱이 백그라운드로 가거나 백그라운드 시간이 만료될 때 **한 번** 불린다.
    func begin(onBackground: @escaping () -> Void) {
        guard !isActive else { return }
        isActive = true
        self.onBackground = onBackground

        previousIdleTimerDisabled = readIdleTimerDisabled()
        setIdleTimerDisabled(true)

        backgroundTaskID = beginBackgroundTask { [weak self] in
            // 만료 핸들러는 메인 스레드에서 불린다. 작업을 반드시 끝내야 앱이 강제 종료되지 않는다.
            self?.fireOnBackground()
            self?.endBackgroundTaskIfNeeded()
        }

        backgroundObserver = notificationCenter.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fireOnBackground()
            }
        }
    }

    /// 내보내기가 끝나면(성공·실패·취소 모두) 호출. 여러 번 불러도 안전하다.
    func end() {
        guard isActive else { return }
        isActive = false
        onBackground = nil
        if let observer = backgroundObserver {
            notificationCenter.removeObserver(observer)
            backgroundObserver = nil
        }
        if let previous = previousIdleTimerDisabled {
            setIdleTimerDisabled(previous)
            previousIdleTimerDisabled = nil
        }
        endBackgroundTaskIfNeeded()
    }

    private func fireOnBackground() {
        let handler = onBackground
        onBackground = nil   // 알림과 만료가 함께 와도 한 번만
        handler?()
    }

    private func endBackgroundTaskIfNeeded() {
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        endBackgroundTask(id)
    }
}

/// 영상 내보내기 결과 문구 — 뷰모델에서 분리해 표로 검증한다.
enum VideoExportMessages {
    /// 내보내기 실패 문구. 앱이 화면을 벗어나 멈춘 경우는 원인과 할 일을 말한다.
    static func exportErrorMessage(for error: Error, backgrounded: Bool) -> String {
        if backgrounded { return "video.err.export_interrupted".localized }
        if case VideoProcessingError.cancelled = error { return "video.err.export_cancelled".localized }
        return error.localizedDescription
    }

    /// 사진 보관함 저장 권한이 없을 때 — 사진 편집기·배치와 같은 번역 문장.
    ///   종전 영상 경로는 영어 리터럴 "Photos permission denied"를 processingFailed로 감싼 뒤 다시
    ///   video.err.photos_save_fmt로 감싸 '사진 앱에 저장하지 못했습니다: 처리에 실패했습니다: Photos permission denied'가 됐다.
    static var photosDeniedWarning: String { "batch.warn.photos_denied".localized }

    /// 내보내기 완료 한 줄 — 사진 보관함 저장에 **실제로 성공했을 때만** '사진 앱에 저장됨'이라고 말한다.
    static func exportSuccessLine(savedToPhotos: Bool) -> String {
        savedToPhotos ? "video.export_success".localized : "video.export_success_local".localized
    }
}

#endif
