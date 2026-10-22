//
//  PermissionDeniedOverlay.swift
//  DiveComputer
//
//  센서 상태에 따라 표시되는 안내 오버레이
//  DiveSensorReadiness 기반으로 하드웨어/권한/디버그 상태를 정확히 구분
//

import SwiftUI

#if os(watchOS)

struct PermissionDeniedOverlay: View {
    let readiness: DiveSensorReadiness
    /// v1.2 (2026-06 판정): 권한 거부 시 재시도(권한 재요청/센서 readiness 재검사) 트리거.
    ///   nil이면 버튼 미표시 — 기존 호출부 호환(가산적 변경). watchOS 전용이라
    ///   설정 딥링크 API가 없어 안내 텍스트 + iPhone 경유 재시도만 가능.
    var onRetry: (() -> Void)? = nil
    /// v2.1 (2026-09-22, 전체 점검): 닫기 — nil이면 버튼 미표시. 호출부(DiveMainView)가 살아 있는 세션·다이브 위에서는
    ///   nil을 준다. 거부 후 HealthKit은 권한 시트를 다시 띄우지 않으므로 재시도만으로는 이 화면을 벗어날 수 없었다.
    var onBack: (() -> Void)? = nil

    // v2.1 (2026-09-22, 전체 점검): **스크롤한다.** 종전 VStack은 49mm 화면(251pt)보다 컸다 — 165pt 글자 폭에서
    //   en ≈330pt, de ≈370, it/ru ≈400. 스크롤이 없어 SwiftUI가 여러 줄 안내를 압축해 복구 경로
    //   ('설정 → 건강 → DiveCore…', 'iPhone: Watch 앱 → 건강…')가 말줄임표로 잘렸고 재시도 버튼도 화면 밖으로 밀렸다.
    //   글자는 세로로 자라기만 하고(fixedSize) 잘리지 않는다. 순서: 제목 → 차단 사유 → 설정 안내 한 줄 → 재시도 → 닫기 →
    //   복구 안내(긴 문단) → (진단) 기능 상태 목록. 행동이 첫 화면에 들어오고(리뷰 반영), 긴 안내·진단은 스크롤로 읽는다.
    //   프리다이브 시작 차단 화면 위에서도 이 카드가 전체를 덮으므로(그 화면의 취소 버튼 포함) 닫기가 그 취소를 대신한다.
    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // 아이콘
                Image(systemName: iconName)
                    .font(.title2)
                    .foregroundColor(iconColor)

                // 제목
                Text(titleText)
                    .font(DiveTypography.Watch.sectionTitle)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                // 차단 사유
                Text(blockedText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DiveColors.ndlWarning)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                // v1.2 (2026-06 판정): 권한 거부 시 복구 액션 노출.
                //   watchOS에는 설정 딥링크 API가 없어 'iPhone 설정에서 허용' 안내 + 워치 재시도(권한 재검사) 제공.
                // v1.1.7 (2026-09, 현장 버그): .unsupported에도 재시도를 연다. 종전에는 '사용자가 바꿀 수 없는
                //   하드웨어 문제'라는 전제로 버튼을 숨겼는데, 실제로는 HealthKit 일시 불가가 이 상태로
                //   잘못 매핑돼 울트라 사용자가 앱 재실행 말고는 빠져나올 길이 없었다. 매핑은 고쳤지만
                //   (DiveSensorManager.requestPermissions) 오분류가 또 생겨도 사용자가 복구할 수 있어야 한다.
                if readiness == .permissionDenied || readiness == .unsupported {
                    Text("permission.denied.open_settings_hint".localized)
                        .font(DiveTypography.Watch.caption)
                        .multilineTextAlignment(.center)
                        .foregroundColor(DiveColors.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)

                    if let onRetry {
                        Button(action: onRetry) {
                            Text("permission.denied.retry".localized)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(DiveColors.ndlWarning)
                        .padding(.top, 4)
                    }
                }

                if let onBack {
                    Button(action: onBack) {
                        Text("common.close".localized)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                // 안내 문구 — 리뷰 반영(2026-09-22): 재시도·닫기 **아래**로 옮겼다. 위에 두면 en도 약 240pt라 버튼이 첫 화면
                //   밖이었고, 크라운은 뒤의 계기 화면이 쥐고 있어 스크롤로 내려갈 수 없었다(터치 스크롤만 가능).
                Text(guidanceText)
                    .font(DiveTypography.Watch.caption)
                    .multilineTextAlignment(.center)
                    .foregroundColor(DiveColors.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                // 기능 상태 목록(진단) — 스크롤 끝.
                VStack(alignment: .leading, spacing: 4) {
                    switch readiness {
                    case .permissionDenied:
                        statusRow(icon: "checkmark.circle.fill", color: DiveColors.ndlSafe,
                                  text: "permission.row.depth_cm".localized, available: true)
                        statusRow(icon: "xmark.circle.fill", color: DiveColors.ndlDanger,
                                  text: "permission.row.hr".localized, available: false)
                        statusRow(icon: "xmark.circle.fill", color: DiveColors.ndlDanger,
                                  text: "permission.row.depth_hk".localized, available: false)
                        statusRow(icon: "xmark.circle.fill", color: DiveColors.ndlDanger,
                                  text: "permission.row.workout".localized, available: false)

                    case .unsupported:
                        statusRow(icon: "xmark.circle.fill", color: DiveColors.ndlDanger,
                                  text: "permission.row.depth_sensor".localized, available: false)
                        statusRow(icon: "xmark.circle.fill", color: DiveColors.ndlDanger,
                                  text: "permission.row.temp_sensor".localized, available: false)
                        statusRow(icon: "checkmark.circle.fill", color: DiveColors.ndlSafe,
                                  text: "permission.row.hr_hk".localized, available: true)

                    default:
                        EmptyView()
                    }
                }
                .padding(.top, 4)
            }
            .padding(12)
        }
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.black.opacity(0.92))
        )
        .padding(.horizontal, 8)
    }

    // MARK: - Computed Properties

    private var iconName: String {
        switch readiness {
        case .permissionDenied: return "exclamationmark.triangle.fill"
        case .unsupported: return "applewatch.slash"
        default: return "info.circle.fill"
        }
    }

    private var iconColor: Color {
        // v5 craft: 원시 시스템 색 → 시맨틱 토큰. 권한 거부=경고(앰버), 미지원=위험(레드), 정보=depth(시안).
        switch readiness {
        case .permissionDenied: return DiveColors.ndlWarning
        case .unsupported: return DiveColors.ndlDanger
        default: return DiveColors.depth
        }
    }

    private var titleText: String {
        switch readiness {
        case .permissionDenied: return "permission.denied.title".localized
        case .unsupported: return "permission.unsupported.title".localized
        default: return "permission.status.title".localized
        }
    }

    private var guidanceText: String {
        switch readiness {
        case .permissionDenied:
            return "permission.denied.guidance".localized
        case .unsupported:
            return "permission.unsupported.guidance".localized
        default:
            return ""
        }
    }

    private var blockedText: String {
        switch readiness {
        case .permissionDenied: return "permission.denied.blocked".localized
        case .unsupported: return "permission.unsupported.blocked".localized
        default: return ""
        }
    }

    // MARK: - Components

    @ViewBuilder
    private func statusRow(icon: String, color: Color, text: String, available: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundColor(color)
                .font(.system(size: 10))
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(available ? DiveColors.labelPrimary : DiveColors.labelSecondary)
        }
    }
}

#endif
