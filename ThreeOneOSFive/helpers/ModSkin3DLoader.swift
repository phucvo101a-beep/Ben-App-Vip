import Compression
import CryptoKit
import Foundation
import Metal
import SceneKit
import UIKit
import simd

enum ModSkinSlotKind: String, CaseIterable, Identifiable, Hashable {
    case head
    case hair
    case top
    case bottom
    case shoe
    case accessory

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .head: return "modskin.part_head"
        case .hair: return "modskin.part_hair"
        case .top: return "modskin.part_top"
        case .bottom: return "modskin.part_bottom"
        case .shoe: return "modskin.part_shoe"
        case .accessory: return "modskin.part_accessory"
        }
    }

    var systemImage: String {
        switch self {
        case .head: return "face.smiling"
        case .hair: return "sparkles"
        case .top: return "tshirt.fill"
        case .bottom: return "figure.stand"
        case .shoe: return "figure.walk"
        case .accessory: return "headphones"
        }
    }

    var overlayPrefix: String {
        switch self {
        case .head: return "Male_Head_Sc_Djmale_Awakening_Overlay"
        case .hair: return "Male_Hair_Sc_Djmale_Awakening_Overlay"
        case .top: return "Male_Top_Sc_Djmale_Awakening_Overlay"
        case .bottom: return "Male_Bottom_Sc_Djmale_Awakening_Overlay"
        case .shoe: return "Male_Shoe_Sc_Djmale_Awakening_Overlay"
        case .accessory: return "Male_Accessory_Sc_Djmale_Awakening_Overlay"
        }
    }
}

struct ModSkinTexturePayload: Hashable {
    let key: String
    let width: Int
    let height: Int
    let textureFormat: Int32
    let colorSpace: Int32
    let rawBytes: Data
}

struct ModSkinSubMesh {
    let indices: [UInt16]
    let texture: ModSkinTexturePayload?
    let isSkinSurface: Bool
}

struct ModSkin3DPart: Identifiable {
    let id: String
    let category: ModSkinSlotKind
    let meshName: String
    let positions: [SIMD3<Float>]
    let normals: [SIMD3<Float>]
    let uvs: [SIMD2<Float>]
    let submeshes: [ModSkinSubMesh]
    let minY: Float
    let maxY: Float
    let maxAbsX: Float
    let usedHeadFallback: Bool

    var triangleCount: Int {
        submeshes.reduce(0) { $0 + ($1.indices.count / 3) }
    }
}

struct ModSkin3DModel {
    let digest: String
    let parts: [ModSkin3DPart]
    let totalVertices: Int
    let totalTriangles: Int
    let availableCategories: [ModSkinSlotKind]
    let boundingCenter: SIMD3<Float>
    let boundingHeight: Float
}

enum ModSkin3DLoaderError: Error {
    case invalidBundle
    case decompressionFailed
    case noGeometryFound
}

final class ModSkin3DCache {
    static let shared = ModSkin3DCache()
    private let lock = NSLock()
    private var modelsByDigest: [String: ModSkin3DModel] = [:]

    func model(forDigest digest: String) -> ModSkin3DModel? {
        lock.lock()
        defer { lock.unlock() }
        return modelsByDigest[digest]
    }

    func store(_ model: ModSkin3DModel) {
        lock.lock()
        defer { lock.unlock() }
        if modelsByDigest.count > 12 {
            modelsByDigest.removeAll()
        }
        modelsByDigest[model.digest] = model
    }
}

enum ModSkin3DLoader {
    static func digest(for project: PatchProject) -> String {
        var hasher = SHA256()
        for rule in project.rules {
            hasher.update(data: rule.replacementData)
        }
        return Data(hasher.finalize().prefix(8)).map { String(format: "%02X", $0) }.joined()
    }

    static func loadModel(from project: PatchProject) throws -> ModSkin3DModel {
        let key = digest(for: project)
        if let cached = ModSkin3DCache.shared.model(forDigest: key) {
            return cached
        }

        for rule in project.rules {
            if let model = try? parseUnityFSModel(data: rule.replacementData, digest: key),
               !model.parts.isEmpty {
                ModSkin3DCache.shared.store(model)
                return model
            }
        }
        throw ModSkin3DLoaderError.noGeometryFound
    }

    // MARK: - SceneKit Builders

    @MainActor
    static func buildSCNNode(
        model: ModSkin3DModel,
        visibleCategories: Set<ModSkinSlotKind>,
        wireframe: Bool,
        metalDevice: MTLDevice?,
        textureCache: ModSkinSceneTextureCache
    ) -> SCNNode {
        let root = SCNNode()
        let activeParts = model.parts.filter { visibleCategories.contains($0.category) }

        for part in activeParts {
            let validSubmeshes = part.submeshes.filter { $0.indices.count >= 3 }
            guard !validSubmeshes.isEmpty else { continue }

            let scnVertices = part.positions.map { SCNVector3($0.x, $0.y, $0.z) }
            let vertexSource = SCNGeometrySource(vertices: scnVertices)

            let scnNormals = part.normals.map { SCNVector3($0.x, $0.y, $0.z) }
            let normalSource = SCNGeometrySource(normals: scnNormals)

            let scnUVs = part.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            let uvSource = SCNGeometrySource(textureCoordinates: scnUVs)

            var elements: [SCNGeometryElement] = []
            var materials: [SCNMaterial] = []
            let needsDoubleSided = (part.category == .hair || part.category == .accessory || part.category == .top)

            for sub in validSubmeshes {
                let indexData = sub.indices.withUnsafeBufferPointer { Data(buffer: $0) }
                let element = SCNGeometryElement(
                    data: indexData,
                    primitiveType: .triangles,
                    primitiveCount: sub.indices.count / 3,
                    bytesPerIndex: MemoryLayout<UInt16>.size
                )
                elements.append(element)

                let material = SCNMaterial()
                material.lightingModel = .blinn
                material.shininess = 0.14
                material.specular.contents = UIColor(white: 0.16, alpha: 1)
                material.isDoubleSided = needsDoubleSided
                material.fillMode = wireframe ? .lines : .fill

                if let payload = sub.texture,
                   let resolved = textureCache.resolveContents(
                       for: payload,
                       metalDevice: metalDevice
                   ) {
                    material.diffuse.contents = resolved
                    material.diffuse.wrapS = .repeat
                    material.diffuse.wrapT = .repeat
                    material.diffuse.magnificationFilter = .linear
                    material.diffuse.minificationFilter = .linear
                    material.diffuse.mipFilter = .linear
                    if part.category == .hair || part.category == .accessory {
                        material.transparencyMode = .aOne
                    }
                } else {
                    material.diffuse.contents = fallbackTint(for: part.category, isSkin: sub.isSkinSurface)
                }

                materials.append(material)
            }

            let geometry = SCNGeometry(
                sources: [vertexSource, normalSource, uvSource],
                elements: elements
            )
            geometry.materials = materials

            let partNode = SCNNode(geometry: geometry)
            partNode.name = part.category.rawValue
            root.addChildNode(partNode)
        }

        return root
    }

    private static func fallbackTint(for category: ModSkinSlotKind, isSkin: Bool) -> UIColor {
        if isSkin {
            return UIColor(red: 0.78, green: 0.62, blue: 0.51, alpha: 1)
        }
        switch category {
        case .head: return UIColor(red: 0.80, green: 0.64, blue: 0.53, alpha: 1)
        case .hair: return UIColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1)
        case .top: return UIColor(red: 0.28, green: 0.36, blue: 0.48, alpha: 1)
        case .bottom: return UIColor(red: 0.16, green: 0.19, blue: 0.25, alpha: 1)
        case .shoe: return UIColor(red: 0.25, green: 0.28, blue: 0.34, alpha: 1)
        case .accessory: return UIColor(red: 0.52, green: 0.74, blue: 0.94, alpha: 1)
        }
    }

    // MARK: - UnityFS Parsing

    private static func parseUnityFSModel(data: Data, digest: String) throws -> ModSkin3DModel {
        let nodes = try decompressUnityFS(data: data)
        guard let cabEntry = nodes.first(where: { !$0.key.hasSuffix(".resS") && !$0.key.hasSuffix(".resource") }) else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        let cabData = cabEntry.value
        let resSData = nodes.first(where: { $0.key.hasSuffix(".resS") })?.value ?? Data()

        let serialized = try SerializedFile.parse(data: cabData)

        // 1. Parse all Material / UMAMaterial metadata
        var umaMaterials: [Int64: (name: String, useSkin: Bool)] = [:]
        var overlaysByName: [String: Int64] = [:]
        var slots: [SlotDescriptor] = []

        for obj in serialized.objects.values where obj.classID == 114 {
            let rootFieldNames = Set(obj.typeNodes.filter { $0.level == 1 }.map(\.name))
            if rootFieldNames.contains("overlayName") {
                if case .dict(let fields) = serialized.decodeValue(for: obj) {
                    let name = fields["overlayName"]?.stringValue ?? ""
                    let texList = fields["textureList"]?.arrayValue ?? []
                    let firstTexPID = texList.first?.dictValue?["m_PathID"]?.int64Value ?? 0
                    if !name.isEmpty, firstTexPID != 0 {
                        overlaysByName[name] = firstTexPID
                    }
                }
            } else if rootFieldNames.contains("useSkin") {
                if case .dict(let fields) = serialized.decodeValue(for: obj) {
                    let name = fields["m_Name"]?.stringValue ?? ""
                    let useSkin = (fields["useSkin"]?.int64Value ?? 0) != 0
                    umaMaterials[obj.pathID] = (name, useSkin)
                }
            } else if rootFieldNames.contains("slotName") {
                if case .dict(let fields) = serialized.decodeValue(for: obj) {
                    let slotName = fields["slotName"]?.stringValue ?? ""
                    let meshPID = fields["meshAsset"]?.dictValue?["m_PathID"]?.int64Value ?? 0
                    let matPID = fields["material"]?.dictValue?["m_PathID"]?.int64Value ?? 0
                    let ovPID = fields["overlayAsset"]?.dictValue?["m_PathID"]?.int64Value ?? 0
                    let subIdx = Int(fields["subMeshIndex"]?.int64Value ?? 0)
                    if !slotName.isEmpty, meshPID != 0 {
                        slots.append(
                            SlotDescriptor(
                                slotName: slotName,
                                meshPathID: meshPID,
                                materialPathID: matPID,
                                overlayPathID: ovPID,
                                subMeshIndex: subIdx
                            )
                        )
                    }
                }
            }
        }

        // Cache Texture2D payloads by PathID on demand
        var textureCacheByPID: [Int64: ModSkinTexturePayload] = [:]
        func textureForPID(_ pid: Int64) -> ModSkinTexturePayload? {
            if let existing = textureCacheByPID[pid] {
                return existing
            }
            guard let texObj = serialized.objects[pid], texObj.classID == 28,
                  let tex = parseTexture2D(
                      data: cabData,
                      offset: texObj.offset,
                      size: texObj.size,
                      resSData: resSData,
                      endian: serialized.isBigEndian,
                      pid: pid
                  ) else {
                return nil
            }
            textureCacheByPID[pid] = tex
            return tex
        }

        func textureForCategory(_ category: ModSkinSlotKind, forceSkin: Bool) -> ModSkinTexturePayload? {
            if forceSkin {
                let skinNames = [
                    "Male_Top_Cos_Skin_Desert_Overlay_N",
                    "Male_Top_Cos_Skin_Desert_Overlay"
                ]
                for key in skinNames {
                    if let pid = overlaysByName[key], let tex = textureForPID(pid) {
                        return tex
                    }
                }
            }
            let primary = category.overlayPrefix + "_N"
            let fallback = category.overlayPrefix
            if let pid = overlaysByName[primary], let tex = textureForPID(pid) {
                return tex
            }
            if let pid = overlaysByName[fallback], let tex = textureForPID(pid) {
                return tex
            }
            // Fuzzy fallback matching category token (e.g. *_Hair_*Overlay*)
            let token = "_\(category.rawValue.lowercased())_"
            let fuzzyMatches = overlaysByName.keys
                .filter { $0.lowercased().contains(token) && !$0.lowercased().contains("vfx") && !$0.lowercased().contains("matcap") && !$0.lowercased().contains("hairroot") }
                .sorted { $0.hasSuffix("_N") && !$1.hasSuffix("_N") }
            for key in fuzzyMatches {
                if let pid = overlaysByName[key], let tex = textureForPID(pid) {
                    return tex
                }
            }
            return nil
        }

        // 2. Group _N slots by category cleanly
        var builtParts: [ModSkin3DPart] = []
        var seenMeshSignatures = Set<Data>()

        for category in ModSkinSlotKind.allCases {
            let matching = slots.filter { slot in
                guard slotCategory(for: slot.slotName) == category else { return false }
                let matName = umaMaterials[slot.materialPathID]?.name ?? ""
                if matName.contains("Dissolve") || matName.contains("Effect") {
                    return false
                }
                return true
            }

            let preferredSlots = matching.filter { $0.slotName.contains("_N") }
            let candidates = preferredSlots.isEmpty ? matching : preferredSlots
            guard !candidates.isEmpty else { continue }

            // Collect candidate meshes ordered by vertex density and specificity
            let groupedByMesh = Dictionary(grouping: candidates, by: \.meshPathID)
            let orderedMeshIDs = groupedByMesh.keys.sorted()

            for meshPID in orderedMeshIDs {
                guard let meshObj = serialized.objects[meshPID],
                      let decodedMesh = decodeUMAMeshAsset(
                          serialized: serialized,
                          obj: meshObj,
                          category: category
                      ) else {
                    continue
                }

                // Deduplicate combined bodysuits shared between Top and Bottom
                var sigHasher = SHA256()
                var vcLE = Int32(decodedMesh.positions.count).littleEndian
                sigHasher.update(data: Data(bytes: &vcLE, count: 4))
                sigHasher.update(data: decodedMesh.rawVertPrefix)
                for subIndices in decodedMesh.submeshIndices {
                    var cnt = Int32(subIndices.count).littleEndian
                    sigHasher.update(data: Data(bytes: &cnt, count: 4))
                }
                let signature = Data(sigHasher.finalize())
                guard seenMeshSignatures.insert(signature).inserted else { continue }

                let meshSlots = groupedByMesh[meshPID] ?? []
                let nonEmptySubIndices = decodedMesh.submeshIndices.enumerated().filter { $0.element.count >= 3 }
                guard !nonEmptySubIndices.isEmpty else { continue }

                var resolvedSubmeshes: [ModSkinSubMesh] = []
                let clothTex = textureForCategory(category, forceSkin: false)
                let skinTex = textureForCategory(category, forceSkin: true)

                for (subIdx, indices) in nonEmptySubIndices {
                    let matchingSlots = meshSlots.filter { $0.subMeshIndex == subIdx }
                    let isExplicitSkin = matchingSlots.contains { slot in
                        guard let mat = umaMaterials[slot.materialPathID] else { return false }
                        return mat.useSkin && mat.name.contains("Skin")
                    }
                    let isExplicitCloth = matchingSlots.contains { slot in
                        guard let mat = umaMaterials[slot.materialPathID] else { return false }
                        return !mat.useSkin || mat.name.contains("Cloth") || mat.name.contains("Hair")
                    }

                    var useSkinTexture = false
                    if category == .top || category == .bottom {
                        if nonEmptySubIndices.count >= 2 {
                            if isExplicitCloth {
                                useSkinTexture = false
                            } else if isExplicitSkin {
                                // Check whether a combined suit spans full pants height; if so, keep pants cloth texture.
                                let bounds = boundsForIndices(indices, in: decodedMesh.positions)
                                let ySpan = bounds.maxY - bounds.minY
                                if category == .bottom && ySpan >= 0.45 && clothTex != nil {
                                    useSkinTexture = false
                                } else {
                                    useSkinTexture = true
                                }
                            } else {
                                // Fallback heuristic when modders break Slot.subMeshIndex
                                let allBounds = nonEmptySubIndices.map { boundsForIndices($0.element, in: decodedMesh.positions) }
                                let myBounds = boundsForIndices(indices, in: decodedMesh.positions)
                                if category == .top {
                                    let maxArmExtent = allBounds.map { max(abs($0.minX), abs($0.maxX)) }.max() ?? 0
                                    let minArmExtent = allBounds.map { max(abs($0.minX), abs($0.maxX)) }.min() ?? 0
                                    let myExtent = max(abs(myBounds.minX), abs(myBounds.maxX))
                                    useSkinTexture = (maxArmExtent > 0.88 && minArmExtent < 0.72 && myExtent > 0.85) || (subIdx == 1 && !matchingSlots.isEmpty)
                                } else {
                                    useSkinTexture = (myBounds.maxY - myBounds.minY) < 0.42
                                }
                            }
                        }
                    }

                    let chosenTex: ModSkinTexturePayload? = (useSkinTexture ? skinTex : clothTex) ?? clothTex ?? skinTex
                    resolvedSubmeshes.append(
                        ModSkinSubMesh(
                            indices: indices,
                            texture: chosenTex,
                            isSkinSurface: useSkinTexture
                        )
                    )
                }

                var finalPositions = decodedMesh.positions
                var finalNormals = decodedMesh.normals
                relaxBindPose(positions: &finalPositions, normals: &finalNormals)

                let ys = finalPositions.map(\.y)
                let maxAbsX = finalPositions.reduce(Float(0)) { max($0, abs($1.x)) }
                let part = ModSkin3DPart(
                    id: "\(category.rawValue)-\(meshPID)",
                    category: category,
                    meshName: decodedMesh.meshName,
                    positions: finalPositions,
                    normals: finalNormals,
                    uvs: decodedMesh.uvs,
                    submeshes: resolvedSubmeshes,
                    minY: ys.min() ?? 0,
                    maxY: ys.max() ?? 1,
                    maxAbsX: maxAbsX,
                    usedHeadFallback: decodedMesh.usedHeadFallback
                )
                builtParts.append(part)
                break
            }
        }

        // Suppress dummy Alok base meshes when a modder replaces the full character or full suit inside another slot
        // (e.g. full-body Spider-Man/Captain inside Hair, or full-body suit inside Accessory).
        if let fullCharPart = builtParts.first(where: { part in
            (part.category == .hair || part.category == .accessory)
                && part.minY <= 0.15
                && part.maxY >= 1.45
                && part.maxAbsX >= 0.72
                && part.positions.count >= 2500
        }) {
            builtParts.removeAll { $0.id != fullCharPart.id }
        } else if let fullSuitPart = builtParts.first(where: { part in
            part.category == .accessory
                && part.minY <= 0.15
                && part.maxY >= 1.25
                && part.maxAbsX >= 0.72
                && part.positions.count >= 2500
        }) {
            builtParts.removeAll { part in
                part.id != fullSuitPart.id && (part.category == .top || part.category == .bottom || part.category == .shoe)
            }
        }

        let hasCustomHeadCover = builtParts.contains { part in
            (part.category == .hair || part.category == .accessory)
                && part.positions.count >= 2000
                && part.minY <= 1.40
                && part.maxY >= 1.55
        }
        if hasCustomHeadCover {
            builtParts.removeAll { $0.category == .head && $0.usedHeadFallback }
        }

        guard !builtParts.isEmpty else {
            throw ModSkin3DLoaderError.noGeometryFound
        }

        var minPos = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxPos = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var totalVerts = 0
        var totalTris = 0

        for part in builtParts {
            totalVerts += part.positions.count
            totalTris += part.triangleCount
            for p in part.positions {
                minPos = simd_min(minPos, p)
                maxPos = simd_max(maxPos, p)
            }
        }

        let center = (minPos + maxPos) * 0.5
        let height = max(0.3, maxPos.y - minPos.y)
        let categories = ModSkinSlotKind.allCases.filter { cat in
            builtParts.contains(where: { $0.category == cat })
        }

        return ModSkin3DModel(
            digest: digest,
            parts: builtParts,
            totalVertices: totalVerts,
            totalTriangles: totalTris,
            availableCategories: categories,
            boundingCenter: center,
            boundingHeight: height
        )
    }

    private static func slotCategory(for slotName: String) -> ModSkinSlotKind? {
        let lower = slotName.lowercased()
        if lower.contains("_head_") { return .head }
        if lower.contains("_hair_") && !lower.contains("hairroot") { return .hair }
        if lower.contains("_top_") { return .top }
        if lower.contains("_bottom_") { return .bottom }
        if lower.contains("_shoe_") { return .shoe }
        if lower.contains("_accessory_") { return .accessory }
        return nil
    }

    private static func boundsForIndices(_ indices: [UInt16], in positions: [SIMD3<Float>]) -> (minX: Float, maxX: Float, minY: Float, maxY: Float) {
        var minX: Float = .greatestFiniteMagnitude
        var maxX: Float = -.greatestFiniteMagnitude
        var minY: Float = .greatestFiniteMagnitude
        var maxY: Float = -.greatestFiniteMagnitude
        for idx in indices {
            let p = positions[Int(idx)]
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return (minX, maxX, minY, maxY)
    }

    private static func relaxBindPose(positions: inout [SIMD3<Float>], normals: inout [SIMD3<Float>]) {
        // Free Fire UMAMeshAssets export meshes in a wide rigging A-pose (arms out to |x| ~1.07m, ankles spread to |x| ~0.48m).
        // Separate arm vertices (strictly above the underarm line so jacket hems/hips stay untouched) and leg vertices in raw
        // coordinates before transforming so combined bodysuits and separate slots align cleanly in a natural standing stance.
        let hasOutstretchedArms = positions.contains { abs($0.x) > 0.58 && $0.y >= 0.72 && $0.y <= 1.48 }
        let hasSplayedLegs = positions.contains { $0.y < 0.55 && abs($0.x) > 0.15 }
        guard hasOutstretchedArms || hasSplayedLegs else { return }

        var shoulderYSum: Float = 0
        var shoulderCount: Int = 0
        if hasOutstretchedArms {
            for p in positions {
                let ax = abs(p.x)
                if ax >= 0.17 && ax <= 0.27 && p.y >= 1.20 && p.y <= 1.38 {
                    shoulderYSum += p.y
                    shoulderCount += 1
                }
            }
        }
        let detectedShoulderY = shoulderCount > 0 ? (shoulderYSum / Float(shoulderCount)) : 1.29
        let shoulderY = min(1.33, max(1.23, detectedShoulderY))
        let shoulderX: Float = 0.175
        let armTransitionSpan: Float = 0.10
        let maxArmCompress: Float = 0.24
        let maxArmDownAngle: Float = 0.66

        let hipY: Float = 0.88
        let hipX: Float = 0.095
        let maxLegInwardAngle: Float = 0.15

        for i in positions.indices {
            let p = positions[i]
            let ax = abs(p.x)
            let sign: Float = p.x >= 0 ? 1.0 : -1.0

            // 1. Arm relaxation (strictly above underarm boundary so torso hem, pockets, and waist never warp downward)
            if hasOutstretchedArms, ax > shoulderX, p.y <= 1.48 {
                let u = min(1.0, max(0.0, (ax - shoulderX) / 0.82))
                let armMinY: Float = 1.15 - 0.42 * u
                if p.y >= armMinY {
                    let t = min(1.0, (ax - shoulderX) / armTransitionSpan)
                    let px = sign * shoulderX
                    let scale = 1.0 - maxArmCompress * t * u
                    let dx = (p.x - px) * scale
                    let dy = (p.y - shoulderY) * scale
                    let angle = -maxArmDownAngle * sign * t
                    let c = cos(angle)
                    let s = sin(angle)
                    positions[i] = SIMD3<Float>(
                        px + dx * c - dy * s,
                        shoulderY + dx * s + dy * c,
                        p.z + 0.04 * (t * u)
                    )
                    if i < normals.count {
                        let n = normals[i]
                        let rotated = SIMD3<Float>(n.x * c - n.y * s, n.x * s + n.y * c, n.z)
                        let len = simd_length(rotated)
                        normals[i] = len > 0.0001 ? (rotated / len) : n
                    }
                    continue
                }
            }

            // 2. Leg relaxation (disjoint from outstretched hands via ax <= 0.56 in raw A-pose)
            if hasSplayedLegs, p.y < hipY, ax > 0.025, ax <= 0.56 {
                let vy = min(1.0, (hipY - p.y) / 0.20)
                let vx = min(1.0, (ax - 0.025) / 0.08)
                let t = vy * vx
                let px = sign * hipX
                let dx = p.x - px
                let dy = p.y - hipY
                let angle = -maxLegInwardAngle * sign * t
                let c = cos(angle)
                let s = sin(angle)
                positions[i] = SIMD3<Float>(px + dx * c - dy * s, hipY + dx * s + dy * c, p.z)
                if i < normals.count {
                    let n = normals[i]
                    let rotated = SIMD3<Float>(n.x * c - n.y * s, n.x * s + n.y * c, n.z)
                    let len = simd_length(rotated)
                    normals[i] = len > 0.0001 ? (rotated / len) : n
                }
            }
        }
    }

    private struct DecodedMeshRaw {
        let meshName: String
        let positions: [SIMD3<Float>]
        let normals: [SIMD3<Float>]
        let uvs: [SIMD2<Float>]
        let submeshIndices: [[UInt16]]
        let rawVertPrefix: Data
        let usedHeadFallback: Bool
    }

    private static func decodeUMAMeshAsset(
        serialized: SerializedFile,
        obj: SerializedObjectEntry,
        category: ModSkinSlotKind
    ) -> DecodedMeshRaw? {
        guard case .dict(let fields) = serialized.decodeValue(for: obj),
              let md = fields["meshData"]?.dictValue else {
            return nil
        }

        let meshName = fields["meshName"]?.stringValue ?? fields["m_Name"]?.stringValue ?? category.rawValue
        let vertexCount = Int(md["vertexCount"]?.int64Value ?? 0)
        guard vertexCount > 0, vertexCount <= 65_535,
              let optVerts = md["optimizedVertArray"]?.dataValue,
              optVerts.count >= vertexCount * 6 else {
            return nil
        }

        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity(vertexCount)
        optVerts.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            for i in 0..<vertexCount {
                let base = i * 6
                let ux = (UInt16(bytes[base]) << 8) | UInt16(bytes[base + 1])
                let uy = (UInt16(bytes[base + 2]) << 8) | UInt16(bytes[base + 3])
                let uz = (UInt16(bytes[base + 4]) << 8) | UInt16(bytes[base + 5])
                let fx = Float(Int(ux) - 32_768) / 10_000.0
                let fy = Float(Int(uy) - 32_768) / 10_000.0
                let fz = Float(Int(uz) - 32_768) / 10_000.0
                // Pure -90 deg X rotation: Unity (X, Y_depth, Z_up) -> SceneKit (X, Z_up, -Y_depth)
                positions.append(SIMD3<Float>(fx, fz, -fy))
            }
        }

        var normals: [SIMD3<Float>] = []
        normals.reserveCapacity(vertexCount)
        if let optNorms = md["optimizedNormalArray"]?.dataValue, optNorms.count >= vertexCount * 3 {
            optNorms.withUnsafeBytes { rawBuf in
                let bytes = rawBuf.bindMemory(to: UInt8.self)
                for i in 0..<vertexCount {
                    let base = i * 3
                    let nx = (Float(bytes[base]) - 128.0) / 127.5
                    let ny = (Float(bytes[base + 1]) - 128.0) / 127.5
                    let nz = (Float(bytes[base + 2]) - 128.0) / 127.5
                    let vec = SIMD3<Float>(nx, nz, -ny)
                    let len = simd_length(vec)
                    normals.append(len > 0.0001 ? (vec / len) : SIMD3<Float>(0, 1, 0))
                }
            }
        } else {
            normals = Array(repeating: SIMD3<Float>(0, 1, 0), count: vertexCount)
        }

        var uvs: [SIMD2<Float>] = []
        uvs.reserveCapacity(vertexCount)
        if let packedUVs = md["optimizeduv"]?.arrayValue, packedUVs.count >= vertexCount {
            for entry in packedUVs.prefix(vertexCount) {
                let word = UInt32(truncatingIfNeeded: entry.int64Value ?? 0)
                let u = Float(word & 0xFFFF) / 65_535.0
                let v = Float((word >> 16) & 0xFFFF) / 65_535.0
                uvs.append(SIMD2<Float>(u, v))
            }
        } else {
            uvs = Array(repeating: .zero, count: vertexCount)
        }

        var submeshIndices: [[UInt16]] = []
        if let optSubs = md["optimizedSubMeshArray"]?.arrayValue {
            for item in optSubs {
                guard let triData = item.dictValue?["trianglesArray"]?.dataValue, triData.count >= 6 else {
                    submeshIndices.append([])
                    continue
                }
                submeshIndices.append(decodeTriangleIndicesBE(triData, vertexCount: vertexCount))
            }
        }

        // Many Free Fire ModSkin packages clear Head trianglesArray while leaving the exact 636 StreamerGuy vertices intact.
        var usedHeadFallback = false
        let totalIndices = submeshIndices.reduce(0) { $0 + $1.count }
        if totalIndices == 0, category == .head, vertexCount == 636,
           let fallbackData = streamerGuyHeadTrianglesData {
            submeshIndices = [decodeTriangleIndicesBE(fallbackData, vertexCount: vertexCount)]
            usedHeadFallback = true
        }

        return DecodedMeshRaw(
            meshName: meshName,
            positions: positions,
            normals: normals,
            uvs: uvs,
            submeshIndices: submeshIndices,
            rawVertPrefix: Data(optVerts.prefix(64)),
            usedHeadFallback: usedHeadFallback
        )
    }

    private static func decodeTriangleIndicesBE(_ data: Data, vertexCount: Int) -> [UInt16] {
        let indexCount = (data.count / 2 / 3) * 3
        guard indexCount >= 3 else { return [] }
        var result: [UInt16] = []
        result.reserveCapacity(indexCount)
        data.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            for i in stride(from: 0, to: indexCount * 2, by: 6) {
                let a = (UInt16(bytes[i]) << 8) | UInt16(bytes[i + 1])
                let b = (UInt16(bytes[i + 2]) << 8) | UInt16(bytes[i + 3])
                let c = (UInt16(bytes[i + 4]) << 8) | UInt16(bytes[i + 5])
                if Int(a) < vertexCount, Int(b) < vertexCount, Int(c) < vertexCount {
                    result.append(a)
                    result.append(b)
                    result.append(c)
                }
            }
        }
        return result
    }

    // MARK: - UnityFS Decompression

    private static func decompressUnityFS(data: Data) throws -> [String: Data] {
        let reader = UnityBinaryReader(data: data, isBigEndian: true)
        let signature = try reader.readCString()
        guard signature == "UnityFS" else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        let formatVersion = try reader.readUInt32()
        _ = try reader.readCString()
        _ = try reader.readCString()
        _ = try reader.readUInt64()
        let compInfoSize = Int(try reader.readUInt32())
        let uncompInfoSize = Int(try reader.readUInt32())
        let flags = try reader.readUInt32()

        if formatVersion >= 7 {
            try reader.align(16)
        }
        let blocksDataStart = reader.offset

        guard compInfoSize > 0, compInfoSize <= data.count, uncompInfoSize > 0 else {
            throw ModSkin3DLoaderError.invalidBundle
        }

        let infoStart: Int
        if (flags & 0x80) != 0 {
            infoStart = data.count - compInfoSize
        } else {
            infoStart = blocksDataStart
        }
        guard infoStart >= 0, infoStart + compInfoSize <= data.count else {
            throw ModSkin3DLoaderError.invalidBundle
        }

        let compressedInfo = data.subdata(in: infoStart..<(infoStart + compInfoSize))
        let infoData = try decompressBlock(
            compressedInfo,
            uncompressedSize: uncompInfoSize,
            compressionType: Int(flags & 0x3F)
        )

        let infoReader = UnityBinaryReader(data: infoData, isBigEndian: true)
        try infoReader.skip(16)
        let blockCount = Int(try infoReader.readUInt32())
        guard blockCount >= 0, blockCount <= 1024 else {
            throw ModSkin3DLoaderError.invalidBundle
        }

        var blocks: [(uncomp: Int, comp: Int, compType: Int)] = []
        blocks.reserveCapacity(blockCount)
        for _ in 0..<blockCount {
            let u = Int(try infoReader.readUInt32())
            let c = Int(try infoReader.readUInt32())
            let f = Int(try infoReader.readUInt16())
            blocks.append((u, c, f & 0x3F))
        }

        let nodeCount = Int(try infoReader.readUInt32())
        guard nodeCount >= 0, nodeCount <= 512 else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        var directory: [(offset: Int, size: Int, name: String)] = []
        directory.reserveCapacity(nodeCount)
        for _ in 0..<nodeCount {
            let off = Int(try infoReader.readUInt64())
            let sz = Int(try infoReader.readUInt64())
            _ = try infoReader.readUInt32()
            let name = try infoReader.readCString()
            directory.append((off, sz, name))
        }

        var cursor = (flags & 0x80) != 0 ? blocksDataStart : (infoStart + compInfoSize)
        var rawStream = Data()
        let expectedTotal = blocks.reduce(0) { $0 + $1.uncomp }
        if expectedTotal > 0, expectedTotal <= 64 * 1024 * 1024 {
            rawStream.reserveCapacity(expectedTotal)
        }

        for block in blocks {
            guard cursor + block.comp <= data.count else {
                throw ModSkin3DLoaderError.invalidBundle
            }
            let slice = data.subdata(in: cursor..<(cursor + block.comp))
            cursor += block.comp
            let decoded = try decompressBlock(slice, uncompressedSize: block.uncomp, compressionType: block.compType)
            rawStream.append(decoded)
        }

        var output: [String: Data] = [:]
        for entry in directory {
            guard entry.offset >= 0, entry.size >= 0, entry.offset + entry.size <= rawStream.count else {
                continue
            }
            output[entry.name] = rawStream.subdata(in: entry.offset..<(entry.offset + entry.size))
        }
        return output
    }

    private static func decompressBlock(_ src: Data, uncompressedSize: Int, compressionType: Int) throws -> Data {
        switch compressionType {
        case 0:
            return src
        case 1:
            guard uncompressedSize >= 0, uncompressedSize <= 64 * 1024 * 1024 else {
                throw ModSkin3DLoaderError.decompressionFailed
            }
            if uncompressedSize == 0 { return Data() }
            var output = Data(count: uncompressedSize)
            let status = src.withUnsafeBytes { srcBuf -> Int32 in
                output.withUnsafeMutableBytes { dstBuf -> Int32 in
                    guard let sPtr = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let dPtr = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return -1
                    }
                    return threeone_lzma_decompress(sPtr, src.count, dPtr, uncompressedSize)
                }
            }
            guard status == 0 else {
                throw ModSkin3DLoaderError.decompressionFailed
            }
            return output
        case 2, 3:
            guard uncompressedSize >= 0, uncompressedSize <= 64 * 1024 * 1024 else {
                throw ModSkin3DLoaderError.decompressionFailed
            }
            if uncompressedSize == 0 { return Data() }
            var output = Data(count: uncompressedSize)
            let decodedSize = src.withUnsafeBytes { srcBuf -> Int in
                output.withUnsafeMutableBytes { dstBuf -> Int in
                    guard let sPtr = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let dPtr = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return 0
                    }
                    return compression_decode_buffer(dPtr, uncompressedSize, sPtr, src.count, nil, COMPRESSION_LZ4_RAW)
                }
            }
            guard decodedSize == uncompressedSize else {
                throw ModSkin3DLoaderError.decompressionFailed
            }
            return output
        default:
            throw ModSkin3DLoaderError.decompressionFailed
        }
    }

    private static func parseTexture2D(
        data: Data,
        offset: Int,
        size: Int,
        resSData: Data,
        endian: Bool,
        pid: Int64
    ) -> ModSkinTexturePayload? {
        guard offset >= 0, offset + size <= data.count else { return nil }
        let slice = data.subdata(in: offset..<(offset + size))
        let reader = UnityBinaryReader(data: slice, isBigEndian: endian)
        do {
            let nameLen = Int(try reader.readUInt32())
            try reader.skip(nameLen)
            try reader.align(4)
            try reader.skip(8)
            let width = Int(try reader.readInt32())
            let height = Int(try reader.readInt32())
            _ = try reader.readUInt32()
            _ = try reader.readInt32()
            let texFmt = try reader.readInt32()
            _ = try reader.readInt32()
            try reader.skip(4)
            let groupLen = Int(try reader.readUInt32())
            try reader.skip(groupLen)
            try reader.align(4)
            try reader.skip(4 + 12 + 24 + 4)
            let colorSpace = try reader.readInt32()
            let pbLen = Int(try reader.readUInt32())
            try reader.skip(pbLen)
            try reader.align(4)
            let imgLen = Int(try reader.readUInt32())
            let inlineBytes = imgLen > 0 ? try reader.readBytes(count: imgLen) : Data()
            try reader.align(4)
            let streamOffsetU64 = try reader.readUInt64()
            let streamSizeU32 = try reader.readUInt32()

            let payloadBytes: Data
            if !inlineBytes.isEmpty {
                payloadBytes = inlineBytes
            } else if streamSizeU32 > 0,
                      streamOffsetU64 <= UInt64(resSData.count),
                      UInt64(streamSizeU32) <= UInt64(resSData.count) - streamOffsetU64 {
                let start = Int(streamOffsetU64)
                let end = start + Int(streamSizeU32)
                payloadBytes = resSData.subdata(in: start..<end)
            } else {
                return nil
            }

            guard width > 0, height > 0 else { return nil }
            return ModSkinTexturePayload(
                key: "\(pid)-\(width)x\(height)-\(texFmt)-\(payloadBytes.prefix(16).hashValue)",
                width: width,
                height: height,
                textureFormat: texFmt,
                colorSpace: colorSpace,
                rawBytes: payloadBytes
            )
        } catch {
            return nil
        }
    }

    // Raw deflate (wbits=-15) trianglesArray for Male_Head_Sc_StreamerGuy_N (1,200 triangles / 636 vertices)
    private static let streamerGuyHeadTrianglesBase64 =
        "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"

    private static var streamerGuyHeadTrianglesData: Data? = {
        guard let compressed = Data(base64Encoded: streamerGuyHeadTrianglesBase64) else {
            return nil
        }
        return try? (compressed as NSData).decompressed(using: .zlib) as Data
    }()
}

// MARK: - Material / Texture GPU Cache

@MainActor
final class ModSkinSceneTextureCache {
    private var resolvedContentsByKey: [String: Any] = [:]

    func resolveContents(for payload: ModSkinTexturePayload, metalDevice: MTLDevice?) -> Any? {
        if let cached = resolvedContentsByKey[payload.key] {
            return cached
        }

        let isSRGB = payload.colorSpace != 0
        switch payload.textureFormat {
        case 32, 33:
            if let img = decodePVRTC4(payload) {
                resolvedContentsByKey[payload.key] = img
                return img
            }
        case 3, 4:
            if let img = decodeUncompressedRGB(payload) {
                resolvedContentsByKey[payload.key] = img
                return img
            }
        case 48...59:
            if let device = metalDevice ?? MTLCreateSystemDefaultDevice(),
               let mtlTex = makeASTCMetalTexture(payload, isSRGB: isSRGB, device: device) {
                resolvedContentsByKey[payload.key] = mtlTex
                return mtlTex
            }
        default:
            break
        }
        return nil
    }

    private func decodePVRTC4(_ payload: ModSkinTexturePayload) -> CGImage? {
        let pixelCount = payload.width * payload.height
        guard pixelCount > 0, pixelCount <= 16_777_216 else { return nil }
        var rgba = Data(count: pixelCount * 4)
        let status = payload.rawBytes.withUnsafeBytes { srcBuf -> Int32 in
            rgba.withUnsafeMutableBytes { dstBuf -> Int32 in
                guard let sPtr = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let dPtr = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return -1
                }
                return threeone_decode_pvrtc4_rgba(
                    sPtr,
                    payload.rawBytes.count,
                    UInt32(payload.width),
                    UInt32(payload.height),
                    dPtr
                )
            }
        }
        guard status == 0 else { return nil }
        return makeCGImageFromRGBA(
            rgba,
            width: payload.width,
            height: payload.height,
            hasAlpha: payload.textureFormat == 33
        )
    }

    private func decodeUncompressedRGB(_ payload: ModSkinTexturePayload) -> CGImage? {
        let pixelCount = payload.width * payload.height
        guard pixelCount > 0 else { return nil }
        if payload.textureFormat == 4, payload.rawBytes.count >= pixelCount * 4 {
            return makeCGImageFromRGBA(
                payload.rawBytes.prefix(pixelCount * 4),
                width: payload.width,
                height: payload.height,
                hasAlpha: true
            )
        }
        if payload.textureFormat == 3, payload.rawBytes.count >= pixelCount * 3 {
            var rgba = Data(count: pixelCount * 4)
            payload.rawBytes.withUnsafeBytes { srcBuf in
                rgba.withUnsafeMutableBytes { dstBuf in
                    let src = srcBuf.bindMemory(to: UInt8.self)
                    let dst = dstBuf.bindMemory(to: UInt8.self)
                    for i in 0..<pixelCount {
                        let s = i * 3
                        let d = i * 4
                        dst[d] = src[s]
                        dst[d + 1] = src[s + 1]
                        dst[d + 2] = src[s + 2]
                        dst[d + 3] = 255
                    }
                }
            }
            return makeCGImageFromRGBA(rgba, width: payload.width, height: payload.height, hasAlpha: false)
        }
        return nil
    }

    private func makeCGImageFromRGBA(
        _ rgba: Data,
        width: Int,
        height: Int,
        hasAlpha: Bool
    ) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let alphaInfo: CGImageAlphaInfo = hasAlpha ? .last : .noneSkipLast
        let bitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue)
        guard let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func makeASTCMetalTexture(
        _ payload: ModSkinTexturePayload,
        isSRGB: Bool,
        device: MTLDevice
    ) -> MTLTexture? {
        let spec: (blockW: Int, blockH: Int, format: MTLPixelFormat)? = {
            switch payload.textureFormat {
            case 48, 54: return (4, 4, isSRGB ? .astc_4x4_srgb : .astc_4x4_ldr)
            case 49, 55: return (5, 5, isSRGB ? .astc_5x5_srgb : .astc_5x5_ldr)
            case 50, 56: return (6, 6, isSRGB ? .astc_6x6_srgb : .astc_6x6_ldr)
            case 51, 57: return (8, 8, isSRGB ? .astc_8x8_srgb : .astc_8x8_ldr)
            case 52, 58: return (10, 10, isSRGB ? .astc_10x10_srgb : .astc_10x10_ldr)
            case 53, 59: return (12, 12, isSRGB ? .astc_12x12_srgb : .astc_12x12_ldr)
            default: return nil
            }
        }()
        guard let spec else { return nil }

        let blocksWide = (payload.width + spec.blockW - 1) / spec.blockW
        let blocksHigh = (payload.height + spec.blockH - 1) / spec.blockH
        let bytesPerRow = blocksWide * 16
        let requiredBytes = blocksHigh * bytesPerRow
        guard payload.rawBytes.count >= requiredBytes else { return nil }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: spec.format,
            width: payload.width,
            height: payload.height,
            mipmapped: false
        )
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead

        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        payload.rawBytes.withUnsafeBytes { rawPtr in
            guard let base = rawPtr.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, payload.width, payload.height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: bytesPerRow
            )
        }
        return texture
    }
}

// MARK: - Unity SerializedFile & TypeTree Reader

private struct SlotDescriptor {
    let slotName: String
    let meshPathID: Int64
    let materialPathID: Int64
    let overlayPathID: Int64
    let subMeshIndex: Int
}

private struct TypeTreeNode {
    let level: Int
    let typeName: String
    let name: String
    let byteSize: Int
    let metaFlag: Int
}

private struct SerializedObjectEntry {
    let pathID: Int64
    let offset: Int
    let size: Int
    let classID: Int32
    let typeNodes: [TypeTreeNode]
}

private indirect enum TTValue {
    case int64(Int64)
    case uint64(UInt64)
    case float(Double)
    case string(String)
    case data(Data)
    case array([TTValue])
    case dict([String: TTValue])

    var int64Value: Int64? {
        switch self {
        case .int64(let v): return v
        case .uint64(let v): return Int64(bitPattern: v)
        default: return nil
        }
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var dataValue: Data? {
        if case .data(let d) = self { return d }
        return nil
    }

    var arrayValue: [TTValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var dictValue: [String: TTValue]? {
        if case .dict(let d) = self { return d }
        return nil
    }
}

private struct SerializedFile {
    let data: Data
    let isBigEndian: Bool
    let objects: [Int64: SerializedObjectEntry]

    static func parse(data: Data) throws -> SerializedFile {
        let hdr = UnityBinaryReader(data: data, isBigEndian: true)
        _ = try hdr.readUInt32() // metadataSize (legacy)
        _ = try hdr.readUInt32() // fileSize (legacy)
        let version = try hdr.readUInt32()
        var dataOffset = Int(try hdr.readUInt32())
        let isBigEndian = (try hdr.readUInt8()) != 0
        try hdr.skip(3)

        if version >= 22 {
            _ = try hdr.readUInt32() // large metadataSize
            _ = try hdr.readUInt64() // large fileSize
            dataOffset = Int(try hdr.readUInt64())
            _ = try hdr.readUInt64()
        }

        let reader = UnityBinaryReader(data: data, isBigEndian: isBigEndian, startOffset: hdr.offset)
        _ = try reader.readCString() // unityVersion
        _ = try reader.readUInt32() // targetPlatform
        let enableTypeTree = (try reader.readUInt8()) != 0
        let typeCount = Int(try reader.readUInt32())

        var types: [(classID: Int32, nodes: [TypeTreeNode])] = []
        types.reserveCapacity(typeCount)

        for _ in 0..<typeCount {
            let classID = try reader.readInt32()
            _ = try reader.readUInt8() // isStrippedType
            _ = try reader.readInt16() // scriptTypeIndex
            if version >= 17 && classID == 114 {
                try reader.skip(16)
            }
            try reader.skip(16) // oldTypeHash

            var nodes: [TypeTreeNode] = []
            if enableTypeTree {
                let nodeCount = Int(try reader.readUInt32())
                let strBufferSize = Int(try reader.readUInt32())
                let nodesData = try reader.readBytes(count: nodeCount * 32)
                let strData = try reader.readBytes(count: strBufferSize)

                nodes.reserveCapacity(nodeCount)
                let nr = UnityBinaryReader(data: nodesData, isBigEndian: isBigEndian)
                for _ in 0..<nodeCount {
                    _ = try nr.readUInt16() // version
                    let level = Int(try nr.readUInt8())
                    _ = try nr.readUInt8() // typeFlags
                    let typeOffset = try nr.readUInt32()
                    let nameOffset = try nr.readUInt32()
                    let byteSize = Int(try nr.readInt32())
                    _ = try nr.readInt32() // index
                    let metaFlag = Int(try nr.readInt32())
                    _ = try nr.readUInt64() // refTypeHash

                    let typeName = resolveString(offset: typeOffset, localStrings: strData)
                    let fieldName = resolveString(offset: nameOffset, localStrings: strData)
                    nodes.append(TypeTreeNode(level: level, typeName: typeName, name: fieldName, byteSize: byteSize, metaFlag: metaFlag))
                }
                if version >= 21 {
                    let depCount = Int(try reader.readUInt32())
                    try reader.skip(depCount * 4)
                }
            }
            types.append((classID, nodes))
        }

        let objectCount = Int(try reader.readUInt32())
        var objects: [Int64: SerializedObjectEntry] = [:]
        objects.reserveCapacity(objectCount)

        for _ in 0..<objectCount {
            try reader.align(4)
            let pathID = try reader.readInt64()
            let byteStart = version >= 22 ? Int(try reader.readUInt64()) : Int(try reader.readUInt32())
            let byteSize = Int(try reader.readUInt32())
            let typeIndex = Int(try reader.readUInt32())
            guard typeIndex >= 0, typeIndex < types.count else { continue }
            let t = types[typeIndex]
            objects[pathID] = SerializedObjectEntry(
                pathID: pathID,
                offset: dataOffset + byteStart,
                size: byteSize,
                classID: t.classID,
                typeNodes: t.nodes
            )
        }

        return SerializedFile(data: data, isBigEndian: isBigEndian, objects: objects)
    }

    func decodeValue(for obj: SerializedObjectEntry) -> TTValue {
        guard !obj.typeNodes.isEmpty,
              obj.offset >= 0,
              obj.offset + obj.size <= data.count else {
            return .dict([:])
        }
        let slice = data.subdata(in: obj.offset..<(obj.offset + obj.size))
        let reader = UnityBinaryReader(data: slice, isBigEndian: isBigEndian)
        return (try? readTypeTreeNode(reader: reader, nodes: obj.typeNodes, index: 0).value) ?? .dict([:])
    }

    private func readTypeTreeNode(
        reader: UnityBinaryReader,
        nodes: [TypeTreeNode],
        index: Int
    ) throws -> (value: TTValue, nextIndex: Int) {
        let node = nodes[index]
        var children: [Int] = []
        var j = index + 1
        while j < nodes.count && nodes[j].level > node.level {
            if nodes[j].level == node.level + 1 {
                children.append(j)
            }
            j += 1
        }
        let alignAfter = (node.metaFlag & 0x4000) != 0

        if node.typeName == "string"
            || (children.count == 1
                && nodes[children[0]].typeName == "Array"
                && children[0] + 2 < nodes.count
                && nodes[children[0] + 2].typeName == "char") {
            let len = Int(try reader.readInt32())
            let strData = len > 0 ? try reader.readBytes(count: len) : Data()
            try reader.align(4)
            let s = String(data: strData, encoding: .utf8) ?? ""
            return (.string(s), j)
        }

        if let firstChild = children.first,
           nodes[firstChild].typeName == "Array",
           firstChild + 2 < nodes.count {
            let arrayNode = nodes[firstChild]
            let elemIndex = firstChild + 2
            let elemType = nodes[elemIndex].typeName
            let count = Int(try reader.readInt32())
            let arrayAlign = (arrayNode.metaFlag & 0x4000) != 0

            if elemType == "UInt8" || elemType == "SInt8" || elemType == "char" {
                let bytes = count > 0 ? try reader.readBytes(count: count) : Data()
                if arrayAlign || alignAfter { try reader.align(4) }
                return (.data(bytes), j)
            }

            if count < 0 || count > 200_000 {
                throw ModSkin3DLoaderError.invalidBundle
            }
            var arr: [TTValue] = []
            arr.reserveCapacity(count)
            for _ in 0..<count {
                let (val, _) = try readTypeTreeNode(reader: reader, nodes: nodes, index: elemIndex)
                arr.append(val)
            }
            if arrayAlign || alignAfter { try reader.align(4) }
            return (.array(arr), j)
        }

        if children.isEmpty {
            let val: TTValue
            switch node.typeName {
            case "int", "SInt32":
                val = .int64(Int64(try reader.readInt32()))
            case "unsigned int", "UInt32", "Type*":
                val = .int64(Int64(try reader.readUInt32()))
            case "SInt64", "FileSize":
                val = .int64(try reader.readInt64())
            case "UInt64":
                val = .uint64(try reader.readUInt64())
            case "float":
                val = .float(Double(try reader.readFloat32()))
            case "double":
                val = .float(try reader.readFloat64())
            case "bool", "UInt8", "char":
                val = .int64(Int64(try reader.readUInt8()))
            case "SInt8":
                val = .int64(Int64(Int8(bitPattern: try reader.readUInt8())))
            case "short", "SInt16":
                val = .int64(Int64(try reader.readInt16()))
            case "unsigned short", "UInt16":
                val = .int64(Int64(try reader.readUInt16()))
            default:
                switch node.byteSize {
                case 1: val = .int64(Int64(try reader.readUInt8()))
                case 2: val = .int64(Int64(try reader.readInt16()))
                case 4: val = .int64(Int64(try reader.readInt32()))
                case 8: val = .int64(try reader.readInt64())
                default:
                    if node.byteSize > 0 { try reader.skip(node.byteSize) }
                    val = .int64(0)
                }
            }
            if alignAfter { try reader.align(4) }
            return (val, j)
        }

        var dict: [String: TTValue] = [:]
        for ci in children {
            let fieldName = nodes[ci].name
            let (childVal, _) = try readTypeTreeNode(reader: reader, nodes: nodes, index: ci)
            dict[fieldName] = childVal
        }
        if alignAfter { try reader.align(4) }
        return (.dict(dict), j)
    }

    private static let unityCommonStrings: [Int: String] = [
        49: "Array", 55: "Base", 76: "bool", 81: "char", 86: "ColorRGBA",
        106: "data", 117: "double", 161: "float", 222: "int", 245: "Matrix4x4f",
        263: "MonoBehaviour", 349: "m_Enabled", 374: "m_GameObject", 427: "m_Name",
        490: "m_Script", 564: "PPtr<GameObject>", 616: "PPtr<MonoScript>",
        741: "Quaternionf", 753: "Rectf", 763: "size", 795: "size", 800: "SInt16",
        814: "SInt64", 821: "SInt8", 840: "string", 874: "Texture2D",
        894: "TypelessData", 907: "UInt16", 921: "UInt64", 928: "UInt8",
        934: "UInt32", 981: "vector", 988: "Vector2f", 997: "Vector3f",
        1006: "Vector4f", 1051: "Type*", 1152: "FileSize"
    ]

    private static func resolveString(offset: UInt32, localStrings: Data) -> String {
        if (offset & 0x8000_0000) != 0 {
            let key = Int(offset & 0x7FFF_FFFF)
            return unityCommonStrings[key] ?? "c_\(key)"
        }
        let idx = Int(offset)
        guard idx >= 0, idx < localStrings.count else { return "" }
        let slice = localStrings.subdata(in: idx..<localStrings.count)
        let end = slice.firstIndex(of: 0) ?? slice.endIndex
        return String(data: slice[..<end], encoding: .utf8) ?? ""
    }
}

private final class UnityBinaryReader {
    let data: Data
    let isBigEndian: Bool
    var offset: Int

    init(data: Data, isBigEndian: Bool, startOffset: Int = 0) {
        self.data = data
        self.isBigEndian = isBigEndian
        self.offset = startOffset
    }

    func skip(_ count: Int) throws {
        guard count >= 0, offset + count <= data.count else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        offset += count
    }

    func align(_ alignment: Int) throws {
        let rem = offset % alignment
        if rem != 0 {
            try skip(alignment - rem)
        }
    }

    func readBytes(count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        let sub = data.subdata(in: offset..<(offset + count))
        offset += count
        return sub
    }

    func readCString() throws -> String {
        var end = offset
        while end < data.count && data[end] != 0 {
            end += 1
        }
        guard end < data.count else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        let str = String(data: data.subdata(in: offset..<end), encoding: .utf8) ?? ""
        offset = end + 1
        return str
    }

    func readUInt8() throws -> UInt8 {
        guard offset < data.count else { throw ModSkin3DLoaderError.invalidBundle }
        let v = data[offset]
        offset += 1
        return v
    }

    func readUInt16() throws -> UInt16 {
        let v = try readFixedWidth(UInt16.self)
        return isBigEndian ? UInt16(bigEndian: v) : UInt16(littleEndian: v)
    }

    func readInt16() throws -> Int16 {
        Int16(bitPattern: try readUInt16())
    }

    func readUInt32() throws -> UInt32 {
        let v = try readFixedWidth(UInt32.self)
        return isBigEndian ? UInt32(bigEndian: v) : UInt32(littleEndian: v)
    }

    func readInt32() throws -> Int32 {
        Int32(bitPattern: try readUInt32())
    }

    func readUInt64() throws -> UInt64 {
        let v = try readFixedWidth(UInt64.self)
        return isBigEndian ? UInt64(bigEndian: v) : UInt64(littleEndian: v)
    }

    func readInt64() throws -> Int64 {
        Int64(bitPattern: try readUInt64())
    }

    func readFloat32() throws -> Float {
        Float(bitPattern: try readUInt32())
    }

    func readFloat64() throws -> Double {
        Double(bitPattern: try readUInt64())
    }

    private func readFixedWidth<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let size = MemoryLayout<T>.size
        guard offset + size <= data.count else {
            throw ModSkin3DLoaderError.invalidBundle
        }
        var value: T = 0
        _ = withUnsafeMutableBytes(of: &value) { dst in
            data.copyBytes(to: dst, from: offset..<(offset + size))
        }
        offset += size
        return value
    }
}
