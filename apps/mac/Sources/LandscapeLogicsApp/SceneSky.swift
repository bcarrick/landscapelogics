// Procedural sky dome and IBL environment with atmospheric Mie/Rayleigh scattering,
// directional sun glow, layered clouds, and warm sunlit ground bounce.

import AppKit
import ImageIO
import RealityKit

extension LightingState {
    var skyKey: String {
        let sx = Int((sunDirection.x * 10).rounded())
        let sz = Int((sunDirection.z * 10).rounded())
        return "\(skyStyle)|\(timeKey)|\(Int(sunElevationDeg))|\(sx)|\(sz)|\(importedSky?.id ?? "")"
    }

    func skyImage() -> CGImage? {
        if let bytes = importedSky?.image, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return image
        }
        let width = 1024, height = 512
        let (top, horizon, ground) = skyColors
        func rgb(_ color: NSColor) -> SIMD3<Double> {
            let c = color.usingColorSpace(.sRGB) ?? .white
            return SIMD3(c.redComponent, c.greenComponent, c.blueComponent)
        }
        let zenith = rgb(top), haze = rgb(horizon), earth = rgb(ground)
        let sunDir = SIMD3<Double>(Double(sunDirection.x), Double(sunDirection.y), Double(sunDirection.z))
        let sunTint = SIMD3(1.0, 0.94 - 0.28 * golden, 0.84 - 0.50 * golden)
        let cloudLit = (SIMD3(0.99, 0.98, 0.96) * (1 - 0.35 * golden) + SIMD3(1.0, 0.78, 0.56) * (0.35 * golden)) * (1 - 0.76 * night)
        let cloudShadow = (SIMD3(0.56, 0.63, 0.74) * (1 - 0.35 * golden) + SIMD3(0.52, 0.44, 0.56) * (0.35 * golden)) * (1 - 0.80 * night)
        let overcast = skyStyle == "overcast"
        let scattered = skyStyle == "scattered" || skyStyle == "partly-cloudy"
        let clear = !overcast && !scattered
        let dayAmt = max(0, 1 - night)

        var cosA = [Double](repeating: 0, count: width)
        var sinA = [Double](repeating: 0, count: width)
        for column in 0..<width {
            let lon = Double(column) * 2 * .pi / Double(width)
            cosA[column] = cos(lon)
            sinA[column] = sin(lon)
        }

        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            let altitude = .pi * (0.5 - Double(row) / Double(height))
            let sinAlt = sin(altitude)
            let cosAlt = cos(altitude)
            let rise = max(0, sinAlt)
            let skyBase = haze + (zenith - haze) * pow(rise, 0.48)
            let below = min(1, max(0, -altitude * 7.5))
            let groundGrad = haze + (earth - haze) * pow(below, 0.65)
            // Subtle warm horizon belt right above the horizon for natural atmospheric scatter.
            let horizonBand = exp(-rise * 8.5) * (0.14 + 0.32 * golden) * dayAmt
            let distPlane = 1.0 / (rise + 0.16)
            let horizonFade = min(1.0, rise * 7.5)

            for column in 0..<width {
                // Match SceneSky sphere mapping: (cosAlt * sinLon, sinAlt, -cosAlt * cosLon)
                let dir = SIMD3(cosAlt * sinA[column], sinAlt, -cosAlt * cosA[column])
                var color = altitude < 0 ? groundGrad : skyBase

                if altitude >= 0 {
                    // Directional Mie solar aureole & sun disc (gives glossy water & glass real sky sparkle).
                    let cosSun = max(0.0, dir.x * sunDir.x + dir.y * sunDir.y + dir.z * sunDir.z)
                    if dayAmt > 0.02 && !overcast {
                        let broadGlow = pow(cosSun, 5.0) * (0.14 + 0.30 * golden) * dayAmt
                        let tightGlow = pow(cosSun, 48.0) * (0.38 + 0.25 * golden) * dayAmt
                        let disc = skySmooth((cosSun - 0.9982) / 0.0014) * 1.45 * dayAmt
                        color += sunTint * (broadGlow + tightGlow + disc)
                    }
                    // Warm atmospheric horizon lift toward the sun azimuth.
                    let sunAzAlign = max(0.0, dir.x * sunDir.x + dir.z * sunDir.z)
                    color += sunTint * (horizonBand * (0.35 + 0.65 * sunAzAlign))

                    // Layered procedural clouds:
                    // - "clear": light fair-weather high cirrus wisps (keeps sky alive like VizTerra)
                    // - "scattered": full sunlit puffy cumulus clouds with silver lining
                    // - "overcast": soft bright-gray cloud deck
                    let cx = dir.x * distPlane
                    let cy = dir.z * distPlane
                    if overcast {
                        let c1 = skyNoise(cx * 0.85, cy * 0.85)
                        let amount = skySmooth((c1 - 0.16) / 0.36)
                        let lit = cloudShadow + (cloudLit - cloudShadow) * skySmooth((c1 - 0.42) / 0.34)
                        color += (lit - color) * (amount * horizonFade * 0.94)
                    } else if scattered {
                        let c1 = skyNoise(cx * 0.95, cy * 0.95)
                        let c2 = skyNoise(cx * 2.1 + 11.3, cy * 2.1 - 4.7)
                        let density = c1 * 0.78 + c2 * 0.22
                        let amount = skySmooth((density - 0.46) / 0.22)
                        if amount > 0.002 {
                            // Sample slightly toward sun for sunlit upper-edge shading.
                            let sunSample = skyNoise((cx + sunDir.x * 0.12) * 0.95, (cy + sunDir.z * 0.12) * 0.95)
                            let rim = skySmooth((density - sunSample + 0.10) / 0.24)
                            let silver = pow(cosSun, 10.0) * 0.35 * dayAmt
                            let lit = cloudShadow + (cloudLit - cloudShadow) * min(1.0, 0.28 + 0.72 * rim + silver)
                            color += (lit - color) * (amount * horizonFade * 0.92)
                        }
                    } else if clear && dayAmt > 0.1 {
                        // Gentle high-altitude fair-weather wisps so clear skies aren't flat plastic.
                        let wisp = skyNoise(cx * 0.55 + 3.1, cy * 1.15 - 2.4)
                        let amount = skySmooth((wisp - 0.58) / 0.22) * 0.34 * horizonFade
                        if amount > 0.002 {
                            color += (cloudLit - color) * amount
                        }
                    }

                    // Subtle stars at night.
                    if night > 0.35 {
                        let starHash = skyStarHash(column, row)
                        if starHash > 0.9986 {
                            let twinkle = (starHash - 0.9986) / 0.0014
                            color += SIMD3(0.9, 0.94, 1.0) * (twinkle * night * rise * 0.9)
                        }
                    }
                } else {
                    // Warm sunlit bounce in the lower hemisphere enriches IBL under eaves & foliage.
                    let bounce = SIMD3(0.32, 0.39, 0.26) * (0.28 * dayAmt * (1 - below * 0.5))
                    color += bounce
                }

                let index = (row * width + column) * 4
                for channel in 0..<3 {
                    bytes[index + channel] = UInt8(max(0, min(255, color[channel] * 255)))
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private func skyStarHash(_ x: Int, _ y: Int) -> Double {
        var v = UInt64(bitPattern: Int64(x &* 738_560_93 ^ y &* 193_496_63))
        v = (v ^ (v >> 15)) &* 0x2c1b3c6d
        return Double((v ^ (v >> 16)) & 0xFFFF) / 65535.0
    }

    private func skySmooth(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private func skyNoise(_ x: Double, _ y: Double) -> Double {
        func hash(_ x: Int, _ y: Int) -> Double {
            var v = UInt64(bitPattern: Int64(x &* 374_761_393 ^ y &* 668_265_263))
            v = (v ^ (v >> 13)) &* 1_274_126_177
            return Double((v ^ (v >> 16)) & 65535) / 65535
        }
        func smoothNoise(_ x: Double, _ y: Double) -> Double {
            let i = Int(floor(x)), j = Int(floor(y))
            let u = skySmooth(x - Double(i)), v = skySmooth(y - Double(j))
            let low = hash(i, j) * (1 - u) + hash(i + 1, j) * u
            let high = hash(i, j + 1) * (1 - u) + hash(i + 1, j + 1) * u
            return low * (1 - v) + high * v
        }
        return 0.54 * smoothNoise(x * 1.6 + 14, y * 1.6 - 7)
             + 0.26 * smoothNoise(x * 3.7 + 5.8, y * 3.7 + 2.1)
             + 0.13 * smoothNoise(x * 8.4, y * 8.4)
             + 0.07 * smoothNoise(x * 19.0, y * 19.0)
    }
}

@MainActor
enum SceneSky {
    private static let mesh: MeshResource? = {
        let columns = 64, rows = 32
        var m = MeshData()
        for row in 0...rows {
            let v = Double(row) / Double(rows)
            let alt = (v - 0.5) * .pi
            for column in 0...columns {
                let u = Double(column) / Double(columns)
                let lon = u * 2 * .pi
                let normal = SIMD3<Float>(Float(cos(alt) * sin(lon)), Float(sin(alt)), Float(-cos(alt) * cos(lon)))
                m.positions.append(normal * 1800)
                m.normals.append(-normal)
                m.uvs.append([Float(u), Float(v)])
            }
        }
        for row in 0..<rows {
            for column in 0..<columns {
                let a = UInt32(row * (columns + 1) + column), b = a + 1
                let c = a + UInt32(columns + 1), d = c + 1
                m.indices += [a, b, c, b, d, c]
            }
        }
        return m.resource()
    }()

    static func dome(_ state: LightingState) -> ModelEntity? {
        guard let mesh, let image = state.skyImage(),
              let texture = try? TextureResource(image: image, options: .init(semantic: .color)) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(texture: .init(texture))
        material.faceCulling = .none
        return ModelEntity(mesh: mesh, materials: [material])
    }
}
