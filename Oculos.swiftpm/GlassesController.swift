import ARKit
import AudioToolbox
import MetalKit
import SceneKit
import UIKit

/// The glasses themselves: follows the head and hands, runs the menu and the apps, and hands the picture to the renderer.
final class GlassesController: UIViewController, MTKViewDelegate, ARSessionDelegate {
    enum App: String { case lobby, cubes, video, paint, orb, portal, ball, chem, cine, chess, space, body, travel, gallery, lab, code, files, drones }
    enum Sheet { case none, assistant, settings, widgets, pad }
    enum Source { case hand, touch }

    // MARK: parts
    private let stereo: Bool, close: () -> Void
    private let session = ARSession(), scene = SCNScene(), other = OtherWorld()
    private var renderer: Renderer?
    private var screen: MTKView { view as! MTKView }
    private let eyes = [SCNNode(), SCNNode()], otherEyes = [SCNNode(), SCNNode()]
    private let ambient = SCNLight(), darkRoom = SCNNode(), ground = SCNNode(), frameNode = SCNNode()
    private let surfaces = Surfaces(), tracker = HandTracker(), handViews = [HandView(), HandView()]
    private lazy var cubes = Things(scene.physicsWorld)
    private let painting = Painting(), sketch = Painting(), orbs = OrbRush(), film = Film(), cinema = Cinema(), picker = FilmPicker(), sun = SCNNode(), feet = FeetTracker(), football = Football(), chemistry = Chemistry(), sounds = Sounds(), assistant = Assistant()
    private lazy var desk = Desk(stereo: stereo)
    private let widgets = Widgets(), photos = PhotoPicker()
    private let reticle = SCNNode(), wait = SCNNode()

    private let host = Host()
    private var worlds: [App: World] = [:], menuPage = 0, lookAt: String?
    private var world: World? { worlds[app] }

    // MARK: state
    private var cfg: Settings { get { Settings.shared } set { Settings.shared = newValue } }
    private var app = App.lobby, menu = true, sheet = Sheet.none, scan = false
    private var head = M4.moved(.zero), lastHead = V3(), started = false, moving: Float = 0
    private var half = SIMD2<Float>(0.65, 0.45)          // half width and height of the single picture
    private var yaw: Float = 0, anchor = V3(), follow = false, away = false
    private var touches: [UITouch] = [], source: Source?, swallowed = false, pressTime: TimeInterval = 0
    private var over: (Panel, Panel.Button)?, dwell: Float = 0, calm: V3?, settled = false
    private var palmTime: Float = 0, palmUntil: TimeInterval = 0
    private var door: Door?, inside = false, drawing = false, outline: [V3] = []
    private var now: TimeInterval = 0, lastTime: TimeInterval = 0, planesAt: TimeInterval = 0
    private var answer = "Escolha uma pergunta ou fale.", thinking = false, spoken = "", asked = 0
    private var note = "", noteUntil: TimeInterval = 0, warnedAt: TimeInterval = 0
    private var tags: [(Panel, V3)] = [], naming = false, cutting = false, cutBusy = false
    private var waiting: Room?, waitUntil: TimeInterval = 0, saving = false, mirror: AnyObject?, mirrorAt: TimeInterval = 0, turnOf = 0, checked = false
    private var exitB: UIButton?
    private var barUntil: TimeInterval = 0, barTick = 0, restAt: TimeInterval = 0
    private let pins = Pins()
    private var choosing = false, playing = true      // cinema: the board with the services, and whether the page's film runs
    private var home = M4.moved(.zero), inRoom = false, remembering = false, memory = Memory(), memoryAt: TimeInterval = 0, wantRoom = false
    private let volume = Volume(), overDial = UIImageView(frame: .zero), overPalm = UIImageView(frame: .zero)
    private var twist = Twist(), pinchAt: V3?, handAt: TimeInterval = 0, downUntil: TimeInterval = 0
    private var printsShown: [SCNNode] = [], lesson = FeetTracker.Lesson.none, startAfter = false, second = 0, quest = 0, catalogue = false, shelf = 0, page = 0, fingerAt: V3?
    private var shape = ShapeReader(), still = StillFinger(), fist = false, stuck = false, palmSpent = false, leaving = false
    private let cursor = UIView(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
    private var floor: Float { surfaces.floor ?? -cfg.tall }
    private var ui: Float { (stereo ? 1 : min(1, half.y / 0.72, half.x / 0.72)) * [1, 1.13, 1.27][max(0, min(2, cfg.grow ?? 0))] }
    private var patience: Float { [0.65, 1, 1.8][max(0, min(2, cfg.patience ?? 1))] }
    private let halo = Halo(), tiles = Tiles(); private var easy = false, told: String?, toldAt: TimeInterval = 0

    init(stereo: Bool, close: @escaping () -> Void) { self.stereo = stereo; self.close = close; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: start and stop

    override func loadView() { view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice()) }

    override func viewDidLoad() {
        super.viewDidLoad()
        screen.colorPixelFormat = Renderer.format; screen.depthStencilPixelFormat = .invalid; screen.sampleCount = 1
        screen.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1); screen.preferredFramesPerSecond = 60
        screen.isMultipleTouchEnabled = true; screen.backgroundColor = .black
        renderer = Renderer(roomScene: scene, otherScene: other.scene)
        build(); screen.delegate = self; session.delegate = self
        let b = UIButton(type: .system, primaryAction: UIAction(title: "Sair") { [weak self] _ in self?.leave() })
        b.tintColor = Ink.text; b.backgroundColor = UIColor(white: 0.1, alpha: 0.7); b.layer.cornerRadius = 20; b.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(b); exitB = b
        volume.attach(to: view); for i in [overDial, overPalm] { i.isHidden = true; i.isUserInteractionEnabled = false; view.addSubview(i) }
        cursor.layer.cornerRadius = 13; cursor.layer.borderWidth = 3; cursor.layer.borderColor = Ink.hex(0x5fe3f2).cgColor; cursor.isUserInteractionEnabled = false; cursor.isHidden = true; view.addSubview(cursor)
        NSLayoutConstraint.activate([b.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10), b.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                     b.widthAnchor.constraint(equalToConstant: 84), b.heightAnchor.constraint(equalToConstant: 40)])
        NotificationCenter.default.addObserver(self, selector: #selector(slept), name: UIApplication.willResignActiveNotification, object: nil)
    }

    override func viewWillAppear(_ a: Bool) { super.viewWillAppear(a); UIApplication.shared.isIdleTimerDisabled = true; Assistant.share(); Logins.start {}; run(fresh: true) }
    override func viewDidDisappear(_ a: Bool) { super.viewDidDisappear(a); stop() }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { stereo ? .landscape : .all }
    override var prefersStatusBarHidden: Bool { true }

    private func run(fresh: Bool) {
        guard ARWorldTrackingConfiguration.isSupported else { cfg.room = false; toast("Este aparelho não acompanha seus passos."); return }
        let c = plan()
        if fresh, let (map, room) = Room.load() {
            c.initialWorldMap = map; waiting = room; waitUntil = CACurrentMediaTime() + 30
            toast("Procurando a sala guardada. Aponte para onde você a guardou.", 8)
        }
        session.run(c, options: fresh ? [.resetTracking, .removeExistingAnchors] : [])
    }

    private func plan() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration(); c.planeDetection = [.horizontal, .vertical]; c.isLightEstimationEnabled = true; c.environmentTexturing = shiny ? .automatic : .none
        // Finding people costs battery, so it only runs while there is a match.
        if app == .ball, ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) { c.frameSemantics = .personSegmentationWithDepth }
        // The LiDAR, where there is one, tells how far the hands are and which things stand up from the floor.
        if HandTracker.canMeasure, app == .ball || cfg.hands {
            let both = c.frameSemantics.union(.sceneDepth)
            c.frameSemantics = ARWorldTrackingConfiguration.supportsFrameSemantics(both) ? both : .sceneDepth
        }
        return c
    }

    /// Reflections of the real room cost a lot, so they only run while there is something to reflect them.
    private var shiny: Bool { app == .cubes || app == .chem || app == .ball || world.map { !$0.fills } ?? false }

    /// Turns the depth or the reflections on or off without losing the room.
    private func replan() {
        guard waiting == nil, ARWorldTrackingConfiguration.isSupported else { return }
        let c = plan(), old = session.configuration as? ARWorldTrackingConfiguration
        if old?.frameSemantics != c.frameSemantics || old?.environmentTexturing != c.environmentTexturing { session.run(c) }
    }

    private func stop() { remember(true); remembering = false; Logins.save(); desk.closeAll(); session.pause(); sounds.stop(); film.close(); assistant.hush(); UIApplication.shared.isIdleTimerDisabled = false; screen.isPaused = true }
    private func leave() { stop(); close() }
    @objc private func slept() { remember(true); Logins.save(); film.pause(); sounds.stop(); orbs.pause(); football.pause(); world?.pause(); assistant.hush(); desk.hearing = false; desk.drop(cancel: true); widgets.drop(cancel: true); release(); touches = [] }

    func session(_ s: ARSession, didFailWithError e: Error) {
        cfg.room = false; dirty()
        toast((e as? ARError)?.code == .cameraUnauthorized ? "Permita a câmera em Ajustes do iPad, em Óculos, e entre de novo." : "A câmera parou: \(e.localizedDescription)", 12)
    }
    func sessionInterruptionEnded(_ s: ARSession) { run(fresh: false) }

    private func build() {
        let root = scene.rootNode
        scene.physicsWorld.gravity = SCNVector3(0, -7, 0)
        ambient.type = .ambient; ambient.intensity = 600
        // A plain reflection until the iPad has seen enough of the room.
        scene.lightingEnvironment.contents = Shapes.studio()
        let a = SCNNode(); a.light = ambient; root.addChildNode(a)
        let s = sun; s.light = SCNLight(); s.light?.type = .directional; s.light?.intensity = 550; s.simdEulerAngles = V3(-1.1, 0.4, 0); root.addChildNode(s)
        for (i, e) in (eyes + otherEyes).enumerated() {
            let c = SCNCamera(); c.zNear = 0.01; c.zFar = 100; c.categoryBitMask = 1 | (i % 2 == 0 ? Film.left : Film.rightEye); e.camera = c
        }
        eyes.forEach(root.addChildNode); otherEyes.forEach(other.scene.rootNode.addChildNode)
        darkRoom.geometry = Shapes.grid(18, Ink.hex(0x4a4f86)); root.addChildNode(darkRoom)
        // Something to fall on before any real surface is known.
        let g = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(geometry: SCNBox(width: 40, height: 0.2, length: 40, chamferRadius: 0), options: nil))
        g.friction = 0.9; g.categoryBitMask = Surfaces.category; ground.physicsBody = g; root.addChildNode(ground)
        [surfaces.node, cubes.node, painting.node, sketch.node, orbs.node, film.node, cinema.node, football.node, football.ground, chemistry.node, frameNode].forEach(root.addChildNode)
        handViews.forEach { root.addChildNode($0.node) }
        root.addChildNode(desk.node); desk.toast = { [weak self] in self?.toast($0) }; desk.listen = { [weak self] in self?.dictate() }
        root.addChildNode(widgets.node); widgets.toast = { [weak self] in self?.toast($0) }; widgets.tapped = { [weak self] in self?.use($0) }
        widgets.wall = { [weak self] in self?.wall(from: $0, $1) }
        widgets.hung = { [weak self] in self?.wantRoom = true }
        film.single = !stereo
        film.found = { [weak self] k in
            guard let self, app == .cine else { return }
            if k != .one { toast(stereo ? "Este filme é 3D. Já está em 3D." : "Este filme é 3D. Para ver em 3D, use o visor ou ligue o botão 3D com óculos de papel vermelho e azul.", 7) }
            dirty()
        }
        desk.solid = { [weak self] in self?.solid(from: $0, $1) }
        desk.click = { AudioServicesPlaySystemSound(1104) }
        let ring = SCNTorus(ringRadius: 0.011, pipeRadius: 0.0014); ring.firstMaterial = overlay(.white); reticle.geometry = ring; reticle.renderingOrder = 200; root.addChildNode(reticle)
        wait.renderingOrder = 201; root.addChildNode(wait)
        Ink.strong = cfg.strong ?? false; panels.forEach { root.addChildNode($0.node) }; root.addChildNode(halo.node); appsP.node.addChildNode(tiles.node)
        assistant.finished = { [weak self] in guard let self else { return }; dirty(); if cfg.talk ?? false, sheet == .assistant, !thinking, !assistant.listening, !spoken.isEmpty { listen() } }
        host.owner = self; host.toast = { [weak self] in self?.toast($0, $1) }; host.dirty = { [weak self] in self?.dirty() }; host.hear = { [weak self] in self?.hear($0, $1) }
        host.knock = { [weak self] in self?.sounds.knock($0, at: $1, volume: $2) }; host.say = { [weak self] in self?.assistant.say($0) }
        host.solid = { [weak self] in self?.solid(from: $0, $1) }; host.open = { [weak self] in self?.open($0) }
        host.think = { [weak self] who, what, done in self?.think(who, what, done) }
        orbs.changed = { [weak self] in self?.dirty() }
    }

    private func overlay(_ c: UIColor) -> SCNMaterial { let m = Shapes.paint(c, alpha: 0.999); m.blendMode = .alpha; m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false; return m }

    // MARK: every picture

    func mtkView(_ v: MTKView, drawableSizeWillChange s: CGSize) {}

    func draw(in v: MTKView) {
        guard let renderer, v.drawableSize.width > 16 else { return }
        now = CACurrentMediaTime()
        if Tempo.on, now - lastTime > 0.15 { Tempo.note(lastTime == 0 ? "primeiro quadro \(Date().timeIntervalSince1970)" : "parada \(Int((now - lastTime) * 1000))") }
        let dt = Float(min(0.05, max(0.001, now - lastTime))); lastTime = now
        let side = v.window?.windowScene?.interfaceOrientation ?? .landscapeRight
        let size = v.drawableSize, frame = session.currentFrame
        var single = M4.perspective(tanV: 0.45, aspect: Float(size.width / size.height), near: 0.01, far: 100)
        if let f = frame {
            head = f.camera.viewMatrix(for: side).inverse
            single = f.camera.projectionMatrix(for: side, viewportSize: size, zNear: 0.01, zFar: 100)
            renderer.take(f, head: head); watch(f.camera.trackingState)
            if app != .cine, world?.light == nil, let l = f.lightEstimate { ambient.intensity += (max(250, min(1100, l.ambientIntensity * 0.6)) - ambient.intensity) * 0.05 }
            if cfg.hands { tracker.look(f, two: app == .cubes || world != nil || desk.moving || desk.keys && HandTracker.canMeasure) }
            if app == .ball { feet.look(f, head: head, floor: floor) }
            if now > planesAt { planesAt = now + 0.8; reflect(f); surfaces.update(f.anchors.compactMap { $0 as? ARPlaneAnchor }, head: head.origin.y) }
        } else if !ARWorldTrackingConfiguration.isSupported { head = M4.moved(.zero) }
        half = SIMD2(1 / single[0][0], 1 / single[1][1])
        if !started, frame != nil || !ARWorldTrackingConfiguration.isSupported { begin() }
        let step = simd_distance(head.origin, lastHead); moving += (step / dt - moving) * 0.1

        darkRoom.isHidden = (cfg.room && !inside) || inside || fills; darkRoom.simdPosition = V3(0, floor, 0); ground.simdPosition = V3(0, floor - 0.1, 0)
        ground.physicsBody?.resetTransform()
        useHands(dt); useApps(dt); layout(dt); aim(dt)
        if let f = frame, waiting == nil { pins.step(desk.resting + widgets.resting, session, f, now) }
        desk.step(now, head: head, projection: single, over: v, shown: desksShown, alone: (app == .lobby || app == .cine && !barShown) && !menu && sheet == .none && !scan,
                  half: stereo ? SIMD2(repeating: tan(cfg.fov * .pi / 360) * 0.75) : half, low: stereo ? 0 : 2 * half.y * 0.46)
        widgets.step(now, shown: widgetsShown); showVolume(dt)
        exitB?.isHidden = desk.full != nil && desksShown && !menu && sheet == .none
        // One board for each picture, taking turns, so that drawing them is never felt.
        let all = panels; for i in all.indices where all[(i + turnOf) % all.count].refresh() { turnOf = (i + turnOf + 1) % all.count; break }
        for t in tags { t.0.refresh() }

        let lens = stereo ? pair(size) : nil
        let picture = Renderer.Picture(eyes: makeEyes(single, lens), room: cfg.room && !fills, inside: inside, door: app == .portal ? door?.corners ?? [] : [],
                                       ghost: inside && moving > 0.12 ? 0.22 : 0, showOther: app == .portal && (door != nil || inside), lens: lens, time: now, together: desk.live(on: v) != nil)
        renderer.draw(picture, in: v); lastHead = head.origin
        if now > memoryAt { memoryAt = now + 3; remember(); if wantRoom { keepWall() } }
    }

    private func begin() {
        started = true; yaw = yawOf(head.forward); anchor = head.origin; lastHead = head.origin
        if waiting == nil { home = Memory.level(head); inRoom = false; comeBack() }
        if let w = view.window, !checked {
            checked = true; let a = w.bounds.width * w.bounds.height, b = UIScreen.main.bounds.width * UIScreen.main.bounds.height
            if a < b * 0.93 { toast("O Óculos está numa janela. Aumente-a até ocupar o iPad inteiro.", 10); return }
        }
        if !stereo { toast("Mova o iPad devagar para ele conhecer a sala.") }
        if let s = UserDefaults.standard.string(forKey: "cena"), let a = App(rawValue: s) {
            open(a)
            if a == .lobby { switch UserDefaults.standard.integer(forKey: "modo") { case 9: menu = true; case 8: menu = true; menuPage = 1; case 7: sheet = .assistant; case 6: sheet = .pad; case 5: easy = true; sheet = .settings; default: break }; dirty() }
            if a == .cine, UserDefaults.standard.integer(forKey: "modo") == 1 { dress(.lake); chosen(); barUntil = now + 60 }
        }
    }

    // MARK: what comes back

    /// Puts up the windows and widgets of last time.
    private func comeBack(_ old: [Widgets.Piece] = []) {
        let m = Memory.load(room: inRoom), at = home, exact = inRoom
        var pieces = old
        // A room kept by an earlier version knows its own widgets.
        if let m, old.isEmpty || Memory.has(room: true) { 
            pieces = []
            for (id, s) in m.widgets { pieces.append(Widgets.Piece(id: id, place: moved(s.place, at), placed: exact && s.placed)) }
        }
        widgets.start(head, pieces); memory = m ?? Memory(); remembering = false
        // The pages wait until the sign-ins are back.
        Logins.start { [weak self] in
            guard let self, started, !remembering, view.window != nil else { return }
            if let m, desk.isEmpty, !m.pages.isEmpty { desk.restore(m.pages, home, head: head) }
            remembering = true; dirty()
        }
    }

    private func moved(_ place: [Float], _ by: M4) -> [Float] {
        guard let m = M4(list: place) else { return [] }
        let to: M4 = by * m; return to.list
    }

    /// Writes down what is up and where, when something has changed.
    private func remember(_ always: Bool = false) {
        guard remembering, waiting == nil, always || source == nil else { return }
        let back = home.inverse; var m = Memory()
        for p in widgets.pieces { m.widgets[p.id] = Memory.Spot(place: moved(p.place, back), placed: p.placed) }
        m.pages = desk.pages(home)
        if !m.same(memory) { memory = m; m.save(room: inRoom) }
    }

    /// Something was hung on a wall. The iPad then has to know the room again next time, so the room is kept as soon as it is known well enough.
    private func keepWall() {
        if Room.kept { wantRoom = false; return }
        guard !saving, waiting == nil, let f = session.currentFrame, f.worldMappingStatus == .mapped else { return }
        wantRoom = false; keep(Room(objects: [], lines: [], widgets: widgets.pieces), quiet: true)
    }

    private func makeEyes(_ single: M4, _ lens: (view: CGRect, shift: Float, warp: Float)?) -> [Renderer.Eye] {
        guard let lens else {
            show(0, single, head)
            return [Renderer.Eye(projection: single, pose: head, node: eyes[0], otherNode: otherEyes[0])]
        }
        let p = M4.perspective(tanV: tan(cfg.fov * .pi / 360), aspect: Float(lens.view.width / 2 / lens.view.height), near: 0.01, far: 100)
        return (0..<2).map { i in
            let pose = head * M4.moved(V3(i == 0 ? -0.032 : 0.032, 0, 0)); show(i, p, pose)
            return Renderer.Eye(projection: p, pose: pose, node: eyes[i], otherNode: otherEyes[i])
        }
    }

    private func show(_ i: Int, _ p: M4, _ pose: M4) { for e in [eyes[i], otherEyes[i]] { e.camera?.projectionTransform = SCNMatrix4(p); e.simdTransform = pose } }

    /// Two phone-sized pictures in the middle of the screen, because that is all the lenses reach.
    private func pair(_ size: CGSize) -> (view: CGRect, shift: Float, warp: Float) {
        let mm = 264 / 25.4 * size.width / max(1, view.bounds.width * UIScreen.main.nativeScale) // pixels in a millimetre on 11 inch iPads
        let all = cfg.wide ?? false, w = all ? size.width : min(size.width, 161.9 * mm), h = all ? size.height : min(size.height, 73 * mm), y = (size.height - h) / 2 - CGFloat(cfg.up) * mm
        let r = CGRect(x: ((size.width - w) / 2).rounded(), y: max(0, min(size.height - h, y)).rounded(), width: (w / 2).rounded(.down) * 2, height: h.rounded(.down))
        return (r, Float((CGFloat(cfg.lens) / 2 - r.width / mm / 4) / (r.height / mm / 2)), cfg.warp)
    }

    /// Metal and glass get the view from the nearest place where ARKit has pieced the room together.
    private func reflect(_ f: ARFrame) {
        // Each change makes SceneKit work out all the light again, which can be felt.
        guard shiny, now - mirrorAt > 10 || mirror == nil else { return }
        let seen = f.anchors.compactMap { $0 as? AREnvironmentProbeAnchor }.filter { $0.environmentTexture != nil }
        guard let t = seen.min(by: { simd_distance($0.transform.origin, head.origin) < simd_distance($1.transform.origin, head.origin) })?.environmentTexture, t !== mirror else { return }
        mirror = t; mirrorAt = now; scene.lightingEnvironment.contents = t
    }

    private func watch(_ s: ARCamera.TrackingState) {
        if let room = waiting {
            if case .normal = s {
                waiting = nil; home = M4.moved(.zero); inRoom = true; cubes.restore(room.objects); painting.restore(room.lines); recentre(); comeBack(room.widgets ?? []); replan()
                toast("Sala encontrada. Está tudo no lugar."); return
            }
            if now > waitUntil { waiting = nil; restartRoom(); toast("Não reconheci a sala. Começando uma nova, e a guardada continua salva.", 6); return }
        }
        guard case .limited(let why) = s, now > warnedAt, now - lastTime < 1 else { return }
        switch why {
        case .insufficientFeatures: warnedAt = now + 9; toast("Perdi a posição. Aponte para algo com luz e detalhes.")
        case .excessiveMotion: warnedAt = now + 9; toast("Mais devagar, para eu não perder a posição.")
        case .relocalizing where waiting == nil: warnedAt = now + 9; toast("Volte para onde estava, para eu reconhecer a sala.")
        default: break
        }
    }

    // MARK: pointing and choosing

    private func ray(_ t: UITouch) -> V3 {
        let p = t.location(in: view), b = view.bounds
        return simd_normalize(head.direction(V3(Float(p.x / b.width * 2 - 1) * half.x, Float(1 - p.y / b.height * 2) * half.y, -1)))
    }

    /// Where choices are made: the finger, the hand when holding the iPad, or the middle of the view in the headset.
    private var pointer: V3 {
        if !stereo, let t = touches.first { return ray(t) }
        // A raised finger points by itself, also in the headset.
        if touches.isEmpty, shape.now == .point, let h = tracker.hands.first { return simd_normalize(h.joints[8] - head.origin) }
        if !stereo, let h = tracker.hands.first { return simd_normalize(h.tips - head.origin) }
        return head.forward
    }

    private func useHands(_ dt: Float) {
        if !cfg.hands, !tracker.hands.isEmpty { tracker.clear() }
        let hands = tracker.hands
        for (i, v) in handViews.enumerated() { v.show(i < hands.count ? hands[i] : nil, skeleton: app != .video && !(world?.fills ?? false) && (app != .cine || barShown || menu || sheet != .none || desksShown)) }
        let h = hands.first; shape.read(h?.shape, dt)
        // Only the palm brings the lilac button, never the back of the hand.
        let ok = h.map { $0.open && $0.facing > 0.4 && !$0.pinch && angle($0.palm - head.origin, head.forward) < 0.32 && !cubes.holding && !chemistry.holding && source == nil } ?? false
        palmTime = ok ? palmTime + dt : 0
        if palmTime > (app == .lobby ? 0.4 : 1) { palmUntil = now + 0.7 }
        if let h, h.facing < 0.15 { palmUntil = 0 }
        palmP.shown = now < palmUntil && h != nil
        if let h, palmP.shown { let p = mix3(h.joints[4], h.joints[5], 0.55); palmP.node.simdPosition = p; palmP.node.simdOrientation = facing(from: p, to: head.origin) }
        // Held a little longer, the palm opens the menu without a pinch.
        if palmTime == 0 { palmSpent = false }
        if palmTime > (app == .lobby ? 1.4 : 2.4), !palmSpent { palmSpent = true; palmUntil = 0; AudioServicesPlaySystemSound(1104); toggleMenu() }
        // On its edge a turning hand is easily lost for a moment. That does not end the turn.
        if h != nil { handAt = now } else if twist.on, now - handAt < 0.6 { return }
        guard let h else { twist.reset(); pinchAt = nil; fist = false; stuck = false; if source == .hand { desk.drop(cancel: true); widgets.drop(cancel: true); release() }; desk.twoFingers(from: head.origin, nil); return }
        let to = simd_normalize(h.palm - head.origin), closed = shape.now == .fist
        // A closed hand takes the window it is over. A fist also looks like a pinch, so it goes first.
        if h.shape == .fist || closed, !fist, source == nil || desk.holding && !desk.moving {
            if closed, desksShown, !menu, sheet == .none, let w = desk.find(from: head.origin, to) {
                desk.drop(cancel: true); fist = true; source = .hand; swallowed = true; pressTime = now
                desk.grab(w.0, head: head, line: to, hand: simd_distance(h.palm, head.origin))
            }
        } else if fist { if !closed { stuck = true; desk.drop(); release() } }
        // A hand that is opening passes through a pinch, which must not choose anything.
        else if stuck { stuck = h.pinch }
        else if h.pinch, source == nil { press(.hand) } else if !h.pinch, source == .hand { release() }
        turnVolume(h)
        // With nothing held, two raised fingers scroll and a fingertip can push.
        let free = source == nil && desksShown && !menu && sheet == .none
        desk.twoFingers(from: head.origin, free && shape.now == .two ? simd_normalize((h.joints[8] + h.joints[12]) / 2 - head.origin) : nil)
        // Only where the LiDAR measures the hand: a guessed distance would push things by itself.
        if let b = desk.touch(free ? hands.map { $0.sight.measured && !$0.pinch ? $0.joints[8] : V3(repeating: 99) } : []) { act(b); still.spend(pointer) }
    }

    /// A pinch that turns like a knob changes the volume, unless the hand carries or draws something.
    private func turnVolume(_ h: Hand) {
        guard h.pinch, source == .hand else { twist.reset(); pinchAt = nil; return }
        if pinchAt == nil { pinchAt = h.wrist }
        let busy = fist || drawing || app == .paint || cubes.holding || chemistry.holding || desk.moving || widgets.moving
        if busy { twist.spend(); return }
        let was = twist.on
        guard let d = twist.feed(h.turn, moved: simd_distance(pinchAt ?? h.wrist, h.wrist)) else { return }
        if !was { desk.drop(cancel: true); widgets.drop(cancel: true); swallowed = true; volume.begin() }
        volume.turn(d, now)
    }

    /// The dial stands over the hand while it turns, and fades where it is.
    private func showVolume(_ dt: Float) {
        let k = volume.step(now, dt), p = volume.dial
        p.shown = k > 0
        if k > 0 {
            let far: Float = 0.6
            var at = head.point(V3(0, 0.02, -far))
            if twist.on, let h = tracker.hands.first {
                // Kept inside the view, above the fingers.
                let v = head.inverse.point(h.palm), z = max(0.2, -v.z), x = v.x / z * far, y = v.y / z * far + 0.15, w = half.x * far - 0.1, t = half.y * far - 0.1
                at = head.point(V3(max(-w, min(w, x)), max(-t, min(t, y)), -far))
            } else if let old = dialAt { at = old }
            let q = dialAt.map { mix3($0, at, 1 - exp(-dt * 12)) } ?? at; dialAt = q
            p.node.simdPosition = q; p.node.simdOrientation = facing(from: q, to: head.origin); p.node.simdScale = V3(repeating: 0.6 + 0.4 * k); p.node.opacity = CGFloat(k)
            p.refresh()
        } else { dialAt = nil }
        glass(p, overDial, CGFloat(k)); glass(palmP, overPalm, 1)
    }
    private var dialAt: V3?

    /// A page that lies on the screen covers the boards in the room, so these two are also laid on top of it.
    private func glass(_ p: Panel, _ i: UIImageView, _ alpha: CGFloat) {
        let v = head.inverse.point(p.node.simdPosition), b = view.bounds.size
        guard p.shown, !stereo, desk.live(on: view) != nil, v.z < -0.05, let picture = p.picture else { i.isHidden = true; return }
        if i.image !== picture { i.image = picture }
        let side = CGFloat(p.wide * p.node.simdScale.x / -v.z / half.x / 2) * b.width
        i.bounds = CGRect(x: 0, y: 0, width: side, height: side * p.size.height / p.size.width); i.alpha = alpha; i.isHidden = false
        i.center = CGPoint(x: CGFloat(v.x / -v.z / half.x * 0.5 + 0.5) * b.width, y: CGFloat(0.5 - v.y / -v.z / half.y * 0.5) * b.height)
    }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        downUntil = now + 5
        let first = touches.isEmpty; touches += t.filter { !touches.contains($0) }
        if first, source == nil { press(.touch) }
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { touches.removeAll { t.contains($0) }; if touches.isEmpty, source == .touch { release() } }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { touchesEnded(t, with: e) }

    private func find(_ d: V3) -> (Panel, Panel.Button?, Float)? {
        var best: (Panel, Panel.Button?, Float)?; let small = widgets.panels
        for p in panels where p.shown && p !== noteP && p !== palmP && p !== volume.dial && p !== hud && p !== scoreP || p === hud && p.shown {
            guard let (at, far) = p.hit(from: head.origin, d) else { continue }
            let b = p.buttons.last { $0.frame.contains(at) }
            if p === hud, b == nil { continue }
            // Of a widget only its buttons count here, and never through a window or the menu.
            if small.contains(where: { $0 === p }), b == nil || menu || sheet != .none || desksShown && desk.find(from: head.origin, d) != nil { continue }
            // The keyboard is in front of the windows.
            if p === desk.keysP { return (p, b, far) }
            if best == nil || (b != nil && best!.1 == nil) || (far < best!.2 && (b != nil) == (best!.1 != nil)) { best = (p, b, far) }
        }
        return best
    }

    private func press(_ s: Source) {
        source = s; swallowed = true; pressTime = now
        if s == .hand, now < palmUntil { palmUntil = 0; twist.spend(); toggleMenu(); return }
        still.spend(pointer)
        if let f = find(pointer) {
            if let b = f.1 { act(b) } else if desk.grab(bar: f.0, head: head, line: reachLine, hand: handFar) { dirty() }
            return
        }
        guard !menu, sheet == .none else { return }
        if desksShown, !cutting, desk.press(from: head.origin, pointer, line: reachLine) { return }
        if widgetsShown, !cutting, let w = widgets.find(from: head.origin, pointer) { widgets.press(w.0, head: head, line: reachLine, hand: handFar); return }
        swallowed = false
        switch app {
        case .cubes:
            if cutting { swallowed = true; cutOut(reachLine) }
            else if !cubes.take(from: head.origin, reachLine, slack: s == .hand ? 0.15 : 0.04, hand: handFar) { swallowed = true; cubes.select(nil) }
        case .chem: if !chemistry.take(from: head.origin, reachLine, slack: s == .hand ? 0.12 : 0.04, hand: handFar) { swallowed = true }; dirty()
        case .cine: swallowed = true; if !choosing { barUntil = barShown ? 0 : now + 6; dirty() }
        case .lobby: swallowed = true; if scan { nameThing(pointer) }
        default: if let w = world { swallowed = !w.press(head.origin, grip) }
        }
    }

    private func act(_ b: Panel.Button) { AudioServicesPlaySystemSound(1104); b.act(); dirty(); rest() }

    private func release() {
        world?.drop()
        desk.drop(); widgets.drop(); fist = false
        if cubes.drop() || chemistry.drop() { dirty() }; painting.end()
        if drawing, !outline.isEmpty { finishDoor() }
        source = nil; swallowed = false
    }

    /// The line from the head through whatever does the holding.
    private var reachLine: V3 {
        if source == .hand, let h = tracker.hands.first { return simd_normalize(h.tips - head.origin) }
        return pointer
    }
    /// How far the holding hand is from the head, or nil for a finger on the screen.
    private var handFar: Float? { source == .hand ? tracker.hands.first.map { simd_distance($0.tips, head.origin) } : stereo ? 0.5 : nil }
    /// Everything that holds, for the larger apps.
    private var grip: Grip {
        var g = Grip(line: reachLine, hand: handFar)
        if source == .hand, let a = tracker.hands.first {
            let j = head.inverse.direction(a.joints[9] - a.joints[0]); g.roll = atan2(j.y, j.x)
            if tracker.hands.count > 1, tracker.hands[1].pinch { let b = tracker.hands[1].tips; g.other = simd_normalize(b - head.origin); g.span = simd_distance(a.tips, b) }
        } else if touches.count > 1 { let a = ray(touches[0]), b = ray(touches[1]); g.line = a; g.other = b; g.span = simd_distance(a, b) }
        return g
    }
    private var fills: Bool { app == .video || app == .cine || world?.fills ?? false }
    private var penPoint: V3 { if source == .hand, let h = tracker.hands.first { return h.tips }; return head.origin + pointer * 1.1 }

    /// No choice by looking until the head has moved on a new board.
    private func rest() { settled = false; calm = nil; dwell = 0 }

    private func aim(_ dt: Float) {
        let d = pointer, f = find(d), usable = stereo || !tracker.hands.isEmpty || !touches.isEmpty
        let b = usable ? f?.1 : nil
        for p in panels { p.hot = p === f?.0 ? b?.id : nil }
        if b?.id != over?.1.id || f?.0 !== over?.0 { dwell = 0 }
        over = b.flatMap { b in f.map { ($0.0, b) } }
        if cfg.tell ?? false {
            let id = over.map { "\(ObjectIdentifier($0.0))\($0.1.id)" }; if id != told { told = id; toldAt = now + 0.35 }
            if toldAt > 0, now > toldAt { toldAt = 0; if let o = over, let t = o.0.names[o.1.id], !t.isEmpty, !assistant.listening, !thinking { assistant.say(t) } }
        }
        if calm == nil { calm = d }
        if let c = calm, !settled, angle(c, d) > 0.05 { settled = true; dwell = 0 }
        if stereo, cfg.dwell, settled, source == nil, let o = over {
            dwell += dt
            // Waiting takes longer when a hand is there to choose with.
            let k = dwell / (tracker.hands.isEmpty ? 1.3 : 2.2) / patience
            if k >= 1 { act(o.1) } else if k > 0.2 { arc(k) }
        }
        lookInWorld(dt, d, f == nil && usable)
        reticle.isHidden = !(stereo || !tracker.hands.isEmpty && touches.isEmpty) || (app == .video || app == .cine && !barShown && !desksShown) && !menu && sheet == .none && f == nil
        let page = f == nil && desksShown && !menu && sheet == .none ? desk.find(from: head.origin, d) : nil
        pointAndWait(dt, d, b, page)
        widgets.aim(usable && f == nil && page == nil && widgetsShown && !menu && sheet == .none ? widgets.find(from: head.origin, d)?.0 : small(f?.0))
        let far = min(f?.2 ?? page?.2 ?? 1.6, 1.6) * 0.98, p = head.origin + d * far, look = facing(from: p, to: head.origin)
        reticle.simdPosition = p; reticle.simdOrientation = look * simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
        reticle.simdScale = V3(repeating: far / 1.2 * (source != nil ? 0.7 : 1)); reticle.geometry?.firstMaterial?.diffuse.contents = b != nil || page != nil ? Ink.hex(0x5fe3f2) : UIColor.white
        // Over a page that lies on the screen, the mark has to lie on it too.
        let v = head.inverse.direction(d), size = view.bounds.size
        cursor.isHidden = page == nil || desk.live(on: view) == nil || !touches.isEmpty || tracker.hands.isEmpty || v.z > -0.01
        if !cursor.isHidden { cursor.center = CGPoint(x: CGFloat(v.x / -v.z / half.x * 0.5 + 0.5) * size.width, y: CGFloat(0.5 - v.y / -v.z / half.y * 0.5) * size.height); cursor.backgroundColor = Ink.hex(0x5fe3f2, CGFloat(still.part) * 0.8) }
        wait.isHidden = still.part <= 0.15 && (dwell <= 0.2 || over == nil && lookAt == nil || !stereo); wait.simdPosition = p; wait.simdOrientation = look; wait.simdScale = V3(repeating: far / 1.2)
    }

    /// The larger apps show what is pointed at. In the viewer, looking at it for a while chooses it.
    private func lookInWorld(_ dt: Float, _ d: V3, _ free: Bool) {
        guard let w = world else { lookAt = nil; return }
        let open = free && !menu && sheet == .none && !(desksShown && desk.find(from: head.origin, d) != nil)
        let id = w.hover(head.origin, open && source == nil && (stereo || !tracker.hands.isEmpty) ? d : nil)
        if id != lookAt { lookAt = id; if over == nil { dwell = 0 } }
        guard stereo, cfg.dwell, over == nil, source == nil, id != nil, tracker.hands.isEmpty else { return }
        dwell += dt; let k = dwell / 1.6 / patience
        if k >= 1 { dwell = -1; if w.press(head.origin, Grip(line: d)) { w.drop() } } else if k > 0.2 { arc(k) }
    }

    private func small(_ p: Panel?) -> Widget? { widgets.list.first { $0.panel === p } }

    /// A raised finger that keeps still chooses what it points at.
    private func pointAndWait(_ dt: Float, _ d: V3, _ b: Panel.Button?, _ page: (WebWindow, SIMD2<Float>, Float)?) {
        guard cfg.dwell, touches.isEmpty, source == nil, shape.now == .point, !desk.near, b != nil || page != nil else { still.reset(); return }
        if b == nil, let page { desk.hover(page.0, page.1) }
        if still.rest(d, dt, need: (b?.id.hasPrefix("k") == true ? 0.6 : 0.9) * patience) { if let b { act(b); still.spend(d) } else if let page { desk.tap(page.0, page.1) } }
        if still.part > 0.15 { arc(still.part) }
    }

    /// Windows stay out of the apps that fill the whole view.
    private var desksShown: Bool { app == .cine ? desk.onScreen != nil && !choosing : !desk.isEmpty && roomy }

    /// The apps that leave the room free for windows and widgets.
    private var roomy: Bool { [.lobby, .cubes, .paint, .chem].contains(app) || world.map { !$0.fills } ?? false }

    private var widgetsShown: Bool { roomy && !(desk.full != nil && desksShown) }

    /// A real wall along a line, as far as the iPad knows the room.
    /// How far away the first real thing along a line is, as far as the iPad knows.
    private func solid(from o: V3, _ d: V3) -> Float? {
        guard ARWorldTrackingConfiguration.isSupported, waiting == nil else { return nil }
        return session.raycast(ARRaycastQuery(origin: o, direction: d, allowing: .estimatedPlane, alignment: .any)).first.map { simd_distance($0.worldTransform.origin, o) }
    }

    private func wall(from o: V3, _ d: V3) -> (V3, V3)? {
        guard let hit = session.raycast(ARRaycastQuery(origin: o, direction: d, allowing: .existingPlaneGeometry, alignment: .vertical)).first else { return nil }
        let at = hit.worldTransform.origin, far = simd_distance(at, o); guard far > 0.4, far < 5 else { return nil }
        let up = V3(hit.worldTransform.columns.1.x, hit.worldTransform.columns.1.y, hit.worldTransform.columns.1.z)
        return (at, simd_dot(up, d) > 0 ? V3() - up : up)
    }

    /// What a short pinch on a widget does.
    private func use(_ w: Widget) {
        switch w.kind {
        case .weather:
            hear("Diga o nome da cidade.") { [weak self] t in
                let name = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
                Task { @MainActor in let found = await self?.widgets.move(w, to: name); self?.toast(found.map { "Tempo de \($0)." } ?? "Não encontrei a cidade “\(name)”.") }
            }
        case .note: hear("Fale a nota.") { [weak self] in self?.widgets.write($0, w) }
        case .photo: photos.show(on: self) { [weak self] i in if let i { self?.widgets.hang(i, w) } else { self?.toast("Não consegui abrir essa foto.") } }
        default: break
        }
    }

    private func hear(_ ask: String, _ done: @escaping (String) -> Void) {
        if assistant.listening { assistant.stopListening(); return }
        toast(ask, 5)
        assistant.listen(live: { [weak self] in self?.toast($0) }, done: { [weak self] t in if t.isEmpty { self?.toast("Não ouvi nada.") } else { done(t) } }, fail: { [weak self] in self?.toast($0) })
    }

    private func open(_ s: Site, _ address: URL? = nil) {
        if app == .cine, s == .youtube { showPage(s); return }
        if !roomy { open(.lobby) }
        menu = false; sheet = .none; let first = desk.isEmpty; desk.open(s, address, head: head)
        if s == .computer { toast("Pinça clica. Pinça parada é o botão direito. Dois dedos rolam a página.", 6) } else if first { toast("Pinça escolhe, punho fechado leva a janela, dois dedos rolam a página.", 6) }
        dirty(); rest()
    }

    private func dictate() {
        if assistant.listening { assistant.stopListening(); return }
        desk.hearing = true
        assistant.listen(live: { [weak self] in self?.toast($0) }, done: { [weak self] t in
            self?.desk.hearing = false; if t.isEmpty { self?.toast("Não ouvi nada.") } else { self?.desk.dictate(t) }
        }, fail: { [weak self] in self?.desk.hearing = false; self?.toast($0) })
    }

    private func arc(_ k: Float) {
        let n = max(2, Int(k * 40)), pts = (0...n).map { i -> V3 in let a = Float(i) / 40 * 2 * .pi; return V3(sin(a), cos(a), 0) * 0.017 }
        let g = Shapes.tube(pts, 0.0018, sides: 5); g?.firstMaterial = overlay(Ink.lilac); wait.geometry = g
    }

    /// Claude's answer for one of the larger apps.
    private func think(_ who: String, _ what: String, _ done: @escaping (Bool, String) -> Void) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do { done(true, try await assistant.ask(what, image: nil, as: who)) } catch { if case .said(let w)? = error as? Assistant.Trouble { done(false, w) } else { done(false, "Algo deu errado.") } }
        }
    }

    // A real keyboard, for the apps where one writes.
    override var canBecomeFirstResponder: Bool { true }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var used = false
        for p in presses { guard let k = p.key, let w = world, !menu, sheet == .none, !k.modifierFlags.contains(.command) else { continue }
            let s: Typing.Stroke? = switch k.keyCode { case .keyboardDeleteOrBackspace: .back; case .keyboardReturnOrEnter, .keypadEnter: .enter; case .keyboardLeftArrow: .left; case .keyboardRightArrow: .right; case .keyboardUpArrow: .up; case .keyboardDownArrow: .down; case .keyboardTab: .text("  "); default: k.characters.isEmpty || k.characters.hasPrefix("UIKeyInput") ? nil : .text(k.characters) }
            if let s, w.typed(s) { used = true; dirty() } }
        if !used { super.pressesBegan(presses, with: event) }
    }

    // MARK: apps

    private func open(_ a: App) {
        if a == app, a != .orb { menu = false; sheet = .none; dirty(); return }
        release(); if app == .orb { orbs.leave() }; if app == .video || app == .cine { film.pause(); Assistant.share() }; if app == .cine { leaveCinema() }; if app == .portal { inside = false; door = nil; drawing = false; sketch.clear(); frameNode.geometry = nil }
        cutting = false; catalogue = false; cubes.select(nil); leaveWorld()
        let people = app == .ball || a == .ball; if app == .ball { football.leave(); endLesson(); feet.clear() }
        app = a; if people, ARWorldTrackingConfiguration.isSupported { session.run(plan()) } else { replan() }
        menu = false; sheet = .none; yaw = yawOf(head.forward); anchor = head.origin
        switch a {
        case .cubes: if cubes.isEmpty { cubes.restart(head: head, floor: floor) }
        case .video: film.open(head); if Settings.videoURL == nil { toast("Escolha um vídeo na tela inicial. Por enquanto, um céu estrelado.") }
        case .cine: enterCinema()
        case .orb: orbs.place(head)
        case .portal: plainDoor()
        case .ball: if !cfg.room { cfg.room = true; cfg.save() }
        case .chem: if chemistry.isEmpty { chemistry.restart(head: head, floor: floor) }
        default: enterWorld(a)
        }
        dirty(); rest()
    }

    private func make(_ a: App) -> World? {
        switch a {
        case .chess: return ChessTable(host)
        case .body: return BodyRoom(host)
        case .space: return Space(host)
        case .travel: return Travel(host)
        case .gallery: return Gallery(host)
        case .lab: return Lab(host)
        case .code: return Studio(host)
        case .files: return Drawer(host)
        case .drones: return Drones(host)
        default: return nil
        }
    }

    private func enterWorld(_ a: App) {
        let began = CACurrentMediaTime()
        if worlds[a] == nil, let w = make(a) { worlds[a] = w; scene.rootNode.addChildNode(w.node); w.boards.forEach { scene.rootNode.addChildNode($0.0.node) } }
        let made = CACurrentMediaTime()
        guard let w = worlds[a] else { return }
        w.stereo = stereo; w.head = head; w.wide = half.x == 0.65 ? 0 : half.x; w.floor = floor; w.now = now; w.node.isHidden = false; w.enter(); replan()
        soft(w.shadows); if let l = w.light { ambient.intensity = l }; becomeFirstResponder()
        Tempo.note("\(a.rawValue) criar \(Int((made - began) * 1000)) entrar \(Int((CACurrentMediaTime() - made) * 1000))")
    }

    /// The app that was open is put away. Its models go with it, because they take much memory.
    private func leaveWorld() {
        guard let w = world else { return }
        w.drop(); w.leave(); w.node.isHidden = true; w.boards.forEach { $0.0.shown = false; $0.0.node.removeFromParentNode() }
        w.node.removeFromParentNode(); worlds[app] = nil; soft(false); ambient.intensity = 600; sun.isHidden = false
    }

    /// Soft shadows, only in the apps that are made for them.
    private func soft(_ on: Bool) {
        guard let l = sun.light else { return }
        l.castsShadow = on; l.shadowMode = .forward; l.shadowRadius = 5; l.shadowSampleCount = 12; l.shadowMapSize = CGSize(width: 1536, height: 1536)
        l.shadowColor = UIColor(white: 0, alpha: 0.5); l.automaticallyAdjustsShadowProjection = true; l.maximumShadowDistance = 8
    }

    private func useApps(_ dt: Float) {
        let keep = app == .lobby || app == .cubes || app == .paint
        cubes.node.isHidden = !keep; painting.node.isHidden = !keep; orbs.node.isHidden = app != .orb; film.node.isHidden = app != .video && (app != .cine || desk.onScreen != nil); frameNode.isHidden = app != .portal
        chemistry.node.isHidden = app != .chem; surfaces.node.isHidden = fills || app == .orb || inside
        football.ground.isHidden = app != .ball; if app != .ball { football.node.isHidden = true }
        let holding = source != nil && !swallowed
        if source != nil, desk.holding {
            let hands = tracker.hands, line = fist ? hands.first.map { simd_normalize($0.palm - head.origin) } ?? pointer : reachLine
            let both = hands.count > 1 && hands[1].pinch && desk.moving
            desk.drag(head: head, line: line, hand: fist ? hands.first.map { simd_distance($0.palm, head.origin) } : handFar, span: both ? simd_distance(hands[0].tips, hands[1].tips) : nil)
        }
        if source != nil, widgets.holding { widgets.drag(head: head, line: reachLine, hand: handFar) }
        cubes.step(floor: floor, dt: dt)
        let knocks = cubes.knocks(); sounds.listen(head)
        if keep { for k in knocks { sounds.knock(k.0, at: k.1, volume: k.2 * 1.2) } }
        if app == .cubes, source != .hand { cubes.push(tracker.hands.filter { !$0.pinch }.flatMap { h in [4, 8, 12, 16, 20].map { h.joints[$0] } }) }
        // With a finger there is nothing to point with until it touches.
        let points = app == .cubes && !menu && sheet == .none && over == nil && (stereo || !tracker.hands.isEmpty)
        cubes.point(from: head.origin, points ? pointer : nil, slack: 0.04)
        switch app {
        case .cubes where holding && cubes.holding:
            let hands = tracker.hands; var span: V3?, line = reachLine, roll: (Float, V3)?
            if source == .hand, let a = hands.first {
                if hands.count > 1, hands[1].pinch { span = hands[1].tips - a.tips; line = simd_normalize((hands[1].tips + a.tips) / 2 - head.origin) }
                let j = head.inverse.direction(a.joints[9] - a.joints[0]); roll = (atan2(j.y, j.x), head.columns.2.xyz)
            } else if touches.count > 1 { let a = ray(touches[0]), b = ray(touches[1]); span = b - a; line = simd_normalize(a + b) }
            cubes.move(from: head.origin, line, hand: handFar, floor: floor, roll: roll, span: span, dt: dt)
        case .paint where holding && now - pressTime > (source == .touch ? 0.06 : 0): painting.draw(penPoint, head: head.origin)
        case .orb:
            if !menu, sheet == .none { orbs.step(dt, aims: aims, sound: { AudioServicesPlaySystemSound($0 ? 1103 : 1105) }) }
        case .video: film.step(head.origin)
        case .cine: runCinema(dt)
        case .ball: playBall(dt, holding)
        case .chem:
            if holding, chemistry.holding {
                var roll: (Float, V3)?
                if source == .hand, let a = tracker.hands.first { let j = head.inverse.direction(a.joints[9] - a.joints[0]); roll = (atan2(j.y, j.x), head.columns.2.xyz) }
                chemistry.move(from: head.origin, reachLine, hand: handFar, roll: roll, dt: dt) { [unowned self] e, at in react(e, at) }
            }
            chemistry.step(dt, head: head)
        case .portal:
            if drawing, holding { let p = penPoint; sketch.ink = 5; sketch.draw(p, head: head.origin); if outline.last.map({ simd_distance($0, p) > 0.012 }) ?? true { outline.append(p) } }
            if let d = door, !drawing, d.crossed(lastHead, head.origin) { inside.toggle(); AudioServicesPlaySystemSound(1113); toast(inside ? "Você entrou. A sala aparece de leve quando você anda." : "Você voltou para a sala.") }
        default:
            guard let w = world else { break }
            w.head = head; w.floor = floor; w.now = now; w.wide = half.x == 0.65 ? 0 : half.x; sun.isHidden = w.fills
            if holding { w.drag(head.origin, grip, dt) }
            w.step(dt)
        }
    }

    private func bring(_ k: Known) { catalogue = false; chemistry.assemble(k, head: head); toast("\(k.name): toque nela para ver a ficha.", 4); dirty(); rest() }

    private func react(_ e: Chemistry.Event, _ at: V3) {
        switch e {
        case .joined: sounds.knock(700, at: at, volume: 0.6)
        case .full: toast("Esses átomos já não têm ligação livre um para o outro.")
        case .made(let k, let code):
            if let q = Known.quest(quest), q.code == code { quest += 1; AudioServicesPlaySystemSound(1025); toast("Desafio feito: \(k.name)!", 3) } else { sounds.knock(1200, at: at, volume: 0.6); toast("Você montou: \(k.name).", 3) }
        }
        dirty()
    }

    // MARK: cinema

    private var seat: Cinema.Seat { Cinema.Seat(rawValue: cfg.seat ?? 1) ?? .middle }
    private var barShown: Bool { app == .cine && (choosing || now < barUntil || Settings.videoURL == nil && desk.onScreen == nil) }

    private func enterCinema() {
        cinema.enter(head, seat); dress(); film.open(on: cinema.pose(seat), seat); desk.stage = cinema.pose(seat); sun.isHidden = true; barUntil = now + 8
        choose()
    }

    private func leaveCinema() { choosing = false; cinema.leave(); desk.setTheatre(nil, head: head); desk.stage = nil; sun.isHidden = false; ambient.intensity = 600 }

    /// The board with all the services.
    private func choose() {
        choosing = true; film.pause(); desk.closeKeys(); desk.onScreen?.film(false); playing = false
        menu = false; sheet = .none; yaw = yawOf(head.forward); anchor = head.origin; dirty(); rest()
    }
    private func chosen() { choosing = false; barUntil = now + 6; dirty(); rest() }

    private func tune(_ s: Stream) {
        if app != .cine { open(.cine) }
        if desk.onScreen?.stream?.id != s.id { desk.onScreen?.film(false) }
        cfg.stream = s.id; cfg.save()
        if s.id == "youtube" { showPage(.youtube) } else { showPage(.stream, s) }
        if s.id == "site", cfg.otherSite == nil { desk.openKeys(address: true) }
    }

    /// The cinema in 3D, with a film of the person's own.
    private func setDeep(_ on: Bool) {
        film.setDeep(on)
        if on { toast(stereo ? "Cinema 3D ligado." : "3D sem visor: ponha óculos de papel, com o vermelho no olho esquerdo e o azul no direito.", 7) } else { toast("Cinema em 2D.") }
        dirty()
    }

    private func myFilm() {
        guard Settings.videoURL != nil else { pickFilm(); return }
        desk.onScreen?.film(false); desk.setTheatre(nil, head: head); if !film.playing { film.toggle() }; chosen()
    }

    /// Sits down again in front of the screen, or in another seat.
    private func dress() { cinema.dress(Cinema.Place(rawValue: cfg.around ?? 0) ?? .hall, zoom: cfg.screenK ?? 1, reach: cfg.screenFar ?? 1) }
    private func dress(_ p: Cinema.Place) {
        if p == .trip, Travel.last() == nil { toast("Vá antes a algum lugar no app Viagens. O último lugar aparece aqui em volta da tela.", 5); return }
        cfg.around = p.rawValue; cfg.save(); dress(); hold()
    }
    /// The same place in the room, after the screen was changed.
    private func hold() { let p = cinema.pose(seat); film.move(to: p, seat); desk.stage = p; dirty() }
    private func sizeScreen(_ k: Float) { cfg.screenK = max(0.4, min(cinema.place == .hall ? 1 : 2.6, (cfg.screenK ?? 1) * k)); cfg.save(); dress(); hold(); toast("Tela de \(Lab.short(Double(Cinema.width * cinema.zoom))) m de largura.", 2) }
    private func moveScreen(_ k: Float) {
        if cinema.place == .hall { cfg.seat = max(0, min(Cinema.Seat.allCases.count - 1, seat.rawValue + (k > 1 ? 1 : -1))); cfg.save(); sit(); return }
        cfg.screenFar = max(0.35, min(2.5, (cfg.screenFar ?? 1) * k)); cfg.save(); dress(); hold(); toast("Tela a \(Lab.short(Double(seat.metres * cinema.reach))) m.", 2)
    }
    private func sit() { cinema.place(head); cinema.build(seat); let p = cinema.pose(seat); film.move(to: p, seat); desk.stage = p }

    private func runCinema(_ dt: Float) {
        film.step(head.origin)
        let page = desk.onScreen != nil && !choosing, on = page || film.playing
        // The lights go down when the film starts and come up a little when it stops.
        cinema.step(dt, picture: page ? V3(0.5, 0.55, 0.65) : film.colour(now), want: cfg.lamps ?? false ? 1 : on ? 0.03 : 0.4)
        ambient.intensity = CGFloat(20 + 640 * cinema.light)
        if over?.0 === cineP { barUntil = max(barUntil, now + 3) }
        let t = Int(film.time); if t != barTick { barTick = t; cineP.stale = true }
        // Nobody should walk about without seeing the real room.
        if now > restAt, simd_distance(head.origin, cinema.node.simdPosition) > 0.8 { restAt = now + 12; toast("Aqui você não vê a sala de verdade. Sente-se, ou use Recentrar no menu.", 5) }
    }

    private func showPage(_ s: Site, _ t: Stream? = nil) {
        choosing = false; playing = true; film.pause(); Assistant.share(); desk.setTheatre(s, t, head: head); barUntil = 0; menu = false; sheet = .none
        toast(stereo ? "Com visor, os vídeos de sites ficam pretos. Para o visor, escolha um filme seu." : "Entre na sua conta na própria tela. Junte os dedos fora dela para ver os controles.", 7); dirty(); rest()
    }

    private func pickFilm() {
        film.pause()
        picker.show(on: self) { [weak self] ok in
            guard let self else { return }
            guard ok else { toast("Não consegui abrir esse vídeo."); return }
            desk.onScreen?.film(false); desk.setTheatre(nil, head: head); choosing = false; film.close()
            if app == .cine { film.open(on: cinema.pose(seat), seat); barUntil = now + 6 } else if app == .video { film.open(head) }
            dirty()
        }
        toast("Preparando o vídeo. Se for grande, demora um pouco.", 6)
    }

    // MARK: football

    private func playBall(_ dt: Float, _ holding: Bool) {
        teach()
        // On the screen, a finger on the floor kicks too.
        var finger: Foot?
        if holding, source == .touch, !stereo, football.running {
            let d = pointer, t = d.y < -0.05 ? (floor + 0.05 - head.origin.y) / d.y : 0
            if t > 0, t < 12 {
                let p = head.origin + d * t; var v = fingerAt.map { (p - $0) / max(dt, 0.004) } ?? V3(); let l = simd_length(v); if l > 6 { v *= 6 / l }
                finger = Foot(toe: p, heel: p, speed: v); fingerAt = p
            }
        } else { fingerAt = nil }
        if menu || sheet != .none { football.pause() }
        let was = football.match.state
        football.step(dt, head: head, floor: floor, feet: feet.feet, swings: feet.take(), finger: finger) { [unowned self] e, at in
            switch e {
            case .kick(let v): sounds.knock(120, at: at, volume: 0.25 + v * 0.12)
            case .shot: sounds.knock(120, at: at, volume: 0.7)
            case .bounce(let v): sounds.knock(160, at: at, volume: v * 0.5)
            case .save: sounds.knock(240, at: at, volume: 0.8); if football.match.drill == nil { toast("Defesa do goleiro!", 1.5) }
            case .target: AudioServicesPlaySystemSound(1025); toast("No alvo! 3 pontos.", 1.5)
            case .miss: toast("Não entrou. A bola já volta.", 1.5)
            case .gate: sounds.knock(1100, at: at, volume: 0.8)
            case .pass: sounds.knock(800, at: at, volume: 0.5)
            case .whistle: sounds.knock(2300, at: at, volume: 0.6)
            case .goal(let mine): AudioServicesPlaySystemSound(mine ? 1025 : 1073); toast(mine ? "Gol! Você marcou." : "Gol do adversário.", 2.5)
            }
        }
        let m = football.match, tick = Int(m.time) + m.points * 1000 + m.tries * 100_000
        if m.state != was { if m.state == .end { keepBest(m) }; dirty() } else if tick != second { scoreP.stale = true }
        second = tick
        scoreP.node.simdPosition = football.boardPlace; scoreP.node.simdOrientation = facing(from: football.boardPlace, to: V3(head.origin.x, football.boardPlace.y, head.origin.z))
    }

    private func startBall() {
        guard ARWorldTrackingConfiguration.isSupported else { toast("O futebol precisa da câmera deste iPad."); return }
        startAfter = true
        // The shoes are learnt once for each visit.
        if lesson == .none { showFeet() } else { kickOff() }
    }

    private func kickOff() {
        startAfter = false; football.start(Match.Size(rawValue: cfg.field ?? 0) ?? .small, Match.Level(rawValue: cfg.level ?? 0) ?? .easy, cfg.train ?? false ? Match.Drill(rawValue: cfg.drill ?? 0) ?? .aim : nil, head: head, floor: floor); dirty(); rest()
        toast("Olhe para a bola e chute com o pé.", 5)
    }

    private func showFeet() {
        guard surfaces.floor != nil else { toast("Aponte para o chão, devagar, até eu encontrá-lo.", 5); startAfter = false; return }
        endLesson(); feet.learn(head: head, floor: floor, now: session.currentFrame?.timestamp ?? now); lesson = .look
        let way = FeetTracker.ahead(head); printsShown = feet.marks.map { Football.outline($0, way) }; printsShown.forEach(scene.rootNode.addChildNode)
        toast("Olhe para as duas marcas no chão. Depois ponha um pé em cada uma.", 12); dirty(); rest()
    }

    private func endLesson() { printsShown.forEach { $0.removeFromParentNode() }; printsShown = []; lesson = .none }

    private func teach() {
        guard lesson == .look, feet.lesson != .look else { return }
        let end = feet.lesson; endLesson(); lesson = end; dirty()
        switch end {
        case .done: toast("Pronto, reconheci os dois pés.")
        case .left, .right:
            let seen = end == .left ? "esquerdo" : "direito", lost = end == .left ? "direito" : "esquerdo"
            toast("Só reconheci o pé \(seen). O \(lost) se confunde com o chão: tente mais luz, ou uma meia ou um calçado de outra cor.", 8)
        case .alike: toast(feet.canStart ? "Seu calçado parece com o chão. Vou seguir o contorno das pernas." : "Seu calçado parece com o chão. Tente outro, ou chute com o dedo na tela.", 6)
        default: toast(feet.canStart ? "Não vi os pés nas marcas. Vou seguir o contorno das pernas." : "Não vi os pés nas marcas. Tente de novo, ou chute com o dedo na tela.", 6)
        }
        if startAfter { kickOff() }
    }

    private var aims: [V3] {
        var a = [head.forward]
        for h in tracker.hands { for i in [0, 9, 8, 12, 20] { a.append(h.joints[i] - head.origin) } }
        a += touches.map(ray); return a
    }

    private func setDoor(_ d: Door) {
        door = d; other.put(d); inside = false
        let g = Shapes.tube(d.corners, 0.035, sides: 10, closed: true); g?.firstMaterial = Shapes.paint(Ink.hex(0x73e6ff), lit: true, glow: 0.7); frameNode.geometry = g
    }

    private func plainDoor() {
        drawing = false; outline = []; sketch.clear()
        var p = around(head.origin, yaw: yawOf(head.forward), pitch: 0, 2.1); p.y = floor
        setDoor(.plain(centre: p, yaw: yawOf(head.forward))); toast("Ande devagar até a porta.")
    }

    private func startDoor() { door = nil; inside = false; frameNode.geometry = nil; sketch.clear(); outline = []; drawing = true; toast(stereo ? "Junte os dedos e contorne a porta no ar." : "Contorne a porta com o dedo na tela, ou juntando os dedos no ar.", 6) }

    private func finishDoor() {
        let d = Door.from(sketch: outline, head: head.origin, floor: floor); outline = []; sketch.clear()
        guard let d else { toast("Contorne uma porta maior."); return }
        drawing = false; setDoor(d); toast("Pronto. Ande devagar até a porta."); dirty()
    }

    private func toggleMenu() {
        if menu || sheet != .none { menu = false; sheet = .none } else { menu = true; yaw = yawOf(head.forward); anchor = head.origin }
        if app == .orb { orbs.pause() }
        dirty(); rest()
    }

    // MARK: assistant

    /// What the camera sees, or the part around a direction.
    private func photo(around d: V3? = nil) -> UIImage? {
        guard let f = session.currentFrame else { return nil }
        var i = CIImage(cvPixelBuffer: f.capturedImage); let w = i.extent.width, h = i.extent.height
        if let d {
            let c = f.camera.transform.inverse.direction(d), k = f.camera.intrinsics; guard c.z < 0 else { return nil }
            let x = CGFloat(k[0][0] * c.x / -c.z + k[2][0]), y = h - CGFloat(k[1][1] * -c.y / -c.z + k[2][1]), s = CGSize(width: w * 0.45, height: h * 0.45)
            i = i.cropped(to: CGRect(x: max(0, min(w - s.width, x - s.width / 2)), y: max(0, min(h - s.height, y - s.height / 2)), width: s.width, height: s.height))
        }
        let side: CGImagePropertyOrientation
        switch view.window?.windowScene?.interfaceOrientation ?? .landscapeRight { case .landscapeLeft: side = .down; case .portrait: side = .right; case .portraitUpsideDown: side = .left; default: side = .up }
        i = i.oriented(side); let k = min(1, 1024 / max(i.extent.width, i.extent.height)); i = i.transformed(by: CGAffineTransform(scaleX: k, y: k))
        return CIContext().createCGImage(i, from: i.extent).map { UIImage(cgImage: $0) }
    }

    private func ask(_ q: String, see: Bool) {
        guard !thinking else { return }
        let p = see ? photo() : nil; sheet = .assistant; menu = false
        if see, p == nil { answer = "Preciso da câmera ligada para ver."; dirty(); return }
        thinking = true; answer = "Pensando…"; dirty()
        Task { @MainActor in
            do {
                let f = DateFormatter(); f.locale = Locale(identifier: "pt-BR"); f.dateFormat = "EEEE, d 'de' MMMM 'de' yyyy, HH:mm"
                let place = GlassesController.list.first { $0.0 == app }?.1 ?? "Lobby", got = try await assistant.ask(q, image: p, now: "Agora: \(f.string(from: Date())). App aberto: \(place).")
                thinking = false; take(got)
            } catch { answer = why(error); spoken = "" }
            thinking = false; dirty()
        }
    }

    /// Says the answer, and does what it asks for when that is something harmless.
    private func take(_ t: String) {
        var did: String?, clean = t
        if let r = t.range(of: "\\[\\[[^\\]]{2,80}\\]\\]", options: .regularExpression) {
            let c = String(t[r].dropFirst(2).dropLast(2)); clean = t.replacingOccurrences(of: "\\[\\[[^\\]]*\\]\\]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            // Shortcuts and erasing are never done on Claude's word alone.
            if BodyModel.plain(c).range(of: "atalho|apag|esquec|limp|fech", options: .regularExpression) == nil { did = order(c) }
        }
        answer = clean.isEmpty ? did ?? "Pronto." : clean; spoken = answer; assistant.say(answer); if did != nil { toast(answer, 5) }
    }
    private func pinAnswer() { guard !spoken.isEmpty else { return }; widgets.add(.note, head); if let w = widgets.list.last { widgets.write(spoken, w) }; sheet = .none; toast("Resposta presa na sala. Pinça e arraste para levar.", 4) }

    private func why(_ e: Error) -> String { if case Assistant.Trouble.said(let t) = e { return t }; return "A IA não respondeu. Tente de novo." }

    private func readText() {
        guard !thinking, let p = photo() else { answer = "Preciso da câmera ligada para ler."; dirty(); return }
        thinking = true; answer = "Lendo…"; dirty()
        Task { @MainActor in
            let t = await assistant.read(p); answer = t.isEmpty ? "Não encontrei texto. Chegue mais perto e segure firme." : t; spoken = t
            if !t.isEmpty { assistant.say(String(t.prefix(1500))) }
            thinking = false; dirty()
        }
    }

    private func nameThing(_ d: V3) {
        guard !naming else { return }
        guard !Assistant.key.isEmpty else { toast("Para identificar objetos, coloque a chave da API do Claude na tela inicial."); return }
        guard let p = photo(around: d) else { toast("Não consegui ver a imagem."); return }
        naming = true
        let far = farTo(d)
        let at = head.origin + d * far + V3(0, 0.09, 0) * max(1, far); var text = "Olhando…"
        let t = Panel(CGSize(width: 760, height: 150), width: 0.3 * max(1, far), back: Ink.panel.withAlphaComponent(0.9), order: 90) { $0.text(text, CGRect(x: 36, y: 24, width: 688, height: 104), 36) }
        t.node.simdPosition = at; t.shown = true; scene.rootNode.addChildNode(t.node); tags.append((t, at)); if tags.count > 8 { tags.removeFirst().0.node.removeFromParentNode() }
        Task { @MainActor in
            do { text = try await assistant.ask("Diga o nome do objeto que está no centro da imagem e uma informação curta sobre ele. Responda só assim: Nome: informação. No máximo 9 palavras ao todo.", image: p) } catch { text = why(error) }
            t.stale = true; naming = false
        }
    }

    private func listen() {
        if assistant.listening { assistant.stopListening(); return }
        answer = "Pode falar. Pergunte, ou peça algo como “abra o Portal”, “desenhe uma porta” ou “pinte de azul”."; dirty()
        assistant.listen(live: { [weak self] in self?.answer = $0; self?.dirty() }, done: { [weak self] t in
            guard let self else { return }
            if t.isEmpty { answer = "Não ouvi nada."; dirty(); return }
            if let did = order(t) { toast(did); dirty(); rest() } else if let a = Known2.answer(t) { answer = a; spoken = a; assistant.say(a); dirty() } else {
                // A picture goes along only when the question is about what is seen.
                ask(t, see: BodyModel.plain(t).range(of: "vend|vej|\\bve\\b|olh|camera|\\b(isto|isso|este|esta|esse|essa|aqui)\\b|na minha frente|identific", options: .regularExpression) != nil)
            }
        }, fail: { [weak self] in self?.answer = $0; self?.dirty() })
    }

    /// Plain orders are carried out at once; anything else is a question for the assistant.
    private func order(_ said: String) -> String? {
        let t = said.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "pt-BR")).filter { !".,!?".contains($0) }.trimmingCharacters(in: .whitespaces)
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if let w = world, let did = w.heard(t) { sheet = .none; return did }
        if has("volume|\\bsom\\b|mudo"), has("aument|sub[ai]|abaix|baix|diminu|volume|mudo|tir"), !has("^(por favor |claude )*(pesquis|procur|busc)") {
            volume.begin(); var to = volume.level
            if let r = t.range(of: "[0-9]+", options: .regularExpression), let n = Float(t[r]) { to = n / 100 }
            else if has("mudo|tir") { to = 0 } else if has("maximo") { to = 1 } else if has("aument|sub[ai]") { to += 0.15 } else if has("abaix|baix|diminu") { to -= 0.15 } else { return nil }
            sheet = .none; return volume.set(to, now) ? "Volume em \(Int((volume.level * 100).rounded()))%" : "Não consegui mudar o volume."
        }
        if has("brilho"), has("aument|sub[ai]|abaix|baix|diminu|brilho|maximo|minimo") {
            var to = brightness
            if let r = t.range(of: "[0-9]+", options: .regularExpression), let n = Float(t[r]) { to = n / 100 }
            else if has("maximo") { to = 1 } else if has("minimo") { to = 0.05 } else if has("aument|sub[ai]") { to += 0.2 } else { to -= 0.2 }
            sheet = .none; brightness = to; return "Brilho em \(Int((brightness * 100).rounded()))%"
        }
        if has("^(por favor |claude )*(rod|execut|us[ae]|faz|abr|lig)\\w* .*atalho"), let r = t.range(of: "atalhos?( d[aeo])?", options: .regularExpression) {
            let all = cfg.shortcuts ?? [], name = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { sheet = .pad; menu = false; return "Seus atalhos estão aqui." }
            guard let s = Outside.match(name, all) else { return "Não conheço esse atalho. Ponha o nome dele na tela inicial do Óculos." }
            sheet = .none; runShortcut(s); return "Atalho: \(s)"
        }
        // Things to look for keep their accents, so they come from what was said.
        func words(after p: String) -> String? {
            guard let r = said.range(of: p, options: [.regularExpression, .caseInsensitive]) else { return nil }
            let s = said[r.upperBound...].replacingOccurrences(of: "\\s+(no|na|pelo|em)\\s+(google|spotify|youtube|navegador|internet)[.!?]*$", with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
            return s.isEmpty ? nil : s
        }
        if has("^(por favor |claude )*(pesquis|busqu|busca|procur|toqu|toca)"), let s = words(after: "^.*?(pesquis\\w*|busqu\\w*|busca\\w*|procur\\w*|toqu\\w*|toca\\w*)\\s+(por\\s+)?") {
            if has("spotify") || has("^(por favor |claude )*(toqu|toca)") {
                let u = s.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "https://open.spotify.com/search/" + $0) }
                open(.spotify, u); return "Escolha a música na janela do Spotify."
            }
            if has("youtube") { open(.youtube, WebWindow.search(s, "https://www.youtube.com/results", "search_query")); return "Procurando no YouTube: \(s)" }
            open(.browser, WebWindow.search(s, "https://www.google.com/search", "q")); return "Pesquisando: \(s)"
        }
        guard has("^(por favor |claude )*(abr|va |ir |vamos|quero|mostr|lig|deslig|desenh|faz|crie|criar|coloq|coloca|limp|apag|desfaz|fech|recentr|centraliz|escane|para |pare|toc|volt|inici|comec|jog|trein|mont|pint|muda|troc|menu|nov|recort|copi|guard|esquec|conect|assist)"), t.split(separator: " ").count < 10 else { return nil }
        let off = has("^(por favor |claude )*(deslig|fech|para |pare)"), ok = "Pronto: \(said)"
        func go(_ a: App) -> String { open(a); return ok }
        if has("xadrez") { sheet = .none; return go(.chess) }
        if has("viagem|viagens|viajar"), app != .travel { sheet = .none; return go(.travel) }
        if has("galeria|minhas fotos") { sheet = .none; return go(.gallery) }
        if has("invasao|drone") { sheet = .none; return go(.drones) }
        if has("arquivos|gerenciador") { sheet = .none; return go(.files) }
        if has("programacao|programar|editor de codigo") { sheet = .none; return go(.code) }
        if has("laboratorio|engenharia") { sheet = .none; return go(.lab) }
        if has("anatomia|corpo humano|esqueleto") { sheet = .none; return go(.body) }
        if has("planetario|sistema solar|planetas|estrelas|galaxia|gravidade") { if app != .space { open(.space) }; sheet = .none; return world?.heard(t) ?? ok }
        if let s = Stream.all.first(where: { !$0.keys.isEmpty && has($0.keys) }) {
            if off { desk.windows.filter { $0.stream?.id == s.id }.forEach(desk.close); if app == .cine { choose() }; return ok }
            tune(s); return "Abrindo: \(s.name)" }
        if has("streaming") { if app != .cine { open(.cine) } else { choose() }; return ok }
        for (word, s) in [("spotify|musica", Site.spotify), ("whats|zap", .whatsapp), ("youtube", .youtube), ("computador|windows", .computer), ("navegador|internet|google", .browser)] where has(word) {
            if off { desk.windows.filter { $0.site == s }.forEach(desk.close) } else { open(s) }
            sheet = .none; return ok
        }
        if has("monitor") {
            let n = 1 + (["um|uma|1", "dois|duas|2", "tres|3", "quatro|4", "cinco|5", "seis|6", "sete|7", "oito|8"].lastIndex { has("\\b(\($0))\\b") } ?? 0)
            if desk.monitors.isEmpty { open(.computer) } else { desk.split(n) }
            sheet = .none; return ok
        }
        if has("widget") { sheet = off ? .none : .widgets; menu = false; return ok }
        if off, has("janela") { desk.closeAll(); sheet = .none; return ok }
        if has("desenh\\w* .*porta") { if app != .portal { open(.portal) }; sheet = .none; startDoor(); return "Contorne a porta no ar." }
        if has("escane") { setScan(!off); sheet = .none; return ok }
        if has("camera") { cfg.room = !off; cfg.save(); sheet = .none; return ok }
        if has("recentr|centraliz") { recentre(); sheet = .none; return ok }
        if has("futebol|jogar bola|partida|treino|treinar") {
            if has("trein") { cfg.train = true; cfg.save() } else if has("partida") { cfg.train = false; cfg.save() }
            return go(.ball)
        }
        if has("catalogo") { if app != .chem { open(.chem) }; catalogue = true; sheet = .none; return ok }
        if has("mont|mostr|molecula"), let k = Known.named(in: t) { if app != .chem { open(.chem) }; sheet = .none; bring(k); return ok }
        if has("quimica|atomos|molecula") { return go(.chem) }
        if app == .chem {
            let kinds: [(String, Element)] = [("hidrogenio", .h), ("carbono", .c), ("nitrogenio", .n), ("oxigenio", .o), ("cloro", .cl), ("sodio", .na)]
            if let k = kinds.first(where: { t.contains($0.0) }) { chemistry.add(k.1, head: head); sheet = .none; return ok }
        }
        if has("cubo") { if has("limp|apag|recomec") { cubes.restart(head: head, floor: floor) } else if app != .cubes { open(.cubes) } else { newThing(.cube) }; sheet = .none; return ok }
        if has("recort|copi\\w* .*objeto") || t.contains("copie") { if app != .cubes { open(.cubes) }; sheet = .none; startCut(); return "Escolha o objeto real." }
        let solids: [(String, Things.Kind)] = [("bola", .ball), ("cilindro", .can), ("cone", .cone), ("tijolo", .brick), ("rampa", .ramp), ("rosca", .ring), ("piramide", .pyramid), ("capsula", .pill), ("domino", .domino), ("balao", .balloon), ("lampada", .lamp)]
        if has("guard\\w* .*sala") { keepRoom(); sheet = .none; return note }
        if has("esquec\\w* .*sala") { forgetRoom(); sheet = .none; return note }
        if let k = solids.first(where: { t.contains($0.0) }) { if app != .cubes { open(.cubes) }; newThing(k.1); sheet = .none; return ok }
        let names = [("branc", 0), ("vermelh", 1), ("laranja", 2), ("amarel", 3), ("verde", 4), ("ciano", 5), ("azul", 6), ("rosa", 7), ("magenta", 7)]
        if has("pint|cor|muda|troc|desenh"), let c = names.first(where: { t.contains($0.0) }) { painting.ink = c.1; if app != .paint { open(.paint) }; sheet = .none; return ok }
        if has("(apag|limp)\\w* .*(desenho|pintura|tudo)") { painting.clear(); sheet = .none; return ok }
        if has("desfaz") { painting.undo(); sheet = .none; return ok }
        if app == .cine, has("espaco|estrelas") { sheet = .none; dress(.space); return ok }; if app == .cine, has("lago|natureza|montanha") { sheet = .none; dress(.lake); return ok }; if app == .cine, has("sala de cinema") { sheet = .none; dress(.hall); return ok }
        if app == .cine, has("tela") { if has("maior|aument") { sizeScreen(1.3); sheet = .none; return ok }; if has("menor|diminu") { sizeScreen(1 / 1.3); sheet = .none; return ok }; if has("perto|aproxim") { moveScreen(1 / 1.3); sheet = .none; return ok }; if has("longe|afast") { moveScreen(1.3); sheet = .none; return ok } }
        if app == .cine, has("luz") { cfg.lamps = !(off || has("apag")); cfg.save(); sheet = .none; return ok }
        if has("\\b3d\\b|tres d"), app == .cine || has("cinema|filme") { if app != .cine { open(.cine) }; sheet = .none; setDeep(!off); if !off { myFilm() }; return ok }
        if has("cinema") { return go(.cine) }
        if has("porta") { return go(.portal) }; if has("pint|desenh") { return go(.paint) }; if has("video|filme") { return go(.video) }; if has("orb|jog") { return go(.orb) }
        if has("lobby|sala|inicio|volt") { return go(.lobby) }
        if has("central|controle") { sheet = .pad; menu = false; return ok }; if has("acessibilidade") { easy = true; sheet = .settings; menu = false; return ok }; if has("ajuste|configura") { sheet = .settings; menu = false; return ok }
        if has("menu|apps|aplicativo") { sheet = .none; if !menu { toggleMenu() }; return ok }
        return nil
    }

    // MARK: keeping the room

    private func restartRoom() {
        let c = plan(); surfaces.clear(); session.run(c, options: [.resetTracking, .removeExistingAnchors]); started = false
    }

    private func keepRoom() {
        guard !saving, waiting == nil, let f = session.currentFrame else { return }
        guard !cubes.isEmpty || !painting.isEmpty || !widgets.list.isEmpty || !desk.isEmpty else { toast("Crie um objeto, um desenho, um widget ou uma janela primeiro."); return }
        guard f.worldMappingStatus == .mapped || f.worldMappingStatus == .extending else { toast("Ainda conheço pouco da sala. Mostre mais dela, devagar, e tente de novo.", 6); return }
        toast("Guardando a sala…", 8); keep(Room(objects: cubes.kept, lines: painting.kept, widgets: widgets.pieces))
    }

    private func keep(_ room: Room, quiet: Bool = false) {
        saving = true
        session.getCurrentWorldMap { [weak self] map, _ in
            map?.anchors.removeAll { $0.name == Pins.name }
            let ok = map.map { room.save(with: $0) } ?? false
            DispatchQueue.main.async { [weak self] in
                self?.saving = false
                // From now on places are measured from the room, not from where the person came in.
                if ok, let self, waiting == nil { home = M4.moved(.zero); inRoom = true; memory = Memory(); if remembering { remember(true) } }
                if quiet { return }
                self?.toast(ok ? "Sala guardada. Ela volta quando você entrar de novo aqui." : "Não consegui guardar a sala. Tente de novo.", 5); self?.dirty()
            }
        }
    }

    private func forgetRoom() {
        Room.forget(); wantRoom = false
        if inRoom { home = Memory.level(head); inRoom = false; memory = Memory(); remember(true) }
        Memory.forget(room: true); toast("Sala guardada apagada."); dirty()
    }

    // MARK: small actions

    private func dirty() { panels.forEach { $0.stale = true } }
    private func toast(_ t: String, _ s: TimeInterval = 4) { note = t; noteUntil = CACurrentMediaTime() + s; noteP.stale = true }
    private func recentre() { yaw = yawOf(head.forward); anchor = head.origin; desk.recentre(head); widgets.recentre(head); if let w = world { w.head = head; w.recentre() }; if app == .cine { sit() }; if app == .portal, !drawing { plainDoor() }; if app == .ball { football.place(head, floor: floor) } }
    private func setScan(_ on: Bool) { scan = on; surfaces.marks = on; if on { toast(surfaces.count == 0 ? "Mova-se devagar pela sala." : "Superfícies encontradas: \(surfaces.count). No Lobby, escolha um objeto para identificar.") } }
    private func newThing(_ k: Things.Kind) {
        var p = around(head.origin, yaw: yawOf(head.forward) + .random(in: -0.3...0.3), pitch: 0, .random(in: 0.9...1.3)); p.y = max(floor + 0.3, head.origin.y - 0.1)
        if k == .domino { cubes.row(at: p, yaw: yawOf(head.forward), floor: floor); return }
        cubes.add(k, at: p, ink: k == .cube ? 0xffa01e : k == .lamp ? 0xffd9a0 : Painting.inks.dropFirst().randomElement() ?? 0xffa01e)
    }

    private func startCut() { cutting = true; toast(stereo ? "Olhe para um objeto real e junte os dedos." : "Toque num objeto real na tela.", 6); dirty() }

    /// Makes a virtual copy of the real object in a direction.
    private func cutOut(_ d: V3) {
        guard !cutBusy, let f = session.currentFrame, let shot = photo(), let picture = shot.cgImage else { if !cutBusy { cutting = false; toast("Preciso da câmera ligada para recortar.") }; return }
        cutBusy = true; toast("Recortando…", 8)
        let w = Float(picture.width), h = Float(picture.height), v = head.inverse.direction(d)
        // Pixels for each metre at one metre away, after the photo was made smaller.
        let full: CGSize = f.camera.imageResolution, longest = Float(max(full.width, full.height)), sharp: Float = f.camera.intrinsics[0][0] * max(w, h) / longest
        let right: Float = v.x / -v.z * sharp / w, up: Float = v.y / -v.z * sharp / h, at = CGPoint(x: CGFloat(0.5 + right), y: CGFloat(0.5 - up))
        let far = farTo(d), from = head.origin, yaw = yawOf(head.forward), side = head.right
        Task { @MainActor in
            let piece = await Cutter.cut(picture, at: at); cutBusy = false
            guard let piece else { toast("Não achei um objeto aí. Chegue mais perto, com o objeto bem separado do fundo."); return }
            cutting = false
            let metre: Float = far / sharp, size = SIMD2<Float>(Float(piece.size.width) * metre, Float(piece.size.height) * metre)
            let ahead: V3 = d * (far * 0.85), beside: V3 = side * (size.x * 0.6 + 0.05); var spot: V3 = from + ahead; spot += beside; spot.y += 0.05
            cubes.add(cutout: piece.image, size: size, at: spot, yaw: yaw)
            toast("Pronto. A cópia está ao lado: pegue e leve para onde quiser."); dirty()
        }
    }

    /// Distance to the real thing in a direction, between 30 cm and 5 m.
    private func farTo(_ d: V3) -> Float {
        let q = ARRaycastQuery(origin: head.origin, direction: d, allowing: .estimatedPlane, alignment: .any)
        return max(0.3, min(5, session.raycast(q).first.map { simd_distance($0.worldTransform.origin, head.origin) } ?? 1.2))
    }

    // MARK: where the boards hang

    private func layout(_ dt: Float) {
        let hy = yawOf(head.forward), turn = wrap(hy - yaw)
        if abs(turn) > (stereo ? 1.1 : 0.7), !(cfg.steady ?? false) { follow = true } else if abs(turn) < 0.06 { follow = false }
        if follow, app != .orb { yaw += turn * (1 - exp(-dt * 6)) }
        let gap = simd_distance(anchor, head.origin); if gap > (stereo ? 0.5 : 0.35), !(cfg.steady ?? false) { away = true } else if gap < 0.05 { away = false }
        if away, app != .orb { anchor = mix3(anchor, head.origin, 1 - exp(-dt * 6)) }
        let free = !menu && sheet == .none
        appsP.shown = menu; dock.shown = menu; closeP.shown = menu; gearP.shown = menu; exitP.shown = menu
        desk.keysP.shown = desk.keys && desksShown && !menu && sheet == .none
        assistP.shown = sheet == .assistant; setP.shown = sheet == .settings; widP.shown = sheet == .widgets; padP.shown = sheet == .pad; pickP.shown = free && app == .cine && choosing
        paintP.shown = free && app == .paint; cubeP.shown = free && app == .cubes && cubes.selected == nil; thingP.shown = free && app == .cubes && cubes.selected != nil; portP.shown = free && app == .portal; catP.shown = free && app == .chem && catalogue; infoP.shown = free && app == .chem && !catalogue && chemistry.hasCard && !chemistry.holding
        chemP.shown = free && app == .chem && !catalogue && (stereo || half.x > 0.5 || !infoP.shown); filmP.shown = free && app == .video && Settings.videoURL != nil; cineP.shown = free && barShown && !choosing
        startP.shown = free && app == .orb && orbs.state != .play; hud.shown = free && app == .orb && orbs.state == .play; downP.shown = free && (stereo || !cfg.hands || now < downUntil)
        ballP.shown = free && app == .ball && lesson != .look && (!football.running || football.paused); scoreP.shown = app == .ball && football.running
        noteP.shown = now < noteUntil
        for (p, e) in world?.boards ?? [] {
            p.shown = free && !p.away
            if e == .centre { hang(p, 0, 0.02, 1.7); continue }
            if stereo { if e == .low { hang(p, 0, -0.45, 1.6) } else { hang(p, e == .left ? 0.55 : -0.55, 0.02, 1.65) }; continue }
            let d: Float = 1.5, k = ui, tall = p.wide * Float(p.size.height / p.size.width)
            if e == .low { lock(p, 0, -half.y * d + (tall / 2 + 0.03) * k, d, k) } else { let x = half.x * d - (p.wide / 2 + 0.03) * k; lock(p, e == .left ? -x : x, 0, d, k) }
        }

        hang(appsP, 0, 0.19, 1.8); hang(dock, 0, -0.235, 1.7); hang(closeP, 0.11, -0.37, 1.65); hang(gearP, 0, -0.37, 1.65); hang(exitP, -0.11, -0.37, 1.65)
        hang(assistP, 0, -0.07, 1.7); hang(setP, 0, 0.03, 1.7); hang(widP, 0, 0.03, 1.7); hang(padP, 0, 0.03, 1.7); hang(pickP, 0, 0.03, 1.8); hang(startP, 0, 0.02, 1.8); hang(ballP, 0, 0.02, 1.8); hang(catP, 0, 0.02, 1.8); hang(hud, 0, 0.46, 1.9)
        halo.node.isHidden = !assistP.shown; if appsP.shown { tiles.step(dt, hot: appsP.hot) }
        if assistP.shown {
            let at = around(anchor, yaw: yaw, pitch: 0.27 * ui, 1.65); halo.node.simdPosition = at; halo.node.simdOrientation = facing(from: at, to: anchor); halo.node.simdScale = V3(repeating: ui * 1.25)
            halo.step(dt, assistant.listening ? .listen : thinking ? .think : assistant.speaking ? .speak : .rest, level: assistant.level)
        }
        if stereo {
            for p in [paintP, cubeP, thingP, portP, chemP] { hang(p, 0.47, 0.05, 1.65) }
            hang(infoP, -0.47, 0.05, 1.65); hang(filmP, 0, -0.5, 1.6); hang(cineP, 0, -0.42, 1.6); hang(downP, 0, -0.72, 1.6); lock(noteP, 0, 0.36, 1.6, 1)
            // Within reach of the fingers.
            hang(desk.keysP, 0, -0.42, 0.5); desk.keysP.node.simdScale = V3(repeating: 0.36)
        } else { // with the iPad in the hands, tools stay at the edges of the screen
            let d: Float = 1.5, k = ui
            lock(paintP, -half.x * d + 0.46 * k, 0, d, k); for p in [cubeP, thingP, portP, chemP] { lock(p, -half.x * d + 0.3 * k, 0, d, k) }
            lock(infoP, half.x * d - 0.32 * k, 0.09 * k, d, k); lock(filmP, 0, -half.y * d + 0.17 * k, d, k); lock(cineP, 0, -half.y * d + 0.26 * k, d, k * 0.95); lock(downP, half.x * d - 0.15 * k, -half.y * d + 0.15 * k, d, k); lock(noteP, 0, half.y * d - 0.24 * k, d, k * 0.9)
            // Near enough to push with a finger, and just as large as if it hung with the others.
            let r: Float = 0.45, z = min(0.28, half.x * r * 1.86 / Desk.keysWidth); lock(desk.keysP, 0, -half.y * r + 0.03 + z * Desk.keysWidth * Float(Desk.keysSize.height / Desk.keysSize.width) / 2, r, z)
        }
    }

    private func hang(_ p: Panel, _ side: Float, _ pitch: Float, _ far: Float) {
        let at = around(anchor, yaw: yaw + side * ui, pitch: pitch * ui, far)
        p.node.simdPosition = at; p.node.simdOrientation = facing(from: at, to: anchor); p.node.simdScale = V3(repeating: ui)
    }

    private func lock(_ p: Panel, _ x: Float, _ y: Float, _ far: Float, _ k: Float) {
        p.node.simdTransform = head * M4.moved(V3(x, y, -far)); p.node.simdScale = V3(repeating: k)
    }

    // MARK: the boards

    private var panels: [Panel] {
        var all: [Panel] = widgets.panels; all += desk.bars; let mine: [Panel] = [desk.keysP, exitP, appsP, dock, closeP, gearP, downP, palmP, assistP, setP, widP, padP, pickP, paintP, cubeP, thingP, portP, chemP, catP, infoP, filmP, cineP, startP, ballP, scoreP, hud]; all += mine
        if let w = world { for b in w.boards { all.append(b.0) } }
        all.append(noteP); all.append(volume.dial); return all
    }
    private static let list: [(App, String, String, Int, String)] = [
        (.lobby, "Lobby", "house.fill", 0x33427c, "Sua sala, sem nada aberto"), (.cubes, "Cubos", "cube.transparent", 0xb9721b, "Pegue, jogue e empilhe objetos"),
        (.video, "Vídeo 360", "pano.fill", 0xa02445, "Vídeos 360, VR180 e filmes 3D"), (.paint, "Pintura no ar", "paintbrush.pointed.fill", 0x5a2fa6, "Desenhe no espaço com os dedos"),
        (.orb, "Orb Rush", "bolt.fill", 0x1f838b, "Acerte os orbes quando chegarem aos anéis"), (.portal, "Portal", "door.left.hand.open", 0x2b2b84, "Uma porta para outro mundo"),
        (.cine, "Cinema", "popcorn.fill", 0x8f1d2c, "Streamings e seus filmes numa tela gigante"),
        (.ball, "Futebol", "soccerball", 0x2c7a45, "Partida ou treino, chutando com os pés"), (.chem, "Química", "atom", 0x6a3fb0, "Junte átomos e forme moléculas"),
        (.chess, "Xadrez 3D", "crown.fill", 0x5b4632, "Contra a máquina ou a dois, com análise"),
        (.body, "Corpo humano", "figure.stand", 0x8a3a3a, "Ossos, músculos, órgãos e nervos para desmontar"),
        (.space, "Planetário", "moon.stars.fill", 0x27336f, "Planetas, estrelas, gravidade e galáxia"),
        (.travel, "Viagens", "airplane", 0x1c6f8f, "Cidades, paisagens e museus em 360°"), (.gallery, "Galeria", "photo.on.rectangle.angled", 0x8a5a1e, "Suas fotos e vídeos, também em 3D"),
        (.lab, "Laboratório", "flask.fill", 0x2f7d5b, "Gráficos, máquinas, física e medidas"),
        (.code, "Programação", "chevron.left.forwardslash.chevron.right", 0x3a4a8a, "Editor, console e o resultado em 3D"),
        (.files, "Arquivos", "folder.fill", 0x2c6bb0, "Fotos, PDFs, sons e modelos 3D"),
        (.drones, "Invasão", "scope", 0x8a2f4a, "Máquinas invadem a sua sala")]

    private lazy var appsP = Panel(CGSize(width: 1390, height: 950), width: 1.6, back: UIColor(red: 0.26, green: 0.235, blue: 0.28, alpha: 0.72), radius: 70) { [unowned self] p in
        var info = "Escolha um app", solid: [Tiles.Item] = []
        let hold = 15, all = Self.list.count + Site.menu.count + 1, pages = (all + hold - 1) / hold; if self.menuPage >= pages { self.menuPage = 0 }
        let from = self.menuPage * hold
        @MainActor func tile(_ n: Int, _ id: String, _ name: String, _ icon: String, _ colour: Int, _ help: String, _ on: Bool, _ act: @escaping @MainActor () -> Void) {
            guard n >= from, n < from + hold else { return }
            let k = n - from, x = 175 + CGFloat(k % 5) * 260, y = 124 + CGFloat(k / 5) * 254
            if p.area(id, CGRect(x: x - 126, y: y - 104, width: 252, height: 240), act) { info = help; p.fill(CGRect(x: x - 118, y: y - 98, width: 236, height: 230), UIColor(red: 0.82, green: 0.78, blue: 0.88, alpha: 0.3), 34) }
            let unit: Float = 1.6 / 1390; solid.append(Tiles.Item(id: id, icon: icon, colour: colour, at: SIMD2((Float(x) - 695) * unit, (475 - Float(y)) * unit)))
            p.say(name, x, y + 98, 33, .centre, bold: true, max: 240)
            if on { p.fill(CGRect(x: x - 5, y: y + 121, width: 10, height: 10), Ink.text, 5) }
        }
        for (i, a) in Self.list.enumerated() { tile(i, a.0.rawValue, a.1, a.2, a.3, a.4, app == a.0) { self.open(a.0) } }
        for (i, s) in Site.menu.enumerated() { tile(Self.list.count + i, "w" + s.rawValue, s.name, s.icon, s.colour, s.help, false) { self.open(s) } }
        tile(all - 1, "widgets", "Widgets", "square.grid.2x2.fill", 0x7a5a1e, "Relógio, tempo, notas e mais, presos na sala", false) { self.menu = false; self.sheet = .widgets }
        if pages > 1 {
            p.pill("prev", "", CGRect(x: 40, y: 854, width: 150, height: 78), icon: "chevron.left", px: 34) { self.menuPage = (self.menuPage + pages - 1) % pages }
            p.pill("next", "", CGRect(x: 1200, y: 854, width: 150, height: 78), icon: "chevron.right", px: 34) { self.menuPage = (self.menuPage + 1) % pages }
            for i in 0..<pages { p.fill(CGRect(x: 695 - CGFloat(pages) * 14 + CGFloat(i) * 28, y: 922, width: 12, height: 12), i == self.menuPage ? Ink.lilac : Ink.hot, 6) }
        }
        self.tiles.show(solid); p.say(info, 695, 890, 31, .centre, Ink.hex(0xd6d0de), max: 960)
    }

    private lazy var dock = Panel(CGSize(width: 1264, height: 236), width: 1.55, radius: 118) { [unowned self] p in
        @MainActor func item(_ id: String, _ name: String, _ icon: String, _ x: CGFloat, _ on: Bool, _ act: @escaping @MainActor () -> Void) {
            let h = p.area(id, CGRect(x: x - 97, y: 20, width: 194, height: 196), act)
            if h || on { p.fill(CGRect(x: x - 62, y: 46, width: 124, height: 78), h ? Ink.hex(0x6a6478) : Ink.hex(0x3a3548), 39) }
            p.icon(icon, x, 85, 40); p.say(name, x, 168, 32, .centre, bold: true)
        }
        item("mid", "Recentrar", "scope", 125, false) { self.recentre() }
        item("scan", "Escanear", "dot.viewfinder", 328, scan) { self.setScan(!self.scan) }
        item("ia", "Assistente", "sparkles", 530, false) { self.sheet = .assistant; self.menu = false }
        item("cam", "Câmera", "eye.fill", 732, cfg.room) { self.cfg.room.toggle(); self.cfg.save() }
        item("hand", "Mãos", "hand.raised.fill", 935, cfg.hands) { self.cfg.hands.toggle(); self.cfg.save(); self.replan() }
        item("pad", "iPad", "ipad.landscape", 1138, false) { self.volume.begin(); self.sheet = .pad; self.menu = false }
        p.fill(CGRect(x: 430, y: 66, width: 3, height: 104), Ink.hex(0x3a3645), 1); p.fill(CGRect(x: 632, y: 66, width: 3, height: 104), Ink.hex(0x3a3645), 1)
    }

    private lazy var closeP = roundButton("close", "xmark", 0.15) { [unowned self] in menu = false; sheet = .none }
    /// Leaves for the first screen. Asks for a second choice, because the windows close.
    private lazy var exitP = roundButton("exit", "rectangle.portrait.and.arrow.right", 0.15) { [unowned self] in
        if leaving { leave() } else { leaving = true; toast("Escolha de novo para sair."); DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.leaving = false } }
    }
    private lazy var gearP = roundButton("set", "gearshape.fill", 0.15) { [unowned self] in sheet = .settings; menu = false }
    private lazy var downP = roundButton("open", "gearshape.fill", 0.17, lilac: true) { [unowned self] in toggleMenu() }
    private lazy var palmP = roundButton("palm", "gearshape.fill", 0.06, lilac: true, order: 130) {}

    private lazy var assistP = Panel(CGSize(width: 900, height: 640), width: 1.3) { [unowned self] p in
        p.say(assistant.listening ? "Ouvindo…" : thinking ? "Pensando…" : "Assistente", 48, 62, 40, bold: true); p.pill("x", "", CGRect(x: 806, y: 28, width: 68, height: 68), icon: "xmark", px: 30) { self.assistant.hush(); self.sheet = .none }
        p.pill("pin", "Prender", CGRect(x: 446, y: 28, width: 170, height: 68), icon: "pin.fill", px: 26) { self.pinAnswer() }; p.pill("hear", "Ouvir", CGRect(x: 626, y: 28, width: 170, height: 68), icon: "speaker.wave.2.fill", px: 26) { if !self.spoken.isEmpty { self.assistant.say(self.spoken) } }
        p.text(answer, CGRect(x: 48, y: 120, width: 804, height: 300), 33)
        p.pill("mic", assistant.listening ? "Parar" : "Falar", CGRect(x: 40, y: 436, width: 402, height: 82), on: true, icon: "mic.fill") { self.listen() }
        p.pill("talk", "Conversa seguida", CGRect(x: 458, y: 436, width: 402, height: 82), on: cfg.talk ?? false, icon: "bubble.left.and.bubble.right.fill", px: 29) { self.cfg.talk = !(self.cfg.talk ?? false); self.cfg.save() }
        p.pill("see", "O que vejo?", CGRect(x: 40, y: 534, width: 268, height: 82), icon: "eye.fill", px: 27) { self.ask("Descreva o que aparece na minha frente e aponte o que for útil saber.", see: true) }
        p.pill("read", "Ler texto", CGRect(x: 316, y: 534, width: 268, height: 82), icon: "text.viewfinder", px: 27) { self.readText() }
        p.pill("tr", "Traduzir", CGRect(x: 592, y: 534, width: 268, height: 82), icon: "globe", px: 27) { self.ask("Leia o texto que aparece na imagem e traduza para o português. Se já estiver em português, leia.", see: true) }
    }

    private lazy var widP = Panel(CGSize(width: 900, height: 838), width: 1.3) { [unowned self] p in
        p.say("Widgets", 48, 58, 40, bold: true); p.pill("x", "", CGRect(x: 806, y: 24, width: 68, height: 68), icon: "xmark", px: 30) { self.sheet = .none }
        var info = "Cada toque põe mais um. Pinça e arraste para levar até uma parede."
        for (i, k) in Widget.Kind.allCases.enumerated() {
            let r = CGRect(x: 40 + CGFloat(i % 3) * 277, y: 116 + CGFloat(i / 3) * 196, width: 266, height: 184), n = widgets.count(k), on = n > 0
            let hot = p.area("w\(i)", r) { self.widgets.add(k, self.head) }; if hot { info = k.help }
            p.fill(r, on ? Ink.lilac : hot ? Ink.hot : Ink.button, 36); p.icon(k.icon, r.midX, r.minY + 72, 54, on ? Ink.dark : Ink.lilac); p.say(k.name, r.midX, r.minY + 144, 31, .centre, bold: true, on ? Ink.dark : Ink.text)
            if on { p.say("\(n)", r.minX + 40, r.minY + 38, 30, .centre, bold: true, Ink.dark); p.pill("m\(i)", "−", CGRect(x: r.maxX - 76, y: r.minY + 12, width: 64, height: 56), px: 38) { self.widgets.removeLast(k) } }
        }
        p.say(info, 450, 540, 27, .centre, Ink.soft, max: 800)
        p.say("Tamanho", 48, 628, 32); for (i, n) in Widgets.sizes.enumerated() { p.pill("s\(i)", n, CGRect(x: 270 + CGFloat(i) * 200, y: 588, width: 190, height: 80), on: widgets.size == i) { self.widgets.size = i } }
        p.say("Cor", 48, 738, 32); for (i, n) in Widgets.looks.enumerated() { p.pill("c\(i)", n, CGRect(x: 270 + CGFloat(i) * 150, y: 698, width: 142, height: 80), on: widgets.look == i, px: 28) { self.widgets.look = i } }
    }

    private lazy var setP = Panel(CGSize(width: 900, height: 868), width: 1.3) { [unowned self] p in
        p.say(!cfg.hands ? "Mãos desligadas" : HandTracker.canMeasure ? "Mãos: LiDAR" : "Mãos: estimativa", 230, 60, 25, .left, Ink.soft, max: 290)
        p.say("Ajustes", 48, 58, 40, bold: true); p.pill("x", "", CGRect(x: 806, y: 24, width: 68, height: 68), icon: "xmark", px: 30) { self.sheet = .none }
        p.pill("easy", "Acessibilidade", CGRect(x: 530, y: 24, width: 266, height: 68), on: easy, icon: "accessibility", px: 26) { self.easy.toggle() }
        if easy {
            @MainActor func pick(_ i: Int, _ name: String, _ options: [String], _ now: Int, _ set: @escaping @MainActor (Int) -> Void) { let y = 126 + CGFloat(i) * 106; p.say(name, 48, y + 39, 31, max: 370); let w = 430 / CGFloat(options.count); for (k, o) in options.enumerated() { p.pill("e\(i)\(k)", o, CGRect(x: 430 + CGFloat(k) * w, y: y, width: w - 8, height: 78), on: now == k, px: 27) { set(k); self.cfg.save() } } }
            pick(0, "Tamanho dos painéis", ["Normal", "Grande", "Maior"], cfg.grow ?? 0) { self.cfg.grow = $0 }
            pick(1, "Contraste", ["Normal", "Alto"], cfg.strong ?? false ? 1 : 0) { self.cfg.strong = $0 == 1; Ink.strong = $0 == 1 }
            pick(2, "Falar o que aponto", ["Não", "Sim"], cfg.tell ?? false ? 1 : 0) { self.cfg.tell = $0 == 1 }
            pick(3, "Escolher parado", ["Não", "Sim"], cfg.dwell ? 1 : 0) { self.cfg.dwell = $0 == 1 }
            pick(4, "Tempo para escolher", ["Curto", "Médio", "Longo"], cfg.patience ?? 1) { self.cfg.patience = $0 }
            pick(5, "Painéis seguem a cabeça", ["Sim", "Não"], cfg.steady ?? false ? 1 : 0) { self.cfg.steady = $0 == 1 }
            p.text("Com só o olhar: ligue “Escolher parado”. No iPadOS 18, Ajustes, Acessibilidade, Rastreamento Ocular também funciona aqui, sem o visor.", CGRect(x: 48, y: 770, width: 810, height: 80), 24, Ink.soft); return
        }
        @MainActor func row(_ i: Int, _ name: String, _ value: String, _ key: WritableKeyPath<Settings, Float>, _ step: Float, _ r: ClosedRange<Float>) {
            let y = 106 + CGFloat(i) * 84
            @MainActor func change(_ s: Float) { self.cfg[keyPath: key] = max(r.lowerBound, min(r.upperBound, self.cfg[keyPath: key] + s * step)); self.cfg.save() }
            p.say(name, 48, y + 35, 32); p.say(value, 690, y + 35, 32, .centre, Ink.soft)
            p.pill("a\(i)", "−", CGRect(x: 520, y: y, width: 90, height: 70), px: 44) { change(-1) }; p.pill("b\(i)", "+", CGRect(x: 770, y: y, width: 90, height: 70), px: 44) { change(1) }
        }
        row(0, "Altura do iPad ao chão", String(format: "%.2f m", cfg.tall).replacingOccurrences(of: ".", with: ","), \.tall, 0.05, 0.4...2.1)
        if stereo {
            row(1, "Distância das lentes", "\(Int(cfg.lens)) mm", \.lens, 1, 50...80); row(2, "Campo de visão", "\(Int(cfg.fov))°", \.fov, 4, 60...110)
            row(3, "Correção da lente", "\(Int((cfg.warp * 100).rounded()))", \.warp, 0.04, 0...0.6); row(4, "Altura da imagem", "\(Int(cfg.up)) mm", \.up, 2, -40...40)
        } else { p.text("A altura só vale até o iPad encontrar o chão sozinho.", CGRect(x: 48, y: 200, width: 800, height: 60), 28, Ink.soft) }
        p.pill("dw", stereo ? "Escolher olhando" : "Escolher parado", CGRect(x: 40, y: 580, width: 380, height: 78), on: cfg.dwell, px: 29) { self.cfg.dwell.toggle(); self.cfg.save() }
        if stereo { p.pill("wide", "Usar a tela inteira do iPad", CGRect(x: 40, y: 760, width: 820, height: 78), on: cfg.wide ?? false, px: 29) { self.cfg.wide = !(self.cfg.wide ?? false); self.cfg.save() } }
        p.pill("keep", "Guardar sala", CGRect(x: 40, y: 670, width: 380, height: 78), px: 29) { self.keepRoom() }
        if Room.kept { p.pill("forget", "Esquecer sala guardada", CGRect(x: 440, y: 670, width: 420, height: 78), px: 29) { self.forgetRoom() } }
        p.pill("clear", "Apagar etiquetas", CGRect(x: 440, y: 580, width: 420, height: 78), px: 29) { self.tags.forEach { $0.0.node.removeFromParentNode() }; self.tags = [] }
    }

    private lazy var paintP = Panel(CGSize(width: 720, height: 860), width: 0.82) { [unowned self] p in
        for (i, c) in Painting.inks.enumerated() {
            let x = 120 + CGFloat(i % 4) * 160, y = 108 + CGFloat(i / 4) * 140
            let r: CGFloat = p.area("c\(i)", CGRect(x: x - 68, y: y - 62, width: 136, height: 124), { self.painting.ink = i }) ? 56 : 50
            if painting.ink == i { p.fill(CGRect(x: x - 62, y: y - 62, width: 124, height: 124), Ink.lilac, 62); p.fill(CGRect(x: x - 55, y: y - 55, width: 110, height: 110), Ink.dark, 55) }
            p.fill(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), Ink.hex(c), r)
            if painting.ink == i { p.icon("checkmark", x, y, 38, i == 6 ? .white : Ink.dark) }
        }
        for i in 0..<3 {
            p.pill("s\(i)", Painting.styles[i], CGRect(x: 36 + CGFloat(i) * 220, y: 340, width: 208, height: 108), on: painting.style == i, px: 34) { self.painting.style = i }
            p.pill("t\(i)", ["P", "M", "G"][i], CGRect(x: 36 + CGFloat(i) * 220, y: 470, width: 208, height: 108), on: painting.size == i, px: 34) { self.painting.size = i }
        }
        p.pill("undo", "Desfazer", CGRect(x: 36, y: 610, width: 318, height: 92), icon: "arrow.uturn.backward") { self.painting.undo() }
        p.pill("clear", "Apagar", CGRect(x: 366, y: 610, width: 318, height: 92), icon: "trash.fill") { self.painting.clear() }
        p.pill("room", "Sala", CGRect(x: 36, y: 722, width: 648, height: 92), on: cfg.room, icon: "eye.fill") { self.cfg.room.toggle(); self.cfg.save() }
    }

    private lazy var cubeP = Panel(CGSize(width: 480, height: 730), width: 0.5) { [unowned self] p in
        for (i, k) in Things.Kind.allCases.enumerated() {
            let r = CGRect(x: 26 + CGFloat(i % 3) * 145, y: 26 + CGFloat(i / 3) * 118, width: 138, height: 110)
            let hot = p.area(k.rawValue, r) { self.newThing(k) }
            p.fill(r, hot ? Ink.hot : Ink.button, 30); p.icon(k.icon, r.midX, r.minY + 42, 34, Ink.hex(0xffa01e)); p.say(k.name, r.midX, r.minY + 86, 25, .centre, bold: true)
        }
        p.pill("cut", cutting ? "Cancelar" : "Copiar objeto real", CGRect(x: 30, y: 510, width: 420, height: 90), on: true, icon: "scissors") { if self.cutting { self.cutting = false } else { self.startCut() } }
        p.pill("again", "Recomeçar", CGRect(x: 30, y: 614, width: 420, height: 90)) { self.cubes.restart(head: self.head, floor: self.floor) }
    }

    /// Shown while one thing is chosen.
    private lazy var thingP = Panel(CGSize(width: 480, height: 762), width: 0.5) { [unowned self] p in
        let t = cubes.selected
        if t?.kind != nil {
            for (i, c) in Painting.inks.enumerated() {
                let x = 90 + CGFloat(i % 4) * 100, y = 76 + CGFloat(i / 4) * 100
                let r: CGFloat = p.area("c\(i)", CGRect(x: x - 48, y: y - 48, width: 96, height: 96)) { self.cubes.colour(c) } ? 42 : 37
                if t?.ink == c { p.fill(CGRect(x: x - 46, y: y - 46, width: 92, height: 92), Ink.lilac, 46) }
                p.fill(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), Ink.hex(c), r)
            }
        } else { p.text("Cópia de um objeto real", CGRect(x: 40, y: 80, width: 400, height: 120), 36) }
        p.pill("less", "Menor", CGRect(x: 30, y: 236, width: 205, height: 88)) { self.cubes.grow(0.8) }
        p.pill("more", "Maior", CGRect(x: 245, y: 236, width: 205, height: 88)) { self.cubes.grow(1.25) }
        p.pill("copy", "Duplicar", CGRect(x: 30, y: 338, width: 205, height: 88)) { self.cubes.copy() }
        p.pill("fix", t?.fixed == true ? "Soltar" : "Fixar", CGRect(x: 245, y: 338, width: 205, height: 88), on: t?.fixed == true) { self.cubes.fix() }
        p.pill("up", "Endireitar", CGRect(x: 30, y: 440, width: 205, height: 88), px: 30) { self.cubes.stand() }
        p.pill("del", "Apagar", CGRect(x: 245, y: 440, width: 205, height: 88)) { self.cubes.erase() }
        if let t, t.kind != nil { p.pill("mat", "Material: " + Things.finishes[t.finish], CGRect(x: 30, y: 542, width: 420, height: 88)) { self.cubes.polish() } }
        p.pill("ok", "Pronto", CGRect(x: 30, y: 644, width: 420, height: 88), on: true) { self.cubes.select(nil) }
    }

    private lazy var portP = Panel(CGSize(width: 420, height: 250), width: 0.44) { [unowned self] p in
        p.pill("draw", "Desenhar porta", CGRect(x: 30, y: 30, width: 360, height: 88), on: true) { self.startDoor() }
        p.pill("plain", "Porta pronta", CGRect(x: 30, y: 132, width: 360, height: 88)) { self.plainDoor() }
    }

    /// Everything there is to watch.
    private lazy var pickP = Panel(CGSize(width: 1390, height: 800), width: 1.6, radius: 70) { [unowned self] p in
        p.say("O que vamos ver?", 60, 74, 48, bold: true)
        p.pill("deep", "Cinema 3D", CGRect(x: 930, y: 38, width: 310, height: 74), on: film.deep, icon: "view.3d", px: 32) { self.setDeep(true); self.myFilm() }
        p.pill("x", "", CGRect(x: 1266, y: 38, width: 74, height: 74), icon: "xmark", px: 32) { if self.desk.onScreen != nil || Settings.videoURL != nil { self.chosen() } else { self.open(.lobby) } }
        @MainActor func card(_ i: Int, _ id: String, _ name: String, _ colour: Int, icon: String?, _ act: @escaping @MainActor () -> Void) {
            let r = CGRect(x: 50 + CGFloat(i % 5) * 262, y: 140 + CGFloat(i / 5) * 178, width: 242, height: 158), hot = p.area(id, r, act), last = self.cfg.stream == id
            if hot || last { p.fill(r.insetBy(dx: -7, dy: -7), hot ? Ink.hex(0x5fe3f2) : Ink.lilac, 41) }
            p.fill(r, Ink.hex(colour), 34)
            if let icon { p.icon(icon, r.midX, r.midY - 26, 42, .white) }
            p.say(name, r.midX, icon == nil ? r.midY : r.midY + 36, 34, .centre, bold: true, .white, max: 214)
        }
        for (i, s) in Stream.all.enumerated() { card(i, s.id, s.name, s.colour, icon: nil) { self.tune(s) } }
        let n = Stream.all.count
        card(n, "site", "Outro site", 0x2f6fd0, icon: "globe") { self.tune(Stream.other) }
        card(n + 1, "mine", "Meus vídeos", 0x4a4356, icon: "film") { self.myFilm() }
        p.say(self.stereo ? "Com visor, os vídeos destes sites ficam pretos. Para o visor, use Meus vídeos." : "Entre uma vez em cada conta. Ela fica guardada neste iPad.", 695, 730, 30, .centre, self.stereo ? Ink.hex(0xffc46b) : Ink.soft, max: 1290)
    }

    private func playPage() {
        desk.onScreen?.film { [weak self] did in
            guard let self else { return }
            if let did { playing = did; barUntil = did ? 0 : now + 6 } else { toast("Ainda não há um vídeo aberto nesta página.") }
            dirty()
        }
    }

    /// The service's own app shows everything it can, but outside of the glasses.
    private func pageInApp() {
        guard let u = desk.onScreen?.web.url else { return }
        desk.onScreen?.film(false); playing = false
        Outside.go(u, app: true) { [weak self] ok in if !ok { self?.toast("O app deste serviço não está instalado, ou não abre este endereço.") } }
    }

    // MARK: the iPad itself

    private var brightness: Float {
        get { Float((view.window?.windowScene?.screen ?? UIScreen.main).brightness) }
        set { (view.window?.windowScene?.screen ?? UIScreen.main).brightness = CGFloat(max(0.03, min(1, newValue))); dirty() }
    }

    private func leaveFor(_ link: String, _ name: String) {
        Outside.open(link) { [weak self] ok in if !ok { self?.toast("Não consegui abrir \(name). Talvez não esteja instalado.") } }
    }

    private func runShortcut(_ name: String) {
        guard let u = Outside.shortcut(name) else { return }
        Outside.go(u) { [weak self] ok in if !ok { self?.toast("Não consegui abrir o app Atalhos.") } }
    }

    private func addShortcut() {
        hear("Diga o nome do atalho, igual ao que está no app Atalhos.") { [weak self] t in
            guard let self else { return }
            let name = t.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?")); guard !name.isEmpty else { return }
            cfg.shortcuts = (cfg.shortcuts ?? []).filter { $0 != name } + [name]; cfg.save(); toast("Atalho “\(name)” no painel."); dirty()
        }
    }

    private lazy var padP = Panel(CGSize(width: 1100, height: 1000), width: 1.4) { [unowned self] p in
        let f = DateFormatter(); f.dateFormat = "HH:mm"; UIDevice.current.isBatteryMonitoringEnabled = true; let charge = UIDevice.current.batteryLevel
        p.say("Central de controle", 48, 62, 38, bold: true); p.say(f.string(from: Date()) + (charge < 0 ? "" : "   ·   \(Int((charge * 100).rounded()))%"), 860, 62, 29, .centre, Ink.soft)
        let open = self.desk.windows.count
        for (i, q) in [("Sala real", "eye.fill", self.cfg.room), ("Mãos", "hand.raised.fill", self.cfg.hands), ("Widgets", "square.grid.2x2.fill", !self.widgets.list.isEmpty), (open == 0 ? "Janelas" : "Fechar \(open)", "macwindow", open > 0), ("Acesso", "accessibility", false)].enumerated() {
            p.pill("q\(i)", q.0, CGRect(x: 48 + CGFloat(i) * 202, y: 856, width: 194, height: 76), on: q.2, icon: q.1, px: 25) {
                switch i { case 0: self.cfg.room.toggle(); self.cfg.save(); case 1: self.cfg.hands.toggle(); self.cfg.save(); if !self.cfg.hands { self.tracker.clear() }; case 2: self.sheet = .widgets; case 3: if open > 0 { self.desk.closeAll() } else { self.open(.browser) }; default: self.easy = true; self.sheet = .settings }
            }
        }
 p.pill("x", "", CGRect(x: 1004, y: 26, width: 68, height: 68), icon: "xmark", px: 30) { self.sheet = .none }
        @MainActor func bar(_ id: String, _ y: CGFloat, _ low: String, _ high: String, _ part: Float, _ set: @escaping @MainActor (Float) -> Void) {
            let n = 20, x0: CGFloat = 130, w: CGFloat = 840
            var aim: Float?
            for i in 0..<n { let v = Float(i + 1) / Float(n); if p.area("\(id)\(i)", CGRect(x: x0 + w * CGFloat(i) / CGFloat(n), y: y, width: w / CGFloat(n), height: 78), { set(v) }) { aim = v } }
            let full = w * CGFloat(max(0.03, min(1, part)))
            p.fill(CGRect(x: x0, y: y + 20, width: w, height: 38), Ink.button, 19); p.fill(CGRect(x: x0, y: y + 20, width: full, height: 38), Ink.lilac, 19)
            if let aim { p.fill(CGRect(x: x0 + w * CGFloat(aim) - 19, y: y + 20, width: 38, height: 38), Ink.hex(0x5fe3f2), 19) }
            p.icon(low, 78, y + 39, 32, Ink.soft); p.icon(high, 1022, y + 39, 36, Ink.soft)
        }
        bar("b", 110, "sun.min.fill", "sun.max.fill", self.brightness) { self.brightness = $0 }
        bar("v", 200, "speaker.fill", "speaker.wave.3.fill", self.volume.level) { self.volume.begin(); if !self.volume.set($0, self.now) { self.toast("Não consegui mudar o volume.") } }
        for (i, a) in Outside.apps.enumerated() {
            let r = CGRect(x: 48 + CGFloat(i % 6) * 169, y: 300 + CGFloat(i / 6) * 160, width: 158, height: 148)
            let hot = p.area("a\(i)", r) { self.leaveFor(a.link, a.name) }
            if hot { p.fill(r, Ink.hot, 30) }
            p.fill(CGRect(x: r.midX - 42, y: r.minY + 12, width: 84, height: 84), Ink.hex(a.colour), 24); p.icon(a.icon, r.midX, r.minY + 54, 36, .white); p.say(a.name, r.midX, r.minY + 122, 25, .centre, bold: true, max: 150)
        }
        let mine = Array((self.cfg.shortcuts ?? []).suffix(5))
        p.say("Meus atalhos", 48, 654, 31, bold: true)
        for i in 0...mine.count {
            let r = CGRect(x: 48 + CGFloat(i % 3) * 338, y: 684 + CGFloat(i / 3) * 86, width: 328, height: 76)
            if i < mine.count { let s = mine[i]; p.pill("s\(i)", s, r, icon: "bolt.fill", px: 27) { self.runShortcut(s) } } else { p.pill("new", "Adicionar", r, icon: "mic.fill", px: 27) { self.addShortcut() } }
        }
        p.say("Abrir um app ou um atalho sai do Óculos. Ao voltar, está tudo no lugar.", 550, 966, 25, .centre, Ink.soft, max: 1000)
    }

    private lazy var cineP = Panel(CGSize(width: 1100, height: 430), width: 1.2, radius: 60) { [unowned self] p in
        let page = desk.onScreen != nil, has = Settings.videoURL != nil && !page
        func clock(_ s: Double) -> String { let n = Int(max(0, s)); return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60) }
        if has {
            let all = film.length, part = all > 0 ? CGFloat(film.time / all) : 0, n = 40, x0: CGFloat = 150, w: CGFloat = 800
            var aim: Int?
            for i in 0..<n { if p.area("t\(i)", CGRect(x: x0 + w * CGFloat(i) / CGFloat(n), y: 14, width: w / CGFloat(n), height: 76), { self.film.seek((Double(i) + 0.5) / Double(n)) }) { aim = i } }
            p.fill(CGRect(x: x0, y: 46, width: w, height: 12), Ink.hot, 6); p.fill(CGRect(x: x0, y: 46, width: max(12, w * min(1, part)), height: 12), Ink.lilac, 6)
            let at = aim.map { (CGFloat($0) + 0.5) / CGFloat(n) } ?? min(1, part); p.fill(CGRect(x: x0 + w * at - 14, y: 38, width: 28, height: 28), aim == nil ? .white : Ink.hex(0x5fe3f2), 14)
            p.say(clock(aim == nil ? film.time : all * Double(at)), 80, 52, 28, .centre, max: 120); p.say(clock(all), 1020, 52, 28, .centre, Ink.soft, max: 120)
            p.pill("back", "", CGRect(x: 30, y: 108, width: 110, height: 92), icon: "gobackward.10", px: 38) { self.film.jump(-10) }
            p.pill("play", "", CGRect(x: 150, y: 108, width: 150, height: 92), on: true, icon: film.playing ? "pause.fill" : "play.fill", px: 40) { self.film.toggle() }
            p.pill("ahead", "", CGRect(x: 310, y: 108, width: 110, height: 92), icon: "goforward.10", px: 38) { self.film.jump(10) }
            p.pill("deep", "3D", CGRect(x: 440, y: 108, width: 170, height: 92), on: film.deep, icon: "view.3d", px: 34) { self.setDeep(!self.film.deep) }
            p.pill("reel", film.format.name, CGRect(x: 620, y: 108, width: 450, height: 92)) { self.film.changeReel() }
        } else {
            p.say(page ? "\(desk.onScreen?.name ?? "Página") na tela" : "Cinema", 40, 56, 42, bold: true, max: 1000)
            if page {
                p.pill("film", playing ? "Pausar" : "Tocar", CGRect(x: 30, y: 108, width: 270, height: 92), on: true, icon: playing ? "pause.fill" : "play.fill", px: 28) { self.playPage() }
                p.pill("outside", "Abrir no app", CGRect(x: 310, y: 108, width: 270, height: 92), icon: "arrow.up.forward.app", px: 28) { self.pageInApp() }
                p.pill("write", "Teclado", CGRect(x: 590, y: 108, width: 250, height: 92), icon: "keyboard", px: 28) { self.barUntil = 0; self.desk.openKeys(address: false) }
                p.pill("again", "Recarregar", CGRect(x: 850, y: 108, width: 220, height: 92), px: 28) { self.barUntil = 0; self.desk.onScreen?.web.reload() }
            } else { p.text("Escolha um vídeo das suas Fotos, ou um streaming para ver na tela gigante.", CGRect(x: 40, y: 104, width: 1020, height: 92), 32, Ink.soft) }
        }
        p.pill("pick", "Meus vídeos", CGRect(x: 30, y: 216, width: 270, height: 88), on: !has && !page, icon: "film", px: 28) { self.pickFilm() }
        p.pill("tube", "Streamings", CGRect(x: 310, y: 216, width: 270, height: 88), icon: "popcorn.fill", px: 28) { self.choose() }
        p.pill("seat", seat.name, CGRect(x: 590, y: 216, width: 250, height: 88), icon: "chair.fill", px: 28) { self.cfg.seat = (self.seat.rawValue + 1) % Cinema.Seat.allCases.count; self.cfg.save(); self.sit() }
        p.pill("around", cinema.place.name, CGRect(x: 30, y: 318, width: 390, height: 88), icon: "mountain.2.fill", px: 28) { let n = Cinema.Place.allCases.count; var i = (self.cinema.place.rawValue + 1) % n; if i == Cinema.Place.trip.rawValue, Travel.last() == nil { i = 0 }; self.dress(Cinema.Place(rawValue: i) ?? .hall) }
        p.pill("s-", "", CGRect(x: 430, y: 318, width: 120, height: 88), icon: "minus.magnifyingglass", px: 34) { self.sizeScreen(1 / 1.15) }; p.pill("s+", "", CGRect(x: 560, y: 318, width: 120, height: 88), icon: "plus.magnifyingglass", px: 34) { self.sizeScreen(1.15) }
        p.pill("near", "Perto", CGRect(x: 690, y: 318, width: 185, height: 88), px: 28) { self.moveScreen(1 / 1.15) }; p.pill("far", "Longe", CGRect(x: 885, y: 318, width: 185, height: 88), px: 28) { self.moveScreen(1.15) }
        p.pill("lamp", "Luzes", CGRect(x: 850, y: 216, width: 220, height: 88), on: cfg.lamps ?? false, icon: "lightbulb.fill", px: 28) { self.cfg.lamps = !(self.cfg.lamps ?? false); self.cfg.save() }
    }

    private lazy var filmP = Panel(CGSize(width: 860, height: 130), width: 0.95, radius: 65) { [unowned self] p in
        p.pill("back", "", CGRect(x: 24, y: 20, width: 120, height: 90), icon: "gobackward.10", px: 38) { self.film.jump(-10) }
        p.pill("play", "", CGRect(x: 160, y: 20, width: 150, height: 90), on: true, icon: film.playing ? "pause.fill" : "play.fill", px: 38) { self.film.toggle() }
        p.pill("ahead", "", CGRect(x: 326, y: 20, width: 120, height: 90), icon: "goforward.10", px: 38) { self.film.jump(10) }
        p.pill("kind", film.format.name, CGRect(x: 470, y: 20, width: 366, height: 90)) { self.film.change() }
    }

    private lazy var startP = Panel(CGSize(width: 820, height: 470), width: 1.15) { [unowned self] p in
        let s = orbs.state
        p.say(s == .end ? "Fim de jogo" : "Orb Rush", 50, 72, 46, bold: true)
        p.text(s == .end ? "Você fez \(orbs.score) pontos." : s == .pause ? "Jogo pausado." : "Os orbes voam na sua direção: acerte com a mão, com o dedo na tela ou com a mira quando chegarem aos anéis. Vire-se para onde quer jogar e escolha Começar.", CGRect(x: 50, y: 118, width: 720, height: 180), 31, Ink.soft)
        p.say("Recorde \(cfg.best)", 50, 320, 33, .left, Ink.soft)
        if s == .pause { p.pill("go", "Continuar", CGRect(x: 50, y: 356, width: 340, height: 84), on: true) { self.orbs.resume() } }
        p.pill("start", s == .ready ? "Começar" : "Jogar de novo", CGRect(x: 430, y: 356, width: 340, height: 84), on: s != .pause) { self.yaw = yawOf(self.head.forward); self.anchor = self.head.origin; self.orbs.start(self.head) }
    }

    private lazy var ballP = Panel(CGSize(width: 900, height: 800), width: 1.25) { [unowned self] p in
        let m = football.match, over = m.state == .end, train = cfg.train ?? false, drill = Match.Drill(rawValue: cfg.drill ?? 0) ?? .aim
        p.say(over ? ending(m) : football.paused ? "Jogo pausado" : "Futebol", 50, 68, 46, bold: true)
        p.text(over ? result(m) : train ? drill.help + " Também dá para chutar com o dedo na tela." : "Você contra um adversário, com um goleiro de cada lado. Ganha quem fizer \(Match.last) gols. Também dá para chutar com o dedo na tela. Jogue em espaço livre, sem nada no chão.", CGRect(x: 50, y: 108, width: 800, height: 150), 31, Ink.soft)
        p.pill("game", "Partida", CGRect(x: 50, y: 274, width: 395, height: 84), on: !train) { self.cfg.train = false; self.cfg.save() }
        p.pill("train", "Treino", CGRect(x: 455, y: 274, width: 395, height: 84), on: train) { self.cfg.train = true; self.cfg.save() }
        if train {
            for d in Match.Drill.allCases {
                p.pill("d\(d.rawValue)", d.name, CGRect(x: 50 + CGFloat(d.rawValue) * 202, y: 372, width: 194, height: 84), on: d == drill) { self.cfg.drill = d.rawValue; self.cfg.save() }
            }
        }
        p.say("Campo", 50, train ? 512 : 414, 33)
        for i in 0..<3 {
            p.pill("f\(i)", Match.Size.allCases[i].name, CGRect(x: 250 + CGFloat(i) * 203, y: train ? 470 : 372, width: 193, height: 84), on: (cfg.field ?? 0) == i) { self.cfg.field = i; self.cfg.save() }
        }
        if !train || drill == .keeper {
            let y: CGFloat = train ? 568 : 470
            p.say(train ? "Goleiro" : "Adversário", 50, y + 42, 33)
            for i in 0..<3 { p.pill("l\(i)", Match.Level.allCases[i].name, CGRect(x: 250 + CGFloat(i) * 203, y: y, width: 193, height: 84), on: (cfg.level ?? 0) == i) { self.cfg.level = i; self.cfg.save() } }
        }
        let three = football.paused, w: CGFloat = three ? 262 : 395
        p.pill("feet", three ? "Meus pés" : "Mostrar meus pés", CGRect(x: 50, y: 690, width: w, height: 84), icon: three ? nil : "shoe.fill") { self.startAfter = false; self.showFeet() }
        if three {
            p.pill("new", "Recomeçar", CGRect(x: 319, y: 690, width: w, height: 84)) { self.football.leave(); self.startBall() }
            p.pill("go", "Continuar", CGRect(x: 588, y: 690, width: w, height: 84), on: true) { self.football.resume() }
        } else { p.pill("start", over ? "Jogar de novo" : "Começar", CGRect(x: 455, y: 690, width: w, height: 84), on: true) { self.startBall() } }
    }

    private func ending(_ m: Match) -> String { m.drill != nil ? "Treino terminado" : m.mine > m.theirs ? "Você venceu!" : "O adversário venceu" }

    private func result(_ m: Match) -> String {
        guard let d = m.drill else { return "Placar final: \(m.mine) a \(m.theirs)." }
        let best = cfg.drills?[d.name] ?? 0
        switch d {
        case .aim: return "Você fez \(m.points) de \(Match.shots * 3) pontos. Recorde: \(Int(best))."
        case .keeper: return "Você fez \(m.points) gols em \(Match.shots) chutes. Recorde: \(Int(best))."
        case .cones: return "Você passou os \(m.gates.count) portões em \(seconds(m.time)). Recorde: \(seconds(best))."
        case .pass: return "Você acertou \(m.points) passes em \(Int(Match.seconds)) segundos. Recorde: \(Int(best))."
        }
    }
    private func seconds(_ t: Float) -> String { String(format: "%.1f s", t).replacingOccurrences(of: ".", with: ",") }

    /// The best of each exercise; for the cones that is the shortest time.
    private func keepBest(_ m: Match) {
        guard let d = m.drill else { return }
        var all = cfg.drills ?? [:]; let now = d == .cones ? m.time : Float(m.points), old = all[d.name]
        if let old, d == .cones ? old <= now : old >= now { return }
        all[d.name] = now; cfg.drills = all; cfg.save()
    }

    private lazy var scoreP = Panel(CGSize(width: 600, height: 150), width: 0.75, radius: 75) { [unowned self] p in
        let m = football.match
        guard let d = m.drill else {
            p.say("Você", 105, 75, 36, .centre, Ink.lilac); p.say("\(m.mine)  a  \(m.theirs)", 300, 75, 62, .centre, bold: true); p.say("Rival", 495, 75, 36, .centre, Ink.hex(0xff7fae)); return
        }
        switch d {
        case .aim, .keeper: p.say("Chute \(min(Match.shots, m.tries + (m.state == .goal ? 0 : 1))) de \(Match.shots)", 190, 75, 38, .centre, Ink.soft); p.say("\(m.points)", 460, 75, 66, .centre, bold: true)
        case .cones: p.say("Portão \(min(m.gates.count, m.gate + 1)) de \(m.gates.count)", 190, 75, 38, .centre, Ink.soft); p.say("\(Int(m.time)) s", 460, 75, 60, .centre, bold: true)
        case .pass: p.say("\(max(0, Int(Match.seconds - m.time))) s", 170, 75, 44, .centre, Ink.soft); p.say("\(m.points) passes", 410, 75, 50, .centre, bold: true, max: 300)
        }
    }

    private lazy var chemP = Panel(CGSize(width: 480, height: 900), width: 0.5) { [unowned self] p in
        for (i, e) in Element.palette.enumerated() {
            let x = 95 + CGFloat(i % 3) * 145, y = 84 + CGFloat(i / 3) * 142
            let hot = p.area(e.symbol, CGRect(x: x - 69, y: y - 62, width: 138, height: 136)) { self.chemistry.add(e, head: self.head) }, r: CGFloat = hot ? 48 : 44
            p.fill(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), Ink.hex(e.colour), r); p.say(e.symbol, x, y, 38, .centre, bold: true, e == .h ? Ink.dark : .white); p.say(e.name, x, y + 60, 21, .centre, Ink.soft)
        }
        p.pill("cat", "Catálogo", CGRect(x: 30, y: 308, width: 420, height: 84), on: true, icon: "books.vertical.fill") { self.catalogue = true }
        if let s = chemistry.story {
            p.say(s.title, 32, 432, 32, bold: true, max: 416); p.say(s.formula, 32, 474, 32, .left, Ink.lilac, max: 416); p.text(s.text, CGRect(x: 32, y: 498, width: 416, height: 72), 25, Ink.soft)
        } else { p.text("Pegue um átomo e encoste em outro para ligar os dois.", CGRect(x: 32, y: 420, width: 416, height: 130), 29, Ink.soft) }
        if let q = Known.quest(quest) { p.say("Desafio", 32, 596, 25, .left, Ink.soft); p.say("\(q.name) (\(q.formula))", 32, 630, 31, .left, bold: true, max: 416) }
        else { p.say("Desafios completos!", 32, 614, 31, .left, bold: true) }
        p.pill("skip", Known.quest(quest) == nil ? "Repetir desafios" : "Pular desafio", CGRect(x: 30, y: 660, width: 420, height: 68), px: 28) { self.quest = Known.quest(self.quest) == nil ? 0 : self.quest + 1 }
        p.pill("split", "Separar átomos", CGRect(x: 30, y: 738, width: 420, height: 68), px: 28) { if self.chemistry.canSplit { self.chemistry.split() } else { self.toast("Toque numa molécula primeiro.") } }
        p.pill("info", "Ficha", CGRect(x: 30, y: 816, width: 160, height: 68), px: 28) { if !self.chemistry.openCard() { self.toast("Monte ou escolha uma molécula primeiro.") } }
        p.pill("again", "Recomeçar", CGRect(x: 200, y: 816, width: 250, height: 68), px: 28) { self.chemistry.restart(head: self.head, floor: self.floor) }
    }

    private lazy var catP = Panel(CGSize(width: 1060, height: 850), width: 1.4) { [unowned self] p in
        let all = Known.list.filter { $0.group == shelf }, pages = max(1, (all.count + 9) / 10), first = min(page, pages - 1) * 10
        p.say("Catálogo de moléculas", 48, 60, 40, bold: true); p.pill("x", "", CGRect(x: 966, y: 26, width: 68, height: 68), icon: "xmark", px: 30) { self.catalogue = false }
        for (i, n) in Catalog.groups.enumerated() {
            let top = i < 4, r = top ? CGRect(x: 40 + CGFloat(i) * 247, y: 112, width: 239, height: 68) : CGRect(x: 40 + CGFloat(i - 4) * 329, y: 188, width: 321, height: 68)
            p.pill("g\(i)", n, r, on: shelf == i, px: 26) { self.shelf = i; self.page = 0 }
        }
        for (i, k) in all.dropFirst(first).prefix(10).enumerated() {
            let r = CGRect(x: 40 + CGFloat(i % 2) * 494, y: 280 + CGFloat(i / 2) * 92, width: 486, height: 84), hot = p.area("k\(k.id)", r) { self.bring(k) }
            p.fill(r, hot ? Ink.hot : Ink.button, 28); p.say(k.name, r.minX + 24, r.midY, 29, .left, bold: true, max: 292); p.say(k.formula, r.maxX - 82, r.midY, 26, .centre, Ink.lilac, max: 140)
        }
        if pages > 1 {
            p.pill("less", "", CGRect(x: 330, y: 756, width: 110, height: 70), icon: "chevron.left", px: 30) { self.page = max(0, min(self.page, pages - 1) - 1) }
            p.say("\(first / 10 + 1) de \(pages)", 530, 791, 30, .centre, Ink.soft)
            p.pill("more", "", CGRect(x: 620, y: 756, width: 110, height: 70), icon: "chevron.right", px: 30) { self.page = min(pages - 1, self.page + 1) }
        }
    }

    /// About the molecule or the atom that was touched.
    private lazy var infoP = Panel(CGSize(width: 560, height: 740), width: 0.56) { [unowned self] p in
        guard let c = chemistry.card else { return }
        p.say(c.title, 36, 62, 38, .left, bold: true, max: 410); p.say(c.formula, 36, 116, 38, .left, Ink.lilac, max: 480)
        p.pill("x", "", CGRect(x: 466, y: 28, width: 68, height: 68), icon: "xmark", px: 30) { self.chemistry.closeCard() }
        for (i, r) in c.rows.enumerated() {
            let y = 180 + CGFloat(i) * 54
            p.say(r.0, 36, y, 26, .left, Ink.soft, max: 270); p.say(r.1, 424, y, 27, .centre, bold: true, max: 220)
        }
        let y = 180 + CGFloat(c.rows.count) * 54
        p.text(c.text, CGRect(x: 36, y: y, width: 488, height: 710 - y), 29)
    }

    private lazy var hud = Panel(CGSize(width: 900, height: 170), width: 1.35, back: nil) { [unowned self] p in
        let left = max(0, 60 - Int(orbs.time))
        p.say("\(orbs.score)", 60, 50, 46, bold: true); p.say("Combo \(orbs.combo)", 390, 50, 40, .centre); p.say(String(format: "%d:%02d", left / 60, left % 60), 620, 50, 40, .centre)
        p.pill("pause", "", CGRect(x: 780, y: 8, width: 84, height: 84), icon: "pause.fill", px: 34) { self.orbs.pause() }
        if !orbs.word.isEmpty { p.say(orbs.word, 450, 134, 50, .centre, bold: true) }
    }

    private lazy var noteP = Panel(CGSize(width: 1000, height: 120), width: 1.05, radius: 60, order: 140) { [unowned self] p in p.say(note, 500, 60, 36, .centre, bold: true, max: 920) }
}

extension SIMD4 where Scalar == Float { var xyz: V3 { V3(x, y, z) } }
