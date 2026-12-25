//
//  SignificantLocationMonitor+CoreLocation.swift
//  OpenHikes
//
//  `CLLocationManager` as the tracker's monitor.
//

import CoreLocation

extension CLLocationManager: SignificantLocationMonitor {
    var isAlwaysAuthorized: Bool {
        authorizationStatus == .authorizedAlways
    }

    var canRequestAlwaysAccess: Bool {
        switch authorizationStatus {
        case .notDetermined, .authorizedWhenInUse: true
        default: false
        }
    }

    var monitorDelegate: CLLocationManagerDelegate? {
        get { delegate }
        set { delegate = newValue }
    }

    func requestAlwaysAccess() {
        requestAlwaysAuthorization()
    }

    func startSignificantLocationUpdates() {
        startMonitoringSignificantLocationChanges()
    }

    func stopSignificantLocationUpdates() {
        stopMonitoringSignificantLocationChanges()
    }
}
