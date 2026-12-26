// Public records for Property Capture: building outlines with addresses (FEMA/ORNL USA Structures)
// and county tax parcels with their assessor details, both through public ArcGIS REST services.
// The address on these records is how a capture checks it is looking at the right house.

import Foundation

/// A feature from an ArcGIS REST query: attributes as strings, polygon rings in latitude/longitude.
public struct ArcGISFeature: Sendable {
    public var attributes: [String: String]
    /// Outer ring first, as [lon, lat] pairs.
    public var rings: [[[Double]]]
}

public enum ArcGIS {
    /// Queries a feature layer by a point or a lat/lon envelope and returns attributes and polygons in WGS84.
    public static func query(_ layer: String, point: (lat: Double, lon: Double)? = nil, envelope: (minLon: Double, minLat: Double, maxLon: Double, maxLat: Double)? = nil,
                             where clause: String? = nil, fields: String = "*", geometry: Bool = true, timeout: TimeInterval = 30) async throws -> [ArcGISFeature] {
        guard var c = URLComponents(string: layer.hasSuffix("/query") ? layer : layer + "/query") else { throw ToolError("Bad service URL.") }
        var q = [URLQueryItem(name: "outFields", value: fields), URLQueryItem(name: "returnGeometry", value: geometry ? "true" : "false"),
                 URLQueryItem(name: "outSR", value: "4326"), URLQueryItem(name: "f", value: "json")]
        if let p = point {
            q += [URLQueryItem(name: "geometry", value: "\(p.lon),\(p.lat)"), URLQueryItem(name: "geometryType", value: "esriGeometryPoint"),
                  URLQueryItem(name: "inSR", value: "4326"), URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects")]
        } else if let e = envelope {
            q += [URLQueryItem(name: "geometry", value: "\(e.minLon),\(e.minLat),\(e.maxLon),\(e.maxLat)"), URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
                  URLQueryItem(name: "inSR", value: "4326"), URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects")]
        }
        q.append(URLQueryItem(name: "where", value: clause ?? "1=1"))
        c.queryItems = q
        var req = GIS.request(c.url!)
        req.timeoutInterval = timeout
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ToolError("The service returned HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0).") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ToolError("The service returned no JSON.") }
        if let err = obj["error"] as? [String: Any] { throw ToolError("The service failed: \(err["message"] as? String ?? "unknown error")") }
        let feats = obj["features"] as? [[String: Any]] ?? []
        return feats.map { f in
            var attrs: [String: String] = [:]
            for (k, v) in f["attributes"] as? [String: Any] ?? [:] {
                switch v {
                case is NSNull: continue
                case let s as String: attrs[k] = s
                case let n as NSNumber: attrs[k] = n.stringValue
                default: attrs[k] = "\(v)"
                }
            }
            let g = f["geometry"] as? [String: Any]
            let rings = (g?["rings"] as? [[[Double]]]) ?? []
            return ArcGISFeature(attributes: attrs, rings: rings)
        }
    }
}

// MARK: - Addresses

public struct ParsedAddress: Sendable, Equatable {
    public var number: String?
    /// Street name without its type, upper case: "ARIA" for "Aria Lane".
    public var street: String?

    static let suffixes: Set<String> = ["LANE", "LN", "ROAD", "RD", "STREET", "ST", "DRIVE", "DR", "AVENUE", "AVE", "AV", "COURT", "CT", "CIRCLE", "CIR",
                                        "BOULEVARD", "BLVD", "PLACE", "PL", "WAY", "TERRACE", "TER", "TRAIL", "TRL", "PARKWAY", "PKWY", "RISE", "RUN",
                                        "HIGHWAY", "HWY", "LOOP", "PATH", "PIKE", "ROW", "SQUARE", "SQ", "CROSSING", "XING", "COVE", "CV", "POINT", "PT"]
    static let directions: Set<String> = ["N", "S", "E", "W", "NE", "NW", "SE", "SW", "NORTH", "SOUTH", "EAST", "WEST"]

    /// Parses the first line of an address: "478 Aria Lane, Webster NY" → 478 / ARIA.
    public init(_ address: String) {
        let first = address.split(separator: ",").first.map(String.init) ?? address
        var words = first.uppercased().replacingOccurrences(of: ".", with: " ").split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if let w = words.first, w.first?.isNumber == true {
            number = String(w.prefix { $0.isNumber || $0.isLetter || $0 == "-" })
            words.removeFirst()
        }
        if let w = words.first, Self.directions.contains(w), words.count > 1 { words.removeFirst() }
        while let w = words.last, words.count > 1, Self.suffixes.contains(w) || Self.directions.contains(w) { words.removeLast() }
        street = words.isEmpty ? nil : words.joined(separator: " ")
    }

    public func sameStreet(_ o: ParsedAddress) -> Bool {
        guard let a = street, let b = o.street else { return false }
        return a == b || a.hasPrefix(b) || b.hasPrefix(a)
    }

    public func same(_ o: ParsedAddress) -> Bool { number != nil && number == o.number && sameStreet(o) }
}

// MARK: - Buildings (USA Structures)

public struct BuildingRecord: Codable, Sendable, Equatable {
    public var address: String?
    public var lat: Double
    public var lon: Double
    /// Outline as [lat, lon] pairs.
    public var outline: [[Double]]
    public var areaM2: Double?
    public var heightM: Double?
    public var occupancy: String?
    public var county: String?
    public var state: String?
    public var source: String
}

public enum USAStructures {
    public static let layer = "https://services2.arcgis.com/FiaPA4ga0iQKduv3/arcgis/rest/services/USA_Structures_View/FeatureServer/0"
    public static let credit = "Building outlines and addresses: USA Structures (FEMA, ORNL, USGS; public domain)"

    /// Buildings within `radiusM` of a point (US only), with the address assigned to each.
    public static func near(lat: Double, lon: Double, radiusM: Double) async throws -> [BuildingRecord] {
        let dLat = radiusM / 111_320, dLon = radiusM / (111_320 * cos(lat * .pi / 180))
        let feats = try await ArcGIS.query(layer, envelope: (lon - dLon, lat - dLat, lon + dLon, lat + dLat),
                                           fields: "PROP_ADDR,PROP_CITY,PROP_ST,PROP_CNTY,HEIGHT,SQMETERS,OCC_CLS,PRIM_OCC,OUTBLDG,LATITUDE,LONGITUDE")
        return feats.compactMap { f in
            guard let ring = f.rings.first, ring.count >= 4 else { return nil }
            let a = f.attributes
            let outline = ring.map { [$0[1], $0[0]] }
            let c = outline.reduce((0.0, 0.0)) { ($0.0 + $1[0], $0.1 + $1[1]) }
            let lat = Double(a["LATITUDE"] ?? "") ?? c.0 / Double(outline.count)
            let lon = Double(a["LONGITUDE"] ?? "") ?? c.1 / Double(outline.count)
            var addr = a["PROP_ADDR"]?.trimmingCharacters(in: .whitespaces)
            if addr?.isEmpty == true { addr = nil }
            let occ = [a["PRIM_OCC"], a["OUTBLDG"]].compactMap { $0 }.first
            return BuildingRecord(address: addr.map { $0.capitalized }, lat: lat, lon: lon, outline: outline, areaM2: Double(a["SQMETERS"] ?? ""),
                                  heightM: Double(a["HEIGHT"] ?? "").flatMap { $0 > 0 ? $0 : nil }, occupancy: occ, county: a["PROP_CNTY"], state: a["PROP_ST"],
                                  source: "USA Structures")
        }
    }
}

// MARK: - Parcels

public struct ParcelRecord: Codable, Sendable, Equatable {
    public var address: String?
    /// Lot outline as [lat, lon] pairs (outer ring).
    public var outline: [[Double]]
    public var acres: Double?
    public var yearBuilt: Int?
    public var stories: Double?
    public var livingAreaSqFt: Double?
    public var style: String?
    public var exteriorWall: String?
    public var bedrooms: Int?
    public var fullBaths: Int?
    public var halfBaths: Int?
    public var basement: String?
    public var propertyClass: String?
    public var lotDescription: String?
    public var frontageFt: Double?
    public var depthFt: Double?
    public var parcelID: String?
    public var source: String
    public var serviceURL: String
}

public enum Parcels {
    /// Known county parcel layers, checked before searching ArcGIS Online.
    public static var known: [(name: String, url: String)] = [
        ("Monroe County, NY", "https://services1.arcgis.com/yisUfwZZ4fyubK3R/arcgis/rest/services/Monroe_County_Parcels/FeatureServer/0"),
    ]

    /// Attribute names tried for each field, in order (case-insensitive). Owner fields are never read.
    static let fieldNames: [String: [String]] = [
        "address": ["PARCELADDRESS", "SITEADDRESS", "SITE_ADDR", "SITUS_ADDR", "SITUSADDR", "PROPADDR", "PROP_ADDR", "ADDRESS", "FULLADDR", "LOC_ADDR", "PHYADDR"],
        "number": ["PARCELADDRESSNUMBER", "ADDRNUM", "ADD_NUM", "HOUSENUM", "SITUSNUM", "ST_NUM", "STREETNUM", "LOC_ST_NBR"],
        "acres": ["ACRES", "CALC_ACRES", "ACREAGE", "GISACRES", "DEED_ACRES", "ACRES_CALC", "LANDACRES"],
        "year": ["YEARBUILT", "YEAR_BUILT", "YR_BUILT", "YRBUILT", "ACTUALYEARBUILT"],
        "stories": ["NUMBEROFSTORIES", "STORIES", "NUM_STORIES", "STORY_HGT", "NO_STORIES"],
        "living": ["SQUAREFEETLIVINGAREA", "SFLA", "LIVING_AREA", "LIVINGAREA", "SQFT_LIV", "BLDG_SQFT", "FINISHEDAREA", "GLA", "TOTAL_LIVING_AREA"],
        "style": ["BUILDINGSTYLE", "BLDG_STYLE", "STYLE", "ARCH_STYLE"],
        "wall": ["EXTERIORWALLMATERIAL", "EXT_WALL", "EXTWALL", "EXTERIOR"],
        "beds": ["NUMBEROFBEDROOMS", "BEDROOMS", "BEDS", "NUM_BEDS"],
        "full": ["NUMBEROFFULLBATHROOMS", "FULL_BATHS", "FULLBATHS", "BATHS_FULL"],
        "half": ["NUMBEROFHALFBATHROOMS", "HALF_BATHS", "HALFBATHS", "BATHS_HALF"],
        "basement": ["BASEMENTTYPE", "BASEMENT", "BSMT_TYPE"],
        "class": ["PROPERTYCLASSDESCRIPTION", "PROP_CLASS_DESC", "CLASSDSCRP", "LANDUSE_DESC", "USE_DESC", "PROPERTYCLASS", "PROP_CLASS", "LANDUSE"],
        "lot": ["DESCRIPTION3", "LEGAL_DESC", "LEGALDESC", "SUBDIVISION", "DESCRIPTION2"],
        "frontage": ["FRONTAGEFEET", "FRONTAGE", "FRONT_FT"],
        "depth": ["DEPTHFEET", "DEPTH", "DEPTH_FT"],
        "id": ["PRINTKEY", "PARCEL_ID", "PARCELID", "PIN", "APN", "SBL", "TAXPIN", "PARCELNUMB", "PARCEL_NUM", "SBL_ID"],
    ]

    static func value(_ a: [String: String], _ key: String) -> String? {
        let upper = Dictionary(a.map { ($0.key.uppercased(), $0.value) }, uniquingKeysWith: { x, _ in x })
        for name in fieldNames[key] ?? [] { if let v = upper[name], !v.isEmpty, v != "0", v.uppercased() != "NULL" { return v } }
        return nil
    }

    static func record(_ f: ArcGISFeature, source: String, url: String) -> ParcelRecord? {
        guard let ring = f.rings.first, ring.count >= 4 else { return nil }
        let a = f.attributes
        func num(_ k: String) -> Double? { value(a, k).flatMap { Double($0.replacingOccurrences(of: ",", with: "")) } }
        var addr = value(a, "address")
        if let n = value(a, "number"), let ad = addr, !ad.hasPrefix(n) { addr = "\(n) \(ad)" }
        return ParcelRecord(address: addr, outline: ring.map { [$0[1], $0[0]] }, acres: num("acres"), yearBuilt: num("year").map { Int($0) },
                            stories: num("stories"), livingAreaSqFt: num("living"), style: value(a, "style"), exteriorWall: value(a, "wall"),
                            bedrooms: num("beds").map { Int($0) }, fullBaths: num("full").map { Int($0) }, halfBaths: num("half").map { Int($0) },
                            basement: value(a, "basement"), propertyClass: value(a, "class"), lotDescription: value(a, "lot"),
                            frontageFt: num("frontage"), depthFt: num("depth"), parcelID: value(a, "id"), source: source, serviceURL: url)
    }

    /// The parcel containing a point: known county layers first, then a search of ArcGIS Online
    /// for a parcel layer of that county.
    public static func at(lat: Double, lon: Double, county: String?, state: String?) async -> ParcelRecord? {
        for k in known {
            if let f = try? await ArcGIS.query(k.url, point: (lat, lon), timeout: 20), let r = f.first.flatMap({ record($0, source: "\(k.name) tax parcels", url: k.url) }) {
                return r
            }
        }
        guard let county, !county.isEmpty else { return nil }
        for url in await discover(county: county, state: state) {
            if let f = try? await ArcGIS.query(url, point: (lat, lon), timeout: 15), let first = f.first,
               let r = record(first, source: "\(county) County parcels (found on ArcGIS Online)", url: url), r.address != nil || r.acres != nil {
                known.insert(("\(county) County", url), at: 0)
                return r
            }
        }
        return nil
    }

    /// Feature layers on ArcGIS Online that look like this county's parcels.
    static func discover(county: String, state: String?) async -> [String] {
        let q = "\(county) County \(state ?? "") parcels type:\"Feature Service\""
        guard var c = URLComponents(string: "https://www.arcgis.com/sharing/rest/search") else { return [] }
        c.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "num", value: "8"), URLQueryItem(name: "f", value: "json")]
        guard let (d, _) = try? await URLSession.shared.data(for: GIS.request(c.url!)),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let results = obj["results"] as? [[String: Any]] else { return [] }
        let countyWord = county.lowercased()
        return results.compactMap { r -> String? in
            guard let url = r["url"] as? String, let title = (r["title"] as? String)?.lowercased(),
                  title.contains("parcel"), title.contains(countyWord) || (r["snippet"] as? String)?.lowercased().contains(countyWord) == true,
                  !title.contains("vacant") else { return nil }
            return url.hasSuffix("FeatureServer") || url.hasSuffix("MapServer") ? url + "/0" : url
        }
    }
}
