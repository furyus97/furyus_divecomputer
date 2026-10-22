//
//  SystemLayoutMargins.swift
//  DiveComputer (iPhone)
//
//  시스템 레이아웃 여백 — 내비게이션 바의 라지 타이틀이 서는 선을 SwiftUI 본문이 따라가게 한다.
//  Datum 투데이(UIRenewal.datumNavigation, 오너 결정 2026-09-27 §1.5)의 'Release ON 전 필수 2건' 중 하나(2026-09-28).
//  제목 크롬은 DatumNavigation.swift(TodayTitleChrome)에 있다 — 그 파일은 탭 바·제목 크롬만 두고 아무것도 그리지 않는다.
//

#if os(iOS)

import SwiftUI
import UIKit

/// 투데이 본문의 좌우 여백. Datum이면 **시스템 레이아웃 여백** — 라지 타이틀 '투데이'가 서는 바로 그 선 — 에 카드·섹션 제목을
///   세우고, 아니면(플래그 OFF) v2.1의 24pt 거터(DiveSpacing.xxl) 그대로다.
///   왜(2026-09-28, 'Release ON 전 필수 2건' 중 하나): 라지 타이틀은 시스템 여백(17 Pro 16pt)에, 본문은 24pt 거터에서 시작해
///   제목과 첫 카드가 8pt 어긋났다. 16을 숫자로 적으면 또 어긋난다 — UIKit의 여백은 창 폭으로 정해지고(계측, iOS 26.5:
///   320·375·402pt → 16, 440pt(Pro Max)·700pt → 20, 가로 크기 클래스와 무관), 라지 타이틀은 그 값을 따른다. SwiftUI의
///   `.scenePadding`·기본 `.padding`·`.safeAreaPadding`은 440pt에서도 16이라 Pro Max에서 4pt 어긋난다. 그래서 값을 적지 않고
///   투데이를 호스팅하는 컨트롤러의 `systemMinimumLayoutMargins`를 읽는다(SystemLayoutMarginReader). 마이 탭의 insetGrouped
///   목록이 제목과 맞는 것도 같은 여백을 쓰기 때문이다.
struct TodayContentGutter: ViewModifier {
    let followsSystemMargins: Bool
    @State private var margins = SystemLayoutMargins.initial

    func body(content: Content) -> some View {
        if followsSystemMargins {
            content
                .padding(.leading, margins.leading)
                .padding(.trailing, margins.trailing)
                .background(SystemLayoutMarginReader { margins = $0 })
        } else {
            content
                .padding(.horizontal, DiveSpacing.xxl)
        }
    }
}

/// UIKit이 뷰 컨트롤러 루트에 보장하는 좌우 최소 여백(안전 영역 바깥 몫은 뺀 값). SwiftUI ScrollView의 내용은 이미 안전 영역
///   안에 놓이므로 이 값만 더하면 내비게이션 바의 제목과 같은 선에 선다.
struct SystemLayoutMargins: Equatable {
    var leading: CGFloat
    var trailing: CGFloat

    init(leading: CGFloat, trailing: CGFloat) {
        self.leading = leading
        self.trailing = trailing
    }

    init(_ insets: NSDirectionalEdgeInsets) {
        self.init(leading: insets.leading, trailing: insets.trailing)
    }

    /// 첫 측정 전 값 — 키 윈도 루트 컨트롤러의 시스템 최소 여백. iPad를 끈 전체 화면 전용 앱이라(TARGETED_DEVICE_FAMILY = 1)
    ///   투데이의 컨트롤러와 같은 폭·같은 값이다 — Pro Max에서 첫 프레임이 16으로 그려졌다가 20으로 뛰지 않게 한다.
    ///   윈도가 아직 없으면(앱 기동 직후·테스트) UIKit의 좁은 폭 최소값(16)으로 시작하고, 리더가 곧 실제 값으로 고친다.
    @MainActor static var initial: SystemLayoutMargins {
        let root = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
        return root.map { SystemLayoutMargins($0.systemMinimumLayoutMargins) } ?? .preWindowFallback
    }

    static let preWindowFallback = SystemLayoutMargins(leading: DiveSpacing.lg, trailing: DiveSpacing.lg)
}

/// 이 뷰를 호스팅하는 UIViewController의 `systemMinimumLayoutMargins`를 알려 준다(창에 붙을 때·크기가 바뀔 때, 값이 바뀐 경우만).
///   그리는 것은 없다 — 터치·접근성에 나타나지 않는 빈 UIView다.
struct SystemLayoutMarginReader: UIViewRepresentable {
    let onChange: (SystemLayoutMargins) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ uiView: ReaderView, context: Context) {
        uiView.onChange = onChange
        uiView.report()
    }

    final class ReaderView: UIView {
        var onChange: ((SystemLayoutMargins) -> Void)?
        private var reported: SystemLayoutMargins?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        func report() {
            guard window != nil, let controller = owningViewController else { return }
            let margins = SystemLayoutMargins(controller.systemMinimumLayoutMargins)
            guard margins != reported else { return }
            reported = margins
            // 뷰 갱신 도중에 SwiftUI 상태를 바꾸지 않는다 — 다음 런루프에서 알린다.
            let callback = onChange
            DispatchQueue.main.async { callback?(margins) }
        }

        /// 응답자 사슬에서 가장 가까운 뷰 컨트롤러 — 내비게이션 스택의 현재 화면을 호스팅하는 컨트롤러다.
        private var owningViewController: UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }
    }
}

#endif
