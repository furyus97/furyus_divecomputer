//
//  FreediveSafetyNoticeGate.swift
//  watch Watch App
//
//  v2.0.1 (2026-09, 감사 3라운드 F015) — 프리다이브 **신규 세션 시작 상류**의 안전 고지.
//
//  고지는 워치의 모드 선택 UI(설정·온보딩)에만 걸려 있어, 아이폰이 diveMode를 푸시하면 워치가 고지를 한 번도
//  보지 않은 채 세션을 시작했다. DiveMainView.beginFreediveSession의 신규 세션 분기가 동의 버전을 확인하고,
//  미동의면 이 알림을 띄운다. 문구는 설정·온보딩과 같은 키다(FreediveSafetyGateTests S2 — 서로 다른 문서에
//  동의를 받으면 안 된다). 취소하면 세션 없이 런처로 돌아간다.
//
//  DiveMainView.body 체인에 .alert를 직접 붙이면 타입 검사가 한계를 넘어 컴파일되지 않아 수식어로 분리했다.
//

import SwiftUI

struct FreediveSafetyNoticeGate: ViewModifier {
    @Binding var isPresented: Bool
    let onAccept: () -> Void

    func body(content: Content) -> some View {
        content.alert("disclaimer.point5_title".localized, isPresented: $isPresented) {
            Button("common.cancel".localized, role: .cancel) {
                NotificationCenter.default.post(name: .ExitDiveView, object: nil)
            }
            Button("disclaimer.accept".localized) { onAccept() }
        } message: {
            Text("disclaimer.point5_desc".localized)
        }
    }
}
