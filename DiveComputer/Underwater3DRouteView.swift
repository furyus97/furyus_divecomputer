//
//  Underwater3DRouteView.swift
//  DiveComputer
//
//  3D 수중 경로 시각화 + 재생(replay)
//  - 경로선 = 다이버 경로. 레거시는 빨간 선·빨간 공, Datum(UIRenewal.datumSurfaces, 오너 §1.3 "3D 경로 빨강 → 액센트 또는
//    중립")은 수심 램프(얕을수록 옅은 파랑 → 깊을수록 인디고·바이올렛, 빨강으로 넘어가지 않음) + 흰 다이버 마커.
//    빨강은 경고·위험·한계에만 쓴다 — 경로는 경고가 아니다. 색 결정은 순수 함수 `RoutePathPalette`(테스트 대상).
//  - 수직 ribbon mesh = 수심 프로필 (토글)
//  - 흰색 wireframe 바닥
//  - 재생: 진행된 구간은 밝게, 나머지는 흐리게, 다이버 마커가 현재 위치
//  - 좌우 드래그 회전 / 핀치 줌 — 2.2 (§17-3): 수직으로 시작한 한 손가락 드래그는 페이지 스크롤에 양보
//

#if os(iOS)
import SwiftUI
import SceneKit
import Combine

struct Underwater3DRouteView: View {
    let samples: [DiveRouteSample]

    @State private var showDepthProfile: Bool = true
    @State private var isPlaying: Bool = false
    @State private var progress: Double = 1.0  // 0~1
    @State private var playbackSpeed: Double = 60.0  // 60x — 60분 다이브 → 1분 재생

    private static let tickInterval: Double = 1.0 / 30.0  // 30Hz 갱신
    // 타이머는 body 밖 stored 프로퍼티로 1회 생성 — body 재평가마다 새 publisher가 만들어지던 패턴 방지
    private let tick30Hz = Timer.publish(every: Underwater3DRouteView.tickInterval, on: .main, in: .common).autoconnect()

    // 레이아웃 상수 — 매직 넘버 대신 의도를 문서화
    private let secondaryControlDiameter: CGFloat = 36   // 속도 버튼 내부 원 (44pt 히트영역 내)
    private let playGlyphOpticalOffset: CGFloat = 1.5    // ▶ 삼각형 광학 중심 보정

    // 의미 있는 3D 경로를 그리려면 최소 2개 sample 필요 (line/tube/ribbon 모두 points.count >= 2 가정).
    // 그 미만이면 SceneKit이 빈 화면만 보여주므로 graceful empty state로 대체.
    private var hasRenderableRoute: Bool { samples.count >= 2 }

    // 씬 배경 = 빈 상태 배경 단일 소스 — SwiftUI(빈 상태)와 SCNView 배경이 드리프트되지 않도록 1곳에서 정의.
    static let sceneBackgroundColor = UIColor(red: 0.04, green: 0.09, blue: 0.18, alpha: 1)

    var body: some View {
        ZStack {
            if hasRenderableRoute {
                SceneContainer(
                    samples: samples,
                    showDepthProfile: showDepthProfile,
                    progress: progress
                )
                .ignoresSafeArea()

                // 상단 좌측 — 수심 프로필 토글 + 해석 범례
                VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                    HStack {
                        depthProfileToggle
                        Spacer()
                    }
                    routeLegend   // v1.1.4 (2026-07 실기기 피드백): 축/깊이/마커 의미 설명(해석 단서)
                    Spacer()
                }
                .padding(DiveSpacing.md)

                // 하단 — 재생 컨트롤
                VStack {
                    Spacer()
                    playbackControls
                }
                .padding(DiveSpacing.md)
            } else {
                // sample이 부족하면 SceneKit을 렌더하지 않고 빈 상태가 화면을 "대체" (오버레이 아님).
                // 씬과 동일한 어두운 배경색을 유지해 컨트롤 없는 빈 SceneKit 뷰가 비치지 않게 함.
                Color(uiColor: Self.sceneBackgroundColor)
                    .ignoresSafeArea()
                EmptyStateView(
                    icon: "scribble.variable",
                    title: "route.section.3d".localized,
                    message: "home.no_dives".localized
                )
                .padding(DiveSpacing.lg)
            }
        }
        .onChange(of: isPlaying) { _, playing in
            if playing && progress >= 0.999 {
                progress = 0  // 끝에서 다시 시작
            }
        }
        .onReceive(tick30Hz) { _ in
            tick()
        }
    }

    // MARK: - Controls

    /// v1.1.4 (2026-07 실기기 피드백): 몰입형 3D 씬의 해석 단서 — 축(깊이)·현재 위치 마커·제스처.
    private var routeLegend: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.xs) {
            legendLine(icon: "arrow.down.to.line", text: "route.3d.legend_axis".localized)
            legendLine(icon: "hand.draw", text: "route.3d.hint".localized)
        }
        .padding(.horizontal, DiveSpacing.md)
        .padding(.vertical, DiveSpacing.sm)
        // Phase 1 (Pressure Slate): material/blur 금지 — 3D 씬 위 고정 다크 패널.
        .background(SlateColors.overlayPanel, in: RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
    }

    private func legendLine(icon: String, text: String) -> some View {
        HStack(spacing: DiveSpacing.sm) {
            Image(systemName: icon)
                .font(DiveTypography.Phone.caption)
                .frame(width: DiveSpacing.lg)
            Text(text)
                .font(DiveTypography.Phone.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(.white.opacity(0.9))
    }

    private var depthProfileToggle: some View {
        HStack(spacing: DiveSpacing.sm) {
            Image(systemName: "square.stack.3d.down.forward")
                .font(DiveTypography.Phone.label)
            Text("route.3d.depth_profile".localized)
                .font(DiveTypography.Phone.label)
            Toggle("", isOn: $showDepthProfile)
                .labelsHidden()
                .tint(DiveColors.statCyan)
                .accessibilityLabel(Text("route.3d.depth_profile".localized))
        }
        .foregroundColor(.white)
        .padding(.horizontal, DiveSpacing.md)
        .padding(.vertical, DiveSpacing.sm)
        .background(SlateColors.overlayPanel, in: Capsule()) // Phase 1: material → 고정 다크 패널
    }

    private var playbackControls: some View {
        HStack(spacing: DiveSpacing.md) {
            // 재생/일시정지
            Button {
                isPlaying.toggle()
            } label: {
                ZStack {
                    Circle().fill(.white)
                        .frame(width: 44, height: 44)
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(DiveTypography.Phone.body)
                        .fontWeight(.bold)
                        .imageScale(.large)
                        .foregroundColor(.black)
                        .offset(x: isPlaying ? 0 : playGlyphOpticalOffset)
                }
            }
            // v2.0 (감사): 이 파일의 접근성 모디파이어는 수심 프로파일 토글 1건뿐이었다.
            //   아이콘만 있는 버튼이라 VoiceOver가 시스템 심볼 설명으로 읽었다.
            .accessibilityLabel(Text((isPlaying ? "a11y.pause" : "a11y.play").localized))

            // 진행 바 — 4pt 시각 트랙 + 24pt 스크럽 히트영역(드래그로 탐색, 재생 일시정지)
            VStack(spacing: DiveSpacing.xxs) {
                GeometryReader { geo in
                    ProgressBar(progress: progress)
                        .frame(height: DiveSpacing.xs)
                        .frame(maxHeight: .infinity, alignment: .center)
                        // v2.0 (감사 회귀 수정): 히트 영역 확장은 **제스처와 같은 뷰**에 걸어야 한다.
                        //   종전에는 바깥 컨테이너에 padding/contentShape를 걸어 두어, 드래그 제스처가
                        //   붙은 이 뷰의 히트 영역은 여전히 24pt였다(확장이 아무 효과 없음).
                        //   레이아웃 높이는 그대로 두고 상하 10pt씩만 넓힌다 → 44pt.
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                        .padding(.vertical, -10)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    isPlaying = false
                                    let w = max(1, geo.size.width)
                                    progress = min(1, max(0, Double(value.location.x / w)))
                                }
                        )
                }
                .frame(height: DiveSpacing.xxl)
                // v2.0 (감사): 종전에는 DragGesture만 있어 VoiceOver로 조작이 불가능했다(라벨·값·조정 액션 전무).
                //   위/아래 스와이프로 5%씩 이동하게 하고, 값은 현재 시각으로 읽어 준다.
                //   (터치 히트 영역 확장은 위 ProgressBar에 — 제스처와 같은 뷰에 — 걸려 있다.)
                .accessibilityElement()
                .accessibilityLabel(Text("a11y.playback_position".localized))
                .accessibilityValue(Text(formatTime(progress: progress)))
                .accessibilityAdjustableAction { direction in
                    isPlaying = false
                    switch direction {
                    case .increment: progress = min(1, progress + 0.05)
                    case .decrement: progress = max(0, progress - 0.05)
                    @unknown default: break
                    }
                }
                HStack {
                    Text(formatTime(progress: progress))
                        .font(DiveTypography.Phone.caption)
                        .monospacedDigit()
                    Spacer()
                    Text("\(Int(playbackSpeed))×")
                        .font(DiveTypography.Phone.caption)
                        .fontWeight(.bold)
                        .monospacedDigit()
                }
                .foregroundColor(.white)
            }

            // 속도 토글 (30× / 60× / 120×)
            Button {
                cycleSpeed()
            } label: {
                ZStack {
                    Circle().fill(Color.black.opacity(0.55))
                        .frame(width: secondaryControlDiameter, height: secondaryControlDiameter)
                    Image(systemName: "forward.fill")
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(.white)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            // v2.0 (감사): 이름이 없어 "forward"로 읽혔는데 실제 동작은 30×/60×/120× 순환이라 틀린 안내였다.
            //   현재 배속은 별도 Text에만 있어 버튼과 연결되지 않았다 — 값으로 붙인다.
            .accessibilityLabel(Text("a11y.playback_speed".localized))
            .accessibilityValue(Text("\(Int(playbackSpeed))×"))
        }
        .padding(.horizontal, DiveSpacing.md)
        .padding(.vertical, DiveSpacing.sm)
        // Phase 1 (Pressure Slate): material/blur 금지 — 3D 씬 위 고정 다크 패널.
        .background(SlateColors.overlayPanel, in: RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm, style: .continuous))
    }

    // MARK: - Tick

    private func tick() {
        guard isPlaying, !samples.isEmpty else { return }
        let totalSec = Double(samples.last?.t ?? 1)
        let increment = (Underwater3DRouteView.tickInterval * playbackSpeed) / max(1, totalSec)
        progress = min(1.0, progress + increment)
        if progress >= 1.0 {
            isPlaying = false
        }
    }

    private func cycleSpeed() {
        let speeds: [Double] = [30, 60, 120, 240]
        let idx = speeds.firstIndex(of: playbackSpeed) ?? 1
        playbackSpeed = speeds[(idx + 1) % speeds.count]
    }

    private func formatTime(progress: Double) -> String {
        // v2.0.1 (감사 3라운드 F112): 시계·VoiceOver 값은 마커와 **같은 함수**에서 시각을 얻는다.
        let current = RouteReplayTimeline.clockSeconds(progress: progress, lastSampleT: samples.last?.t ?? 0)
        let m = current / 60
        let s = current % 60
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Progress Bar

private struct ProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.20))
                Capsule()
                    // Phase 1 (Pressure Slate): 장식 그라디언트 → 단색. 재생 위치 = current 시맨틱(Pressure Cyan).
                    .fill(SlateColors.overlayAccent)
                    .frame(width: geo.size.width * progress)
            }
        }
    }
}

// MARK: - Page-scroll friendly SCNView

/// 2.2 (오너 결정 §17-3, 2026-09-27): 3D 경로 씬이 로그 상세 페이지의 세로 스크롤을 삼키던 결함.
///
/// 종전에는 `allowsCameraControl = true`로 SceneKit 기본 제스처(누르자마자 시작하는 롱프레스 = 한 손가락 회전, 팬, 탭,
/// 핀치, 회전 — 대리자는 SCNCameraNavigationController)를 썼다. 로그 상세는 세로 `ScrollView`이고 씬은 420pt라, 씬 위에서
/// 시작한 세로 스와이프는 카메라만 기울이고 페이지는 움직이지 않았다 — 씬 아래의 비행 제한·수온·사진 섹션에 가려면 씬
/// 바깥의 좁은 여백을 찾아야 했다.
///
/// 시뮬레이터 계측으로 확인한 것(3회 시도): SceneKit 인식기가 떠 있는 한 부모 스크롤 뷰의 팬은 시작하지 못했다.
///   (1) `gestureRecognizerShouldBegin` 재정의 — UIKit은 그 메서드를 조상 뷰의 인식기(스크롤 팬)에 대해서만 물었다.
///   (2) SceneKit 끌기가 우리 감지기의 실패를 기다리게 함 — 카메라는 멈췄지만 스크롤 팬은 여전히 시작하지 못했다
///       (한 손가락 터치에서는 끝까지 '가능'에 머무는 SceneKit 핀치·회전 등을 스크롤 팬이 기다린다).
///   (3) SceneKit 인식기를 모두 끄자 같은 스와이프로 페이지가 정상 스크롤됐다.
/// 그래서 SceneKit 기본 컨트롤을 끄고(`allowsCameraControl = false`) **우리 인식기 두 개로 같은 카메라 컨트롤러를 구동**한다
/// (`defaultCameraController`의 begin/continue/endInteraction — orbitTurntable·관성 그대로, dollyToTarget).
///   · 한 손가락 팬 = 회전. 수평 우세로 시작할 때만 시작한다(RouteSceneGesturePolicy). 수직으로 시작하면 즉시 실패하고,
///     부모 스크롤 뷰의 팬은 이 팬이 실패하기를 기다린다 → 세로 스와이프는 페이지 스크롤. 시작한 뒤에는 대각선으로
///     움직여 기울이기도 된다.
///   · 두 손가락 핀치 = 확대/축소(카메라 → 목표 거리, 하한·상한 있음).
///   · 없어진 것: 두 손가락 이동(평행 이동)과 SceneKit 기본 더블 탭. 회전·확대가 이 화면의 조작이다.
final class PageScrollFriendlySCNView: SCNView {
    /// 한 손가락 회전 — 수평 우세로 시작할 때만.
    let orbitPan = UIPanGestureRecognizer()
    /// 두 손가락 확대/축소.
    let zoomPinch = UIPinchGestureRecognizer()
    private let gestureDelegate = RouteSceneGestureDelegate()
    private var lastPinchScale: CGFloat = 1
    /// 확대 한계 — 씬을 만들 때의 카메라 거리 기준(가까이 0.25배, 멀리 3배).
    private var baseDistance: Float = 0

    override init(frame: CGRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        installGestures()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installGestures()
    }

    private func installGestures() {
        orbitPan.maximumNumberOfTouches = 1
        orbitPan.delegate = gestureDelegate
        orbitPan.addTarget(self, action: #selector(handleOrbit(_:)))
        addGestureRecognizer(orbitPan)
        zoomPinch.delegate = gestureDelegate
        zoomPinch.addTarget(self, action: #selector(handleZoom(_:)))
        addGestureRecognizer(zoomPinch)
    }

    /// 씬을 (다시) 만든 뒤 카메라 컨트롤러가 그 카메라와 목표를 보게 한다.
    func attachCameraController(camera: SCNNode, target: SCNVector3) {
        pointOfView = camera
        let c = defaultCameraController
        c.pointOfView = camera
        c.target = target
        c.automaticTarget = false
        c.interactionMode = .orbitTurntable
        c.inertiaEnabled = true
        baseDistance = simd_distance(camera.simdWorldPosition, SIMD3<Float>(target))
    }

    @objc private func handleOrbit(_ g: UIPanGestureRecognizer) {
        let c = defaultCameraController
        let p = g.location(in: self)
        switch g.state {
        case .began:
            c.stopInertia()
            c.beginInteraction(p, withViewport: bounds.size)
        case .changed:
            c.continueInteraction(p, withViewport: bounds.size, sensitivity: 1)
        case .ended, .cancelled:
            c.endInteraction(p, withViewport: bounds.size, velocity: g.velocity(in: self))
        default:
            break
        }
    }

    @objc private func handleZoom(_ g: UIPinchGestureRecognizer) {
        let c = defaultCameraController
        switch g.state {
        case .began:
            lastPinchScale = 1
            c.stopInertia()
        case .changed:
            guard let camera = c.pointOfView, g.scale > 0 else { return }
            let factor = Float(g.scale / lastPinchScale)
            lastPinchScale = g.scale
            let current = simd_distance(camera.simdWorldPosition, SIMD3<Float>(c.target))
            let desired = RouteSceneGesturePolicy.zoomedDistance(current: current, pinchFactor: factor, base: baseDistance)
            // 부호: 시뮬레이터 확인 — 양수는 카메라를 목표에서 멀리 보낸다(벌렸는데 작아졌다). 그래서 (원하는 − 현재).
            c.dolly(toTarget: desired - current)
        default:
            break
        }
    }
}

/// 회전 팬·확대 핀치의 대리자.
final class RouteSceneGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, let view = pan.view else { return true }
        // 수직 우세 한 손가락 = 페이지 스크롤 → 회전을 시작하지 않는다.
        return !RouteSceneGesturePolicy.yieldsToPageScroll(touchCount: pan.numberOfTouches,
                                                           translation: pan.translation(in: view),
                                                           velocity: pan.velocity(in: view))
    }

    /// 부모 스크롤 뷰의 팬은 회전 팬이 실패하기를 기다린다 — 수평 회전 중 페이지가 같이 흔들리지 않게.
    ///   회전 팬은 수직 시작에서 즉시 실패하므로 세로 스크롤은 기다리지 않는다. 핀치는 기다리게 하지 않는다
    ///   (한 손가락 터치에서 핀치는 끝까지 '가능'이라, 기다리게 하면 스크롤이 막힌다 — 계측으로 확인한 함정).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer.view is UIScrollView
    }
}

/// 3D 씬 위에서 시작한 팬을 페이지 스크롤에 넘길지 — 순수 함수(RouteSceneGestureTests).
enum RouteSceneGesturePolicy {
    /// 한 손가락 팬이고, 시작 순간의 움직임(이동량, 없으면 속도)이 수직 우세면 페이지 스크롤이다.
    /// 정확히 45°는 회전으로 둔다(수평 성분이 같으면 회전 의도가 있다).
    static func yieldsToPageScroll(touchCount: Int, translation: CGPoint, velocity: CGPoint) -> Bool {
        guard touchCount == 1 else { return false }
        let useTranslation = translation.x != 0 || translation.y != 0
        let dx = abs(useTranslation ? translation.x : velocity.x)
        let dy = abs(useTranslation ? translation.y : velocity.y)
        return dy > dx
    }

    /// 핀치 한 단계 뒤의 카메라 → 목표 거리. 벌리면(factor > 1) 가까이, 오므리면 멀리. 씬을 만들 때 거리(base)의
    ///   0.25배~3배로 묶는다(너무 들어가 경로 안으로 빠지거나, 너무 멀어 점이 되지 않게). base가 0 이하면 현재 거리 기준.
    static func zoomedDistance(current: Float, pinchFactor: Float, base: Float) -> Float {
        guard current.isFinite, current > 0, pinchFactor.isFinite, pinchFactor > 0 else { return current }
        let reference = base > 0 ? base : current
        let desired = current / pinchFactor
        return min(max(desired, reference * 0.25), reference * 3)
    }
}

// MARK: - SceneKit Container

private struct SceneContainer: UIViewRepresentable {
    let samples: [DiveRouteSample]
    let showDepthProfile: Bool
    let progress: Double  // 0~1

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        // 2.2 (오너 결정 §17-3): 로그 상세의 세로 스크롤 안에 있는 420pt 씬이 수직 드래그를 전부 삼켜
        //   페이지를 스크롤할 수 없었다. 수직으로 시작한 한 손가락 드래그는 페이지에 양보한다(PageScrollFriendlySCNView).
        let view = PageScrollFriendlySCNView(frame: .zero, options: nil)
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false   // 2.2 (§17-3): 회전·확대는 PageScrollFriendlySCNView의 인식기가 같은 컨트롤러를 구동한다
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        view.backgroundColor = Underwater3DRouteView.sceneBackgroundColor
        view.antialiasingMode = .multisampling4X
        let scene = SCNScene()
        scene.background.contents = Underwater3DRouteView.sceneBackgroundColor
        view.scene = scene
        context.coordinator.scnView = view
        context.coordinator.buildScene(samples: samples, showDepthProfile: showDepthProfile)
        context.coordinator.updateProgress(progress)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        // 토글이 바뀌거나 sample 자체가 바뀌면 재빌드, 진행도만 바뀌면 가벼운 갱신
        let coord = context.coordinator
        if coord.lastSampleCount != samples.count || coord.lastShowDepthProfile != showDepthProfile {
            coord.buildScene(samples: samples, showDepthProfile: showDepthProfile)
        }
        coord.updateProgress(progress)
    }

    // MARK: - Coordinator (scene 상태 유지)

    final class Coordinator {
        weak var scnView: SCNView?

        var lastSampleCount: Int = -1
        var lastShowDepthProfile: Bool = true

        // 노드 참조
        private var pathPoints: [SCNVector3] = []
        /// v2.0.1 (감사 3라운드 F100): `pathPoints`와 같은 순서의 샘플 시각(초, 비감소).
        private var pathTimes: [Double] = []
        /// 재생 시간축의 끝 — 시계(`formatTime`)와 같은 `samples.last.t`.
        private var replayEndT: Int = 0
        private var pathNode: SCNNode?
        private var progressNode: SCNNode?
        private var diverMarker: SCNNode?
        private var endMarker: SCNNode?
        private var ribbonNode: SCNNode?

        func buildScene(samples: [DiveRouteSample], showDepthProfile: Bool) {
            guard let view = scnView, let scene = view.scene else { return }
            lastSampleCount = samples.count
            lastShowDepthProfile = showDepthProfile

            // 기존 콘텐츠 제거 (카메라 컨트롤은 SCNView가 유지)
            scene.rootNode.childNodes.forEach { $0.removeFromParentNode() }

            guard !samples.isEmpty else { return }

            // 좌표 정규화
            let dxs = samples.map(\.dx), dys = samples.map(\.dy)
            let centerX = (dxs.min()! + dxs.max()!) / 2
            let centerZ = (dys.min()! + dys.max()!) / 2
            let halfX = max(5, (dxs.max()! - dxs.min()!) / 2)
            let halfZ = max(5, (dys.max()! - dys.min()!) / 2)
            let maxDepth = max(1.0, samples.map(\.depth).max() ?? 1)

            // v5 (2026-05-28): 경로를 cylinder 튜브로 — 1px line 대비 시인성 대폭 향상.
            // segment 수 줄여서 cylinder 노드 부하 절감 (220개 = 6 radial × 220 ≈ 5K tri).
            let thinned = RouteReplayTimeline.downsample(samples, target: 220)
            // v2.0.1 (감사 3라운드 F100): 줄인 점마다 **실제 시각**을 함께 보관한다 — 인덱스는 시간이 아니다.
            pathTimes = RouteReplayTimeline.monotonicTimes(thinned)
            replayEndT = samples.last?.t ?? 0
            pathPoints = thinned.map { s in
                SCNVector3(Float(s.dx - centerX), Float(-s.depth), Float(-(s.dy - centerZ)))
            }

            // 1. 수심 프로필 ribbon — cyan tint로 깊이감 강조
            if showDepthProfile {
                let ribbon = buildDepthRibbon(points: pathPoints)
                ribbonNode = ribbon
                scene.rootNode.addChildNode(ribbon)
            } else {
                ribbonNode = nil
            }

            // 2. 경로 (전체 dim base — 진행 안 된 구간 표시용). 레거시 빨강 / Datum 중립 흰색(RoutePathPalette).
            let datum = UIRenewal.datumSurfaces
            let base = RoutePathPalette.baseLine(datum: datum)
            let baseLine = buildLine(points: pathPoints, color: base.color, emission: base.emission)
            pathNode = baseLine
            scene.rootNode.addChildNode(baseLine)

            // 3. 진행된 경로 — cylinder 튜브 (segment 노드 컨테이너).
            //    각 segment를 child node로 사전 빌드 → updateProgress가 isHidden만 토글 (60fps OK).
            //    Datum: segment마다 그 구간 평균 수심의 램프 색(다크 램프 — 씬은 모드와 관계없이 어둡다).
            let segmentDepths = RoutePathPalette.segmentDepths(thinned.map(\.depth))
            let progTube = buildTube(
                points: pathPoints,
                radius: 0.35,
                style: { i in RoutePathPalette.progressSegment(datum: datum, meanDepth: segmentDepths[safe: i] ?? 0) }
            )
            progTube.renderingOrder = 210
            progressNode = progTube
            scene.rootNode.addChildNode(progTube)

            // 4. 다이버 마커 — 더 크고 외부 ring으로 시인성 향상
            if let first = pathPoints.first {
                let marker = buildMarker(at: first,
                                          color: RoutePathPalette.diverMarker(datum: datum),
                                          radius: 2.2)
                marker.renderingOrder = 300
                diverMarker = marker
                scene.rootNode.addChildNode(marker)
            }

            // 5. 종료 마커 (어두운 점 — 다이브 종료 지점)
            if let last = pathPoints.last {
                let marker = buildMarker(at: last,
                                          color: UIColor(white: 0.15, alpha: 1),
                                          radius: 2.0)
                marker.renderingOrder = 300
                endMarker = marker
                scene.rootNode.addChildNode(marker)
            }

            // 6. 바닥 wireframe
            let groundY = -Float(maxDepth) - 2.0
            scene.rootNode.addChildNode(buildGroundWireframe(
                halfX: Float(halfX) * 1.2,
                halfZ: Float(halfZ) * 1.2,
                y: groundY
            ))

            // 7. 카메라
            let cameraNode = buildCamera(
                halfX: Float(halfX),
                halfZ: Float(halfZ),
                maxDepth: Float(maxDepth)
            )
            scene.rootNode.addChildNode(cameraNode)
            // 2.2 (§17-3): SceneKit 기본 카메라 컨트롤을 끄고 우리 인식기가 같은 컨트롤러를 구동한다 — 목표는 buildCamera가 보는 점.
            (view as? PageScrollFriendlySCNView)?.attachCameraController(
                camera: cameraNode, target: SCNVector3(0, -Float(maxDepth) / 2, 0))

            // 8. 라이트
            let lightNode = SCNNode()
            let light = SCNLight()
            light.type = .ambient
            light.intensity = 800
            lightNode.light = light
            scene.rootNode.addChildNode(lightNode)
        }

        func updateProgress(_ progress: Double) {
            guard !pathPoints.isEmpty else { return }
            // v2.0.1 (감사 3라운드 F100/F112/F117): 종전에는 `cutoff = (pathPoints.count - 1) × progress`,
            //   즉 **인덱스 비율**로 마커와 튜브를 놓았다. 시계는 시각 비율이라, 60분 넘는 다이브(워치가 앞부분을
            //   2초 간격으로 솎음)에서 둘이 최대 ~15분 어긋났다. 시계와 같은 목표 시각을 구하고 샘플 `t`에서 찾는다.
            guard pathTimes.count == pathPoints.count else { return }
            let target = RouteReplayTimeline.targetTime(progress: progress, lastSampleT: replayEndT)
            let at = RouteReplayTimeline.position(atTime: target, times: pathTimes)

            // 진행 튜브 — 목표 시각 이전에 시작한 segment까지 표시. child cylinder segment의 isHidden만 토글
            //   (geometry 재생성 없음, 60fps OK). segment i는 점 i → i+1 이다.
            if let progressNode = progressNode {
                for (i, child) in progressNode.childNodes.enumerated() {
                    child.isHidden = i >= at.index
                }
            }

            // 다이버 마커 — 목표 시각이 속한 두 점 사이를 시각 비율로 보간한 위치
            if let marker = diverMarker, let pos = RouteReplayTimeline.point(on: pathPoints, at: at) {
                marker.position = pos
            }

            // 끝 마커는 progress < 1일 때만 표시 (재생 중에는 가려도 됨)
            endMarker?.isHidden = progress < 0.999 ? true : false
        }

        // MARK: - Builders

        private func buildLine(points: [SCNVector3], color: UIColor, emission: UIColor) -> SCNNode {
            let geom = makeLineGeometry(points: points, color: color, emission: emission)
            return SCNNode(geometry: geom)
        }

        /// 경로 segment마다 SCNCylinder 노드 생성 — line primitive (1px) 대비 두께 확보.
        /// `style(i)`는 segment i(점 i → i+1)의 색 — 레거시는 모든 segment가 같은 빨강이다.
        private func buildTube(points: [SCNVector3], radius: CGFloat,
                               style: (Int) -> RoutePathPalette.Style) -> SCNNode {
            let container = SCNNode()
            guard points.count >= 2 else { return container }
            for i in 0..<(points.count - 1) {
                let st = style(i)
                let seg = makeCylinderBetween(points[i], points[i + 1],
                                              radius: radius, color: st.color, emission: st.emission)
                container.addChildNode(seg)
            }
            return container
        }

        /// 두 점 사이를 잇는 단일 cylinder node — y축 기본 정렬에서 segment 방향으로 회전
        private func makeCylinderBetween(_ a: SCNVector3, _ b: SCNVector3,
                                          radius: CGFloat,
                                          color: UIColor,
                                          emission: UIColor) -> SCNNode {
            let wx = b.x - a.x, wy = b.y - a.y, wz = b.z - a.z
            let length = sqrt(wx * wx + wy * wy + wz * wz)
            guard length > 0.0001 else { return SCNNode() }

            let cylinder = SCNCylinder(radius: radius, height: CGFloat(length))
            cylinder.radialSegmentCount = 6
            cylinder.heightSegmentCount = 1
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = color
            mat.emission.contents = emission
            mat.isDoubleSided = false
            cylinder.firstMaterial = mat

            let node = SCNNode(geometry: cylinder)
            node.position = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)

            let dx = wx / length, dy = wy / length, dz = wz / length
            // SCNCylinder의 기본 axis (0,1,0)를 (dx,dy,dz)로 회전
            if abs(dy - 1.0) < 0.0001 {
                // 이미 정렬
            } else if abs(dy + 1.0) < 0.0001 {
                node.eulerAngles = SCNVector3(Float.pi, 0, 0)
            } else {
                // axis = cross(up, dir) = (dz, 0, -dx) — y 성분은 항상 0
                let axisLen = sqrt(dz * dz + dx * dx)
                let angle = acos(dy)
                if axisLen > 0.0001 {
                    node.rotation = SCNVector4(dz / axisLen, 0, -dx / axisLen, angle)
                }
            }
            return node
        }

        private func makeLineGeometry(points: [SCNVector3], color: UIColor, emission: UIColor) -> SCNGeometry {
            let source = SCNGeometrySource(vertices: points)
            var indices: [Int32] = []
            for i in 0..<(points.count - 1) {
                indices.append(Int32(i)); indices.append(Int32(i + 1))
            }
            let element = SCNGeometryElement(indices: indices, primitiveType: .line)
            let geom = SCNGeometry(sources: [source], elements: [element])

            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = color
            mat.emission.contents = emission
            mat.writesToDepthBuffer = false
            mat.readsFromDepthBuffer = false
            mat.isDoubleSided = true
            geom.firstMaterial = mat
            return geom
        }

        private func buildDepthRibbon(points: [SCNVector3]) -> SCNNode {
            guard points.count >= 2 else { return SCNNode() }
            var verts: [SCNVector3] = []
            for p in points {
                verts.append(SCNVector3(p.x, 0, p.z))
                verts.append(SCNVector3(p.x, p.y, p.z))
            }
            var indices: [Int32] = []
            for i in 0..<(points.count - 1) {
                let base = Int32(i * 2)
                indices.append(base);     indices.append(base + 1); indices.append(base + 2)
                indices.append(base + 1); indices.append(base + 3); indices.append(base + 2)
            }
            let source = SCNGeometrySource(vertices: verts)
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let geom = SCNGeometry(sources: [source], elements: [element])
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            // v5: 흰색 alpha 0.18 → cyan tint alpha 0.25 — 깊이감 + 시인성
            mat.diffuse.contents = UIColor(red: 0.40, green: 0.75, blue: 0.95, alpha: 0.25)
            mat.isDoubleSided = true
            mat.writesToDepthBuffer = false
            geom.firstMaterial = mat
            let node = SCNNode(geometry: geom)
            node.renderingOrder = 100
            return node
        }

        private func buildMarker(at position: SCNVector3, color: UIColor, radius: CGFloat) -> SCNNode {
            let sphere = SCNSphere(radius: radius)
            sphere.segmentCount = 20
            let mat = SCNMaterial()
            mat.diffuse.contents = color
            mat.emission.contents = color.withAlphaComponent(0.4)
            mat.lightingModel = .blinn
            sphere.firstMaterial = mat
            let node = SCNNode(geometry: sphere)
            node.position = position
            return node
        }

        private func buildGroundWireframe(halfX: Float, halfZ: Float, y: Float) -> SCNNode {
            // v5: 4 corner 사각형 → 6×6 grid + outer border. 공간감 강화.
            var vertices: [SCNVector3] = []
            var indices: [Int32] = []
            let divisions: Int = 6

            // 가로선 (z축 따라)
            for i in 0...divisions {
                let t = Float(i) / Float(divisions)
                let z = -halfZ + t * (2 * halfZ)
                let idx = Int32(vertices.count)
                vertices.append(SCNVector3(-halfX, y, z))
                vertices.append(SCNVector3( halfX, y, z))
                indices.append(idx); indices.append(idx + 1)
            }
            // 세로선 (x축 따라)
            for i in 0...divisions {
                let t = Float(i) / Float(divisions)
                let x = -halfX + t * (2 * halfX)
                let idx = Int32(vertices.count)
                vertices.append(SCNVector3(x, y, -halfZ))
                vertices.append(SCNVector3(x, y,  halfZ))
                indices.append(idx); indices.append(idx + 1)
            }

            let source = SCNGeometrySource(vertices: vertices)
            let element = SCNGeometryElement(indices: indices, primitiveType: .line)
            let geom = SCNGeometry(sources: [source], elements: [element])
            let mat = SCNMaterial()
            mat.diffuse.contents = UIColor(red: 0.45, green: 0.75, blue: 0.95, alpha: 0.55)
            mat.emission.contents = UIColor(red: 0.45, green: 0.75, blue: 0.95, alpha: 0.4)
            mat.lightingModel = .constant
            mat.writesToDepthBuffer = false
            geom.firstMaterial = mat
            return SCNNode(geometry: geom)
        }

        private func buildCamera(halfX: Float, halfZ: Float, maxDepth: Float) -> SCNNode {
            let camera = SCNCamera()
            camera.zNear = 0.5
            camera.zFar = 3000
            camera.fieldOfView = CGFloat(RouteCameraFraming.fieldOfViewDegrees)
            // v2.0 (2026-09): 세로 화면에서 경로가 좌우로 잘렸다. SceneKit 기본값(.automatic)은
            //   시야각을 **세로**에 적용하므로, 402×874 같은 세로 화면의 가로 시야각은 45°가 아니라
            //   ~21°로 좁아진다. 거리는 경로의 가로 폭을 기준으로 잡혀 있는데 실제로 담기는 폭은
            //   그보다 훨씬 좁아, 넓게 이동한 다이빙일수록 양끝이 잘렸다(실측: 좌·우 여백 0.0%).
            //   시야각을 가로에 고정해 거리 계산과 실제 프레이밍이 같은 축을 보게 한다.
            camera.projectionDirection = .horizontal

            let node = SCNNode()
            node.camera = camera
            let dist = RouteCameraFraming.distance(halfX: halfX, halfZ: halfZ, maxDepth: maxDepth)
            node.position = RouteCameraFraming.position(distance: dist, maxDepth: maxDepth)
            node.look(at: SCNVector3(0, -maxDepth / 2, 0))
            return node
        }
    }
}


// MARK: - 경로 색 (순수 계산 — 테스트 대상)

/// 3D 경로의 색. 레거시 값은 원문 그대로(플래그 OFF면 바이트 단위로 같은 씬), Datum은 수심 램프 + 중립.
///
/// Datum(오너 결정 2026-09-27 §1.3): "3D 경로 빨강 → 액센트 또는 중립". 빨간 경로와 빨간 공은 경고처럼 읽혔다 —
///   이 화면에서 빨강이 말할 안전 상태는 없다. 제안서의 수심 램프(0 · 6 · 18 · 30 · 40+ m, OKLab)는 깊을수록 색상각이
///   인디고·바이올렛으로 옮겨 가고 빨강으로 넘어가지 않으므로, 경로의 색이 그 지점의 수심을 말하게 된다.
///   씬 배경은 모드와 관계없이 어두우므로 다크 램프만 쓴다. 다이버 마커는 흰색 — 램프 어디에 놓여도 구분된다.
enum RoutePathPalette {
    struct Style: Equatable {
        let color: UIColor
        let emission: UIColor
    }

    static func baseLine(datum: Bool) -> Style {
        datum
            ? Style(color: UIColor(white: 1.0, alpha: 0.30), emission: UIColor(white: 1.0, alpha: 0.12))
            : Style(color: UIColor(red: 1.0, green: 0.35, blue: 0.35, alpha: 0.45),
                    emission: UIColor(red: 1.0, green: 0.30, blue: 0.30, alpha: 0.2))
    }

    static func progressSegment(datum: Bool, meanDepth: Double) -> Style {
        guard datum else {
            return Style(color: UIColor(red: 1.0, green: 0.22, blue: 0.22, alpha: 1.0),
                         emission: UIColor(red: 1.0, green: 0.10, blue: 0.10, alpha: 0.55))
        }
        let c = Datum.Ramp.depthRGB(meters: meanDepth, dark: true)
        let ui = UIColor(red: c.r, green: c.g, blue: c.b, alpha: 1.0)
        return Style(color: ui, emission: ui.withAlphaComponent(0.45))
    }

    static func diverMarker(datum: Bool) -> UIColor {
        datum ? UIColor.white : UIColor(red: 1.0, green: 0.25, blue: 0.25, alpha: 1)
    }

    /// segment i(점 i → i+1)의 평균 수심. 점이 2개 미만이면 빈 배열.
    static func segmentDepths(_ depths: [Double]) -> [Double] {
        guard depths.count >= 2 else { return [] }
        return (0..<(depths.count - 1)).map { (depths[$0] + depths[$0 + 1]) / 2 }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - 재생 시간축 (순수 계산 — 테스트 대상)

/// 3D 재생의 다이버 마커·진행 튜브·시계·VoiceOver 값이 공유하는 **하나의 시간축**.
///
/// v2.0.1 (감사 3라운드 F100/F112/F117): 마커와 진행 튜브는 `pathPoints`의 **인덱스 비율**로,
///   시계와 접근성 값은 `samples.last.t × progress`(**초**)로 계산돼 서로 다른 축을 썼다.
///   샘플 간격이 고르면 둘이 같지만, 워치 `RouteEstimator`는 샘플이 3600개를 넘으면 전체를 2개 중
///   1개로 솎고 다시 1 Hz로 쌓는다. 그래서 60분을 넘는 다이브는 앞부분 2초·뒷부분 1초 간격이 섞이고
///   (120분을 넘으면 4·2·1초), AOD로 1 Hz 타이머가 멈춘 구간도 샘플 하나가 여러 초를 떠안는다.
///   90분 다이브에서 진행 바를 가운데 두면 시계는 44:59인데 마커는 60:08 지점이었다(약 15분 차이).
///   재생 속도(`tick`)는 시간 기준이라 마커가 앞부분에서 표시된 배속보다 빨리 움직이기도 했다.
///   이제 목표 시각을 먼저 정하고, 각 샘플의 `t`에서 그 시각이 속한 구간을 찾아 보간한다.
///   `RouteTimeAxisTests`가 워치 솎음 규칙을 재현한 비균일 샘플로 이 계약을 고정한다.
enum RouteReplayTimeline {
    /// 목표 시각이 속한 구간 — `index`번째 점과 그다음 점 사이의 `fraction`(0…1) 지점.
    struct Position: Equatable {
        let index: Int
        let fraction: Double
    }

    /// 진행도(0…1)를 시각(초)으로. 축은 0 … 마지막 샘플의 `t` — `tick`의 재생 속도와 같은 정의다.
    static func targetTime(progress: Double, lastSampleT: Int) -> Double {
        guard progress.isFinite else { return 0 }
        return Double(max(0, lastSampleT)) * max(0, min(1, progress))
    }

    /// 화면 시계(MM:SS)와 VoiceOver 값에 쓰는 초 — 마커와 같은 목표 시각의 정수부.
    static func clockSeconds(progress: Double, lastSampleT: Int) -> Int {
        Int(targetTime(progress: progress, lastSampleT: lastSampleT))
    }

    /// 샘플 시각을 비감소 수열로 만든다. `t`는 벽시계 경과 초라 기기 시계가 조정되면 뒤로 갈 수 있고,
    /// `position(atTime:times:)`의 이진 탐색은 정렬을 전제한다.
    static func monotonicTimes(_ samples: [DiveRouteSample]) -> [Double] {
        var times: [Double] = []
        times.reserveCapacity(samples.count)
        var running = -Double.infinity
        for s in samples {
            running = max(running, Double(s.t))
            times.append(running)
        }
        return times
    }

    /// `target` 시각이 속한 구간(`t ≤ target`인 마지막 점과 그다음 점 사이). `times`는 비감소여야 한다.
    /// 첫 점보다 이르면 첫 점, 마지막 점 이후면 마지막 점에 멈춘다.
    static func position(atTime target: Double, times: [Double]) -> Position {
        guard let first = times.first, target > first else { return Position(index: 0, fraction: 0) }
        var lo = 0
        var hi = times.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if times[mid] <= target { lo = mid } else { hi = mid - 1 }
        }
        guard lo < times.count - 1 else { return Position(index: lo, fraction: 0) }
        let span = times[lo + 1] - times[lo]
        guard span > 0 else { return Position(index: lo, fraction: 0) }
        return Position(index: lo, fraction: min(1, max(0, (target - times[lo]) / span)))
    }

    /// 구간 위치를 다시 시각(초)으로 — 마커가 실제로 놓인 시각.
    static func time(at position: Position, times: [Double]) -> Double {
        guard !times.isEmpty else { return 0 }
        let i = max(0, min(position.index, times.count - 1))
        guard i < times.count - 1 else { return times[i] }
        return times[i] + (times[i + 1] - times[i]) * position.fraction
    }

    /// 구간 위치의 3D 좌표(두 점 사이 선형 보간). 다이버 마커가 이 좌표에 놓인다.
    static func point(on points: [SCNVector3], at position: Position) -> SCNVector3? {
        guard !points.isEmpty else { return nil }
        let i = max(0, min(position.index, points.count - 1))
        let a = points[i]
        let b = points[min(i + 1, points.count - 1)]
        let f = Float(position.fraction)
        return SCNVector3(a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.z + (b.z - a.z) * f)
    }

    /// 튜브 segment 수를 줄이는 인덱스 균등 추출(마지막 샘플 보존). 이 함수는 시간축을 복원하지 않는다 —
    /// 줄인 점도 각자의 `t`를 그대로 가지므로, 위치는 반드시 `position(atTime:times:)`로 찾는다.
    /// (v2.0.1: Coordinator의 private 함수를 동작 그대로 옮겼다.)
    static func downsample(_ array: [DiveRouteSample], target: Int) -> [DiveRouteSample] {
        guard array.count > target else { return array }
        let stride = array.count / max(1, target)
        var result: [DiveRouteSample] = []
        result.reserveCapacity(target + 2)
        for i in Swift.stride(from: 0, to: array.count, by: max(1, stride)) {
            result.append(array[i])
        }
        if let last = array.last, result.last?.t != last.t {
            result.append(last)
        }
        return result
    }
}

// MARK: - 카메라 프레이밍 (순수 계산 — 테스트 대상)

/// 3D 경로 카메라의 거리·위치 계산.
///
/// v2.0 (2026-09): 종전에는 `half * 2.4 + maxDepth * 0.8 + 12` 같은 상수 조합이었다.
///   시야각이 어느 축에 적용되는지와 무관한 값이라 화면 비율이 바뀌면 곧바로 어긋났고,
///   세로 화면에서 경로가 좌우로 잘렸다. 이제 "가로 시야각에 담아야 하는 반경"에서 역산한다.
///   뷰 바깥의 순수 함수로 둔 이유는 `RouteCameraFramingTests`가 잘림 여부를 직접 검사하기 위해서다.
enum RouteCameraFraming {
    static let fieldOfViewDegrees: Float = 45
    /// 담을 반경에 두는 여백.
    ///
    /// 기하 계산(대각 반경 / tan(시야각/2))만으로는 부족하다 — 원근 때문에 카메라에 가까운 쪽
    /// 경로점은 중심 깊이 기준으로 잡은 각도보다 더 크게 벌어진다. 1.05로 두면 실측 좌측 여백이
    /// 0.0%, 즉 경로 끝이 프레임에 닿는다(캡처로 확인). 1.18이 실측 6~8% 여백을 남긴다.
    static let margin: Float = 1.18

    /// 카메라 위치의 방향 성분. y는 거리 비례분(0.45)과 수심 비례분(0.3)의 합이다.
    static let dirX: Float = 0.55
    static let dirY: Float = 0.45
    static let dirZ: Float = 0.85
    static let depthLift: Float = 0.3

    static func position(distance d: Float, maxDepth: Float) -> SCNVector3 {
        SCNVector3(d * dirX, d * dirY + maxDepth * depthLift, d * dirZ)
    }

    /// 카메라에서 look-at 지점(0, -maxDepth/2, 0)까지의 실제 거리.
    /// `distance`가 돌려주는 값은 위치 벡터의 **스케일**이지 카메라 거리가 아니다 — 둘을 혼동하면
    /// 여백 계산이 통째로 어긋난다.
    static func cameraDistance(scale d: Float, maxDepth: Float) -> Float {
        let p = position(distance: d, maxDepth: maxDepth)
        let dy = p.y - (-maxDepth / 2)
        return (p.x * p.x + dy * dy + p.z * p.z).squareRoot()
    }

    /// 그 거리에서 가로 시야각에 담기는 반경.
    static func visibleRadius(cameraDistance: Float) -> Float {
        cameraDistance * tan(fieldOfViewDegrees / 2 * .pi / 180)
    }

    /// 담아야 하는 반경 — 수평 대각 반경과, 가로 기준으로 환산한 수심 중 큰 쪽.
    /// 세로는 화면이 길어 여유가 있으므로 0.6 가중치를 준다.
    static func requiredRadius(halfX: Float, halfZ: Float, maxDepth: Float) -> Float {
        let planar = (halfX * halfX + halfZ * halfZ).squareRoot()
        let vertical = (maxDepth / 2 + 2) * 0.6
        return max(planar, vertical)
    }

    /// 위치 벡터의 스케일. `cameraDistance(scale:maxDepth:)`가 목표 거리와 같아지는 값을 정확히 푼다
    /// (근사 배수를 쓰면 수심이 큰 경로에서 어긋난다).
    static func distance(halfX: Float, halfZ: Float, maxDepth: Float) -> Float {
        let target = requiredRadius(halfX: halfX, halfZ: halfZ, maxDepth: maxDepth)
            * margin / tan(fieldOfViewDegrees / 2 * .pi / 180)
        // cameraDistance² = a·d² + b·d + c  형태로 전개해 d에 대해 푼다.
        let lift = maxDepth * depthLift + maxDepth / 2
        let a = dirX * dirX + dirY * dirY + dirZ * dirZ
        let b = 2 * dirY * lift
        let c = lift * lift - target * target
        let disc = b * b - 4 * a * c
        guard disc > 0 else { return target }        // 도달 불가한 입력 — 보수적으로 목표 거리 그대로
        return max(1, (-b + disc.squareRoot()) / (2 * a))
    }
}

#endif
