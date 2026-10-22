//
//  DiveCoreComplicationsBundle.swift
//  DiveCoreComplications (watchOS widget extension — 컴플리케이션)
//
//  v2.2 lane E (2026-09): 워치 페이스 컴플리케이션 세 종류.
//    · 최소 대기 — 비행금지 최소 대기가 끝날 때까지 남은 시간(NoFlyEngine 결과, 워치 앱이 App Group에 기록)
//    · 수면 휴식 — 마지막 스쿠버 다이브 이후 시간 + 그 다이브 요약
//    · 런처 — 다이브 전에 DiveCore를 바로 여는 단순 아이콘(수치 없음)
//  뷰·타임라인·데이터는 SurfaceWidgetKit(아이폰 NoFlyWidget과 공유)에 있다. 이 익스텐션은 번들과 문자열만 가진다.
//  컴플리케이션은 표시 전용이다 — 다이브 계기(수심·NDL·상승 경보)를 대신하지 않고, 워터락 중 조작도 요구하지 않는다.
//

import WidgetKit
import SwiftUI

@main
struct DiveCoreComplicationsBundle: WidgetBundle {
    var body: some Widget {
        SurfaceMinimumWaitWidget()
        SurfaceIntervalWidget()
        DiveCoreLauncherWidget()
    }
}
