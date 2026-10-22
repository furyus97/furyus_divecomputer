import SwiftUI
import MapKit

#if os(watchOS)

// MARK: - Map Thumbnail View

struct MapThumbnailView: View {
    let entryLatitude: Double
    let entryLongitude: Double
    let exitLatitude: Double?
    let exitLongitude: Double?
    let locationName: String?

    @State private var showFullMap = false

    private let cardBg = DiveColors.v5Card
    private let cardRadius: CGFloat = DiveSpacing.v5CardRadius
    /// 2.3 Datum (§1.1): 플래그가 켜지면 보드 블루 #4BA3EC, 꺼지면 종전 브랜드 시안.
    private var brandCyan: Color { DatumWatchPalette.accent(legacy: Color(red: 0.20, green: 0.77, blue: 0.82)) }
    private let labelColor = DiveColors.v5LabelGray

    private var entryCoord: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: entryLatitude, longitude: entryLongitude)
    }

    private var exitCoord: CLLocationCoordinate2D? {
        guard let lat = exitLatitude, let lon = exitLongitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private var mapRegion: MKCoordinateRegion {
        let center = entryCoord
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DiveSpacing.v5CardPadding) {
            // Label
            HStack(spacing: DiveSpacing.xs) {
                Image(systemName: "mappin.circle.fill")
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(brandCyan)
                Text("map.dive_location".localized)
                    .font(DiveTypography.Watch.label)
                    .foregroundColor(labelColor)
                    .tracking(1)
            }

            // Map Thumbnail
            Button(action: { showFullMap = true }) {
                Map(initialPosition: .region(mapRegion)) {
                    Annotation("log.entry".localized, coordinate: entryCoord) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(DiveTypography.Watch.unit)
                            .foregroundColor(DiveColors.v5AccentGreen)
                    }
                    if let exit = exitCoord {
                        Annotation("log.exit".localized, coordinate: exit) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(DiveTypography.Watch.unit)
                                .foregroundColor(DiveColors.v5AccentOrange)
                        }
                    }
                }
                .mapStyle(.imagery)
                .frame(height: 80)
                .clipShape(RoundedRectangle(cornerRadius: DiveSpacing.v5CardRadius - 2))
                .allowsHitTesting(false)
            }
            .buttonStyle(.plain)

            if let name = locationName {
                Text(name)
                    .font(DiveTypography.Watch.caption)
                    .foregroundColor(brandCyan)
                    .lineLimit(1)
            }
        }
        .padding(DiveSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: cardRadius)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius)
                        .stroke(Color(white: 0.15), lineWidth: 1)
                )
        )
        .sheet(isPresented: $showFullMap) {
            DiveFullMapView(
                entryCoord: entryCoord,
                exitCoord: exitCoord,
                locationName: locationName
            )
        }
    }
}

// MARK: - Full Map View

struct DiveFullMapView: View {
    let entryCoord: CLLocationCoordinate2D
    let exitCoord: CLLocationCoordinate2D?
    let locationName: String?

    private var region: MKCoordinateRegion {
        MKCoordinateRegion(
            center: entryCoord,
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        )
    }

    var body: some View {
        Map(initialPosition: .region(region)) {
            Annotation("log.entry".localized, coordinate: entryCoord) {
                VStack(spacing: 2) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(DiveTypography.Watch.secondaryValue)
                        .foregroundColor(DiveColors.v5AccentGreen)
                    Text("map.in".localized)
                        .font(DiveTypography.Watch.micro)
                        .foregroundColor(DiveColors.v5AccentGreen)
                }
            }
            if let exit = exitCoord {
                Annotation("log.exit".localized, coordinate: exit) {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(DiveTypography.Watch.secondaryValue)
                            .foregroundColor(DiveColors.v5AccentOrange)
                        Text("map.out".localized)
                            .font(DiveTypography.Watch.micro)
                            .foregroundColor(DiveColors.v5AccentOrange)
                    }
                }
            }
        }
        .mapStyle(.imagery)
        .navigationTitle(locationName ?? "map.dive_location".localized)   // v2.1 전체 점검: 영어 대체값 → 같은 파일의 기존 키
    }
}

#endif
