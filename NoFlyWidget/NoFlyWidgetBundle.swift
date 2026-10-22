//
//  NoFlyWidgetBundle.swift
//  NoFlyWidget
//
//  비행금지 시간 Dynamic Island Widget 번들
//  v2.2 lane E (2026-09): 홈 화면·잠금화면 위젯 두 종류 추가 — 최소 대기(비행금지)·수면 휴식.
//    Live Activity는 시스템 캡(8 h/12 h)으로 사라지지만 위젯은 18~24 h 대기를 끝까지 보여 준다.
//    뷰·타임라인은 SurfaceWidgetKit(워치 컴플리케이션과 공유), 데이터는 앱이 App Group에 쓴 스냅샷.
//

import WidgetKit
import SwiftUI

@main
struct NoFlyWidgetBundle: WidgetBundle {
    var body: some Widget {
        NoFlyLiveActivityWidget()
        SurfaceMinimumWaitWidget()
        SurfaceIntervalWidget()
    }
}
