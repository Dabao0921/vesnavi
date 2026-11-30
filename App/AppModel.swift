import Foundation
import MapKit
import Observation
import SwiftUI
import UIKit
import NavCore

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable { case idle, routing, preview, navigating }

    let location: LocationService
    let search: SearchService
    let vespa: VespaBLE
    let trips: TripStore
    let places: PlacesStore
    let maintenance: MaintenanceStore
    let speedLimits: SpeedLimitService
    let amap: AMapNavigationService
    var usesAMap = UserDefaults.standard.object(forKey: "useAMapNavigation") as? Bool ?? true {
        didSet {
            guard usesAMap != oldValue else { return }
            stopNavigation()
            if !usesAMap { amap.deactivate() }
            UserDefaults.standard.set(usesAMap, forKey: "useAMapNavigation")
        }
    }
    var dashboard: DashboardSink { vespa }

    private(set) var phase: Phase = .idle
    private(set) var destination: MKMapItem?
    private var appleRoute: AppleRouting.Result?
    var route: Route? { appleRoute?.navigation }
    private(set) var mapRoutePolyline: MKPolyline?
    /// A reversible display preference for the mainland provider; guidance stays in GPS coordinates.
    var mainlandMapAlignment = UserDefaults.standard.object(forKey: SettingsKey.mainlandMapAlignment) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(mainlandMapAlignment, forKey: SettingsKey.mainlandMapAlignment)
            updateMapRoute()
            vespa.note("Mainland map alignment preference=\(mainlandMapAlignment ? "on" : "off"); calculation coordinates unchanged")
        }
    }
    private(set) var navState: NavigationState?
    private(set) var isSimulating = false
    private(set) var simulatedPosition: Coordinate?
    private(set) var lastDashboardMessage: String?
    /// Information about the routing service and recoverable rerouting errors.
    private(set) var routeNote: String?
    var errorMessage: String?

    @ObservationIgnored private var engine: NavigationEngine?
    @ObservationIgnored private var throttle = DashboardThrottle()
    @ObservationIgnored private var simTask: Task<Void, Never>?
    @ObservationIgnored private var isRerouting = false
    @ObservationIgnored private var lastRerouteAt = Date.distantPast
    @ObservationIgnored private var routeRevision = UUID()
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var rerouteTask: Task<Void, Never>?
    @ObservationIgnored private var lastGPSLog = Date.distantPast
    private(set) var locationWarning: String?

    private var appleRouteNote: String {
        L("Apple Maps · Tránh cao tốc và phí", "Apple Maps · Avoid highways and tolls")
    }

    private var gpsError: NSError {
        NSError(domain: "VesNavi.Location", code: 1, userInfo: [NSLocalizedDescriptionKey:
            L("Chưa có vị trí GPS mới đủ chính xác. Chờ ngoài trời rồi thử lại.",
              "No recent, accurate GPS fix. Wait outdoors and try again.")])
    }

    init() {
        location = LocationService()
        search = SearchService()
        vespa = VespaBLE()
        trips = TripStore()
        places = PlacesStore()
        maintenance = MaintenanceStore()
        speedLimits = SpeedLimitService()
        amap = AMapNavigationService()
        vespa.onTelemetry = { [weak self] t in self?.scooterData(t) }
        vespa.onDataLinkEnded = { [weak self] in self?.scooterLinkEnded() }
        speedLimits.onLog = { [weak self] text in self?.vespa.note(text) }
        amap.onLog = { [weak self] text in self?.vespa.note(text) }
        amap.onGuidance = { [weak self] state in
            guard let self, self.usesAMap, self.phase == .navigating else { return }
            self.publish(state)
        }
        amap.onArrival = { [weak self] in
            guard let self, self.usesAMap, self.phase == .navigating,
                  let state = AMapGuidance.state(icon: 15, currentRoad: "", nextRoad: "", distance: 0,
                    remaining: 0, seconds: 0, arrived: true, language: appLanguage) else { return }
            self.publish(state)
        }
        location.onUpdate = { [weak self] loc in self?.handle(loc) }
        location.requestPermission()
        location.setMode(.browsing)
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "demoMode") { usesAMap = false; startDemo() }
        #endif
    }

    /// Battery: with the app in the background and no route, stop GPS entirely.
    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            vespa.isForeground = true
            if self.phase != .navigating { location.setMode(.browsing) }
        case .background:
            vespa.isForeground = false
            if self.phase != .navigating { location.setMode(.off) }
            vespa.stopScan()
        default:
            break
        }
    }

    // MARK: - Destination & routing

    func planAMap(to place: VNAMapPlace) async {
        if phase != .idle { stopNavigation() }
        routeRevision = UUID()
        let revision = routeRevision
        phase = .routing; errorMessage = nil
        do {
            guard let here = await location.navigationFix() else { throw gpsError }
            guard revision == routeRevision, !Task.isCancelled else { return }
            try await amap.plan(to: place, from: here)
            guard revision == routeRevision, !Task.isCancelled else { return }
            routeNote = L("AMap · Tránh cao tốc và phí", "Amap · Avoid highways and tolls")
            phase = .preview
        } catch {
            guard revision == routeRevision, !Task.isCancelled else { return }
            phase = .idle; errorMessage = Self.message(for: error)
        }
    }

    func startAMapNavigation() {
        guard usesAMap, phase == .preview, let destination = amap.destination else { return }
        let revision = routeRevision
        phase = .routing
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                guard let here = await self.location.navigationFix() else { throw self.gpsError }
                guard revision == self.routeRevision, !Task.isCancelled else { return }
                if let origin = self.amap.plannedOrigin, here.distance(from: origin) > 40 {
                    try await self.amap.plan(to: destination, from: here)
                }
                guard revision == self.routeRevision, !Task.isCancelled else { return }
                guard self.amap.start() else {
                    throw NSError(domain: "VesNavi.AMap", code: -3, userInfo: [NSLocalizedDescriptionKey: "高德导航未能启动，请重新规划路线。"])
                }
                self.throttle.reset(); self.speedLimits.reset(); self.navState = nil
                self.phase = .navigating; self.isSimulating = false
                // The SDK owns precise/background GPS during Amap guidance.
                self.location.setMode(.off)
                UIApplication.shared.isIdleTimerDisabled = UserDefaults.standard.bool(forKey: SettingsKey.keepScreenOn)
                self.vespa.note("AMap GPS navigation started; SDK guidance -> existing DashboardSink; Bluetooth/auth unchanged")
            } catch {
                guard revision == self.routeRevision, !Task.isCancelled else { return }
                self.phase = .preview; self.errorMessage = Self.message(for: error)
            }
        }
    }

    func select(_ completion: MKLocalSearchCompletion) async {
        do {
            let item = try await search.resolve(completion)
            await planRoute(to: item)
        } catch {
            errorMessage = L("Không tìm thấy địa điểm: \(error.localizedDescription)", "Place not found: \(error.localizedDescription)")
        }
    }

    func planRoute(to item: MKMapItem) async {
        if phase != .idle { stopNavigation() }
        routeRevision = UUID()
        let revision = routeRevision
        destination = item
        phase = .routing
        errorMessage = nil
        do {
            guard let here = await location.navigationFix() else {
                if let fix = location.lastLocation { logGPS(fix, accepted: false, force: true) }
                vespa.note("GPS: no usable fix for route planning")
                throw gpsError
            }
            guard revision == routeRevision, !Task.isCancelled else { return }
            logGPS(here, accepted: true, force: true)
            let newRoute = try await AppleRouting.route(from: Coordinate(here.coordinate), to: item)
            guard revision == routeRevision, !Task.isCancelled else { return }
            setRoute(newRoute)
            logRoute(newRoute, origin: Coordinate(here.coordinate), destination: Coordinate(item.placemark.coordinate))
            routeNote = appleRouteNote
            phase = .preview
            places.addRecent(SavedPlace(item))
        } catch {
            guard revision == routeRevision, !Task.isCancelled else { return }
            destination = nil
            phase = .idle
            errorMessage = Self.message(for: error)
        }
    }

    private func logRoute(_ result: AppleRouting.Result, origin: Coordinate, destination: Coordinate) {
        let route = result.navigation
        let startGap = route.polyline.first.map { Geo.distance(origin, $0) } ?? 0
        let endGap = route.polyline.last.map { Geo.distance(destination, $0) } ?? 0
        let aligned = MapDisplayProjection.applies(countryCode: result.countryCode, enabled: mainlandMapAlignment)
        let shift = route.polyline.first.map { point in
            Geo.distance(point, MapDisplayProjection.coordinate(point, countryCode: result.countryCode,
                                                               enabled: mainlandMapAlignment))
        } ?? 0
        vespa.note(String(format: "Route provider=%@ points=%d steps=%d length=%.0fm startGap=%.0fm endGap=%.0fm; country=%@ display=%@ calculation=original SDK coordinates; decoderDifference=%.1fm displayShift=%.1fm",
                          route.provider, route.polyline.count, route.steps.count, route.distance, startGap, endGap,
                          result.countryCode ?? "unknown", aligned ? "WGS84->GCJ02 (display only)" : "native",
                          result.geometry.decoderDifferenceMeters, shift))
    }

    /// Routing errors in the app language (other errors come from iOS in the iPhone's language).
    private static func message(for error: Error) -> String {
        (error as? RoutingError)?.message(appLanguage) ?? error.localizedDescription
    }

    private func setRoute(_ r: AppleRouting.Result?) {
        appleRoute = r
        updateMapRoute()
    }

    private func updateMapRoute() {
        mapRoutePolyline = appleRoute?.geometry.displayPolyline(countryCode: appleRoute?.countryCode,
                                                                alignMainland: mainlandMapAlignment)
    }

    func mapDisplayCoordinate(_ coordinate: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        MapDisplayProjection.coordinate(Coordinate(coordinate), countryCode: appleRoute?.countryCode,
                                        enabled: mainlandMapAlignment).clCoordinate
    }

    // MARK: - Scooter data

    @ObservationIgnored private var parkingClearedThisRide = false

    private func scooterData(_ t: ScooterTelemetry) {
        trips.ingest(t)
        if let odo = t.odometerKm { maintenance.updateOdometer(odo) }
        if t.engineRunning, !parkingClearedThisRide {
            // Riding away: the old parking spot is no longer where the scooter is.
            parkingClearedThisRide = true
            if places.parking != nil { places.clearParking() }
        }
        remindMaintenanceIfDue()
    }

    private func scooterLinkEnded() {
        trips.linkEnded()
        parkingClearedThisRide = false
        maintenanceChecked = false
        rememberParkingSpot()
    }

    /// The scooter was switched off (or left behind): note where the phone is.
    private func rememberParkingSpot() {
        guard UserDefaults.standard.object(forKey: SettingsKey.rememberParking) as? Bool ?? true else { return }
        let endedAt = Date()
        location.requestPreciseFix { [weak self] fix in
            self?.saveParking(fix, linkEndedAt: endedAt)
        }
    }

    /// Re-measure the parking spot where the rider stands now (next to the scooter).
    func setParkingHere() {
        guard location.isAuthorized else {
            errorMessage = L("Cần quyền vị trí cho VesNavi (Cài đặt iPhone → VesNavi → Vị trí).",
                             "VesNavi needs location access (iPhone Settings → VesNavi → Location).")
            return
        }
        location.requestPreciseFix(timeout: 15) { [weak self] fix in
            guard let self else { return }
            if let fix {
                self.places.setParking(fix.coordinate, accuracy: fix.horizontalAccuracy)
            } else {
                self.errorMessage = L("Không lấy được vị trí GPS, thử lại ở chỗ thoáng hơn.",
                                      "Couldn't get a GPS fix, try again somewhere more open.")
            }
        }
    }

    /// A fix counts for the parking spot only within this many seconds of the link ending: before
    /// that the rider was still riding, after it they may be walking away.
    private static let parkingFixWindow: TimeInterval = 10

    /// The precise fix, or a fix the running GPS took around the moment the scooter was switched off
    /// (e.g. while navigating) if that one is more accurate. With neither, nothing is saved rather
    /// than a spot from earlier in the ride.
    private func saveParking(_ fix: CLLocation?, linkEndedAt: Date) {
        let window = Self.parkingFixWindow
        let aroundStop = location.lastLocation.flatMap { last in
            abs(last.timestamp.timeIntervalSince(linkEndedAt)) <= window ? last : nil
        }
        let candidates = [fix, aroundStop].compactMap { $0 }.filter {
            $0.horizontalAccuracy >= 0 && $0.timestamp >= linkEndedAt.addingTimeInterval(-window)
        }
        guard let best = candidates.min(by: { $0.horizontalAccuracy < $1.horizontalAccuracy }) else { return }
        places.setParking(best.coordinate, at: best.timestamp, accuracy: best.horizontalAccuracy)
    }

    /// Once a day, when the scooter is connected: pop up the most urgent overdue service on the TFT.
    /// Checked once per connection (not on every data frame).
    @ObservationIgnored private var maintenanceChecked = false

    private func remindMaintenanceIfDue() {
        guard !maintenanceChecked, vespa.isReady, maintenance.odometer != nil else { return }
        maintenanceChecked = true
        let today = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        guard UserDefaults.standard.double(forKey: SettingsKey.maintenancePopupDay) != today,
              let item = maintenance.dueItems.first else { return }
        UserDefaults.standard.set(today, forKey: SettingsKey.maintenancePopupDay)
        vespa.showPopup(L("Bao duong", "Service due"), item.popupText(appLanguage))
    }

    // MARK: - Navigation

    func startNavigation(simulate: Bool) {
        guard phase == .preview, let route else { return }
        if simulate {
            activateNavigation(route, simulate: true)
            return
        }
        let revision = routeRevision
        phase = .routing
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                guard let fix = await self.location.navigationFix() else {
                    if let last = self.location.lastLocation { self.logGPS(last, accepted: false, force: true) }
                    self.vespa.note("GPS: no usable fix for navigation start")
                    throw self.gpsError
                }
                guard revision == self.routeRevision, !Task.isCancelled else { return }
                var currentRoute = route
                // The rider may have moved since previewing the route.
                if let first = route.polyline.first, Geo.distance(Coordinate(fix.coordinate), first) > 40,
                   let destination = self.destination {
                    let updated = try await AppleRouting.route(from: Coordinate(fix.coordinate), to: destination)
                    guard revision == self.routeRevision, !Task.isCancelled else { return }
                    self.setRoute(updated)
                    currentRoute = updated.navigation
                    self.logRoute(updated, origin: Coordinate(fix.coordinate),
                                  destination: Coordinate(destination.placemark.coordinate))
                }
                self.activateNavigation(currentRoute, simulate: false)
                self.handle(fix)
            } catch {
                guard revision == self.routeRevision, !Task.isCancelled else { return }
                self.phase = .preview
                self.errorMessage = Self.message(for: error)
            }
        }
    }

    private func activateNavigation(_ route: Route, simulate: Bool) {
        locationWarning = nil
        engine = NavigationEngine(route: route)
        throttle.reset()
        speedLimits.reset()
        vespa.note(L("Bắt đầu dẫn đường\(simulate ? " (mô phỏng)" : "") — nguồn giới hạn tốc độ: \(speedLimits.source.rawValue)",
                     "Navigation started\(simulate ? " (simulated)" : "") — speed limit source: \(speedLimits.source.rawValue)"))
        isSimulating = simulate
        phase = .navigating
        // Off by default: the arrows are on the scooter TFT, the phone can stay in a pocket.
        UIApplication.shared.isIdleTimerDisabled = UserDefaults.standard.bool(forKey: SettingsKey.keepScreenOn)
        // Precise GPS in the background also keeps the app (and the simulation timer) alive
        // with the screen off.
        location.setMode(.navigating)
        if simulate {
            startSimulation(route)
        }
    }

    /// Also used to cancel the route preview.
    func stopNavigation() {
        routeRevision = UUID()
        startTask?.cancel()
        startTask = nil
        amap.stop()
        rerouteTask?.cancel()
        rerouteTask = nil
        isRerouting = false
        lastRerouteAt = .distantPast
        locationWarning = nil
        simTask?.cancel()
        simTask = nil
        arrivalTask?.cancel()
        arrivalTask = nil
        engine = nil
        isSimulating = false
        simulatedPosition = nil
        navState = nil
        setRoute(nil)
        destination = nil
        routeNote = nil
        lastDashboardMessage = nil
        dashboard.clear()
        let inForeground = UIApplication.shared.applicationState == .active
        location.setMode(inForeground ? .browsing : .off)
        UIApplication.shared.isIdleTimerDisabled = false
        phase = .idle
    }

    private func handle(_ loc: CLLocation) {
        guard !usesAMap else { return }
        guard phase == .navigating, !isSimulating else { return }
        let usable = LocationService.isUsableForNavigation(loc)
        logGPS(loc, accepted: usable)
        locationWarning = usable ? nil : L("GPS chưa chính xác — đang chờ vị trí mới.", "GPS is inaccurate — waiting for a new fix.")
        guard usable else { return }
        process(Coordinate(loc.coordinate), accuracy: loc.horizontalAccuracy)
    }

    private func logGPS(_ fix: CLLocation, accepted: Bool, force: Bool = false) {
        guard force || Date().timeIntervalSince(lastGPSLog) >= 5 else { return }
        lastGPSLog = Date()
        vespa.note(String(format: "GPS accuracy=%.1fm age=%.1fs fullAccuracy=%@ accepted=%@",
                          fix.horizontalAccuracy, -fix.timestamp.timeIntervalSinceNow,
                          location.hasPrecisePermission ? "yes" : "no", accepted ? "yes" : "no"))
    }

    private func process(_ coord: Coordinate, accuracy: Double) {
        guard let engine else { return }
        engine.language = appLanguage
        var state = engine.update(location: coord, accuracy: accuracy)
        if let limit = speedLimits.limit(for: state, at: state.snappedPosition ?? coord) {
            state.speedLimit = limit.kmh
            state.speedLimitEstimated = limit.estimated
        } else {
            state.speedLimit = nil
        }
        publish(state)
        if state.isOffRoute { reroute(from: coord) }
    }

    private func publish(_ state: NavigationState) {
        navState = state
        if state.hasArrived { finishAfterArrival() }
        if throttle.shouldSend(state, now: Date().timeIntervalSinceReferenceDate) {
            dashboard.send(state)
            lastDashboardMessage = dashboard.lastMessage
        }
    }

    @ObservationIgnored private var arrivalTask: Task<Void, Never>?

    /// Arrived: show "Đến nơi" for a while, then end guidance on its own — otherwise precise GPS
    /// and the TFT navigation screen keep running (battery) until the rider remembers to tap Stop.
    private func finishAfterArrival() {
        guard arrivalTask == nil else { return }
        arrivalTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, !Task.isCancelled, self.phase == .navigating else { return }
            self.stopNavigation()
        }
    }

    private func reroute(from coord: Coordinate) {
        guard !isSimulating, !isRerouting, let destination,
              Date().timeIntervalSince(lastRerouteAt) > 15 else { return }
        isRerouting = true
        lastRerouteAt = Date()
        let revision = routeRevision
        rerouteTask = Task { [weak self] in
            guard let self else { return }
            defer { if revision == self.routeRevision { self.isRerouting = false } }
            do {
                let newRoute = try await AppleRouting.route(from: coord, to: destination)
                guard revision == self.routeRevision, self.phase == .navigating, !Task.isCancelled else { return }
                self.setRoute(newRoute)
                self.logRoute(newRoute, origin: coord, destination: Coordinate(destination.placemark.coordinate))
                self.routeNote = self.appleRouteNote
                self.engine = NavigationEngine(route: newRoute.navigation)
                self.throttle.reset()
            } catch {
                guard revision == self.routeRevision, self.phase == .navigating, !Task.isCancelled else { return }
                let msg = Self.message(for: error)
                self.routeNote = L("Tìm lại đường thất bại: \(msg)", "Rerouting failed: \(msg)")
            }
        }
    }

    // MARK: - Simulation (test without riding)

    private func startSimulation(_ route: Route) {
        let sim = RouteSimulator(route: route)
        let kmh = UserDefaults.standard.double(forKey: SettingsKey.simulationSpeedKmh)
        let metersPerTick = (kmh > 0 ? kmh : 30) / 3.6  // 1 tick = 1 s
        simTask = Task { [weak self] in
            var distance = 0.0
            while !Task.isCancelled {
                guard let self else { return }
                let p = sim.coordinate(atDistance: distance)
                self.simulatedPosition = p
                self.process(p, accuracy: 5)
                if distance >= sim.length { return }
                distance += metersPerTick
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

#if DEBUG
extension AppModel {
    /// README recordings (UI tests launch with `-demoMode YES`): a connected scooter, ride history,
    /// service items and saved places around central Saigon. Debug builds only.
    private func startDemo() {
        let odometer = 12_480
        let defaults = UserDefaults.standard
        defaults.set(45.0, forKey: SettingsKey.simulationSpeedKmh)
        vespa.idleDisplay = .text
        places.setHome(SavedPlace(name: L("Nhà", "Home"), subtitle: "Chợ Bến Thành, Quận 1",
                                  coordinate: CLLocationCoordinate2D(latitude: 10.77246, longitude: 106.69805)))
        places.setWork(SavedPlace(name: L("Công ty", "Work"), subtitle: "Bitexco, Quận 1",
                                  coordinate: CLLocationCoordinate2D(latitude: 10.77165, longitude: 106.70441)))
        places.setParking(CLLocationCoordinate2D(latitude: 10.78010, longitude: 106.69960),
                          at: Date().addingTimeInterval(-25 * 60), accuracy: 6)
        maintenance.updateOdometer(odometer)
        let monthsAgo = { (months: Int) in Calendar.current.date(byAdding: .month, value: -months, to: Date()) ?? Date() }
        for (id, km, months) in [("engineOil", 9_700, 5), ("gearOil", 7_200, 7), ("airFilter", 3_100, 11),
                                 ("sparkPlug", 3_100, 11), ("brakePads", 11_900, 1), ("belt", 3_100, 11),
                                 ("coolant", 3_100, 11), ("brakeFluid", 1_200, 26)] {
            maintenance.markDone(id, atKm: km, on: monthsAgo(months))
        }
        trips.seedDemo(odometer: odometer)
        // The demo scooter is already running: keep the parking spot and skip the service pop-up.
        parkingClearedThisRide = true
        maintenanceChecked = true
        vespa.startDemo { [weak self] in
            guard let self, self.isSimulating, self.navState?.hasArrived == false else { return 0 }
            return 38
        }
    }
}
#endif
