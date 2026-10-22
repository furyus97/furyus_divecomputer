//
//  NotificationNames.swift
//  DiveComputer
//
//  Notification.Name 전역 상수 — 오타로 인한 조용한 버그 방지
//  Watch 타겟의 동일 상수는 WaterSubmersionManager.swift에 정의
//

import Foundation

public extension Notification.Name {
    // ── Watch ↔ iPhone Connectivity ──
    nonisolated static let SettingsReceived = Notification.Name("SettingsReceived")
    nonisolated static let TankConfigReceived = Notification.Name("TankConfigReceived")
    nonisolated static let SyncLogsRequested = Notification.Name("SyncLogsRequested")
    nonisolated static let DiveLogReceived = Notification.Name("DiveLogReceived")
    nonisolated static let DiveSummaryReceived = Notification.Name("DiveSummaryReceived")
    /// v1.1.2 (2026-06): 워치에서 단건 삭제한 다이브 신호 수신 (object: UUID) — iPhoneDiveViewModel이 툼스톤 처리
    nonisolated static let DiveLogDeletionReceived = Notification.Name("DiveLogDeletionReceived")
    nonisolated static let RealtimeDataReceived = Notification.Name("RealtimeDataReceived")
    nonisolated static let DiveStateChanged = Notification.Name("DiveStateChanged")
    nonisolated static let DiveReportGenerated = Notification.Name("DiveReportGenerated")
    nonisolated static let DebugCSVReceived = Notification.Name("DebugCSVReceived")

    // ── iOS Dive Control ──
    nonisolated static let EnableWaterLock = Notification.Name("EnableWaterLock")
    nonisolated static let ActivateWaterLockUI = Notification.Name("ActivateWaterLockUI")
    nonisolated static let WaterLockDisabled = Notification.Name("WaterLockDisabled")
    nonisolated static let AutoStartDive = Notification.Name("AutoStartDive")
    nonisolated static let ActionButtonStartDive = Notification.Name("ActionButtonStartDive")
    nonisolated static let EmergencyEndDive = Notification.Name("EmergencyEndDive")
    nonisolated static let QuickStartDive = Notification.Name("QuickStartDive")
    nonisolated static let WatchStandaloneSettingsChanged = Notification.Name("WatchStandaloneSettingsChanged")
}
