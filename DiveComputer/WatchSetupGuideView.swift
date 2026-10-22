import SwiftUI

struct WatchSetupGuideView: View {
    /// 워치 설정(마이) 안으로 푸시될 때만 true — 투데이·첫 실행의 시트에는 탭 바가 없다. 기본값은 시트 쪽(아래 여백 그대로).
    var pushedUnderTabBar = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DiveSpacing.xl) {
                introHeader
                step1Card
                step2Card
                calloutCard
            }
            .padding(.horizontal, DiveSpacing.xxl)
            .padding(.top, DiveSpacing.lg)
            // Datum 하단 여백(추가 결정 5, 리뷰 2026-09-28): 탭 바 아래로 푸시됐을 때만 기존 커스텀 바가 덮던 몫을 뺀다.
            .padding(.bottom, TabBarBottomClearance.bottomPadding(legacy: DiveSpacing.lg, systemTabBar: pushedUnderTabBar && UIRenewal.usesSystemTabBar))
        }
        .background(DiveColors.iphoneBg.ignoresSafeArea())
        .navigationTitle(Text("settings.watch_setup_title".localized))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Intro

    private var introHeader: some View {
        HStack(spacing: DiveSpacing.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(DiveColors.statCyan.opacity(0.15))
                    .frame(width: 56, height: 56)
                Image(systemName: "applewatch.side.right")
                    .font(.title)
                    .foregroundColor(DiveColors.statCyan)
            }
            Text("watch_setup.intro".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .premiumCard(.medium)
    }

    // MARK: - STEP 1 — Permissions

    private var step1Card: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            stepTag(text: "watch_setup.step1.tag".localized, color: DiveColors.statCyan)

            Text("watch_setup.step1.title".localized)
                .font(DiveTypography.Phone.cardTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Text("watch_setup.step1.desc".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)

            permissionsIllustration

            VStack(spacing: DiveSpacing.sm) {
                // v1.1.4 (2026-07 리뷰): 권한 아이콘 pink/green/blue(무지개) → 중립 글리프(고유 아이콘으로 구분, 색은 통일).
                permissionRow(
                    icon: "heart.fill", color: DiveColors.iphoneLabelSecondary,
                    title: "watch_setup.step1.permission.health".localized,
                    desc: "watch_setup.step1.permission.health_desc".localized
                )
                permissionRow(
                    icon: "figure.walk.motion", color: DiveColors.iphoneLabelSecondary,
                    title: "watch_setup.step1.permission.motion".localized,
                    desc: "watch_setup.step1.permission.motion_desc".localized
                )
                permissionRow(
                    icon: "location.fill", color: DiveColors.iphoneLabelSecondary,
                    title: "watch_setup.step1.permission.location".localized,
                    desc: "watch_setup.step1.permission.location_desc".localized
                )
                // v1.1.2 (2026-06): '알림' 권한 행 제거 — 워치는 감압/안전정지 경고를 알림(UNUserNotificationCenter)이 아닌
                // 햅틱(AlarmEngine.hapticQueue / WKInterfaceDevice.play)으로 전달하며, 워치 앱은 알림 권한을 요청하지 않는다.
                // 워치가 실제 요청하는 권한은 HealthKit·동작/피트니스(CoreMotion)·위치 3가지뿐이므로 목록을 일치시킴.
            }

            hintBox(text: "watch_setup.step1.hint".localized, icon: "info.circle")
        }
        .premiumCard(.medium)
    }

    // 권한 다이얼로그 미니어처 (Watch 화면 안에 권한 요청)
    private var permissionsIllustration: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .fill(Color.black)
                .frame(maxWidth: 220)
                .frame(height: 130)
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1)
                )

            VStack(spacing: DiveSpacing.sm) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 22))
                    .foregroundColor(DiveColors.statCyan)
                Text("watch_setup.step1.dialog_title".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                HStack(spacing: DiveSpacing.sm) {
                    Text("watch_setup.step1.dialog_deny".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(.white.opacity(0.6))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .padding(.horizontal, DiveSpacing.sm)
                        .padding(.vertical, DiveSpacing.xs)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                    Text("watch_setup.step1.dialog_allow".localized)
                        .font(DiveTypography.Phone.caption)
                        .foregroundColor(.black)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .padding(.horizontal, DiveSpacing.sm)
                        .padding(.vertical, DiveSpacing.xs)
                        .background(DiveColors.statCyan)
                        .clipShape(Capsule())
                }
                .padding(.top, DiveSpacing.xxs)
                .padding(.horizontal, DiveSpacing.sm)
            }
            .frame(maxWidth: 200)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(DiveSpacing.md)
        .background(DiveColors.iphoneElevated)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
    }

    // MARK: - STEP 2 — Action Button

    private var step2Card: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.lg) {
            stepTag(text: "watch_setup.step2.tag".localized, color: DiveColors.statCyan)

            Text("watch_setup.step2.title".localized)
                .font(DiveTypography.Phone.cardTitle)
                .foregroundColor(DiveColors.iphoneLabelPrimary)

            Text("watch_setup.step2.desc".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)

            actionButtonIllustration

            VStack(alignment: .leading, spacing: DiveSpacing.sm) {
                Text("watch_setup.step2.subtitle".localized)
                    .font(DiveTypography.Phone.sectionHeader)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)

                stepRow(num: 1, text: "watch_setup.step2.s1".localized)
                stepRow(num: 2, text: "watch_setup.step2.s2".localized)
                stepRow(num: 3, text: "watch_setup.step2.s3".localized)
                stepRow(num: 4, text: "watch_setup.step2.s4".localized)
            }

            HStack(spacing: DiveSpacing.md) {
                Image(systemName: "applewatch")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                VStack(alignment: .leading, spacing: DiveSpacing.xs) {
                    Text("watch_setup.step2.alt_title".localized)
                        .font(DiveTypography.Phone.sectionHeader)
                        .foregroundColor(DiveColors.iphoneLabelSecondary)
                    Text("watch_setup.step2.alt_desc".localized)
                        .font(DiveTypography.Phone.body)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(DiveSpacing.md)
            .background(DiveColors.iphoneElevated)
            .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))

            Text("watch_setup.step2.result".localized)
                .font(DiveTypography.Phone.caption)
                .italic()
                .foregroundColor(DiveColors.iphoneLabelTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .premiumCard(.medium)
    }

    // Apple Watch + Action Button 다이어그램 (ViewThatFits로 좁은 화면 자동 vertical)
    private var actionButtonIllustration: some View {
        ViewThatFits(in: .horizontal) {
            actionButtonIllustration(horizontal: true)
            actionButtonIllustration(horizontal: false)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DiveSpacing.xs)
    }

    private func actionButtonIllustration(horizontal: Bool) -> some View {
        let layout: AnyLayout = horizontal
            ? AnyLayout(HStackLayout(spacing: DiveSpacing.lg))
            : AnyLayout(VStackLayout(spacing: DiveSpacing.md))

        return layout {
            watchBodyDiagram

            VStack(alignment: horizontal ? .leading : .center, spacing: DiveSpacing.sm) {
                HStack(spacing: DiveSpacing.xs) {
                    Image(systemName: horizontal ? "arrow.left" : "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.orange)
                    Text("watch_setup.step2.illust_button".localized)
                        .font(DiveTypography.Phone.label)
                        .foregroundColor(DiveColors.iphoneLabelPrimary)
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                }
                Text("watch_setup.step2.illust_assign".localized)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelSecondary)
                    .multilineTextAlignment(horizontal ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if horizontal { Spacer(minLength: 0) }
        }
    }

    private var watchBodyDiagram: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .fill(Color.black)
                .frame(width: 110, height: 140)
                .overlay(
                    RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                        .stroke(DiveColors.iphoneCardBorder, lineWidth: 1.5)
                )

            VStack(spacing: DiveSpacing.xs) {
                Image(systemName: "water.waves")
                    .font(.system(size: 20))
                    .foregroundColor(DiveColors.statCyan.opacity(0.7))
                Text("DIVE")
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                Text("CORE")
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .foregroundColor(DiveColors.statCyan)
            }

            Capsule()
                .fill(Color.gray.opacity(0.7))
                .frame(width: 5, height: 16)
                .offset(x: 56, y: -28)

            ZStack {
                Circle()
                    .stroke(Color.orange.opacity(0.4), lineWidth: 1.5)
                    .frame(width: 26, height: 26)
                Capsule()
                    .fill(Color.orange)
                    .frame(width: 5, height: 22)
            }
            .offset(x: -56, y: 4)
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.iphoneElevated)
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
    }

    // MARK: - Callout

    private var calloutCard: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.sm) {
            HStack(spacing: DiveSpacing.sm) {
                Image(systemName: "lightbulb.fill")
                    .foregroundColor(DiveColors.statCyan)
                Text("watch_setup.callout.title".localized)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
            }
            Text("watch_setup.callout.body".localized)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DiveSpacing.lg)
        .background(DiveColors.statCyan.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DiveColors.cardRadius)
                .stroke(DiveColors.statCyan.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Helpers

    // v1.1.4: 흰 글자 배지는 대비 보장 토큰(accentProminent, 흰 글자 AA)으로 채움 — statCyan 채움은 흰 글자 대비 미달.
    private func stepTag(text: String, color: Color) -> some View {
        Text(text)
            .font(DiveTypography.Phone.label)
            .foregroundColor(.white)
            .padding(.horizontal, DiveSpacing.sm)
            .padding(.vertical, DiveSpacing.xs)
            .background(DiveColors.accentProminent)
            .clipShape(Capsule())
    }

    private func permissionRow(icon: String, color: Color, title: String, desc: String) -> some View {
        HStack(spacing: DiveSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm)
                    .fill(color.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.callout.weight(.semibold))
                    .foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: DiveSpacing.xxs) {
                Text(title)
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.iphoneLabelPrimary)
                Text(desc)
                    .font(DiveTypography.Phone.caption)
                    .foregroundColor(DiveColors.iphoneLabelTertiary)
            }
            Spacer(minLength: 0)
        }
    }

    private func stepRow(num: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: DiveSpacing.md) {
            ZStack {
                Circle()
                    .fill(DiveColors.statCyan.opacity(0.2))
                    .frame(width: 24, height: 24)
                Text("\(num)")
                    .font(DiveTypography.Phone.label)
                    .foregroundColor(DiveColors.statCyan)
            }
            Text(text)
                .font(DiveTypography.Phone.body)
                .foregroundColor(DiveColors.iphoneLabelPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func hintBox(text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: DiveSpacing.sm) {
            Image(systemName: icon)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.statCyan)
                .padding(.top, 1)
            Text(text)
                .font(DiveTypography.Phone.caption)
                .foregroundColor(DiveColors.iphoneLabelSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(DiveSpacing.md)
        .background(DiveColors.statCyan.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DiveColors.cardRadiusSm))
    }
}
