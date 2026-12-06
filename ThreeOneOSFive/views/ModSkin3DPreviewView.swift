import SceneKit
import SwiftUI

struct ModSkin3DStageView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let project: PatchProject
    let isApplied: Bool

    @State private var model: ModSkin3DModel?
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var selectedCategory: ModSkinSlotKind?
    @State private var isAutoRotating = true
    @State private var wireframeEnabled = false
    @State private var cameraResetToken = 0
    @State private var showFullscreen = false

    private var activeCategories: Set<ModSkinSlotKind> {
        if let selectedCategory {
            return [selectedCategory]
        }
        return Set(model?.availableCategories ?? ModSkinSlotKind.allCases)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            viewportBox(height: 340, isFullscreen: false)

            if let model, !model.availableCategories.isEmpty {
                slotSelectorStrip(model: model)
            }
        }
        .task(id: ModSkin3DLoader.digest(for: project)) {
            await loadCharacterModel()
        }
        .fullScreenCover(isPresented: $showFullscreen) {
            fullscreenModal
        }
    }

    private func loadCharacterModel() async {
        isLoading = true
        loadFailed = false
        let snapshot = project
        let loaded = await Task.detached(priority: .userInitiated) {
            try? ModSkin3DLoader.loadModel(from: snapshot)
        }.value
        await MainActor.run {
            self.model = loaded
            self.isLoading = false
            self.loadFailed = (loaded == nil)
            if reduceMotion {
                self.isAutoRotating = false
            }
        }
    }

    @ViewBuilder
    private func viewportBox(height: CGFloat?, isFullscreen: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: isFullscreen ? 0 : 18, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [
                            (isApplied ? AppTheme.success : AppTheme.info).opacity(0.18),
                            AppTheme.consoleBackground,
                            AppTheme.pageBackground
                        ],
                        center: .center,
                        startRadius: 20,
                        endRadius: isFullscreen ? 360 : 210
                    )
                )

            if let model {
                ModSkinSceneKitRepresentable(
                    model: model,
                    visibleCategories: activeCategories,
                    focusCategory: selectedCategory,
                    isApplied: isApplied,
                    isAutoRotating: isAutoRotating,
                    wireframe: wireframeEnabled,
                    cameraResetToken: cameraResetToken
                )
                .clipShape(RoundedRectangle(cornerRadius: isFullscreen ? 0 : 18, style: .continuous))
            } else if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(AppTheme.accent)
                    Text(language.text("modskin.loading_3d"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.subduedText)
                }
            } else if loadFailed {
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(AppTheme.subduedText)
                    Text(language.text("modskin.load_3d_failed"))
                        .font(.caption)
                        .foregroundStyle(AppTheme.subduedText)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
            }

            // HUD Overlay
            VStack {
                HStack(alignment: .top, spacing: 8) {
                    statusPill(model: model)
                    Spacer(minLength: 4)
                    if model != nil {
                        controlsCluster(isFullscreen: isFullscreen)
                    }
                    if isFullscreen {
                        hudIconButton(
                            systemName: "xmark",
                            isActive: false,
                            label: language.text("common.close")
                        ) {
                            showFullscreen = false
                        }
                    }
                }
                Spacer()
                if model != nil {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "hand.draw")
                                .font(.system(size: 10, weight: .semibold))
                            Text(language.text("modskin.drag_3d_hint"))
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundStyle(AppTheme.subduedText.opacity(0.9))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())

                        Spacer(minLength: 4)

                        if let model {
                            Text("\(model.totalTriangles) tri · \(model.totalVertices) v")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(AppTheme.subduedText)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .overlay {
            if !isFullscreen {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isApplied ? AppTheme.success.opacity(0.45) : AppTheme.hairline,
                        lineWidth: isApplied ? 1.2 : 1
                    )
            }
        }
    }

    private func statusPill(model: ModSkin3DModel?) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isApplied ? AppTheme.success : AppTheme.info)
                .frame(width: 7, height: 7)
            Text(language.text(isApplied ? "modskin.badge_3d_active" : "modskin.badge_3d_preview"))
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            if let cat = selectedCategory {
                Text("· \(language.text(cat.titleKey))")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AppTheme.accentSoft)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        }
        .opacity(model == nil && isLoading ? 0.75 : 1)
    }

    private func controlsCluster(isFullscreen: Bool) -> some View {
        HStack(spacing: 6) {
            hudIconButton(
                systemName: isAutoRotating ? "pause.fill" : "arrow.triangle.2.circlepath",
                isActive: isAutoRotating,
                label: language.text("modskin.toggle_rotate")
            ) {
                isAutoRotating.toggle()
            }

            hudIconButton(
                systemName: "cube.transparent",
                isActive: wireframeEnabled,
                label: language.text("modskin.toggle_wireframe")
            ) {
                wireframeEnabled.toggle()
            }

            hudIconButton(
                systemName: "scope",
                isActive: false,
                label: language.text("modskin.reset_camera")
            ) {
                cameraResetToken += 1
            }

            if !isFullscreen {
                hudIconButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    isActive: false,
                    label: language.text("modskin.expand_3d")
                ) {
                    showFullscreen = true
                }
            }
        }
    }

    private func hudIconButton(
        systemName: String,
        isActive: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isActive ? AppTheme.pageBackground : .white)
                .frame(width: 30, height: 30)
                .background(
                    isActive ? AnyShapeStyle(AppTheme.accent) : AnyShapeStyle(.ultraThinMaterial),
                    in: Circle()
                )
                .overlay {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
                }
        }
        .buttonStyle(AppPressableStyle())
        .accessibilityLabel(label)
    }

    private func slotSelectorStrip(model: ModSkin3DModel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                slotFilterPill(
                    title: language.text("modskin.part_all"),
                    systemImage: "person.fill",
                    isSelected: selectedCategory == nil
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedCategory = nil
                    }
                }

                ForEach(model.availableCategories) { category in
                    slotFilterPill(
                        title: language.text(category.titleKey),
                        systemImage: category.systemImage,
                        isSelected: selectedCategory == category
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedCategory = (selectedCategory == category) ? nil : category
                        }
                    }
                }
            }
            .padding(.horizontal, 1)
        }
    }

    private func slotFilterPill(
        title: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
            }
            .foregroundStyle(isSelected ? AppTheme.pageBackground : .white.opacity(0.88))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isSelected ? AppTheme.accent : AppTheme.elevatedBackground,
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.white.opacity(0.45) : AppTheme.hairline,
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(AppPressableStyle())
    }

    private var fullscreenModal: some View {
        ZStack {
            AppTheme.pageBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                viewportBox(height: nil, isFullscreen: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let model, !model.availableCategories.isEmpty {
                    slotSelectorStrip(model: model)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(AppTheme.consoleBackground)
                }
            }
        }
    }
}

// MARK: - SceneKit Representable

private struct ModSkinSceneKitRepresentable: UIViewRepresentable {
    let model: ModSkin3DModel
    let visibleCategories: Set<ModSkinSlotKind>
    let focusCategory: ModSkinSlotKind?
    let isApplied: Bool
    let isAutoRotating: Bool
    let wireframe: Bool
    let cameraResetToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false

        let controller = view.defaultCameraController
        controller.interactionMode = .orbitTurntable
        controller.inertiaEnabled = true
        controller.maximumVerticalAngle = 55
        controller.minimumVerticalAngle = -45

        let scene = SCNScene()
        view.scene = scene

        setupLights(in: scene)
        setupCamera(in: scene, view: view, coordinator: context.coordinator)
        setupPedestal(in: scene, coordinator: context.coordinator)

        let pivot = SCNNode()
        pivot.name = "characterPivot"
        scene.rootNode.addChildNode(pivot)
        context.coordinator.characterPivot = pivot

        updateCharacter(view: view, coordinator: context.coordinator)
        updateRotation(coordinator: context.coordinator)
        frameCamera(view: view, coordinator: context.coordinator, animated: false)

        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coord = context.coordinator
        let needsRebuild = coord.lastDigest != model.digest
            || coord.lastVisibleCategories != visibleCategories
            || coord.lastWireframe != wireframe

        if needsRebuild {
            updateCharacter(view: view, coordinator: coord)
        }

        if coord.lastIsApplied != isApplied {
            coord.lastIsApplied = isApplied
            coord.pedestalRingMaterial?.diffuse.contents = isApplied
                ? UIColor(red: 0.36, green: 0.88, blue: 0.66, alpha: 0.9)
                : UIColor(red: 0.62, green: 0.78, blue: 0.98, alpha: 0.7)
            coord.pedestalRingMaterial?.emission.contents = isApplied
                ? UIColor(red: 0.36, green: 0.88, blue: 0.66, alpha: 0.45)
                : UIColor(red: 0.62, green: 0.78, blue: 0.98, alpha: 0.25)
        }

        if coord.lastFocusCategory != focusCategory || coord.lastResetToken != cameraResetToken {
            coord.lastFocusCategory = focusCategory
            coord.lastResetToken = cameraResetToken
            frameCamera(view: view, coordinator: coord, animated: true)
        }

        if coord.lastAutoRotate != isAutoRotating {
            coord.lastAutoRotate = isAutoRotating
            updateRotation(coordinator: coord)
        }
    }

    private func setupLights(in scene: SCNScene) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 650
        ambient.light?.color = UIColor(white: 0.96, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 950
        key.light?.color = UIColor(red: 1.0, green: 0.97, blue: 0.93, alpha: 1)
        key.position = SCNVector3(2.2, 3.2, 2.8)
        key.look(at: SCNVector3(0, 0.85, 0))
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 420
        fill.light?.color = UIColor(red: 0.76, green: 0.85, blue: 1.0, alpha: 1)
        fill.position = SCNVector3(-2.4, 1.8, 1.5)
        fill.look(at: SCNVector3(0, 0.85, 0))
        scene.rootNode.addChildNode(fill)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 520
        rim.light?.color = UIColor(red: 0.65, green: 0.86, blue: 1.0, alpha: 1)
        rim.position = SCNVector3(0, 2.5, -2.8)
        rim.look(at: SCNVector3(0, 0.9, 0))
        scene.rootNode.addChildNode(rim)
    }

    private func setupCamera(in scene: SCNScene, view: SCNView, coordinator: Coordinator) {
        let camera = SCNCamera()
        camera.fieldOfView = 36
        camera.zNear = 0.05
        camera.zFar = 30
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(0, 0.95, 2.75)
        cameraNode.look(at: SCNVector3(0, 0.84, 0))
        scene.rootNode.addChildNode(cameraNode)
        view.pointOfView = cameraNode
        coordinator.cameraNode = cameraNode
    }

    private func setupPedestal(in scene: SCNScene, coordinator: Coordinator) {
        let baseCylinder = SCNCylinder(radius: 0.66, height: 0.032)
        baseCylinder.radialSegmentCount = 48
        let baseMat = SCNMaterial()
        baseMat.lightingModel = .blinn
        baseMat.diffuse.contents = UIColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 0.92)
        baseMat.specular.contents = UIColor(white: 0.35, alpha: 1)
        baseCylinder.materials = [baseMat]
        let baseNode = SCNNode(geometry: baseCylinder)
        baseNode.position = SCNVector3(0, -0.02, 0)
        scene.rootNode.addChildNode(baseNode)

        let ring = SCNTorus(ringRadius: 0.66, pipeRadius: 0.008)
        ring.ringSegmentCount = 64
        let ringMat = SCNMaterial()
        ringMat.lightingModel = .constant
        ring.materials = [ringMat]
        let ringNode = SCNNode(geometry: ring)
        ringNode.position = SCNVector3(0, -0.004, 0)
        scene.rootNode.addChildNode(ringNode)
        coordinator.pedestalRingMaterial = ringMat
    }

    private func updateCharacter(view: SCNView, coordinator: Coordinator) {
        guard let pivot = coordinator.characterPivot else { return }
        pivot.childNodes.forEach { $0.removeFromParentNode() }

        let textureCache: ModSkinSceneTextureCache
        if let existing = coordinator.textureCache {
            textureCache = existing
        } else {
            let created = ModSkinSceneTextureCache()
            coordinator.textureCache = created
            textureCache = created
        }

        let characterNode = ModSkin3DLoader.buildSCNNode(
            model: model,
            visibleCategories: visibleCategories,
            wireframe: wireframe,
            metalDevice: view.device,
            textureCache: textureCache
        )
        let groundOffset = -min(0, model.parts.map(\.minY).min() ?? 0)
        characterNode.position = SCNVector3(-model.boundingCenter.x, groundOffset, -model.boundingCenter.z)
        pivot.addChildNode(characterNode)

        coordinator.lastDigest = model.digest
        coordinator.lastVisibleCategories = visibleCategories
        coordinator.lastWireframe = wireframe
    }

    private func frameCamera(view: SCNView, coordinator: Coordinator, animated: Bool) {
        guard let cameraNode = coordinator.cameraNode else { return }
        let targetPos: SCNVector3
        let cameraPos: SCNVector3

        if let focus = focusCategory,
           let part = model.parts.first(where: { $0.category == focus }) {
            let midY = (part.minY + part.maxY) * 0.5
            let span = max(0.32, part.maxY - part.minY)
            let dist = max(0.72, span * 2.1)
            targetPos = SCNVector3(0, midY, 0)
            cameraPos = SCNVector3(0, midY + 0.04, dist)
        } else {
            let fullHeight = max(1.4, model.boundingHeight)
            let midY = fullHeight * 0.50
            targetPos = SCNVector3(0, midY, 0)
            cameraPos = SCNVector3(0, midY + 0.02, fullHeight * 1.48)
        }

        let apply = {
            view.defaultCameraController.target = targetPos
            cameraNode.position = cameraPos
            cameraNode.look(at: targetPos)
        }

        if animated {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.28
            apply()
            SCNTransaction.commit()
        } else {
            apply()
        }
    }

    private func updateRotation(coordinator: Coordinator) {
        guard let pivot = coordinator.characterPivot else { return }
        pivot.removeAction(forKey: "turntable")
        if isAutoRotating {
            let spin = SCNAction.repeatForever(
                SCNAction.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 12.0)
            )
            pivot.runAction(spin, forKey: "turntable")
        }
    }

    final class Coordinator {
        var textureCache: ModSkinSceneTextureCache?
        weak var characterPivot: SCNNode?
        weak var cameraNode: SCNNode?
        weak var pedestalRingMaterial: SCNMaterial?
        var lastDigest: String?
        var lastVisibleCategories: Set<ModSkinSlotKind>?
        var lastWireframe = false
        var lastIsApplied: Bool?
        var lastFocusCategory: ModSkinSlotKind?
        var lastAutoRotate = false
        var lastResetToken = -1
    }
}
