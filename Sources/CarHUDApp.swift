swift
import SwiftUI
import CoreLocation
import Combine

@main
struct CarHUDApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}

enum HUDTheme: String, CaseIterable, Identifiable {
    case green = "Green"
    case cyan = "Cyan"
    case amber = "Amber"
    case white = "White"

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .green: return Color(red: 0.1, green: 1.0, blue: 0.3)
        case .cyan: return Color(red: 0.0, green: 0.9, blue: 1.0)
        case .amber: return Color(red: 1.0, green: 0.72, blue: 0.0)
        case .white: return .white
        }
    }
}

@MainActor
class HUDLocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    @Published var speedKmh: Int = 0
    @Published var headingDegrees: Double = 0
    @Published var tripDistanceKm: Double = 0.0
    @Published var gpsAccuracy: String = "Searching GPS..."

    private var lastLocation: CLLocation?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            manager.startUpdatingHeading()
        }
    }

    func resetTrip() {
        tripDistanceKm = 0.0
        lastLocation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
                manager.startUpdatingLocation()
                manager.startUpdatingHeading()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            guard location.horizontalAccuracy >= 0 && location.horizontalAccuracy < 50 else {
                self.gpsAccuracy = "Weak GPS"
                return
            }
            self.gpsAccuracy = "GPS Ready (±\(Int(location.horizontalAccuracy))m)"

            let rawSpeed = max(0, location.speed) * 3.6
            self.speedKmh = rawSpeed < 2.0 ? 0 : Int(rawSpeed.rounded())

            if let last = self.lastLocation {
                let deltaMeters = location.distance(from: last)
                if deltaMeters > 1.5 && deltaMeters < 200 {
                    self.tripDistanceKm += (deltaMeters / 1000.0)
                }
            }
            self.lastLocation = location
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        Task { @MainActor in
            self.headingDegrees = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        }
    }

    var cardinalDirection: String {
        let directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let index = Int((headingDegrees + 22.5) / 45.0) & 7
        return directions[index]
    }
}

struct ContentView: View {
    @StateObject private var locationManager = HUDLocationManager()

    @AppStorage("isMirrored") private var isMirrored: Bool = false
    @AppStorage("selectedTheme") private var selectedThemeRaw: String = HUDTheme.green.rawValue
    @AppStorage("speedLimitKmh") private var speedLimitKmh: Int = 100

    @State private var brightness: Double = 1.0
    @State private var showControls: Bool = true
    @State private var flashToggle: Bool = false
    @State private var currentTime = Date()

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var selectedTheme: HUDTheme {
        HUDTheme(rawValue: selectedThemeRaw) ?? .green
    }

    private var isOverSpeedLimit: Bool {
        locationManager.speedKmh > speedLimitKmh
    }

    private var activeColor: Color {
        if isOverSpeedLimit {
            return flashToggle ? .red : selectedTheme.color
        }
        return selectedTheme.color
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                HStack(spacing: 40) {
                    HUDMetricBox(
                        title: "HEADING",
                        value: "\(locationManager.cardinalDirection) \(Int(locationManager.headingDegrees))°",
                        color: activeColor
                    )
                    HUDMetricBox(
                        title: "TIME",
                        value: currentTime.formatted(date: .omitted, time: .shortened),
                        color: activeColor
                    )
                    HUDMetricBox(
                        title: "TRIP",
                        value: String(format: "%.1f km", locationManager.tripDistanceKm),
                        color: activeColor
                    )
                }
                .padding(.top, 30)

                Spacer()

                VStack(spacing: -10) {
                    Text("\(locationManager.speedKmh)")
                        .font(.system(size: 240, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(activeColor)
                        .shadow(color: activeColor.opacity(0.45), radius: 18)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)

                    HStack(spacing: 16) {
                        Text("KM/H")
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                            .tracking(4)

                        if isOverSpeedLimit {
                            Text("• LIMIT \(speedLimitKmh) EXCEEDED")
                                .font(.system(size: 26, weight: .black, design: .rounded))
                        }
                    }
                    .foregroundStyle(activeColor)
                }

                Spacer()

                Text(locationManager.gpsAccuracy)
                    .font(.system(size: 16, weight: .medium, design: .monospaced))
                    .foregroundStyle(activeColor.opacity(0.6))
                    .padding(.bottom, showControls ? 110 : 25)
            }
            .padding(.horizontal, 32)
            .scaleEffect(x: isMirrored ? -1 : 1, y: 1)

            VStack {
                Spacer()
                if showControls {
                    controlPanel
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                showControls.toggle()
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            brightness = Double(UIScreen.main.brightness)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onReceive(timer) { now in
            currentTime = now
            if isOverSpeedLimit {
                flashToggle.toggle()
            } else {
                flashToggle = false
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }

    private var controlPanel: some View {
        HStack(spacing: 20) {
            Button {
                withAnimation(.spring(response: 0.25)) {
                    isMirrored.toggle()
                }
            } label: {
                Label(isMirrored ? "Mirrored" : "Mirror HUD", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill")
                    .font(.headline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(isMirrored ? selectedTheme.color : Color.white.opacity(0.15))
                    .foregroundStyle(isMirrored ? .black : .white)
                    .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                ForEach(HUDTheme.allCases) { theme in
                    Circle()
                        .fill(theme.color)
                        .frame(width: 26, height: 26)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: selectedTheme == theme ? 2.5 : 0)
                        )
                        .onTapGesture {
                            selectedThemeRaw = theme.rawValue
                        }
                }
            }

            HStack(spacing: 8) {
                Button {
                    speedLimitKmh = max(20, speedLimitKmh - 10)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                }

                Text("Limit: \(speedLimitKmh)")
                    .font(.subheadline.bold().monospacedDigit())
                    .frame(minWidth: 78)

                Button {
                    speedLimitKmh = min(220, speedLimitKmh + 10)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
            }
            .foregroundStyle(.white)

            HStack(spacing: 6) {
                Image(systemName: "sun.max.fill")
                    .foregroundStyle(.white.opacity(0.8))
                Slider(value: $brightness, in: 0.2...1.0)
                    .frame(width: 110)
                    .tint(selectedTheme.color)
Use code with caution.
.onChange(of: brightness) { newValue in
UIScreen.main.brightness = CGFloat(newValue)
}
}
Button {
locationManager.resetTrip()
} label: {
Text("Reset Trip")
.font(.subheadline.bold())
.padding(.horizontal, 12)
.padding(.vertical, 8)
.background(Color.white.opacity(0.15))
.foregroundStyle(.white)
.clipShape(Capsule())
}
}
.padding(.horizontal, 18)
.padding(.vertical, 12)
.background(.ultraThinMaterial.opacity(0.85))
.environment(.colorScheme, .dark)
.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
}
}
struct HUDMetricBox: View {
let title: String
let value: String
let color: Color
var body: some View {
VStack(spacing: 4) {
Text(title)
.font(.system(size: 14, weight: .bold, design: .rounded))
.tracking(2)
.foregroundStyle(color.opacity(0.75))
Text(value)
.font(.system(size: 32, weight: .bold, design: .rounded))
.monospacedDigit()
.foregroundStyle(color)
}
.frame(minWidth: 130)
}
}
