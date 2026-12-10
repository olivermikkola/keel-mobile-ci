import Foundation
import MapKit
import Contacts

/// Native Apple Maps place search via `MKLocalSearch`. No API key or location
/// permission is needed when searching by place/area text.
enum MapsBridge {
    static func search(_ query: String, limit: Int) async throws -> [MapsTool.Place] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.pointOfInterest, .address]
        let search = MKLocalSearch(request: request)
        let response: MKLocalSearch.Response
        do {
            response = try await search.start()
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw MapsTool.Problem.unavailable
        }
        let cap = min(max(limit, 1), MapsTool.maxResults)
        return response.mapItems.prefix(cap).map { item in
            let placemark = item.placemark
            let formattedAddress: String?
            if let postal = placemark.postalAddress {
                let singleLine = CNPostalAddressFormatter.string(from: postal, style: .mailingAddress)
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                formattedAddress = singleLine.isEmpty ? nil : singleLine
            } else {
                formattedAddress = placemark.title
            }
            let category = item.pointOfInterestCategory.map { raw -> String in
                raw.rawValue
                    .replacingOccurrences(of: "MKPOICategory", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let coord = placemark.location?.coordinate
            return MapsTool.Place(
                name: item.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? item.name! : query,
                category: category?.isEmpty == false ? category : nil,
                address: formattedAddress,
                phone: item.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines),
                website: item.url,
                latitude: coord?.latitude,
                longitude: coord?.longitude
            )
        }
    }
}
