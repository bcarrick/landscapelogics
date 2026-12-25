// Satellite pictures of a property from Google, with the key the mapsKey function hands out to signed-in accounts.

import Foundation
import GroundworkCore

public enum PropertyMap {
    /// Where the property is, when its design has been placed on the map.
    public static func location(_ p: Project) -> (lat: Double, lon: Double)? {
        guard let lat = p.site.lat, let lon = p.site.lon, abs(lat) <= 90, abs(lon) <= 180, lat != 0 || lon != 0 else { return nil }
        return (lat, lon)
    }
    public static func address(_ p: Project) -> String { [p.site.address, p.info.address].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "" }

    static func url(lat: Double, lon: Double, zoom: Int, key: String) -> URL {
        var c = URLComponents(string: "https://maps.googleapis.com/maps/api/staticmap")!
        c.queryItems = [.init(name: "center", value: "\(lat),\(lon)"), .init(name: "zoom", value: "\(min(21, max(15, zoom)))"), .init(name: "size", value: "640x360"),
                        .init(name: "scale", value: "2"), .init(name: "maptype", value: "satellite"), .init(name: "key", value: key)]
        return c.url!
    }

    @MainActor
    public static func aerial(lat: Double, lon: Double, zoom: Int, accounts: AccountStore, images: ImageStore = .shared) async throws -> Picture? {
        let http = accounts.http
        return try await images.picture("aerial|\(lat)|\(lon)|\(zoom)", maxPixels: 1280) {
            let s = try await accounts.session()
            let key = try await MapsKey.fetch(idToken: s.idToken, appCheckToken: await AppCheck.limitedUseToken(http: http), http: http)
            let (data, response) = try await http.send(URLRequest(url: url(lat: lat, lon: lon, zoom: zoom, key: key)))
            guard response.statusCode == 200, response.mimeType?.hasPrefix("image/") != false else { throw StudioError.message("Google didn’t return an aerial for this spot (HTTP \(response.statusCode)).") }
            return data
        }
    }
}
