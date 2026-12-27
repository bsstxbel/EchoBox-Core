import AppKit
import SceneKit

/// Millimetres. The front is +Z, the power key is at the upper left.
final class RC003Model {
    static let ringTilt: CGFloat = 0.032
    static let viewportHeight: CGFloat = 149
    let scene = SCNScene()
    let body = SCNNode()
    let camera = SCNNode()
    private(set) var keys: [String: SCNNode] = [:]

    private static func finish(_ rgb: Int, _ reflectivity: CGFloat, _ gloss: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
        m.specular.contents = NSColor(white: reflectivity, alpha: 1)
        m.shininess = gloss
        m.locksAmbientWithDiffuse = true
        return m
    }

    // Broad, symmetric reflection around the optical axis. No top-to-bottom falloff.
    private static let studio: CGImage? = {
        let w = 512, h = 256
        var pixels = [UInt8]()
        pixels.reserveCapacity(w * h * 4)
        for row in 0..<h {
            let latitude = Double(row) / Double(h) * .pi
            let equator = sin(latitude)
            for col in 0..<w {
                let longitude = Double(col) / Double(w) * 2 * .pi
                let depth = sin(longitude) * equator
                let radiance = 0.65 + 0.30 * depth * depth
                let level = UInt8(clamping: Int(255 * radiance))
                pixels.append(contentsOf: [level, level, level, 255])
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()

    // Use the same grain pitch on the long extrusion and the small metal keys.
    // The texture follows the local surface, including during a drag.
    private static let grain: CGImage? = {
        let size = 512
        var seed: UInt32 = 0x003
        let bytes = (0..<(size * size)).map { _ -> UInt8 in
            seed = seed &* 1664525 &+ 1013904223
            return 198 + UInt8(seed >> 27)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()

    private static func aluminium(shell: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(srgbRed: 0.746, green: 0.737, blue: 0.727, alpha: 1)
        m.metalness.contents = 0.86
        m.roughness.contents = 0.60
        m.multiply.contents = grain
        m.multiply.wrapS = .repeat
        m.multiply.wrapT = .repeat
        m.multiply.mipFilter = .linear
        // The front lies in local XZ on the extrusion and XY on the metal keys.
        let plane = shell ? "xz" : "xy"
        let bevel = shell ? "" : """
        _output.color.rgb += 0.44 * exp(-24.0 * (facing - 0.62) * (facing - 0.62));
        """
        m.shaderModifiers = [
            .geometry: """
            _geometry.texcoords[0] = _geometry.position.\(plane) / 59.0;
            """,
            .fragment: """
            float facing = saturate(normalize(_surface.normal).z);
            float shoulder = 1.0 - smoothstep(0.55, 0.88, facing);
            float highlight = exp(-85.0 * (facing - 0.43) * (facing - 0.43));
            _output.color.rgb *= 0.93 - 0.66 * shoulder;
            _output.color.rgb += 0.082 * highlight + 0.018 * shoulder;
            \(bevel)
            """
        ]
        return m
    }

    // A broad area-light reflection across the rubber crown and a dim grazing rim.
    private static func rubber(ring: Bool = false) -> SCNMaterial {
        let m = finish(0x0d0f13, 0, 0.4)
        let load = ring ? """
        float2 q = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xy / 14.2;
        float2 axis = loadVector.xy / max(0.001, loadVector.z);
        float weight = smoothstep(-0.15, 1.0, dot(q, axis));
        float occlusion = loadVector.z * weight * (0.25 + 0.56 * smoothstep(0.75, 1.0, length(q)));
        _output.color.rgb *= 1.0 - occlusion;
        """ : ""
        m.shaderModifiers = [.fragment: """
        #pragma arguments
        \(ring ? "float3 loadVector;" : "")
        #pragma body
        float facing = saturate(normalize(_surface.normal).z);
        float gloss = pow(facing, 18.0);
        float rim = pow(1.0 - facing, 2.2);
        float edge = exp(-62.0 * (facing - 0.49) * (facing - 0.49));
        _output.color.rgb += \(ring ? "0.005" : "0.011") * gloss + 0.039 * rim + 0.003 * facing + 0.009 * edge;
        \(load)
        """]
        if ring { m.setValue(NSValue(scnVector3: SCNVector3Zero), forKey: "loadVector") }
        return m
    }

    private let silver = aluminium(shell: true)
    private let metalCap = aluminium(shell: false)
    private let portEdge = finish(0x818489, 0.12, 0.4)
    private let polymer = rubber()
    private let recess = finish(0x050609, 0, 0.45)
    private let ink = finish(0x151313, 0.015, 0.4)
    private let keyLegend = finish(0xc9cacb, 0.04, 0.4)

    init() {
        body.name = "RC003"
        scene.rootNode.addChildNode(body)
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = Double(Self.viewportHeight) / 2
        camera.camera?.zFar = 500
        camera.position.z = 200
        scene.rootNode.addChildNode(camera)
        scene.lightingEnvironment.contents = Self.studio
        scene.lightingEnvironment.intensity = 1.18
        // The camera looks down -Z. Rotating the remote leaves the key light on-axis.
        light(.ambient, 610)
        light(.directional, 400)
        contactShadow()
        housing()
        controls()
        markings()
    }

    private var depressed: [String: CGFloat] = [:]
    private var releaseTasks: [String: DispatchWorkItem] = [:]
    private var downTimes: [String: TimeInterval] = [:]

    // Hold brief taps long enough for the key travel to be visible at normal frame rates.
    // The direction ring pivots on two axes around the stationary OK button.
    func updatePresses(_ targets: [String: CGFloat], animated: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        for (name, key) in keys where depressed[name] != targets[name] ||
            (name == "ring" && depressed["ringY"] != targets["ringY"]) {
            releaseTasks.removeValue(forKey: name)?.cancel()
            if let tilt = targets[name] {
                downTimes[name] = now
                setPose(key, down: true, tilt: tilt, yaw: name == "ring" ? targets["ringY"] ?? 0 : 0, animated: animated)
            } else {
                let delay = (downTimes.removeValue(forKey: name) ?? now) + 0.095 - now
                if animated && delay > 0 {
                    let reset = DispatchWorkItem { [weak self] in
                        guard let self, self.depressed[name] == nil else { return }
                        self.releaseTasks[name] = nil
                        self.setPose(key, down: false, tilt: 0, animated: true)
                    }
                    releaseTasks[name] = reset
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: reset)
                } else {
                    setPose(key, down: false, tilt: 0, animated: animated)
                }
            }
        }
        depressed = targets
    }

    private func setPose(_ key: SCNNode, down: Bool, tilt: CGFloat, yaw: CGFloat = 0, animated: Bool) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = !animated
        SCNTransaction.animationDuration = animated ? (down ? 0.065 : 0.135) : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        let rocker = key.name == "volume"
        if key.name == "ring" {
            // Pivot at the far rim. The centre drops slightly more than
            // radius * sin(tilt) so that neither edge can lift above rest.
            let length = max(Self.ringTilt, hypot(tilt, yaw))
            let x = yaw / length, y = -tilt / length
            key.position.z = down ? 4.47 : 4.94
            key.eulerAngles = SCNVector3(-Self.ringTilt * y, Self.ringTilt * x, 0)
            if let material = key.geometry?.firstMaterial {
                shadeRing(material, direction: SCNVector3(x, y, down ? 1 : 0), animated: animated)
            }
            SCNTransaction.commit()
            return
        }
        let scale: CGFloat = down ? (rocker ? 0.955 : 0.915) : 1
        key.scale = SCNVector3(scale, scale, 1)
        key.position.z = down ? (rocker ? 4.64 : 4.39) : 4.94
        key.eulerAngles = SCNVector3(tilt, yaw, 0)
        SCNTransaction.commit()
    }

    private func shadeRing(_ material: SCNMaterial, direction: SCNVector3, animated: Bool) {
        let value = NSValue(scnVector3: direction)
        let previous = material.value(forKey: "loadVector")
        SCNTransaction.disableActions = true
        material.setValue(value, forKey: "loadVector")
        if animated {
            let fade = CABasicAnimation(keyPath: "loadVector")
            fade.fromValue = previous
            fade.toValue = value
            fade.duration = SCNTransaction.animationDuration
            fade.timingFunction = SCNTransaction.animationTimingFunction
            material.addAnimation(fade, forKey: "loadVector")
        } else {
            material.removeAnimation(forKey: "loadVector")
        }
    }

    private func light(_ type: SCNLight.LightType, _ intensity: CGFloat) {
        let node = SCNNode()
        node.light = SCNLight()
        node.light?.type = type
        node.light?.intensity = intensity
        camera.addChildNode(node)
    }

    private func outline(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: -w/2, y: -h/2, width: w, height: h), xRadius: r, yRadius: r)
    }

    @discardableResult
    private func part(_ parent: SCNNode, _ name: String, _ path: NSBezierPath,
                      _ depth: CGFloat, _ bevel: CGFloat, _ material: SCNMaterial,
                      _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNNode {
        path.flatness = 0.012
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = bevel
        shape.materials = [material]
        let node = SCNNode(geometry: shape)
        node.name = name
        node.position = SCNVector3(x, y, z)
        parent.addChildNode(node)
        return node
    }

    // The soft shadow sits behind the back of the shell and turns with it.
    private func contactShadow() {
        let plane = SCNPlane(width: 46, height: 149)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: """
        #pragma transparent
        #pragma body
        float2 p = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xy;
        float2 d = abs(p) - float2(16.2, 67.5);
        float dist = max(length(max(d, float2(0.0))) + min(max(d.x, d.y), 0.0) - 1.1, 0.0);
        float alpha = 0.075 * exp(-dist * dist * 0.24) + 0.066 * exp(-dist * dist * 1.25);
        _output.color = float4(0.0, 0.0, 0.0, alpha);
        """]
        plane.materials = [m]
        let shadow = SCNNode(geometry: plane)
        shadow.name = "Contact shadow"
        shadow.position = SCNVector3(0, 0, -4.5)
        body.addChildNode(shadow)
    }

    private func housing() {
        // The extrusion is hollow. The bottom face is at local z = 0.09 mm.
        let wall = outline(35, 8.9, 4.4)
        wall.append(outline(33.8, 7.74, 3.83).reversed)
        let shell = part(body, "Aluminium", wall, 137.8, 0.16, silver, 0, 0, 0)
        shell.eulerAngles.x = .pi/2
        for side: CGFloat in [-1, 1] {
            let face = outline(33.9, 7.84, 3.88)
            if side < 0 { face.append(outline(9.3, 3.65, 1.8).reversed) }
            let cap = part(body, side < 0 ? "Bottom" : "Top", face,
                           0.18, 0.04, polymer, 0, side * 68.91, 0)
            cap.eulerAngles.x = -side * .pi/2
            if side < 0 {
                let rim = outline(9.3, 3.65, 1.8)
                rim.append(outline(8.65, 3.1, 1.54).reversed)
                part(cap, "USB-C rim", rim, 0.32, 0.035, portEdge, 0, 0, -0.07)
                part(cap, "USB-C socket", outline(9.3, 3.65, 1.8), 0.1, 0, recess, 0, 0, -0.28)
                part(cap, "Connector", outline(6.45, 0.68, 0.3), 0.21, 0.03, ink, 0, 0, -0.13)
            }
        }
    }

    // Revolve a radial section from the outer wall towards the centre. The
    // adjacent profile samples determine the normal, so the edge rolls smoothly.
    private func turned(_ section: [(CGFloat, CGFloat)], _ material: SCNMaterial) -> SCNGeometry {
        let count = 128
        var vertices = [SCNVector3](), normals = [SCNVector3]()
        var indices = [UInt16]()
        for (i, sample) in section.enumerated() {
            let a = section[max(0, i-1)], b = section[min(section.count-1, i+1)]
            let dr = a.0 - b.0, dz = b.1 - a.1
            let length = hypot(dr, dz)
            for j in 0..<count {
                let angle = 2 * CGFloat.pi * CGFloat(j) / CGFloat(count)
                let x = cos(angle), y = sin(angle)
                vertices.append(SCNVector3(x * sample.0, y * sample.0, sample.1))
                normals.append(SCNVector3(x * dz / length, y * dz / length, dr / length))
                guard i > 0 else { continue }
                let k = (i-1) * count
                let p = UInt16(k+j), q = UInt16(k+(j+1) % count), stride = UInt16(count)
                indices += [p, q, p+stride]
                if sample.0 > 0 { indices += [q, q+stride, p+stride] }
            }
        }
        let uv = vertices.map { CGPoint(x: $0.x, y: $0.y) }
        let mesh = SCNGeometry(sources: [.init(vertices: vertices), .init(normals: normals),
                                         .init(textureCoordinates: uv)],
                               elements: [.init(indices: indices, primitiveType: .triangles)])
        mesh.materials = [material]
        return mesh
    }

    private func crown(_ r: CGFloat) -> SCNGeometry {
        turned([(r, -0.46), (r, -0.19), (r-0.07, -0.03), (r-0.24, 0.13),
                (r-0.65, 0.30), (r-1.32, 0.46), (r-2.3, 0.56), (2, 0.59), (0, 0.59)], polymer)
    }

    private func key(_ name: String, _ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat,
                     _ height: CGFloat? = nil, metal: Bool = false) -> SCNNode {
        let h = height ?? diameter, r = diameter/2
        if name != "ok" {
            // A narrow machined lip outside the shadow gap.
            part(body, name + " lip", outline(diameter + 0.82, h + 0.82, r + 0.41),
                 0.12, 0.05, lip, x, y, 4.47)
            part(body, name + " seat", outline(diameter + 0.52, h + 0.52, r + 0.26),
                 0.16, 0.05, recess, x, y, 4.48)
        }
        let node = SCNNode()
        node.name = name
        node.position = SCNVector3(x, y, 4.94)
        body.addChildNode(node)
        if metal {
            node.geometry = turned([(r,-0.55), (r,0.30), (r-0.04,0.44), (r-0.14,0.55),
                                    (r-0.26,0.59), (r-0.48,0.59), (0,0.59)], metalCap)
        } else if name == "volume" {
            // One rocker with two distinct thumb pads and a low bridge between them.
            part(node, "Bridge", outline(diameter, h, r), 0.68, 0.20, recess, 0, 0, -0.20)
            let pad = crown(r)
            for offset in [-(h-diameter)/2, (h-diameter)/2] {
                let thumb = SCNNode(geometry: pad)
                thumb.position.y = offset
                node.addChildNode(thumb)
            }
        } else if name == "ok" {
            node.geometry = turned([(r,-0.5), (r,0.20), (r-0.04,0.35), (r-0.17,0.47),
                                    (r-0.42,0.53), (r-1.1,0.56), (3,0.59), (0,0.59)], polymer)
        } else if name == "ring" {
            let material = Self.rubber(ring: true)
            node.geometry = turned([(r,-0.5), (r,0.26), (r-0.05,0.43), (r-0.18,0.54),
                                    (r-0.42,0.59), (13.2,0.59), (11,0.53), (9,0.47),
                                    (7.96,0.46), (7.72,0.42), (7.60,0.28), (7.60,-0.49)], material)
        } else {
            node.geometry = crown(r)
        }
        keys[name] = node
        return node
    }

    private let lip = finish(0xd3d3d1, 0.27, 0.42)

    // Extrude the actual stroke outlines, with round ends at the joins.
    private func stroke(_ parent: SCNNode, _ points: [CGPoint], _ width: CGFloat,
                        _ material: SCNMaterial, z: CGFloat = 0.61, closed: Bool = false) {
        var vertices = points
        if closed, let first = points.first { vertices.append(first) }
        for (a,b) in zip(vertices, vertices.dropFirst()) {
            let dx = b.x - a.x, dy = b.y - a.y
            let bar = outline(hypot(dx, dy) + width, width, width/2)
            let node = part(parent, "Inlay", bar, 0.035, 0, material,
                            (a.x+b.x)/2, (a.y+b.y)/2, z)
            node.eulerAngles.z = atan2(dy, dx)
        }
    }

    // A continuous stroke with round tips, also used for the upright ends of the voice cradle.
    private func keyArc(_ node: SCNNode, radius: CGFloat, centerY: CGFloat,
                        opening: CGFloat, rise: CGFloat = 0, width: CGFloat) {
        let start = 90 + opening / 2
        let end = 450 - opening / 2
        let outer = radius + width / 2
        let inner = radius - width / 2
        let center = CGPoint(x: 0, y: centerY)
        let tip = CGPoint(x: radius * cos(end * .pi / 180), y: centerY + radius * sin(end * .pi / 180) + rise)
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: outer, startAngle: start, endAngle: end)
        path.appendArc(withCenter: tip, radius: width / 2, startAngle: end, endAngle: end + 180)
        path.appendArc(withCenter: center, radius: inner, startAngle: end, endAngle: start, clockwise: true)
        path.appendArc(withCenter: CGPoint(x: -tip.x, y: tip.y), radius: width / 2,
                       startAngle: start + 180, endAngle: start + 360)
        path.close()
        part(node, "Inlay", path, 0.035, 0, ink, 0, 0, 0.61)
    }

    private func controls() {
        let power = key("power", -9.15, 61.2, 7.5, metal: true)
        keyArc(power, radius: 1.31, centerY: -0.19, opening: 68, width: 0.29)
        stroke(power, [.init(x: 0, y: 1.51), .init(x: 0, y: -0.18)], 0.29, ink)
        let mic = key("voice", 9.15, 61.2, 7.5, metal: true)
        // The physical RC003 has a tall capsule and a stemless U-shaped cradle.
        let capsule = outline(1.86, 2.60, 0.93)
        capsule.append(outline(1.32, 2.06, 0.66).reversed)
        capsule.windingRule = .evenOdd
        part(mic, "Capsule", capsule, 0.035, 0, ink, 0, 0.32, 0.61)
        keyArc(mic, radius: 1.45, centerY: -0.06, opening: 180, rise: 0.31, width: 0.27)
        let ring = key("ring", 0, 39.5, 28.4)
        _ = key("ok", 0, 39.5, 14.45)
        for i in 0..<4 {
            let angle = CGFloat(i) * .pi/2
            part(ring, "Index", outline(0.28, 1.12, 0.14), 0.045, 0, recess,
                 12.5 * sin(angle), 12.5 * cos(angle), 0.58).eulerAngles.z = -angle
        }
        let back = key("back", -7.2, 18, 11.1)
        stroke(back, [.init(x: 0.47,y: 1.25), .init(x: -0.83,y: 0), .init(x: 0.47,y: -1.25)], 0.38, keyLegend)
        let home = key("home", -7.2, 4.8, 11.1)
        stroke(home, [.init(x: -1.10,y: -1.22), .init(x: -1.10,y: 0.43), .init(x: 0,y: 1.32),
                      .init(x: 1.10,y: 0.43), .init(x: 1.10,y: -1.22)], 0.38, keyLegend, closed: true)
        let menu = key("menu", -7.2, -8.4, 11.1)
        for y: CGFloat in [-0.89, 0, 0.89] {
            stroke(menu, [.init(x: -1.19,y: y), .init(x: 1.19,y: y)], 0.4, keyLegend)
        }
        let volume = key("volume", 7.2, 11.4, 11.1, 24.3)
        for y: CGFloat in [-6.6, 6.6] {
            stroke(volume, [.init(x: -1.18,y: y), .init(x: 1.18,y: y)], 0.4, keyLegend)
        }
        stroke(volume, [.init(x: 0,y: 5.40), .init(x: 0,y: 7.80)], 0.4, keyLegend)
        let tv = key("tv", 7.2, -8.4, 11.1)
        let border = outline(3.75, 3.0, 0.94)
        border.append(outline(3.12, 2.37, 0.64).reversed)
        part(tv, "TV frame", border, 0.04, 0, keyLegend, 0, 0, 0.61)
        stroke(tv, [.init(x: -1.08,y: 0.49), .init(x: -0.17,y: 0.49)], 0.23, keyLegend)
        stroke(tv, [.init(x: -0.62,y: 0.49), .init(x: -0.62,y: -0.51)], 0.23, keyLegend)
        stroke(tv, [.init(x: 0.08,y: 0.49), .init(x: 0.54,y: -0.51), .init(x: 1.0,y: 0.49)], 0.23, keyLegend)
    }

    private func markings() {
        for sign: CGFloat in [-1, 1] {
            let points = [CGPoint(x: -0.18,y: 1.32), CGPoint(x: -1.24,y: 1.32),
                          CGPoint(x: -1.24,y: -1.32), CGPoint(x: -0.67,y: -1.32),
                          CGPoint(x: -0.67,y: 0.48), CGPoint(x: 0.35,y: -0.57)]
            stroke(body, points.map { CGPoint(x: sign * $0.x, y: -34.5 + sign * $0.y) }, 0.39, ink, z: 4.47)
        }
        part(body, "Wordmark", wordmarkPath(), 0.025, 0, ink, 0, -59, 4.47)
    }

    // Trace the printed RC003 lettering in a 90 × 14 grid. Both i strokes
    // are dotless and the rounded a, o and m share the same cap height.
    private func wordmarkPath() -> NSBezierPath {
        let path = NSBezierPath()
        path.windingRule = .evenOdd
        func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { path.line(to: CGPoint(x: x, y: y)) }
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.curve(to: CGPoint(x: x, y: y), controlPoint1: CGPoint(x: x1, y: y1),
                       controlPoint2: CGPoint(x: x2, y: y2))
        }
        func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
        }

        move(0, 0); line(5.2, 7.1); line(0.2, 14); line(4.2, 14)
        line(7.3, 9.5); line(10.5, 14); line(14.4, 14); line(9.4, 7.1)
        line(14.6, 0); line(10.6, 0); line(7.3, 4.7); line(4, 0)
        path.close()
        for x: CGFloat in [18.7, 86.8] { path.append(rounded(x, 0, 3.2, 14, 0.35)) }

        move(27, 10.6)
        curve(34, 12.1, 36.4, 11.2, 36.4, 8.6)
        line(31.5, 8.6)
        curve(27.4, 8.6, 26, 7, 26, 4.3)
        curve(26, 1, 28.1, 0, 32.4, 0)
        curve(37.4, 0, 39.5, 0.8, 39.5, 4.8)
        line(39.5, 8.5)
        curve(39.5, 14.3, 35.3, 14.9, 27, 13.4)
        path.close()
        move(36.4, 6.2); line(36.4, 4.9)
        curve(36.4, 2.8, 35.6, 2.6, 32.6, 2.6)
        curve(30, 2.6, 29.1, 3, 29.1, 4.4)
        curve(29.1, 5.8, 30, 6.2, 32, 6.2)
        path.close()

        path.append(rounded(43.5, 0, 14.5, 14, 6.2))
        path.append(rounded(46.7, 2.9, 8.1, 8.2, 3.5).reversed)

        move(62, 0); line(62, 8.5)
        curve(62, 13.3, 64.4, 14, 67.9, 14)
        curve(70, 14, 71.4, 13.6, 72.3, 12.6)
        curve(73.3, 13.6, 74.6, 14, 76.8, 14)
        curve(80.3, 14, 82.6, 13.3, 82.6, 8.5)
        line(82.6, 0); line(79.4, 0); line(79.4, 8.4)
        curve(79.4, 10.6, 78.8, 11.1, 76.7, 11.1)
        curve(74.5, 11.1, 73.9, 10.5, 73.9, 8.4)
        line(73.9, 0); line(70.7, 0); line(70.7, 8.4)
        curve(70.7, 10.5, 70.1, 11.1, 67.9, 11.1)
        curve(65.8, 11.1, 65.2, 10.6, 65.2, 8.4)
        line(65.2, 0); path.close()

        path.transform(using: AffineTransform(m11: 0.14, m12: 0, m21: 0, m22: 0.14, tX: -6.3, tY: -0.98))
        return path
    }
}
