import SwiftUI
import MapKit
import UIKit

/// Full-screen map with floating Liquid Glass search bar, controls and alert panel.
struct RootView: View {
    @EnvironmentObject private var store: AlertStore
    @EnvironmentObject private var monitor: ArrivalMonitor
    @EnvironmentObject private var notifications: NotificationService
    @EnvironmentObject private var router: ActionRouter
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var search = AddressSearch()
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var showEditor = false
    @State private var isResolvingPin = false
    @FocusState private var searchFocused: Bool
    @Namespace private var mapScope

    var body: some View {
        ZStack {
            map
                .ignoresSafeArea()
        }
        .overlay(alignment: .top) {
            VStack(spacing: 10) {
                SearchOverlay(search: search, focus: $searchFocused) { destination in
                    setDestination(destination)
                }
                if isResolvingPin {
                    Label("Finding address…", systemImage: "mappin.and.ellipse")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.blurReplace)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            if !searchFocused {
                VStack(alignment: .trailing, spacing: 12) {
                    mapButtons
                    AlertPanel(onEdit: { showEditor = true }, onShowDestination: focusOnDestination)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: searchFocused)
        .animation(.smooth, value: isResolvingPin)
        .mapScope(mapScope)
        .sheet(isPresented: $showEditor) {
            ActionEditorView()
                .environmentObject(store)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            monitor.requestWhenInUseAuthorization()
            updateLiveTracking()
            performPendingCall()
        }
        .onChange(of: router.pendingCall) { performPendingCall() }
        .onChange(of: scenePhase) {
            updateLiveTracking()
            guard scenePhase == .active else { return }
            Task { await notifications.refreshStatus() }
            performPendingCall()
        }
        .onChange(of: store.alert.isArmed) { updateLiveTracking() }
        .onChange(of: store.alert.destination) { updateLiveTracking() }
        .onChange(of: monitor.authorization) { updateLiveTracking() }
        .onChange(of: isNearDestination) {
            // Keep the screen on when close, so a phone on a dashboard mount stays in
            // front and the live tracking keeps running until the action fires.
            UIApplication.shared.isIdleTimerDisabled = isNearDestination
        }
        // Debounced so dragging the radius slider doesn't re-register the region on every step.
        .task(id: store.alert.monitoringSignature) {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await monitor.sync()
        }
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera, scope: mapScope) {
                UserAnnotation()
                if let destination = store.alert.destination {
                    MapCircle(center: destination.coordinate, radius: store.alert.radius)
                        .foregroundStyle(Color.accentColor.opacity(store.alert.isArmed ? 0.22 : 0.12))
                        .stroke(Color.accentColor, lineWidth: 2)
                    Annotation(destination.name, coordinate: destination.coordinate, anchor: .center) {
                        DestinationMarker(isArmed: store.alert.isArmed)
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .mapControls {}
            .onTapGesture { point in
                if searchFocused {
                    searchFocused = false
                    return
                }
                guard let coordinate = proxy.convert(point, from: .local) else { return }
                Task { await dropPin(at: coordinate) }
            }
        }
    }

    private var mapButtons: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                MapUserLocationButton(scope: mapScope)
                MapCompass(scope: mapScope)
            }
            .buttonBorderShape(.circle)
        }
    }

    // MARK: Actions

    private func dropPin(at coordinate: CLLocationCoordinate2D) async {
        isResolvingPin = true
        let destination = await AddressSearch.reverseGeocode(coordinate)
        isResolvingPin = false
        setDestination(destination, moveCamera: false)
    }

    private func setDestination(_ destination: Destination, moveCamera: Bool = true) {
        store.alert.destination = destination
        if moveCamera { focusOnDestination() }
    }

    private func focusOnDestination() {
        guard let destination = store.alert.destination else { return }
        let span = max(store.alert.radius * 5, 800)
        withAnimation(.smooth(duration: 0.8)) {
            camera = .region(MKCoordinateRegion(
                center: destination.coordinate,
                latitudinalMeters: span,
                longitudinalMeters: span
            ))
        }
    }

    private func updateLiveTracking() {
        monitor.updateLiveTracking(appActive: scenePhase == .active)
    }

    /// Armed, on screen, and within a few kilometers of the destination.
    private var isNearDestination: Bool {
        guard store.alert.isArmed, let distance = monitor.distanceToDestination else { return false }
        return distance < 3000
    }

    /// Starts the call from a tapped arrival notification once the app is active.
    private func performPendingCall() {
        guard scenePhase == .active, router.pendingCall else { return }
        router.pendingCall = false
        Task {
            // Give the window a moment to become key before opening the tel: URL.
            try? await Task.sleep(for: .milliseconds(400))
            router.call(store.alert)
            notifications.clearArrival()
        }
    }
}

/// Glass pin at the destination; pulses while armed.
private struct DestinationMarker: View {
    let isArmed: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            if isArmed {
                Circle()
                    .stroke(Color.accentColor, lineWidth: 2)
                    .frame(width: 44, height: 44)
                    .scaleEffect(pulse ? 1.9 : 1)
                    .opacity(pulse ? 0 : 0.9)
            }
            Image(systemName: "phone.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.tint(.accentColor), in: .circle)
        }
        .onAppear { startPulse() }
        .onChange(of: isArmed) { startPulse() }
    }

    private func startPulse() {
        pulse = false
        guard isArmed else { return }
        withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
            pulse = true
        }
    }
}

#Preview {
    RootView()
        .environmentObject(AlertStore.shared)
        .environmentObject(ArrivalMonitor.shared)
        .environmentObject(NotificationService.shared)
        .environmentObject(ActionRouter.shared)
}
