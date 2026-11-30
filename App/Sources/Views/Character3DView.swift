import SceneKit
import SwiftUI
import UIKit

// MARK: - Public view

/// One or more 3D figures (SceneKit) on a transparent background. Nothing is drawn under or
/// around the figures: no ring, disc or plate.
///
/// - Single figure: centred and fitted with a small margin; when `autoSpin`, a slow idle turntable
///   (sculpted figures) or a gentle sway around the front (figures rebuilt from the pictures).
/// - Lineup (2–3 figures): side by side, the middle one 1.25× larger, all fitted together; a gentle
///   staggered bob and sway when `autoSpin`. Neighbours are spaced by their turning radius, so they
///   never touch or overlap, even while they turn or hop.
/// - `interactive`: a horizontal drag spins the figures (with inertia; the idle motion resumes about
///   1.5 s later) and tapping a figure makes it hop.
/// - `celebrate`: every figure hops once shortly after it appears (victory card), `celebrateDelay`
///   seconds after the 3D figure is ready (at least 0.25 s, so it takes off only once the picture
///   has faded; a lineup hops left to right, 0.16 s apart), so a caller can time the hop to its own
///   entrance.
/// - `lowPower`: 30 fps with lighter antialiasing, for a figure that stays on screen beside the
///   running game (the in-game mascot).
/// - While a model loads, or if one is missing or fails to load, the 2D pictures are shown instead;
///   the 3D figure fades in over them and the pictures fade out just behind it.
/// - A hop: a short crouch (anticipation), a ballistic arc with a full turn (thinner at take-off
///   and touchdown, round at the top), then a landing squash that wobbles back to rest. The figure
///   is squashed and thinned but never drawn larger than its size at rest.
struct Character3DView: View {
    private let characters: [CharacterInfo]
    private let interactive: Bool
    private let autoSpin: Bool
    private let celebrate: Bool
    private let celebrateDelay: Double
    private let lowPower: Bool

    init(_ characters: [CharacterInfo], interactive: Bool = true, autoSpin: Bool = true, celebrate: Bool = false,
         celebrateDelay: Double = 0.35, lowPower: Bool = false) {
        self.characters = characters
        self.interactive = interactive
        self.autoSpin = autoSpin
        self.celebrate = celebrate
        self.celebrateDelay = max(0, celebrateDelay)
        self.lowPower = lowPower
    }

    init(_ info: CharacterInfo, interactive: Bool = true, autoSpin: Bool = true, celebrate: Bool = false,
         celebrateDelay: Double = 0.35, lowPower: Bool = false) {
        self.init([info], interactive: interactive, autoSpin: autoSpin, celebrate: celebrate,
                  celebrateDelay: celebrateDelay, lowPower: lowPower)
    }

    /// Imports the characters' models in the background ahead of a big moment (a hero entrance,
    /// the result card), so their figure is ready the moment it appears instead of after a load.
    static func preload(_ characters: [CharacterInfo]) {
        let missing: [CharacterInfo] = characters.filter { (info: CharacterInfo) -> Bool in
            !FigureLibrary.hasLoaded([info])
        }
        guard !missing.isEmpty else { return }
        Task {
            await FigureLibrary.preload(missing)
        }
    }

    var body: some View {
        FigureStageView(characters: characters, interactive: interactive, autoSpin: autoSpin, celebrate: celebrate,
                        celebrateDelay: celebrateDelay, lowPower: lowPower)
            // Other characters make a new stage: a fresh scene and a fresh loading state.
            .id(characters.map { (info: CharacterInfo) -> Int in info.id })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spokenName))
            .accessibilityHint(Text(interactive ? "左右拖动可以转动，轻点会跳一下" : ""))
            .accessibilityAddTraits(.isImage)
    }

    private var spokenName: String {
        characters.map { (info: CharacterInfo) -> String in info.name }.joined(separator: "、") + "立体模型"
    }
}

// MARK: - Layout shared by the 2D placeholder and the 3D scene

private enum FigureLayout {
    /// Relative size of each figure: an odd lineup makes its middle figure 1.25× larger.
    static func scales(count: Int) -> [Double] {
        guard count > 0 else { return [] }
        var result: [Double] = Array(repeating: 1, count: count)
        if count > 1, count % 2 == 1 {
            result[count / 2] = 1.25
        }
        return result
    }
}

// MARK: - Stage (placeholder + scene, cross-faded)

private struct FigureStageView: View {
    let characters: [CharacterInfo]
    let interactive: Bool
    let autoSpin: Bool
    let celebrate: Bool
    let celebrateDelay: Double
    let lowPower: Bool

    /// SceneKit has drawn its first frames: the 2D pictures fade out.
    @State private var ready = false
    /// The SceneKit view is created a moment after the stage appears, so the first frames always
    /// show the 2D pictures (SceneKit's first start-up in a process can take a while) and the
    /// caller's entrance animation starts without a hitch.
    @State private var armed = false
    /// Rendering only runs while the view is on screen.
    @State private var onScreen = false

    init(characters: [CharacterInfo], interactive: Bool, autoSpin: Bool, celebrate: Bool, celebrateDelay: Double,
         lowPower: Bool) {
        self.characters = characters
        self.interactive = interactive
        self.autoSpin = autoSpin
        self.celebrate = celebrate
        self.celebrateDelay = celebrateDelay
        self.lowPower = lowPower
    }

    var body: some View {
        GeometryReader { (geo: GeometryProxy) in
            ZStack {
                // The pictures stay fully opaque until the figure is mostly in, then fade (and
                // shrink a touch) behind it: never two half-transparent copies of a character.
                FigurePlaceholder(characters: characters, size: geo.size)
                    .scaleEffect(ready ? 0.97 : 1)
                    .opacity(ready ? 0 : 1)
                    .animation(.easeIn(duration: 0.2).delay(0.1), value: ready)
                if armed && !characters.isEmpty {
                    FigureSceneView(characters: characters,
                                    interactive: interactive,
                                    autoSpin: autoSpin,
                                    celebrate: celebrate,
                                    celebrateDelay: celebrateDelay,
                                    lowPower: lowPower,
                                    active: onScreen,
                                    onReady: { ready = true })
                        .opacity(ready ? 1 : 0)
                        .animation(.easeOut(duration: 0.24), value: ready)
                        .allowsHitTesting(interactive && ready)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task {
            // A model already in memory means SceneKit has started before: a shorter wait.
            let cached: Bool = FigureLibrary.hasLoaded(characters)
            try? await Task.sleep(for: .milliseconds(cached ? 120 : 300))
            armed = true
        }
    }
}

/// The 2D pictures laid out like the 3D figures (middle one larger), each fitted in its own square
/// so neighbours never overlap.
private struct FigurePlaceholder: View {
    let characters: [CharacterInfo]
    let size: CGSize

    var body: some View {
        let scales: [Double] = FigureLayout.scales(count: characters.count)
        let total: Double = max(scales.reduce(0, +), 1)
        let largest: Double = scales.max() ?? 1
        // Close to the 3D framing (margin, turning room and hop headroom), so the figures do not
        // visibly shrink or re-space when the 3D scene fades in.
        let unit: CGFloat = max(0, min(size.width * 0.72 / CGFloat(total), size.height * 0.72 / CGFloat(largest)))
        HStack(alignment: .bottom, spacing: unit * 0.12) {
            ForEach(characters.indices, id: \.self) { (index: Int) in
                CharacterBadge(info: characters[index], size: unit * CGFloat(scales[index]))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: - SceneKit view

private struct FigureSceneView: UIViewRepresentable {
    let characters: [CharacterInfo]
    let interactive: Bool
    let autoSpin: Bool
    let celebrate: Bool
    let celebrateDelay: Double
    let lowPower: Bool
    let active: Bool
    let onReady: () -> Void

    func makeCoordinator() -> FigureStage {
        FigureStage()
    }

    func makeUIView(context: Context) -> FigureSCNView {
        let view = FigureSCNView(frame: .zero, options: nil)
        let stage: FigureStage = context.coordinator
        stage.onReady = onReady
        stage.lowPower = lowPower
        stage.celebrateDelay = celebrateDelay
        stage.update(interactive: interactive, autoSpin: autoSpin, celebrate: celebrate, active: false)
        stage.install(in: view, characters: characters)
        stage.update(interactive: interactive, autoSpin: autoSpin, celebrate: celebrate, active: active)
        return view
    }

    func updateUIView(_ uiView: FigureSCNView, context: Context) {
        let stage: FigureStage = context.coordinator
        stage.onReady = onReady
        stage.update(interactive: interactive, autoSpin: autoSpin, celebrate: celebrate, active: active)
    }

    static func dismantleUIView(_ uiView: FigureSCNView, coordinator: FigureStage) {
        coordinator.teardown()
    }
}

/// SCNView that reports layout passes: the camera framing depends on the view's aspect ratio.
private final class FigureSCNView: SCNView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

// MARK: - Scene, motion and gestures

/// The nodes of one figure, outermost first:
/// slot (lineup position, base scale) → bob (idle bob + sway) → hop (jump + full turn)
/// → spin (drag / turntable angle) → squash (squash and stretch, anchored at the feet)
/// → container (centres the model on x/z, feet on y = 0) → model.
private struct StageFigure {
    let slot: SCNNode
    let bob: SCNNode
    let hop: SCNNode
    let spin: SCNNode
    let squash: SCNNode
    /// Model height (metres, before the slot's scale).
    let height: Float
    /// The slot's uniform scale (1.25 for the middle of a lineup).
    let scale: Float
    /// Media time when the current hop ends.
    var hopEnds: CFTimeInterval = 0
}

/// Extent of the figures at rest, in scene units (metres).
private struct StageExtent {
    var minX: Float = -0.1
    var maxX: Float = 0.1
    /// Largest turning radius: the nearest any figure gets to the camera.
    var halfDepth: Float = 0.1
    /// Height of the tallest figure.
    var top: Float = 0.18
}

/// Coordinator: owns the scene, frames the camera, drives the turning and handles gestures.
private final class FigureStage: NSObject, UIGestureRecognizerDelegate {
    /// Vertical field of view of the camera (degrees).
    static let fieldOfView: Double = 28
    /// How far the camera looks down at the figures (radians, about 8°).
    static let cameraTilt: Double = 8 * Double.pi / 180
    /// Room around the frame (10%).
    static let margin: Double = 1.1
    /// Extra room (6%) around each figure's turning circle. The hop never grows a figure, but the
    /// 2D placeholder is sized to this framing, so it stays as it is (no size jump at the cross-fade).
    static let squashRoom: Float = 1.06
    /// Idle turntable speed (radians per second).
    static let turntableSpeed: Double = 0.35
    /// Seconds after a drag (and its inertia) before the idle motion resumes.
    static let idleDelay: Double = 1.5

    var onReady: (() -> Void)?
    /// 30 fps and 2× multisampling instead of 60 fps and 4× (set before `install`).
    var lowPower = false
    /// Seconds between the figures appearing and the celebration hop (set before `install`).
    var celebrateDelay: Double = 0.35

    private weak var view: FigureSCNView?
    private let scene = SCNScene()
    private let cameraNode = SCNNode()
    private var characters: [CharacterInfo] = []
    private var figures: [StageFigure] = []
    private var extent = StageExtent()
    /// World height of the top edge of the picture at the front of the figures (hops stay below it).
    private var visibleTop: Float = 0.3

    private var built = false
    private var failed = false
    private var announced = false
    private var didCelebrate = false

    private var interactive = false
    private var autoSpin = true
    private var celebrate = false
    private var active = false

    private var pan: UIPanGestureRecognizer?
    private var tap: UITapGestureRecognizer?
    private var displayLink: CADisplayLink?
    /// Reports when SceneKit has really drawn the figures (the view holds its delegate weakly).
    private var frameWatcher: FrameWatcher?

    // Turning state shared by every figure (radians about Y). Kept here rather than read back
    // from the nodes, because SceneKit may report an equivalent but differently split rotation.
    private var angle: Double = 0
    private var shownAngle: Double = .nan
    private var velocity: Double = 0
    /// Turning speed of the idle easing (sway, return to the front): a critically damped
    /// spring, so the figure eases out of rest and settles without a jolt or an overshoot.
    private var followVelocity: Double = 0
    private var turntableNow: Double = 0
    private var dragging = false
    private var lastPanX: CGFloat = 0
    private var resumeAt: CFTimeInterval = 0
    private var lastTick: CFTimeInterval = 0

    private var isLineup: Bool { characters.count > 1 }
    /// The sculpted figures supplied with the game look good from every side; the figures rebuilt
    /// from the pictures look best from the front, so alone they sway around it instead of a full
    /// turntable (a drag still turns them all the way round).
    static let sculpted: Set<Int> = [1, 2, 3, 4, 5, 6, 7, 8, 10]
    private var prefersSway: Bool {
        !isLineup && characters.allSatisfy { (info: CharacterInfo) -> Bool in !FigureStage.sculpted.contains(info.id) }
    }
    private var swayClock: Double = 0
    private var swayCentre: Double = .nan
    /// Idle motion runs only when asked for and when the player has not turned on Reduce Motion.
    private var idleMotion: Bool { autoSpin && !UIAccessibility.isReduceMotionEnabled }

    // MARK: Lifecycle

    func install(in view: FigureSCNView, characters: [CharacterInfo]) {
        self.view = view
        self.characters = characters
        setUpScene()

        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = lowPower ? .multisampling2X : .multisampling4X
        view.preferredFramesPerSecond = lowPower ? 30 : 60
        view.autoenablesDefaultLighting = false
        view.allowsCameraControl = false
        view.isPlaying = false
        view.rendersContinuously = false
        view.isUserInteractionEnabled = interactive
        view.scene = scene
        view.pointOfView = cameraNode
        view.onLayout = { [weak self] in
            self?.updateFraming()
        }

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.isEnabled = interactive
        view.addGestureRecognizer(pan)
        self.pan = pan

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.isEnabled = interactive
        view.addGestureRecognizer(tap)
        self.tap = tap

        let link = CADisplayLink(target: DisplayLinkProxy(stage: self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        displayLink = link

        if FigureLibrary.hasLoaded(characters) {
            // Cached: build right away, so a repeat display is instant.
            build()
        } else {
            // Import the models off the main actor while the 2D pictures show, then build here.
            Task { [weak self] in
                guard let list: [CharacterInfo] = self?.characters else { return }
                await FigureLibrary.preload(list)
                self?.build()
            }
        }
    }

    func update(interactive: Bool, autoSpin: Bool, celebrate: Bool, active: Bool) {
        let motionChanged = autoSpin != self.autoSpin
        self.interactive = interactive
        self.autoSpin = autoSpin
        self.celebrate = celebrate
        pan?.isEnabled = interactive
        tap?.isEnabled = interactive
        view?.isUserInteractionEnabled = interactive
        if motionChanged && built {
            applyIdleMotion()
        }
        scheduleCelebrationIfNeeded()
        setActive(active)
    }

    func teardown() {
        displayLink?.invalidate()
        displayLink = nil
        onReady = nil
        if let view {
            view.isPlaying = false
            view.rendersContinuously = false
            view.onLayout = nil
            view.delegate = nil
            view.scene = nil
        }
        frameWatcher = nil
        figures.removeAll()
    }

    /// Runs or pauses rendering, actions and the turning clock.
    private func setActive(_ on: Bool) {
        active = on
        let run = on && !failed
        displayLink?.isPaused = !run
        if !run { lastTick = 0 }
        guard let view else { return }
        if view.isPlaying != run { view.isPlaying = run }
        if view.rendersContinuously != run { view.rendersContinuously = run }
    }

    // MARK: Scene

    private func setUpScene() {
        scene.background.contents = UIColor.clear
        // Soft image-based light: warm white from above, cream from below.
        scene.lightingEnvironment.contents = FigureLighting.environment
        scene.lightingEnvironment.intensity = FigureLighting.environmentIntensity

        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(FigureStage.fieldOfView)
        camera.projectionDirection = .vertical
        // The figures are about 18 cm: the default near plane (1 m) would clip them.
        camera.zNear = 0.01
        camera.zFar = 20
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(x: 0, y: 0.1, z: 1)
        scene.rootNode.addChildNode(cameraNode)

        // Key light from the upper front left, no shadows.
        let key = SCNLight()
        key.type = .directional
        key.intensity = FigureLighting.keyIntensity
        key.color = UIColor(hex: 0xFFFAF2)
        key.castsShadow = false
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(x: -0.75, y: -0.55, z: 0)
        scene.rootNode.addChildNode(keyNode)

        // A weak ambient fill so the shaded side never goes muddy.
        let fill = SCNLight()
        fill.type = .ambient
        fill.intensity = FigureLighting.ambientIntensity
        fill.color = UIColor(hex: 0xFFF4E8)
        let fillNode = SCNNode()
        fillNode.light = fill
        scene.rootNode.addChildNode(fillNode)
    }

    private func build() {
        guard !built, !failed, view != nil else { return }
        var templates: [FigureTemplate] = []
        for info in characters {
            guard let template = FigureLibrary.template(for: info) else {
                markFailed()
                return
            }
            templates.append(template)
        }
        guard !templates.isEmpty else {
            markFailed()
            return
        }

        let scales: [Double] = FigureLayout.scales(count: templates.count)
        // Turning radius of each figure in the scene, with a little room around it.
        var radii: [Float] = []
        for (index, template) in templates.enumerated() {
            radii.append(template.turnRadius * Float(scales[index]) * FigureStage.squashRoom)
        }
        let gap: Float = radii.reduce(0, +) / Float(radii.count) * 0.14
        var centres: [Float] = []
        var cursor: Float = 0
        for (index, radius) in radii.enumerated() {
            let x: Float = index == 0 ? 0 : cursor + gap + radius
            centres.append(x)
            cursor = x + radius
        }
        let left: Float = centres[0] - radii[0]
        let middle: Float = (left + cursor) / 2

        var stage = StageExtent()
        stage.minX = left - middle
        stage.maxX = cursor - middle
        stage.halfDepth = radii.max() ?? 0.1
        stage.top = 0

        for (index, template) in templates.enumerated() {
            let scale = Float(scales[index])
            let model: SCNNode = template.node.clone()
            let container = SCNNode()
            container.addChildNode(model)
            container.position = SCNVector3(x: -template.centreX, y: -template.minimum.y, z: -template.centreZ)

            let squash = SCNNode()
            squash.addChildNode(container)
            let spin = SCNNode()
            spin.addChildNode(squash)
            let hop = SCNNode()
            hop.addChildNode(spin)
            let bob = SCNNode()
            bob.addChildNode(hop)
            let slot = SCNNode()
            slot.addChildNode(bob)
            slot.position = SCNVector3(x: centres[index] - middle, y: 0, z: 0)
            slot.scale = SCNVector3(x: scale, y: scale, z: scale)
            scene.rootNode.addChildNode(slot)

            figures.append(StageFigure(slot: slot, bob: bob, hop: hop, spin: spin, squash: squash,
                                       height: template.height, scale: scale))
            stage.top = max(stage.top, template.height * scale)
        }

        extent = stage
        built = true
        shownAngle = .nan
        applyAngle()
        applyIdleMotion()
        // The 2D pictures stay until SceneKit has actually drawn the figures: never an empty frame,
        // even when the first render in the process is slow.
        let watcher = FrameWatcher { [weak self] in
            Task { @MainActor in
                self?.announceReady()
            }
        }
        frameWatcher = watcher
        view?.delegate = watcher
    }

    /// A model is missing or did not load: keep the 2D pictures and stop rendering.
    private func markFailed() {
        failed = true
        setActive(active)
    }

    private func announceReady() {
        guard !announced, built else { return }
        announced = true
        onReady?()
        scheduleCelebrationIfNeeded()
    }

    private func scheduleCelebrationIfNeeded() {
        guard celebrate, announced, !didCelebrate, !figures.isEmpty,
              !UIAccessibility.isReduceMotionEnabled else { return }
        didCelebrate = true
        // The pictures fade out 0.1–0.3 s after onReady: the crouch starts no earlier than 0.25 s,
        // so the figure only leaves the ground (0.1 s later) once they are gone. Never two heroes.
        let lead: Double = max(celebrateDelay, 0.25)
        for index in figures.indices {
            let delay: Int = Int((lead * 1000).rounded()) + 160 * index
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delay))
                _ = self?.hop(index)
            }
        }
    }

    // MARK: Camera

    /// Fits the figures at rest (with ~10% margin) into the view's current aspect ratio.
    private func updateFraming() {
        guard built, let view else { return }
        let size: CGSize = view.bounds.size
        guard size.width > 1, size.height > 1 else { return }

        let halfFov: Double = FigureStage.fieldOfView / 2 * Double.pi / 180
        let tanV: Double = tan(halfFov)
        let tanH: Double = tanV * Double(size.width / size.height)
        let tilt: Double = FigureStage.cameraTilt

        let figureTop = Double(extent.top)
        // Headroom above the figures when they can hop, so a hop has room without leaving the view.
        let hopRoom: Double = (interactive || celebrate) ? 1.2 : 1.0
        let restTop: Double = figureTop * max(hopRoom, isLineup && idleMotion ? 1.05 : 1.0)
        let centreY: Double = restTop / 2
        let centreX: Double = Double(extent.minX + extent.maxX) / 2
        let halfHeight: Double = max(restTop - centreY, centreY) * FigureStage.margin
        let halfWidth: Double = Double(extent.maxX - extent.minX) / 2 * FigureStage.margin
        // The nearest part of a turning figure is halfDepth closer to the camera.
        let distance: Double = max(halfWidth / tanH, halfHeight / tanV) + Double(extent.halfDepth)

        let cameraY: Double = centreY + distance * sin(tilt)
        let cameraZ: Double = distance * cos(tilt)
        cameraNode.position = SCNVector3(x: Float(centreX), y: Float(cameraY), z: Float(cameraZ))
        cameraNode.eulerAngles = SCNVector3(x: Float(-tilt), y: 0, z: 0)
        // Where the top edge of the picture passes the front of the figures.
        let nearestZ: Double = max(cameraZ - Double(extent.halfDepth), 0.01)
        visibleTop = Float(cameraY + nearestZ * tan(halfFov - tilt))
    }

    // MARK: Turning

    /// Display-link step: drag inertia, then (after a pause) the idle motion.
    func step(_ timestamp: CFTimeInterval) {
        let dt: Double = lastTick > 0 ? min(max(timestamp - lastTick, 0), 0.1) : 1.0 / 60.0
        lastTick = timestamp
        guard built, !dragging else { return }

        if velocity != 0 {
            angle += velocity * dt
            velocity *= exp(-2.8 * dt)
            followVelocity = 0
            if abs(velocity) < 0.06 {
                velocity = 0
                resumeAt = timestamp + FigureStage.idleDelay
            }
        } else if idleMotion && timestamp >= resumeAt {
            if isLineup {
                // Lineup: ease back to facing the front.
                let front: Double = (angle / (2 * Double.pi)).rounded() * 2 * Double.pi
                if abs(front - angle) < 0.0005 && abs(followVelocity) < 0.002 {
                    angle = front
                    followVelocity = 0
                } else {
                    follow(front, dt: dt)
                }
            } else if prefersSway {
                // Single rebuilt figure: ease to the nearest front, then sway gently around it
                // (the sway grows in over 1.5 s, and the spring rounds off every turnaround).
                if swayCentre.isNaN {
                    swayCentre = (angle / (2 * Double.pi)).rounded() * 2 * Double.pi
                    swayClock = 0
                }
                swayClock += dt
                let ramp: Double = min(1, swayClock / 1.5)
                let amplitude: Double = 0.55 * ramp * ramp * (3 - 2 * ramp)
                let target: Double = swayCentre + amplitude * sin(swayClock * 0.8)
                follow(target, dt: dt)
            } else {
                // Single: slow turntable, easing up to speed.
                turntableNow += (FigureStage.turntableSpeed - turntableNow) * min(1, dt * 1.5)
                angle += turntableNow * dt
            }
        }
        applyAngle()
    }

    /// One step of a critically damped spring pulling the turning angle toward `target`: it
    /// starts from the current turning speed (no jolt) and never overshoots.
    private func follow(_ target: Double, dt: Double) {
        let omega: Double = 3.2
        let pull: Double = omega * omega * (target - angle) - 2 * omega * followVelocity
        followVelocity += pull * dt
        angle += followVelocity * dt
    }

    private func applyAngle() {
        guard angle != shownAngle else { return }
        shownAngle = angle
        let rotation = SCNVector3(x: 0, y: Float(angle), z: 0)
        for figure in figures {
            figure.spin.eulerAngles = rotation
        }
    }

    /// Lineup idle motion: staggered bob and sway (single figures use the turntable instead).
    /// When the idle motion stops, the figures ease back to rest instead of snapping there.
    private func applyIdleMotion() {
        for (index, figure) in figures.enumerated() {
            figure.bob.removeAction(forKey: "idle")
            if isLineup && idleMotion {
                figure.bob.position = SCNVector3(x: 0, y: 0, z: 0)
                figure.bob.eulerAngles = SCNVector3(x: 0, y: 0, z: 0)
                figure.bob.runAction(FigureMotion.idle(height: figure.height, index: index), forKey: "idle")
            } else {
                let back = SCNAction.move(to: SCNVector3(x: 0, y: 0, z: 0), duration: 0.3)
                back.timingMode = .easeInEaseOut
                let straighten = SCNAction.rotateTo(x: 0, y: 0, z: 0, duration: 0.3, usesShortestUnitArc: true)
                straighten.timingMode = .easeInEaseOut
                figure.bob.runAction(SCNAction.group([back, straighten]), forKey: "idle")
            }
        }
        updateFraming()
    }

    // MARK: Hop

    /// Crouch, jump with a full turn, land with a squash that wobbles out. Returns false if that
    /// figure is still mid-hop.
    @discardableResult
    private func hop(_ index: Int) -> Bool {
        guard figures.indices.contains(index) else { return false }
        let now = CACurrentMediaTime()
        guard now >= figures[index].hopEnds else { return false }
        let figure = figures[index]

        // About 0.35× the figure's height, lowered if the picture has less room above it, so the
        // head never leaves the view (the figure is never taller than at rest during the hop).
        let standing = Double(figure.height * figure.scale)
        let bobRoom: Double = isLineup && idleMotion ? 0.05 : 0
        let room: Double = Double(visibleTop) - standing * (1.02 + bobRoom)
        let jumpInScene: Double = max(0, min(standing * 0.35, room))
        // The hop node sits inside the slot's scale.
        let jump: Double = jumpInScene / Double(figure.scale)

        let crouch: TimeInterval = FigureMotion.crouch
        let flight: TimeInterval = FigureMotion.flight
        let settle: TimeInterval = FigureMotion.settle

        figure.hop.removeAction(forKey: "hop")
        figure.hop.position = SCNVector3(x: 0, y: 0, z: 0)
        figure.hop.eulerAngles = SCNVector3(x: 0, y: 0, z: 0)
        figure.squash.removeAction(forKey: "squash")
        figure.squash.scale = SCNVector3(x: 1, y: 1, z: 1)

        // The turn starts just after take-off and ends just before touchdown, so the figure
        // faces the front again as it lands.
        let turn = SCNAction.rotateBy(x: 0, y: 2 * CGFloat.pi, z: 0, duration: flight * 0.86)
        turn.timingMode = .easeInEaseOut
        let spin = SCNAction.sequence([SCNAction.wait(duration: flight * 0.04), turn])
        let airborne = SCNAction.group([FigureMotion.arc(height: jump, flight: flight), spin])
        figure.hop.runAction(SCNAction.sequence([SCNAction.wait(duration: crouch), airborne]), forKey: "hop")
        figure.squash.runAction(FigureMotion.squash(crouch: crouch, flight: flight, settle: settle),
                                forKey: "squash")

        figures[index].hopEnds = now + crouch + flight + settle
        return true
    }

    // MARK: Gestures

    @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let view = gesture.view else { return }
        // Dragging across the whole view turns the figures about once.
        let perPoint: Double = 2 * Double.pi / Double(max(view.bounds.width, 160))
        let x: CGFloat = gesture.translation(in: view).x
        switch gesture.state {
        case .began:
            dragging = true
            velocity = 0
            followVelocity = 0
            turntableNow = 0
            swayCentre = .nan
            angle = angle.truncatingRemainder(dividingBy: 2 * Double.pi)
            angle += Double(x) * perPoint
            lastPanX = x
            applyAngle()
        case .changed:
            angle += Double(x - lastPanX) * perPoint
            lastPanX = x
            applyAngle()
        case .ended, .cancelled, .failed:
            dragging = false
            let fling: Double = gesture.state == .ended ? Double(gesture.velocity(in: view).x) * perPoint : 0
            velocity = min(max(fling, -12), 12)
            if abs(velocity) < 0.06 { velocity = 0 }
            resumeAt = CACurrentMediaTime() + FigureStage.idleDelay
        default:
            break
        }
    }

    @objc func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, built, let view else { return }
        guard let index = figureIndex(at: gesture.location(in: view), in: view) else { return }
        if hop(index) {
            SoundEngine.shared.tap()
            Haptics.shared.select()
        }
    }

    /// The figure under the finger; for a lineup, the nearest one if the tap missed them all.
    private func figureIndex(at point: CGPoint, in view: SCNView) -> Int? {
        guard !figures.isEmpty else { return nil }
        if figures.count == 1 { return 0 }

        let hits: [SCNHitTestResult] = view.hitTest(point, options: nil)
        for hit in hits {
            var node: SCNNode? = hit.node
            while let current = node {
                if let index = figures.firstIndex(where: { (figure: StageFigure) -> Bool in figure.slot === current }) {
                    return index
                }
                node = current.parent
            }
        }

        var best: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, figure) in figures.enumerated() {
            let projected: SCNVector3 = view.projectPoint(figure.slot.worldPosition)
            let distance: CGFloat = abs(CGFloat(projected.x) - point.x)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        return best
    }

    /// Only mostly-horizontal drags turn the figures, so vertical scrolling and sheet dragging
    /// keep working.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === self.pan else { return true }
        let speed: CGPoint = pan.velocity(in: pan.view)
        if speed != .zero {
            return abs(speed.x) > abs(speed.y) * 1.2
        }
        let moved: CGPoint = pan.translation(in: pan.view)
        return abs(moved.x) > abs(moved.y) * 1.2
    }
}

/// Counts frames SceneKit has rendered (on its render thread) and reports, once, when the
/// figures have really been drawn.
private nonisolated final class FrameWatcher: NSObject, SCNSceneRendererDelegate {
    private let lock = NSLock()
    private var frames = 0
    private let onDrawn: @Sendable () -> Void

    init(onDrawn: @escaping @Sendable () -> Void) {
        self.onDrawn = onDrawn
        super.init()
    }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock()
        frames += 1
        let report: Bool = frames == 2
        lock.unlock()
        if report { onDrawn() }
    }
}

/// CADisplayLink retains its target; this proxy keeps that reference weak and stops the link
/// once the stage is gone.
private final class DisplayLinkProxy: NSObject {
    weak var stage: FigureStage?

    init(stage: FigureStage) {
        self.stage = stage
        super.init()
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let stage else {
            link.invalidate()
            return
        }
        stage.step(link.timestamp)
    }
}

// MARK: - Actions

private enum FigureMotion {
    /// Lineup idle: a small bob and a ±15° sway, staggered per figure so they never move in lockstep.
    static func idle(height: Float, index: Int) -> SCNAction {
        let lift = CGFloat(height) * 0.04
        let bobTime: TimeInterval = 1.2 + 0.15 * Double(index % 3)
        let rise = SCNAction.moveBy(x: 0, y: lift, z: 0, duration: bobTime)
        rise.timingMode = .easeInEaseOut
        let sink = SCNAction.moveBy(x: 0, y: -lift, z: 0, duration: bobTime)
        sink.timingMode = .easeInEaseOut
        let bob = SCNAction.repeatForever(SCNAction.sequence([rise, sink]))

        let direction: CGFloat = index % 2 == 0 ? 1 : -1
        let sway: CGFloat = CGFloat.pi / 12 * direction
        let swayTime: TimeInterval = 1.8 + 0.2 * Double(index % 3)
        let out = SCNAction.rotateBy(x: 0, y: sway, z: 0, duration: swayTime)
        out.timingMode = .easeInEaseOut
        let across = SCNAction.rotateBy(x: 0, y: -2 * sway, z: 0, duration: swayTime * 2)
        across.timingMode = .easeInEaseOut
        let acrossBack = SCNAction.rotateBy(x: 0, y: 2 * sway, z: 0, duration: swayTime * 2)
        acrossBack.timingMode = .easeInEaseOut
        let swing = SCNAction.sequence([out, SCNAction.repeatForever(SCNAction.sequence([across, acrossBack]))])

        return SCNAction.sequence([SCNAction.wait(duration: 0.3 * Double(index)), SCNAction.group([bob, swing])])
    }

    /// Hop timing (seconds): the anticipation crouch, the time in the air and the landing wobble.
    static let crouch: TimeInterval = 0.1
    static let flight: TimeInterval = 0.5
    static let settle: TimeInterval = 0.36

    /// The jump itself: a ballistic arc (fastest at take-off and touchdown, a soft float over the
    /// top) of `height` scene units. Runs on SceneKit's render thread like `squash`.
    nonisolated static func arc(height: Double, flight: TimeInterval) -> SCNAction {
        let duration: Double = max(flight, 0.01)
        let lift = SCNAction.customAction(duration: duration) { (node: SCNNode, elapsed: CGFloat) in
            let p: Double = min(max(Double(elapsed) / duration, 0), 1)
            let y: Double = height * 4 * p * (1 - p)
            node.position = SCNVector3(x: 0, y: Float(y), z: 0)
        }
        return SCNAction.sequence([lift, SCNAction.move(to: SCNVector3(x: 0, y: 0, z: 0), duration: 0)])
    }

    /// Squash and stretch for a hop: sink into a crouch (anticipation), spring out of it thinner
    /// at take-off, round out over the top, thin again just before touchdown, then a landing squash
    /// that wobbles back to rest. Squashed means shorter, stretched means thinner: no axis ever
    /// grows past the figure's size at rest. The block runs on SceneKit's render thread, so it is
    /// built in a nonisolated function and captures only plain numbers.
    nonisolated static func squash(crouch: TimeInterval, flight: TimeInterval, settle: TimeInterval) -> SCNAction {
        let total: TimeInterval = crouch + flight + settle
        let shape = SCNAction.customAction(duration: total) { (node: SCNNode, elapsed: CGFloat) in
            let s: Double = FigureMotion.squeeze(at: Double(elapsed), crouch: crouch, flight: flight, settle: settle)
            // Positive = squashed (shorter), negative = stretched (thinner).
            let y = Float(1 - max(s, 0))
            let xz = Float(1 + min(s, 0) * 0.7)
            node.scale = SCNVector3(x: xz, y: y, z: xz)
        }
        return SCNAction.sequence([shape, SCNAction.scale(to: 1, duration: 0)])
    }

    /// The squash curve over a hop, continuous from crouch to rest.
    nonisolated static func squeeze(at t: Double, crouch: Double, flight: Double, settle: Double) -> Double {
        let crouchDepth: Double = 0.1
        let airStretch: Double = 0.07
        let landing: Double = 0.12
        if t < crouch {
            // Sink quickly, then hold low for the take-off.
            let p: Double = t / max(crouch, 0.001)
            return crouchDepth * (1 - (1 - p) * (1 - p))
        }
        if t < crouch + flight {
            let since: Double = t - crouch
            let p: Double = since / max(flight, 0.001)
            // Thinnest at take-off and touchdown, round at the top of the arc.
            let air: Double = -airStretch * (0.5 + 0.5 * cos(2 * Double.pi * p))
            // Spring out of the crouch over the first 0.07 s.
            let k: Double = min(since / 0.07, 1)
            let blend: Double = k * k * (3 - 2 * k)
            return crouchDepth * (1 - blend) + air * blend
        }
        let landed: Double = t - crouch - flight
        let impact: Double = 0.045
        if landed < impact {
            // Touchdown: from the stretch into the squash, fast.
            let p: Double = landed / impact
            return -airStretch + (landing + airStretch) * p
        }
        // Wobble out, reaching exactly zero at the end.
        let r: Double = min((landed - impact) / max(settle - impact, 0.01), 1)
        return landing * exp(-4.5 * r) * cos(2.6 * Double.pi * r) * (1 - r)
    }
}

// MARK: - Lighting

private enum FigureLighting {
    /// Image-based light strength. Kept a little under 1 because the environment is almost white:
    /// together with the key light this keeps the white figures bright without washing them out.
    static let environmentIntensity: CGFloat = 0.85
    /// Directional key light (lumens).
    static let keyIntensity: CGFloat = 650
    /// Weak ambient fill.
    static let ambientIntensity: CGFloat = 50

    /// Equirectangular environment: warm white sky fading to a cream floor.
    static let environment: UIImage = makeEnvironment()

    private static func makeEnvironment() -> UIImage {
        let size = CGSize(width: 256, height: 128)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { (context: UIGraphicsImageRendererContext) in
            let colors: [CGColor] = [UIColor(hex: 0xFFFAF3).cgColor,
                                     UIColor(hex: 0xFCEEDD).cgColor,
                                     UIColor(hex: 0xEED6BA).cgColor]
            let locations: [CGFloat] = [0, 0.5, 1]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray,
                                         locations: locations) {
                context.cgContext.drawLinearGradient(gradient,
                                                     start: CGPoint(x: 0, y: 0),
                                                     end: CGPoint(x: 0, y: size.height),
                                                     options: [])
            }
        }
    }
}

// MARK: - Model cache

/// A loaded, measured model. Views show `node.clone()`, which shares geometry and materials.
private struct FigureTemplate {
    let node: SCNNode
    let minimum: SIMD3<Float>
    let maximum: SIMD3<Float>
    /// Largest horizontal distance of any vertex from the model's x/z centre.
    let turnRadius: Float

    var height: Float { maximum.y - minimum.y }
    var centreX: Float { (minimum.x + maximum.x) / 2 }
    var centreZ: Float { (minimum.z + maximum.z) / 2 }
}

/// Hands a model imported off the main actor back to it. The scene is only touched again on the
/// main actor, after the import has finished.
private nonisolated final class LoadedScene: @unchecked Sendable {
    let scene: SCNScene?

    init(scene: SCNScene?) {
        self.scene = scene
    }
}

/// Small most-recently-used cache of loaded models, keyed by character id.
private enum FigureLibrary {
    private static let capacity = 12
    private static var templates: [Int: FigureTemplate] = [:]
    private static var recent: [Int] = []
    private static var failures: Set<Int> = []

    static func hasLoaded(_ characters: [CharacterInfo]) -> Bool {
        characters.allSatisfy { (info: CharacterInfo) -> Bool in templates[info.id] != nil }
    }

    /// Imports the models that are not cached yet off the main actor (USDZ import is slow, the
    /// first one in the process especially), then measures and caches them here.
    static func preload(_ list: [CharacterInfo]) async {
        for info in list {
            guard templates[info.id] == nil, !failures.contains(info.id) else { continue }
            guard let url = Catalog.shared.modelURL(info) else {
                failures.insert(info.id)
                continue
            }
            let box: LoadedScene = await Task.detached(priority: .userInitiated) { () -> LoadedScene in
                LoadedScene(scene: try? SCNScene(url: url, options: nil))
            }.value
            // Another stage may have loaded it in the meantime.
            guard templates[info.id] == nil else { continue }
            _ = store(box.scene, for: info)
        }
    }

    /// Loads (once) and returns the character's model, or nil if it is missing or broken.
    static func template(for info: CharacterInfo) -> FigureTemplate? {
        if let cached = templates[info.id] {
            touch(info.id)
            return cached
        }
        guard !failures.contains(info.id) else { return nil }
        guard let url = Catalog.shared.modelURL(info) else {
            failures.insert(info.id)
            return nil
        }
        return store(try? SCNScene(url: url, options: nil), for: info)
    }

    /// Measures, prepares and caches a loaded model; a missing or unusable one is remembered
    /// as a failure.
    private static func store(_ scene: SCNScene?, for info: CharacterInfo) -> FigureTemplate? {
        guard let loaded = scene else {
            failures.insert(info.id)
            return nil
        }

        let root = SCNNode()
        for child in loaded.rootNode.childNodes {
            root.addChildNode(child)
        }
        guard let size = measure(root) else {
            failures.insert(info.id)
            return nil
        }
        prepareMaterials(root)

        let template = FigureTemplate(node: root, minimum: size.minimum, maximum: size.maximum,
                                      turnRadius: size.turnRadius)
        templates[info.id] = template
        touch(info.id)
        return template
    }

    private static func touch(_ id: Int) {
        recent.removeAll { (other: Int) -> Bool in other == id }
        recent.append(id)
        while recent.count > capacity {
            let evicted = recent.removeFirst()
            templates[evicted] = nil
        }
    }

    /// Physically based shading for every material (the USDZ ones normally already are).
    private static func prepareMaterials(_ root: SCNNode) {
        for node in descendants(of: root) {
            guard let geometry = node.geometry else { continue }
            for material in geometry.materials {
                if material.lightingModel != .physicallyBased {
                    material.lightingModel = .physicallyBased
                    material.roughness.contents = NSNumber(value: 0.78)
                    material.metalness.contents = NSNumber(value: 0.0)
                }
                material.diffuse.mipFilter = .linear
            }
        }
    }

    /// Exact bounds and turning radius in the root's space (vertex data when readable,
    /// otherwise the geometry's bounding-box corners).
    private static func measure(_ root: SCNNode) -> (minimum: SIMD3<Float>, maximum: SIMD3<Float>, turnRadius: Float)? {
        var points: [SIMD3<Float>] = []
        for node in descendants(of: root) {
            guard let geometry = node.geometry else { continue }
            var local: [SIMD3<Float>] = vertexPositions(of: geometry)
            if local.isEmpty {
                local = boxCorners(of: geometry)
            }
            // The node's transform into the root's space, as an origin and three axes.
            let origin = toSIMD(node.convertPosition(SCNVector3(x: 0, y: 0, z: 0), to: root))
            let axisX = toSIMD(node.convertPosition(SCNVector3(x: 1, y: 0, z: 0), to: root)) - origin
            let axisY = toSIMD(node.convertPosition(SCNVector3(x: 0, y: 1, z: 0), to: root)) - origin
            let axisZ = toSIMD(node.convertPosition(SCNVector3(x: 0, y: 0, z: 1), to: root)) - origin
            for p in local {
                var moved: SIMD3<Float> = origin
                moved += axisX * p.x
                moved += axisY * p.y
                moved += axisZ * p.z
                points.append(moved)
            }
        }
        guard let first = points.first else { return nil }

        var lo: SIMD3<Float> = first
        var hi: SIMD3<Float> = first
        for p in points {
            lo.x = min(lo.x, p.x)
            lo.y = min(lo.y, p.y)
            lo.z = min(lo.z, p.z)
            hi.x = max(hi.x, p.x)
            hi.y = max(hi.y, p.y)
            hi.z = max(hi.z, p.z)
        }
        let cx: Float = (lo.x + hi.x) / 2
        let cz: Float = (lo.z + hi.z) / 2
        var radiusSquared: Float = 0
        for p in points {
            let dx: Float = p.x - cx
            let dz: Float = p.z - cz
            radiusSquared = max(radiusSquared, dx * dx + dz * dz)
        }
        let radius: Float = radiusSquared.squareRoot()
        guard hi.y - lo.y > 0.0001, radius > 0.0001, radius.isFinite, (hi.y - lo.y).isFinite else { return nil }
        return (minimum: lo, maximum: hi, turnRadius: radius)
    }

    private static func toSIMD(_ v: SCNVector3) -> SIMD3<Float> {
        SIMD3<Float>(v.x, v.y, v.z)
    }

    /// Vertex positions (float x/y/z) of the geometry, or [] if its vertex data is not readable.
    private static func vertexPositions(of geometry: SCNGeometry) -> [SIMD3<Float>] {
        guard let source = geometry.sources(for: .vertex).first,
              source.usesFloatComponents,
              source.bytesPerComponent == 4,
              source.componentsPerVector >= 3 else { return [] }
        let count: Int = source.vectorCount
        let step: Int = source.dataStride
        let offset: Int = source.dataOffset
        let data: Data = source.data
        guard count > 0, step >= 12, offset >= 0, data.count >= offset + (count - 1) * step + 12 else { return [] }

        var result: [SIMD3<Float>] = []
        result.reserveCapacity(count)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for index in 0..<count {
                let base: Int = offset + index * step
                let x: Float = raw.loadUnaligned(fromByteOffset: base, as: Float.self)
                let y: Float = raw.loadUnaligned(fromByteOffset: base + 4, as: Float.self)
                let z: Float = raw.loadUnaligned(fromByteOffset: base + 8, as: Float.self)
                result.append(SIMD3<Float>(x, y, z))
            }
        }
        return result
    }

    private static func boxCorners(of geometry: SCNGeometry) -> [SIMD3<Float>] {
        let box = geometry.boundingBox
        let lo = toSIMD(box.min)
        let hi = toSIMD(box.max)
        var corners: [SIMD3<Float>] = []
        for x in [lo.x, hi.x] {
            for y in [lo.y, hi.y] {
                for z in [lo.z, hi.z] {
                    corners.append(SIMD3<Float>(x, y, z))
                }
            }
        }
        return corners
    }

    private static func descendants(of root: SCNNode) -> [SCNNode] {
        var result: [SCNNode] = [root]
        var index = 0
        while index < result.count {
            result.append(contentsOf: result[index].childNodes)
            index += 1
        }
        return result
    }
}
