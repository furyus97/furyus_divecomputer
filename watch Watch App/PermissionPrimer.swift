//
//  PermissionPrimer.swift
//  watch Watch App
//
//  v1.1.7 (2026-08, 실사용 피드백): 워치 최초 실행 시 권한 사전 허용 시트.
//
//  [문제] v1.1.4에서 물속 갇힘 버그 때문에 루트 온보딩(권한 priming 포함)을 걷어낸 뒤, 권한 요청은
//  다이브/Ready 진입(DiveMainView.onAppear)에서만 발화했다. 그런데 Ready 모드는 진입 즉시 워터락을 켜므로
//  HealthKit·동작 및 피트니스·위치 시스템 시트가 워터락 아래에서 떠 젖은 손으로 제대로 허용하기 어려웠다
//  (사용자 피드백: "워터락 때문에 제대로 허용하기가 힘들어").
//
//  [해결] 런처(카드 메뉴)가 처음 표시될 때, 아직 결정되지 않은 권한이 있으면 비차단 시트 1회로
//  "지금 허용 / 나중에"를 제시하고, 허용 시 HK → 위치 → CM(동작 및 피트니스) 순으로 시스템 시트를 띄운다.
//  - 차단하지 않음(닫을 수 있고, 다이브 진입은 언제나 가능) — 온보딩 갇힘 재발 금지
//  - 워터락이 켜져 있으면(물속 자동 실행 등) 표시하지 않음
//  - 한 번 응답(허용/나중에)하면 다시 묻지 않음. 거부된 권한은 기존 PermissionDeniedOverlay/토스트가 안내.
//  - 권한 타입 목록은 DiveSensorManager.requestPermissions와 단일 소스(healthTypesToShare/Read)로 공유.
//

import SwiftUI
import HealthKit
import CoreMotion
import CoreLocation

#if os(watchOS)
import WatchKit

enum PermissionPrimer {

    // MARK: - State

    private static let completedKey = "PermissionPrimer_Completed"

    /// 사용자가 시트에 한 번이라도 응답(허용/나중에)했는가
    static var hasCompleted: Bool {
        get { UserDefaults.standard.bool(forKey: completedKey) }
        set { UserDefaults.standard.set(newValue, forKey: completedKey) }
    }

    /// 디버그/테스트용 초기화
    static func reset() { UserDefaults.standard.removeObject(forKey: completedKey) }

    // MARK: - HealthKit types (단일 소스 — DiveSensorManager.requestPermissions와 공유)

    static let healthTypesToShare: Set<HKSampleType> = [HKObjectType.workoutType()]
    static let healthTypesToRead: Set<HKObjectType> = Set([
        HKObjectType.quantityType(forIdentifier: .heartRate),
        HKObjectType.quantityType(forIdentifier: .underwaterDepth),
        HKObjectType.quantityType(forIdentifier: .waterTemperature),
        HKObjectType.quantityType(forIdentifier: .activeEnergyBurned)
    ].compactMap { $0 })

    // MARK: - Status queries

    /// HealthKit(워크아웃 share) 미결정 — read 타입은 프라이버시 정책상 조회 불가라 share 타입이 프록시.
    static var isHealthUndetermined: Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        return HKHealthStore().authorizationStatus(for: HKObjectType.workoutType()) == .notDetermined
    }

    /// 동작 및 피트니스(CMWaterSubmersion) 미결정 — Ultra(waterSubmersionAvailable)에서만 의미.
    static var isMotionUndetermined: Bool {
        if #available(watchOS 10.0, *) {
            guard CMWaterSubmersionManager.waterSubmersionAvailable else { return false }
            return CMWaterSubmersionManager.authorizationStatus == .notDetermined
        }
        return false
    }

    /// 위치(입·출수 GPS) 미결정
    static var isLocationUndetermined: Bool {
        CLLocationManager().authorizationStatus == .notDetermined
    }

    /// 아직 결정되지 않은 권한이 하나라도 있는가 (HK는 사용자 설정 enableHealthKit이 켜진 경우만 고려)
    static func hasUndeterminedPermissions(enableHealthKit: Bool) -> Bool {
        (enableHealthKit && isHealthUndetermined) || isMotionUndetermined || isLocationUndetermined
    }

    /// 런처에서 시트를 띄울지 — 1회, 미결정 권한 존재, 워터락 꺼짐(물속 자동 실행 시 조작 불가 → 표시 안 함).
    static func shouldPresent(enableHealthKit: Bool) -> Bool {
        guard !hasCompleted else { return false }
        if PromoCapture.isActive { return false }   // 프로모 캡처(DEBUG 인자)는 시트 없이
        guard !WKInterfaceDevice.current().isWaterLockEnabled else { return false }
        return hasUndeterminedPermissions(enableHealthKit: enableHealthKit)
    }

    // MARK: - Request

    /// 순차 권한 요청: HealthKit 시트 → (응답 후) 위치 → CM(동작 및 피트니스).
    /// 시스템 시트가 동시에 겹치지 않도록 HK 응답을 기다린 뒤 나머지를 요청한다.
    /// HK는 사용자 설정(enableHealthKit)이 꺼져 있으면 요청하지 않는다('HK 미사용' 의사 존중 — DiveMainView.onAppear 게이트와 동일).
    /// completion은 메인 큐에서 호출된다(HK 시트 응답 직후 — 위치/CM 시트는 그 뒤 시스템이 순차 제시).
    static func requestAll(enableHealthKit: Bool, completion: @escaping () -> Void) {
        let requestLocationAndMotion = {
            DiveRouteLocationManager.shared.requestAuthorizationIfNeeded()
            primeWaterSubmersionIfAvailable()
            completion()
        }

        guard enableHealthKit, HKHealthStore.isHealthDataAvailable(), isHealthUndetermined else {
            requestLocationAndMotion()
            return
        }
        let store = HKHealthStore()
        store.requestAuthorization(toShare: healthTypesToShare, read: healthTypesToRead) { success, error in
            if let error {
                diveError("PermissionPrimer: HealthKit authorization error: \(error.localizedDescription)")
            } else {
                diveLog("✅ PermissionPrimer: HealthKit sheet handled (success=\(success))")
            }
            DispatchQueue.main.async { requestLocationAndMotion() }
        }
    }

    /// CMWaterSubmersion(동작 및 피트니스) 권한 — 별도 requestAuthorization API가 없어 매니저 생성(start)으로 시스템 시트를 유도.
    /// start()는 isStarted/waterSubmersionAvailable 가드가 있어 중복 호출·이중 프롬프트가 없다. Ultra에서만 발화.
    static func primeWaterSubmersionIfAvailable() {
        if #available(watchOS 10.0, *) {
            guard CMWaterSubmersionManager.waterSubmersionAvailable else { return }
            WaterSubmersionManager.shared.start()
        }
    }
}

// MARK: - Sheet View

/// 런처 첫 표시 시 1회 제시되는 권한 사전 허용 시트 (비차단 — 닫을 수 있음).
struct WatchPermissionPrimerView: View {
    /// 시트 종료 사유 — 사용자 응답(허용/나중에)이면 다시 묻지 않고, 워터락 자동 닫힘이면 다음 런처 표시에 다시 제안.
    enum FinishReason { case answered, waterLock }

    let enableHealthKit: Bool
    let onFinish: (FinishReason) -> Void

    @State private var isRequesting = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: DiveSpacing.sm) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(DiveColors.figmaCyan)
                    .padding(.top, DiveSpacing.xs)

                Text("permission.primer.title".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)

                Text("permission.primer.desc".localized)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DiveSpacing.xs)

                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    if enableHealthKit && HKHealthStore.isHealthDataAvailable() {
                        row(icon: "heart.text.square.fill", text: "permission.primer.row_health".localized)
                    }
                    row(icon: "water.waves", text: "permission.primer.row_motion".localized)
                    row(icon: "location.fill", text: "permission.primer.row_location".localized)
                }
                .padding(DiveSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DiveColors.v5Card)
                .clipShape(RoundedRectangle(cornerRadius: DiveSpacing.v5CardRadius))

                Button {
                    guard !isRequesting else { return }
                    isRequesting = true
                    // v1.1.7 (감사): hasCompleted는 요청 흐름이 '완료'된 뒤에 기록 — 탭 직후 기록하면
                    //   HK 시트가 뜬 채 프로세스가 죽거나 워터락으로 시트가 닫힐 때 1회 기회가 영구 소진된다.
                    PermissionPrimer.requestAll(enableHealthKit: enableHealthKit) {
                        PermissionPrimer.hasCompleted = true
                        isRequesting = false
                        onFinish(.answered)
                    }
                } label: {
                    Text(isRequesting ? "permission.primer.requesting".localized : "permission.primer.allow".localized)
                        .font(.system(size: 14, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.borderedProminent)
                .tint(DiveColors.figmaCyan)
                .foregroundColor(.black)
                .disabled(isRequesting)
                .accessibilityHint(Text("permission.primer.desc".localized))

                Button {
                    PermissionPrimer.hasCompleted = true
                    onFinish(.answered)
                } label: {
                    Text("permission.primer.later".localized)
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .tint(DiveColors.v5LabelGray)
                .disabled(isRequesting)

                Text("permission.primer.footnote".localized)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(DiveColors.v5LabelGray)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DiveSpacing.xs)
                    .padding(.bottom, DiveSpacing.sm)
            }
            .padding(.horizontal, DiveSpacing.sm)
        }
        .background(Color.black.ignoresSafeArea())
        // 물속 자동 실행 등으로 워터락이 켜지면 시트를 즉시 닫는다(조작 불가 상태에서 런처를 가리지 않도록).
        // v1.1.7 (감사): body 재평가마다 Timer.publish 퍼블리셔가 재생성되던 onReceive 대신 .task 루프 —
        //   뷰가 사라지면 자동 취소된다.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if WKInterfaceDevice.current().isWaterLockEnabled {
                    onFinish(.waterLock)
                    break
                }
            }
        }
    }

    private func row(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: DiveSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DiveColors.figmaCyan)
                .frame(width: 18)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(DiveColors.labelPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#endif
